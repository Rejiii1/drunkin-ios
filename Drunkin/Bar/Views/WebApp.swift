import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The whole Drunkin web app, bundled at build time (web-embed/app) and run
/// offline: its server code answers the page's /api calls inside the page over
/// SQLite-in-wasm. This side keeps the database file and the photos.
enum WebApp {
    static let scheme = "drunkin-app"
    static var bundleURL: URL? { BarScene.bundleURL?.appendingPathComponent("app", isDirectory: true) }
    static var isAvailable: Bool {
        guard let u = bundleURL else { return false }
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("index.html").path)
    }

    static var dataDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("WebApp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static var dbURL: URL { dataDir.appendingPathComponent("drunkin.sqlite") }
    static var photosDir: URL {
        let d = dataDir.appendingPathComponent("photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Same names the web server accepts (server/photos.js PHOTO_RE).
    static func isPhotoName(_ s: String) -> Bool {
        s.range(of: #"^[a-f0-9]{16}(-t)?\.(webp|jpg|png)$"#, options: .regularExpression) != nil
    }

    static func saveDB(_ data: Data) {
        guard data.count > 0, data.count < 300_000_000, data.prefix(15) == Data("SQLite format 3".utf8) else { return }
        try? data.write(to: dbURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

final class WebAppSchemeHandler: NSObject, WKURLSchemeHandler {
    private static let types = ["html": "text/html", "js": "text/javascript", "mjs": "text/javascript", "css": "text/css",
                                "json": "application/json", "webp": "image/webp", "png": "image/png", "jpg": "image/jpeg",
                                "svg": "image/svg+xml", "woff2": "font/woff2", "woff": "font/woff", "wasm": "application/wasm",
                                "webmanifest": "application/manifest+json"]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let root = WebApp.bundleURL, let url = task.request.url else { return fail(task) }
        let rel = url.path.isEmpty || url.path == "/" ? "/index.html" : url.path
        var data: Data?
        var ext = (rel as NSString).pathExtension.lowercased()
        if rel == "/__native/db.sqlite" {
            data = (try? Data(contentsOf: WebApp.dbURL)) ?? Data()
            ext = "sqlite"
        } else if rel == "/__native/photos.json" {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: WebApp.photosDir.path)) ?? []
            data = try? JSONSerialization.data(withJSONObject: names.filter(WebApp.isPhotoName))
            ext = "json"
        } else if rel.hasPrefix("/photos/") {
            let name = String(rel.dropFirst("/photos/".count))
            if WebApp.isPhotoName(name) { data = try? Data(contentsOf: WebApp.photosDir.appendingPathComponent(name)) }
        } else {
            let file = root.appendingPathComponent(String(rel.dropFirst())).standardizedFileURL
            if file.path.hasPrefix(root.standardizedFileURL.path) { data = try? Data(contentsOf: file) }
        }
        guard let data else { return fail(task) }
        let mime = Self.types[ext] ?? UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)",
                                                      "Access-Control-Allow-Origin": "*", "Cache-Control": "no-cache"])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask) {
        if let url = task.request.url {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!)
            task.didReceive(Data())
            task.didFinish()
        } else {
            task.didFailWithError(URLError(.fileDoesNotExist))
        }
    }
}

struct WebAppView: UIViewRepresentable {
    var onError: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(WebAppSchemeHandler(), forURLScheme: WebApp.scheme)
        config.userContentController.add(BarSceneView.WeakHandler(context.coordinator), name: "drunkin")
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let sel = NSSelectorFromString("_setPreferPageRenderingUpdatesNear60FPSEnabled:")
        if config.preferences.responds(to: sel) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(config.preferences.method(for: sel), to: Setter.self)(config.preferences, sel, false)
        }
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.055, green: 0.043, blue: 0.035, alpha: 1)
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.allowsBackForwardNavigationGestures = false
        context.coordinator.web = web
        context.coordinator.observe()
        web.load(URLRequest(url: URL(string: "\(WebApp.scheme)://app/index.html")!))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "drunkin")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: WebAppView
        weak var web: WKWebView?
        private var observers: [NSObjectProtocol] = []

        init(_ parent: WebAppView) { self.parent = parent }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        /// Save right away when the app goes to the background.
        func observe() {
            observers.append(NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.web?.evaluateJavaScript("window.drunkinSaveNow && window.drunkinSaveNow()", completionHandler: nil)
            })
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "saveDB":
                if let b64 = body["b64"] as? String, let data = Data(base64Encoded: b64) {
                    DispatchQueue.global(qos: .utility).async { WebApp.saveDB(data) }
                }
            case "photo":
                if let name = body["name"] as? String, WebApp.isPhotoName(name), let b64 = body["b64"] as? String,
                   let data = Data(base64Encoded: b64), data.count < 20_000_000 {
                    try? data.write(to: WebApp.photosDir.appendingPathComponent(name), options: .atomic)
                }
            case "photoDelete":
                if let name = body["name"] as? String, WebApp.isPhotoName(name) {
                    try? FileManager.default.removeItem(at: WebApp.photosDir.appendingPathComponent(name))
                }
            case "error":
                parent.onError(body["message"] as? String ?? "The bar couldn't start.")
            default:
                break
            }
        }
    }
}
