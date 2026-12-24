import CryptoKit
import Foundation
import WebKit

/// The back bar's room (cabinet, showcases, nameplates, decor) as built by the
/// web app's own code (web-embed/scene), serialised once per layout. A hidden
/// web view runs that code and never draws; RealityKit draws the result.
struct RoomScene: Decodable {
    struct Geometry: Decodable, Hashable {
        var count: Int
        var position: String
        var normal: String?
        var uv: String?
        var color: String?
        var colorSize: Int
        var index: String?
    }

    struct Texture: Decodable, Hashable {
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

    struct Mesh: Decodable, Hashable {
        var geometry: String
        var matrix: [Float]
        var material: Material
        var renderOrder: Int
    }

    struct Light: Decodable, Hashable {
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

    private enum CodingKeys: String, CodingKey { case geometries, textures, meshes, lights, width, consts, secs, placed }

    /// The room itself (not the bottles in it): two scenes with the same look
    /// are drawn by the same entities. Only good within one run of the app.
    private(set) var look = 0

    /// Reads a compiled room. three.js names geometries and textures afresh
    /// every time it runs; here they are named by what's in them, so a rebuilt
    /// bar can tell which parts it already has.
    static func decode(_ data: Data) -> RoomScene? {
        guard var s = try? JSONDecoder().decode(RoomScene.self, from: data) else { return nil }
        func name(_ parts: [String?]) -> String {
            var h = SHA256()
            for p in parts { h.update(data: Data((p ?? "-").utf8)); h.update(data: Data([0])) }
            return h.finalize().prefix(10).map { String(format: "%02x", $0) }.joined()
        }
        var geometryNames: [String: String] = [:], textureNames: [String: String] = [:]
        var geometries: [String: Geometry] = [:], textures: [String: Texture] = [:]
        for (id, g) in s.geometries {
            let n = name([g.position, g.normal, g.uv, g.color, g.index])
            geometryNames[id] = n
            geometries[n] = g
        }
        for (id, t) in s.textures {
            let n = name([t.url, "\(t.repeat_)", "\(t.offset)", "\(t.wrap)"])
            textureNames[id] = n
            textures[n] = t
        }
        s.geometries = geometries
        s.textures = textures
        for i in s.meshes.indices {
            s.meshes[i].geometry = geometryNames[s.meshes[i].geometry] ?? ""
            s.meshes[i].material.map = s.meshes[i].material.map.flatMap { textureNames[$0] }
            s.meshes[i].material.normalMap = s.meshes[i].material.normalMap.flatMap { textureNames[$0] }
        }
        var h = Hasher()
        h.combine(s.meshes)
        h.combine(s.lights)
        s.look = h.finalize()
        return s
    }

    /// Lets go of the megabytes of mesh and picture text once they're on the GPU.
    mutating func dropPayload() {
        geometries = [:]
        textures = [:]
    }
}

/// What the room compiler is asked for. It holds only what can change the
/// layout, in a fixed order, so the same bar gives the same text on every
/// launch and the room kept on disk is found again. (It used to hold every
/// pour and note in random order: nothing was ever found, and logging a pour
/// rebuilt the room.)
enum RoomRequest {
    static func text(_ d: BarData, arrange: String, decor: String, showcases: Bool, now: Date = Date()) -> String? {
        func opt(_ v: Any?) -> Any { v ?? NSNull() }
        let iso = ISO8601DateFormatter()
        let levels = Self.levels(d.bottles, across: arrange == "fill")
        let used = Set(d.bottles.map(\.expressionID))
        var data: [String: Any] = [
            "companies": d.companies.map { ["id": $0.id, "name": $0.name, "sort": $0.sort ?? 500] as [String: Any] },
            "brands": d.brands.map { ["id": $0.id, "companyId": $0.company, "name": $0.name] as [String: Any] },
            "expressions": d.expressions.map { e in
                ["id": e.id, "brandId": e.brand, "name": e.name, "type": e.type, "proof": opt(e.proof), "age": opt(e.age),
                 "tags": e.tags ?? [], "shape": e.shape ?? "classic", "liquid": opt(e.liquid), "batch": e.batch ?? "",
                 // Your own order only places what's on the shelf.
                 "sort": used.contains(e.id) ? opt(e.sort) : NSNull(), "line": opt(e.line)] as [String: Any]
            },
            "bottles": d.bottles.map { b in
                ["id": b.id, "expressionId": b.expressionID, "status": b.status.rawValue, "fill": levels[b.id] ?? 1,
                 "isDefault": b.isDefault, "killedAt": opt(b.killedAt.map { iso.string(from: $0) }), "exit": b.exit,
                 "batch": b.batch, "proof": opt(b.proof), "age": opt(b.age)] as [String: Any]
            },
            "collections": d.collections.map { c in
                ["id": c.id, "name": c.name, "items": c.items, "showcase": c.showcase ?? false, "companyId": opt(c.company)] as [String: Any]
            },
            "people": [] as [Any],
            "wishlist": [] as [Any],
            "settings": ["blantonsLetters": d.blantonsLetters] as [String: Any],
        ]
        var args: [String: Any] = ["arrange": arrange, "decor": decor, "showcases": showcases]
        // Pours place bottles in two arrangements only, and then only the last one or the average counts.
        var pours: [[String: Any]] = []
        if arrange == "recent" || arrange == "rating" {
            for (id, s) in Derive.pourStats(d) where used.contains(id) {
                let last = arrange == "recent" ? s.last : Date(timeIntervalSince1970: 0)
                guard let last else { continue }
                pours.append(["id": id, "expressionId": id, "pouredAt": iso.string(from: last), "oz": 1,
                              "rating": arrange == "rating" ? opt(s.rating) : NSNull(), "away": false])
            }
            pours.sort { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
        }
        // "This week" moves on by itself.
        if arrange == "recent" { args["day"] = String(iso.string(from: now).prefix(10)) }
        data["pours"] = pours
        // Bottles newer than this build bring their own shape.
        let layouts = BottleShelf.current.layouts
        if !layouts.isEmpty {
            let keys = Set(d.expressions.filter { used.contains($0.id) }.map { $0.shape ?? "classic" })
            let new = layouts.filter { keys.contains($0.key) }
            if !new.isEmpty { args["shapes"] = new }
        }
        args["data"] = data
        guard let json = try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]) else { return nil }
        return String(data: json, encoding: .utf8)
    }

    /// Stand-in fill levels that keep what the layout reads from the real ones:
    /// which open bottle is emptiest (it stands in front), which are as good as
    /// dry, and, arranged by fill (`across`), the order of them all and their
    /// band. A pour that changes none of that leaves the room as it is.
    static func levels(_ bottles: [BottleValue], across: Bool) -> [String: Double] {
        var out: [String: Double] = [:]
        for g in Dictionary(grouping: bottles.filter { $0.status == .open }, by: { across ? "" : $0.expressionID }).values {
            for (i, b) in g.sorted(by: { $0.fill != $1.fill ? $0.fill < $1.fill : $0.id < $1.id }).enumerated() {
                let step = Double(min(i, 900))
                if b.fill <= 0.05 {
                    out[b.id] = step * 0.00001
                } else {
                    let band: Double = !across ? 0.4 : b.fill < 0.33 ? 0.1 : b.fill < 0.66 ? 0.4 : 0.7
                    out[b.id] = band + step * 0.0001
                }
            }
        }
        return out
    }
}

/// Runs the room compiler page hidden and hands back what it built.
@MainActor
final class RoomCompiler: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = RoomCompiler()

    enum Outcome {
        /// The room this bar already stands in.
        case same
        case built(RoomScene, key: String)
        case failed
    }

    static var bundleURL: URL? { BarScene.bundleURL?.appendingPathComponent("scene", isDirectory: true) }
    static let isAvailable: Bool = {
        guard let u = bundleURL else { return false }
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("index.html").path)
    }()

    private struct Job {
        var id = UUID()
        var text: String
        var key: String
        var tries = 0
        var done: CheckedContinuation<RoomScene?, Never>
    }

    private var web: WKWebView?
    private var ready = false
    private var waiting: [Job] = []
    private var running: Job?
    private var watchdog: Task<Void, Never>?
    private var retire: Task<Void, Never>?

    /// Longest a phone should need, web view start included.
    private static let patience: Duration = .seconds(25)

    nonisolated static let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("BarRoom", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Stable across launches (Swift's hashValue isn't), and new with each
    /// build so an update's room code is never served from an old cache.
    nonisolated static func key(_ text: String) -> String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return SHA256.hash(data: Data((build + "|" + text).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func file(_ key: String) -> URL { cacheDir.appendingPathComponent("room-\(key).json") }

    /// Keeps the few most recently used rooms (one per arrangement, roughly).
    nonisolated private static func store(_ json: Data, key: String) {
        let fm = FileManager.default
        try? json.write(to: file(key), options: .atomic)
        let files = (try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let rooms = files.filter { $0.lastPathComponent.hasPrefix("room-") }
            .map { (url: $0, at: (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.at > $1.at }
        for f in rooms.dropFirst(6) { try? fm.removeItem(at: f.url) }
    }

    /// The room for this bar; `have` is the one already up.
    func compile(_ data: BarData, arrange: String, decor: String, showcases: Bool, have: String?) async -> Outcome {
        guard Self.isAvailable else { return .failed }
        let (text, key) = await Task.detached(priority: .userInitiated) { () -> (String, String) in
            let t = RoomRequest.text(data, arrange: arrange, decor: decor, showcases: showcases) ?? ""
            return (t, RoomCompiler.key(t))
        }.value
        guard !text.isEmpty else { return .failed }
        if key == have { return .same }
        // The room only changes when the bar's layout does, so each one built
        // is kept on disk: opening the app draws it straight away instead of
        // starting the web view and building it again.
        if let scene = await Task.detached(priority: .userInitiated, operation: { () -> RoomScene? in
            let file = RoomCompiler.file(key)
            guard let d = try? Data(contentsOf: file), let s = RoomScene.decode(d) else { return nil }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return s
        }).value { return .built(scene, key: key) }
        guard !Task.isCancelled else { return .failed }
        let scene: RoomScene? = await withCheckedContinuation { c in
            // Only the newest bar matters: anything still queued is out of date.
            waiting.forEach { $0.done.resume(returning: nil) }
            waiting = [Job(text: text, key: key, done: c)]
            start()
            pump()
        }
        return scene.map { .built($0, key: key) } ?? .failed
    }

    private func start() {
        retire?.cancel()
        guard web == nil else { return }
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(RoomSchemeHandler(), forURLScheme: "drunkin-room")
        config.userContentController.add(BarSceneView.WeakHandler(self), name: "drunkinScene")
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        w.navigationDelegate = self
        web = w
        w.load(URLRequest(url: URL(string: "drunkin-room://app/index.html")!))
        watch()
    }

    /// Closes the page: its memory (three.js and every label design) is only
    /// needed while it builds.
    private func close() {
        watchdog?.cancel()
        web?.navigationDelegate = nil
        web?.stopLoading()
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "drunkinScene")
        web = nil
        ready = false
    }

    private func pump() {
        guard ready, running == nil, let web else { return }
        guard !waiting.isEmpty else {
            retire?.cancel()
            retire = Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                self?.close()
            }
            return
        }
        let job = waiting.removeFirst()
        running = job
        watch()
        web.evaluateJavaScript("window.drunkinScene.compile(\(job.text)); 0") { [weak self] _, error in
            if error != nil { MainActor.assumeIsolated { self?.broke() } }
        }
    }

    /// iOS can end the page's process at any time, or it can hang: without
    /// this the bar would wait for it forever.
    private func watch() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            self?.broke()
        }
    }

    /// Starts the page over and tries once more, then gives up.
    private func broke() {
        guard web != nil else { return }
        close()
        var jobs = waiting
        waiting = []
        if let r = running { jobs.insert(r, at: 0) }
        running = nil
        // A newer bar waiting makes the interrupted one pointless.
        while jobs.count > 1 { jobs.removeFirst().done.resume(returning: nil) }
        guard var job = jobs.first else { return }
        job.tries += 1
        guard job.tries < 2 else { job.done.resume(returning: nil); return }
        waiting = [job]
        start()
    }

    private func finish(_ scene: RoomScene?, _ id: UUID) {
        guard let job = running, job.id == id else { return }
        watchdog?.cancel()
        running = nil
        job.done.resume(returning: scene)
        pump()
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        MainActor.assumeIsolated { broke() }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { broke() }
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "ready":
                ready = true
                if running == nil && waiting.isEmpty { watchdog?.cancel() }
                pump()
            case "scene":
                guard let job = running else { return }
                let json = body["json"] as? String ?? ""
                let key = job.key, id = job.id
                Task {
                    // Megabytes of text: read and saved off the main thread.
                    let scene = await Task.detached(priority: .userInitiated) { () -> RoomScene? in
                        let d = Data(json.utf8)
                        guard let s = RoomScene.decode(d) else { return nil }
                        Task.detached(priority: .utility) { RoomCompiler.store(d, key: key) }
                        return s
                    }.value
                    finish(scene, id)
                }
            case "error":
                #if DEBUG
                print("[room]", body["message"] as? String ?? "")
                #endif
                broke()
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
        guard let root = BarScene.bundleURL?.appendingPathComponent("scene", isDirectory: true), let url = task.request.url else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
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
