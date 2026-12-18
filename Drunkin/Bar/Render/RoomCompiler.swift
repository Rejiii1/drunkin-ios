import CryptoKit
import Foundation
import WebKit

/// The back bar's room (cabinet, showcases, nameplates, decor) as built by the
/// web app's own code (web-embed/scene), serialised once per layout. A hidden
/// web view runs that code and never draws; RealityKit draws the result.
struct RoomScene: Decodable {
    struct Geometry: Decodable {
        var count: Int
        var position: String
        var normal: String?
        var uv: String?
        var color: String?
        var colorSize: Int
        var index: String?
    }

    struct Texture: Decodable {
        var url: String
        var repeat_: [Float]
        var offset: [Float]
        var wrap: Bool

        enum CodingKeys: String, CodingKey { case url, repeat_ = "repeat", offset, wrap }
    }

    struct Material: Decodable, Hashable {
        var type: String
        var color: String?
        var emissive: String?
        var emissiveIntensity: Float
        var roughness: Float
        var metalness: Float
        var clearcoat: Float
        var opacity: Float
        var transparent: Bool
        var additive: Bool
        var doubleSided: Bool
        var backSide: Bool
        var vertexColors: Bool
        var alphaTest: Float
        var map: String?
        var normalMap: String?
    }

    struct Mesh: Decodable {
        var geometry: String
        var matrix: [Float]
        var material: Material
        var renderOrder: Int
    }

    struct Light: Decodable {
        var kind: String
        var position: [Float]
        var color: String?
        var intensity: Float
        var distance: Float
        var decay: Float
    }

    struct Section: Decodable, Hashable {
        var key: String
        var label: String
        var start: Float
        var end: Float
    }

    struct Placed: Decodable, Hashable {
        var id: String
        var exprId: String
        /// The batch this slot is labelled with (a brand display's bottle of each batch).
        var batch: String?
        var bottleId: String?
        var x: Float
        var y: Float
        var section: String
        var badge: Int?
        var dead: Bool
        /// Bottles sharing this key can be rearranged among themselves.
        var reorder: String?
    }

    struct Consts: Decodable {
        var TIERS: Float
        var TIER_H: Float
        var SPACING: Float
        var GAP: Float
        var DEPTH: Float
        var BOTTLE_SCALE: Float
        var FLOOR: Float
        var CEIL: Float
    }

    var geometries: [String: Geometry]
    var textures: [String: Texture]
    var meshes: [Mesh]
    var lights: [Light]
    var width: Float
    var consts: Consts
    var secs: [Section]
    var placed: [Placed]
}

/// Runs the room compiler page hidden and hands back what it built.
@MainActor
final class RoomCompiler: NSObject, WKScriptMessageHandler {
    static let shared = RoomCompiler()

    static var bundleURL: URL? { BarScene.bundleURL?.appendingPathComponent("scene", isDirectory: true) }
    static var isAvailable: Bool {
        guard let u = bundleURL else { return false }
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("index.html").path)
    }

    private var web: WKWebView?
    private var ready = false
    private var waiting: [(String, String, CheckedContinuation<RoomScene?, Never>)] = []
    private var running: CheckedContinuation<RoomScene?, Never>?
    private var runningKey: String?
    private var cache: (key: String, scene: RoomScene)?

    static let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("BarRoom", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Stable across launches (Swift's hashValue isn't), and new with each
    /// build so an update's room code is never served from an old cache.
    private static func key(_ text: String) -> String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return SHA256.hash(data: Data((build + "|" + text).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Keeps the few most recent rooms (one per arrangement, roughly).
    private static func store(_ json: String, key: String) {
        let dir = cacheDir
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            try? Data(json.utf8).write(to: dir.appendingPathComponent("room-\(key).json"), options: .atomic)
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            let rooms = files.filter { $0.lastPathComponent.hasPrefix("room-") }.sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
            for f in rooms.dropFirst(4) { try? fm.removeItem(at: f) }
        }
    }

    private func start() {
        guard web == nil else { return }
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(RoomSchemeHandler(), forURLScheme: "drunkin-room")
        config.userContentController.add(BarSceneView.WeakHandler(self), name: "drunkinScene")
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        web = w
        w.load(URLRequest(url: URL(string: "drunkin-room://app/index.html")!))
    }

    /// The room for this bar; cached while the layout is the same.
    func compile(_ data: BarData, arrange: String, decor: String, showcases: Bool) async -> RoomScene? {
        guard Self.isAvailable else { return nil }
        var patch = BarScene.payload(data)
        patch["bottles"] = (patch["bottles"] as? [[String: Any]])?.map { b -> [String: Any] in
            var b = b
            // Fill changes don't move anything; the native bottles show them.
            b["fill"] = (b["status"] as? String) == "open" ? 0.5 : b["fill"]
            return b
        }
        let args: [String: Any] = ["data": patch, "arrange": arrange, "decor": decor, "showcases": showcases]
        guard let json = try? JSONSerialization.data(withJSONObject: args), let text = String(data: json, encoding: .utf8) else { return nil }
        let key = Self.key(text)
        if let c = cache, c.key == key { return c.scene }
        // The room only changes when the bar's layout does, so the last one
        // built is kept on disk: opening the app draws it straight away
        // instead of starting the web view and building it again.
        let file = Self.cacheDir.appendingPathComponent("room-\(key).json")
        if let scene = await Task.detached(priority: .userInitiated, operation: { () -> RoomScene? in
            guard let d = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(RoomScene.self, from: d)
        }).value {
            cache = (key, scene)
            return scene
        }
        start()
        let scene: RoomScene? = await withCheckedContinuation { cont in
            waiting.append((text, key, cont))
            pump()
        }
        if let scene { cache = (key, scene) }
        return scene
    }

    private func pump() {
        guard ready, running == nil, !waiting.isEmpty, let web else { return }
        let (text, key, cont) = waiting.removeFirst()
        running = cont
        runningKey = key
        web.evaluateJavaScript("window.drunkinScene.compile(\(text))", completionHandler: nil)
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let json = body["json"] as? String
        let text = body["message"] as? String
        MainActor.assumeIsolated {
            switch type {
            case "ready":
                ready = true
                pump()
            case "scene":
                let scene = json.flatMap { try? JSONDecoder().decode(RoomScene.self, from: Data($0.utf8)) }
                if scene != nil, let json, let key = runningKey { Self.store(json, key: key) }
                running?.resume(returning: scene)
                running = nil
                pump()
            case "error":
                #if DEBUG
                print("[room]", text ?? "")
                #endif
                running?.resume(returning: nil)
                running = nil
                pump()
            default:
                break
            }
        }
    }
}

final class RoomSchemeHandler: NSObject, WKURLSchemeHandler {
    private static let types = ["html": "text/html", "js": "text/javascript", "css": "text/css", "json": "application/json",
                                "webp": "image/webp", "png": "image/png", "jpg": "image/jpeg", "woff2": "font/woff2", "woff": "font/woff"]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let root = RoomCompiler.bundleURL, let url = task.request.url else { return }
        let rel = url.path.isEmpty || url.path == "/" ? "/index.html" : url.path
        let file = root.appendingPathComponent(String(rel.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.standardizedFileURL.path), let data = try? Data(contentsOf: file) else {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!)
            task.didReceive(Data())
            task.didFinish()
            return
        }
        let mime = Self.types[file.pathExtension.lowercased()] ?? "application/octet-stream"
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                        headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "*"])!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
