import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The web app's 3D back bar and spinning bottle (three.js), bundled into the
/// app at build time from the private web repo (web-embed/build.sh) and run in
/// a WKWebView. Builds without that bundle (CI tests, forks) fall back to the
/// native list and 2D bottles.
enum BarScene {
    static let scheme = "drunkin-bar"
    static var bundleURL: URL? { Bundle.main.url(forResource: "BarScene", withExtension: nil) }
    static var isAvailable: Bool {
        guard let u = bundleURL else { return false }
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("index.html").path)
    }

    /// The bar in the web app's data shape (shared/derive.js reads this).
    static func payload(_ d: BarData) -> [String: Any] {
        func label(_ spec: LabelSpec?, colors: LabelColors?) -> Any {
            var out: [String: Any] = [:]
            if let c = colors {
                for (k, v) in [("bg", c.bg), ("ink", c.ink), ("accent", c.accent), ("band", c.band), ("collar", c.collar),
                               ("nameInk", c.nameInk), ("bandInk", c.bandInk)] {
                    if let v { out[k] = v }
                }
            }
            for (k, v) in spec ?? [:] {
                switch v {
                case .string(let s): out[k] = s
                case .bool(let b): out[k] = b
                case .number(let n): out[k] = n
                }
            }
            return out.isEmpty ? NSNull() : out
        }
        func opt(_ v: Any?) -> Any { v ?? NSNull() }
        let iso = ISO8601DateFormatter()
        func date(_ v: Date?) -> Any { v.map { iso.string(from: $0) } ?? NSNull() }

        return [
            "companies": d.companies.map { ["id": $0.id, "name": $0.name, "sort": $0.sort ?? 500] as [String: Any] },
            "brands": d.brands.map { b in
                ["id": b.id, "companyId": b.company, "name": b.name, "label": label(b.label, colors: b.colors),
                 "cap": opt(b.cap), "wax": b.wax ?? false] as [String: Any]
            },
            "expressions": d.expressions.map { e in
                ["id": e.id, "brandId": e.brand, "name": e.name, "type": e.type, "proof": opt(e.proof), "age": opt(e.age),
                 "mashBill": e.mashBill ?? "", "distillery": e.distillery ?? "", "finish": e.finish ?? "", "msrp": opt(e.msrp),
                 "tags": e.tags ?? [], "shape": e.shape ?? "classic", "label": label(e.label, colors: e.colors),
                 "cap": opt(e.cap), "liquid": opt(e.liquid), "nose": e.nose ?? "", "palate": e.palate ?? "",
                 "finishNotes": e.finishNotes ?? "", "blurb": e.blurb ?? "", "flavor": e.flavorValues, "batch": e.batch ?? "",
                 "sort": opt(e.sort), "line": opt(e.line)] as [String: Any]
            },
            "bottles": d.bottles.map { b in
                ["id": b.id, "expressionId": b.expressionID, "status": b.status.rawValue, "fill": b.fill, "sizeMl": b.sizeML,
                 "isDefault": b.isDefault, "openedAt": date(b.openedAt), "killedAt": date(b.killedAt), "exit": b.exit,
                 "purchasedAt": date(b.purchasedAt), "pick": b.pick, "barrel": b.barrel, "createdAt": date(b.createdAt),
                 "batch": b.batch, "proof": opt(b.proof), "age": opt(b.age),
                 "photo": NSNull()] as [String: Any]
            },
            "pours": d.pours.prefix(5_000).map { p in
                ["id": p.id, "bottleId": opt(p.bottleID), "expressionId": opt(p.expressionID), "pouredAt": iso.string(from: p.pouredAt),
                 "oz": p.oz, "style": p.style, "rating": opt(p.rating), "personId": opt(p.personID), "away": p.away] as [String: Any]
            },
            "people": [] as [Any],
            "wishlist": [] as [Any],
            "collections": d.collections.map { c in
                ["id": c.id, "name": c.name, "blurb": c.blurb ?? "", "items": c.items, "showcase": c.showcase ?? false,
                 "companyId": opt(c.company)] as [String: Any]
            },
            "settings": ["blantonsLetters": d.blantonsLetters] as [String: Any],
        ]
    }
}

/// Serves the bundled scene from a custom scheme: ES modules don't load from file URLs.
final class BarSceneSchemeHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let root = BarScene.bundleURL, let url = task.request.url else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        var rel = url.path
        if rel.isEmpty || rel == "/" { rel = "/index.html" }
        let file = root.appendingPathComponent(String(rel.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.standardizedFileURL.path), let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let types = ["html": "text/html", "js": "text/javascript", "mjs": "text/javascript", "css": "text/css",
                     "json": "application/json", "webp": "image/webp", "png": "image/png", "jpg": "image/jpeg",
                     "svg": "image/svg+xml", "woff2": "font/woff2", "woff": "font/woff", "wasm": "application/wasm"]
        let mime = types[file.pathExtension.lowercased()]
            ?? UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)",
                                                      "Access-Control-Allow-Origin": "*", "Cache-Control": "max-age=31536000"])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

struct BarChip: Hashable, Identifiable {
    var key: String
    var label: String
    var id: String { key }
}

enum BarSceneEvent: Equatable {
    case select(String), pour(String), bay(String), failed(String), chips([BarChip])
    /// A company shelf put in a new order: its whiskeys, left to right.
    case reorder([String])
}

/// A request to swing the shelf to a bay; `token` makes a repeat tap a new jump.
struct BarFocus: Equatable {
    var key: String
    var token: Int
}

struct BarSceneView: UIViewRepresentable {
    enum Mode: Equatable {
        case bar(arrange: String, query: String)
        case detail(exprID: String, bottleID: String?)
    }

    var data: BarData
    var mode: Mode
    var insetTop: CGFloat = 0
    var insetBottom: CGFloat = 0
    var focus: BarFocus?
    var onEvent: (BarSceneEvent) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(BarSceneSchemeHandler(), forURLScheme: BarScene.scheme)
        config.userContentController.add(WeakHandler(context.coordinator), name: "drunkin")
        config.allowsInlineMediaPlayback = true
        // WKWebView holds page rendering to about 60 fps unless told otherwise;
        // Safari runs the web app at the display's full rate. Private switch,
        // checked before use so a future iOS without it just stays at 60.
        let sel = NSSelectorFromString("_setPreferPageRenderingUpdatesNear60FPSEnabled:")
        if config.preferences.responds(to: sel) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(config.preferences.method(for: sel), to: Setter.self)(config.preferences, sel, false)
        }
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.055, green: 0.043, blue: 0.035, alpha: 1)
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.web = web
        web.load(URLRequest(url: URL(string: "\(BarScene.scheme)://app/index.html")!))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.push()
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "drunkin")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        static func json(_ o: [String: Any]) -> String? {
            guard JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o) else { return nil }
            return String(data: d, encoding: .utf8)
        }

        var parent: BarSceneView
        weak var web: WKWebView?
        private var ready = false
        private var sentData: BarData.Fingerprint?
        private var sentState = ""

        init(_ parent: BarSceneView) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "ready":
                ready = true
                sentData = nil
                sentState = ""
                push()
            case "select": if let id = body["id"] as? String { parent.onEvent(.select(id)) }
            case "pour": if let id = body["id"] as? String { parent.onEvent(.pour(id)) }
            case "bay": if let key = body["key"] as? String { parent.onEvent(.bay(key)) }
            case "error": parent.onEvent(.failed(body["message"] as? String ?? "3D failed"))
            case "chips":
                let list = (body["chips"] as? [[String: Any]] ?? []).compactMap { c -> BarChip? in
                    guard let k = c["key"] as? String, let l = c["label"] as? String else { return nil }
                    return BarChip(key: k, label: l)
                }
                parent.onEvent(.chips(list))
            default: break
            }
        }

        func push() {
            guard ready, let web else { return }
            var patch: [String: Any] = ["insetTop": Double(parent.insetTop), "insetBottom": Double(parent.insetBottom),
                                        "quality": UserDefaults.standard.string(forKey: "bar.quality") ?? "auto",
                                        "decor": UserDefaults.standard.string(forKey: "bar.decor") ?? "auto",
                                        "showcases": UserDefaults.standard.object(forKey: "bar.showcases") as? Bool ?? true]
            switch parent.mode {
            case .bar(let arrange, let query):
                patch["view"] = "bar"
                patch["arrange"] = arrange
                patch["query"] = query
                if let f = parent.focus { patch["focus"] = ["key": f.key, "t": f.token] as [String: Any] }
            case .detail(let exprID, let bottleID):
                patch["view"] = "detail"
                patch["detail"] = ["exprId": exprID, "bottleId": bottleID ?? NSNull()] as [String: Any]
            }
            let fp = parent.data.fingerprint
            let state = Coordinator.json(patch) ?? ""
            let dataChanged = fp != sentData
            if !dataChanged && state == sentState { return }
            sentState = state
            if dataChanged {
                patch["data"] = BarScene.payload(parent.data)
                sentData = fp
            }
            guard let text = Coordinator.json(patch) else { return }
            web.evaluateJavaScript("window.drunkin && window.drunkin.set(\(text))", completionHandler: nil)
        }
    }

    /// WKUserContentController retains its handlers; this keeps it from retaining the coordinator.
    final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ t: WKScriptMessageHandler) { target = t }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            target?.userContentController(c, didReceive: m)
        }
    }
}

extension BarData {
    /// Cheap change detector for what the 3D scene draws.
    struct Fingerprint: Hashable {
        var bottles: [BottleValue]
        var expressions: Int
        var brands: Int
        var letters: String
        var pours: Int
    }

    var fingerprint: Fingerprint {
        var h = Hasher()
        for e in expressions { h.combine(e) }
        var hb = Hasher()
        for b in brands { hb.combine(b) }
        return Fingerprint(bottles: bottles, expressions: h.finalize(), brands: hb.finalize(), letters: blantonsLetters, pours: pours.count)
    }
}
