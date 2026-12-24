import Foundation
import ImageIO
import RealityKit
import UIKit

/// Native bottles, drawn from what the web app's own bottle code exported at
/// build time (web-embed/export): each shape's meshes and each whiskey's
/// label, band, tag and cap art. Built into the app as `BottleKit/` by the
/// TestFlight workflow; absent in CI test builds (the app then draws 2D).
/// Bottles drawn since the build are downloaded (Store/BottleLibrary.swift).
/// Files are named by their content, so a redrawn bottle has new names and
/// nothing cached under the old ones is ever shown for it.
enum BottleKit {
    struct ShapeInfo: Decodable {
        struct Cap: Decodable { var kind: String; var glass: Bool; var figureColor: String? }
        struct Tint: Decodable { var color: String; var amount: Double }
        var key: String
        var height: Float
        var maxR: Float
        var fill: [Float]
        var fillHeights: [Float]
        var tint: Tint?
        var shelfLiquid: String?
        var shelfLabel: String?
        var labelCenterBack: Bool
        /// The back label is black paper (label2.dark): from the front, through
        /// the whiskey, it shows as plain black; its print faces out the back.
        var labelDarkBack: Bool?
        var cap: Cap
        var meshes: [String: String]
        /// The preset as the room compiler reads it (JSON).
        var layout: String?
    }

    struct ExpressionArt: Decodable {
        var id: String
        var shape: String
        var liquid: String
        var labelClear: Bool
        var bandClear: Bool
        var capColor: String?
        var collarColor: String
        var tagKind: String?
        var label: String?
        var band: String?
        var tag: String?
        var cap: String?
        /// The 2D bottle (BottleSvg) with no liquid and full, 300 x 480.
        var bottle2dEmpty: String?
        var bottle2dFull: String?
        /// Label and band painted with each batch, for a brand display that
        /// stands one bottle of each batch (Stagg).
        var batches: [String: BatchArt]?
    }

    struct BatchArt: Decodable {
        var label: String?
        var band: String?
    }

    struct Manifest: Decodable {
        var version: Int
        var shapes: [String: ShapeInfo]
        var expressions: [String: ExpressionArt]

        /// Every file it draws from.
        var files: [String] {
            shapes.values.flatMap { $0.meshes.values } + expressions.values.flatMap { e in
                [e.label, e.band, e.tag, e.cap, e.bottle2dEmpty, e.bottle2dFull].compactMap { $0 }
                    + (e.batches ?? [:]).values.flatMap { [$0.label, $0.band].compactMap { $0 } }
            }
        }
    }

    static var manifest: Manifest? { BottleShelf.current.manifest }

    static var isAvailable: Bool { manifest != nil }

    static func shape(_ key: String?) -> ShapeInfo? {
        guard let m = manifest else { return nil }
        return m.shapes[key ?? "classic"] ?? m.shapes["classic"]
    }

    /// Changes when this whiskey's bottle is drawn differently.
    static func version(_ exprID: String) -> String {
        guard let m = manifest, let e = m.expressions[exprID] else { return "" }
        let s = m.shapes[e.shape]?.meshes ?? [:]
        return [e.label, e.band, e.tag, e.cap, e.capColor, e.collarColor, e.liquid, s["glass"], s["label"], s["cap"]].map { $0 ?? "" }.joined(separator: ",")
    }

    // MARK: Meshes

    /// Raw triangle data as exported (see web-embed/export/run.mjs).
    struct MeshData {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var uvs: [SIMD2<Float>]
        var indices: [UInt32]
    }

    private static var meshDataCache: [String: MeshData] = [:]
    private static var meshCache: [String: MeshResource] = [:]

    static func meshData(_ file: String) -> MeshData? {
        if let m = meshDataCache[file] { return m }
        let m = readMesh(file)
        if let m { meshDataCache[file] = m }
        return m
    }

    private static func readMesh(_ file: String) -> MeshData? {
        guard let url = BottleShelf.url(file),
              let d = try? Data(contentsOf: url), d.count >= 8 else { return nil }
        return d.withUnsafeBytes { raw -> MeshData? in
            let n = Int(raw.load(fromByteOffset: 0, as: UInt32.self))
            let ni = Int(raw.load(fromByteOffset: 4, as: UInt32.self))
            guard d.count >= 8 + n * 32 + ni * 4 else { return nil }
            func floats(_ offset: Int, _ count: Int) -> [Float] {
                (0..<count).map { raw.loadUnaligned(fromByteOffset: offset + $0 * 4, as: Float.self) }
            }
            let p = floats(8, n * 3), q = floats(8 + n * 12, n * 3), t = floats(8 + n * 24, n * 2)
            let base = 8 + n * 32
            var idx = (0..<ni).map { raw.loadUnaligned(fromByteOffset: base + $0 * 4, as: UInt32.self) }
            if idx.isEmpty { idx = (0..<UInt32(n)).map { $0 } }
            return MeshData(
                positions: (0..<n).map { SIMD3(p[$0 * 3], p[$0 * 3 + 1], p[$0 * 3 + 2]) },
                normals: (0..<n).map { SIMD3(q[$0 * 3], q[$0 * 3 + 1], q[$0 * 3 + 2]) },
                // Same convention as three.js (v = 0 at the image's bottom edge).
                uvs: (0..<n).map { SIMD2(t[$0 * 2], t[$0 * 2 + 1]) },
                indices: idx
            )
        }
    }

    private static func descriptor(_ data: MeshData, name: String) -> MeshDescriptor {
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(data.positions)
        d.normals = MeshBuffers.Normals(data.normals)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(data.uvs)
        d.primitives = .triangles(data.indices)
        return d
    }

    static func resource(_ data: MeshData, name: String) -> MeshResource? {
        try? MeshResource.generate(from: [descriptor(data, name: name)])
    }

    static func mesh(_ file: String?) -> MeshResource? {
        guard let file else { return nil }
        if let m = meshCache[file] { return m }
        guard let data = meshData(file), let r = resource(data, name: file) else { return nil }
        meshCache[file] = r
        return r
    }

    /// A back label turned to face into the bottle, so it is lit and seen from
    /// the front through the whiskey (three.js lights a DoubleSide back face
    /// this way; RealityKit would light its outside and leave it dark).
    static func insideOut(_ file: String?) -> MeshResource? {
        guard let file else { return nil }
        let key = file + "|in"
        if let m = meshCache[key] { return m }
        guard let data = meshData(file), let r = resource(flipped(data), name: key) else { return nil }
        meshCache[key] = r
        return r
    }

    private static func flipped(_ m: MeshData) -> MeshData {
        var data = m
        data.normals = data.normals.map { -$0 }
        var idx = data.indices
        var i = 0
        while i + 2 < idx.count { idx.swapAt(i + 1, i + 2); i += 3 }
        data.indices = idx
        return data
    }

    // MARK: Liquid

    private static var liquidCache: [String: MeshResource] = [:]

    /// The liquid at a fill level: the bottle's interior cut flat at the
    /// exported fill height (the web app quantises fill to 1/50 too).
    static func liquid(_ shape: ShapeInfo, fill: Double) -> MeshResource? {
        let step = Self.step(fill)
        guard step > 0, let file = shape.meshes["inner"] else { return nil }
        let key = "\(file)#\(step)"
        if let m = liquidCache[key] { return m }
        guard let inner = meshData(file), let data = level(inner, shape, step), let r = resource(data, name: key) else { return nil }
        liquidCache[key] = r
        return r
    }

    private static func step(_ fill: Double) -> Int { max(0, min(50, Int((fill * 50).rounded()))) }

    private static func level(_ inner: MeshData, _ shape: ShapeInfo, _ step: Int) -> MeshData? {
        guard step < shape.fillHeights.count else { return nil }
        let h = shape.fillHeights[step]
        let top = inner.positions.reduce(-Float.infinity) { max($0, $1.y) }
        return h >= top - 0.0005 ? inner : MeshClip.below(inner, y: h)
    }

    // MARK: Textures

    /// Label art; `maxPixels` downsamples it (the shelf draws bottles small,
    /// the bottle page uses it full size).
    static func texture(_ file: String?, maxPixels: Int? = nil) -> TextureResource? {
        art(file, maxPixels: maxPixels)?.color
    }

    /// The art's transparency as its own greyscale texture. RealityKit takes a
    /// material's opacity from a texture's first (red) channel, not its alpha,
    /// so passing the colour image made dark and blue print see-through.
    static func alpha(_ file: String?, maxPixels: Int? = nil) -> TextureResource? {
        art(file, maxPixels: maxPixels)?.alpha
    }

    private static var artCache: [String: (color: TextureResource, alpha: TextureResource?)] = [:]

    private static func art(_ file: String?, maxPixels: Int?) -> (color: TextureResource, alpha: TextureResource?)? {
        guard let file else { return nil }
        let key = artKey(file, maxPixels)
        if let t = artCache[key] { return t }
        guard let (img, alpha) = BottleShelf.url(file).flatMap({ decode($0, maxPixels: maxPixels) }),
              let tex = try? TextureResource.generate(from: img, options: .init(semantic: .color)) else { return nil }
        let mask = alpha.flatMap { try? TextureResource.generate(from: $0, options: .init(semantic: .raw)) }
        let out = (tex, mask)
        artCache[key] = out
        return out
    }

    private static func artKey(_ file: String, _ maxPixels: Int?) -> String { "\(file)@\(maxPixels ?? 0)" }

    /// Reads a label image and its transparency mask. Pure CPU work, safe off
    /// the main thread.
    private static func decode(_ url: URL, maxPixels: Int?) -> (CGImage, CGImage?)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = maxPixels.map({ CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                                 kCGImageSourceThumbnailMaxPixelSize: $0] as CFDictionary) }) ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return nil }
        return (img, TextureMask.alpha(of: img))
    }

    // MARK: Ahead of time

    /// A bottle about to be drawn.
    struct Need: Hashable {
        var exprID: String
        var batch: String?
        /// 0 for an empty bottle, 1 for a sealed one.
        var fill: Double
    }

    /// Whether every picture of this bottle is already on the GPU at this size.
    static func hasArt(_ n: Need, maxPixels: Int?) -> Bool {
        BottleEntity.artFiles(exprID: n.exprID, batch: n.batch).allSatisfy { artCache[artKey($0, maxPixels)] != nil }
    }

    /// Reads and sends to the GPU everything these bottles are made of, in
    /// parallel and off the main thread. Building one afterwards only puts the
    /// finished pieces together, so nothing on screen waits for it.
    @MainActor static func prepare(_ needs: Set<Need>, maxPixels: Int?) async {
        guard let man = manifest else { return }
        var files = Set<String>()
        var shapes: [String: ShapeInfo] = [:]
        var levels: [String: (file: String, shape: ShapeInfo, step: Int)] = [:]
        for n in needs {
            guard let art = man.expressions[n.exprID], let s = shape(art.shape) else { continue }
            files.formUnion(BottleEntity.artFiles(exprID: n.exprID, batch: n.batch))
            shapes[s.key] = s
            let step = Self.step(n.fill)
            if step > 0, let inner = s.meshes["inner"], liquidCache["\(inner)#\(step)"] == nil {
                levels["\(inner)#\(step)"] = (inner, s, step)
            }
        }
        let artJobs = files.filter { artCache[artKey($0, maxPixels)] == nil }
        // Every part a bottle of this shape can have, once each.
        var meshJobs = Set<String>()
        var flipJobs = Set<String>()
        for s in shapes.values {
            for (part, file) in s.meshes where part != "inner" && part != "tagCask" && part != "tagCard" && meshCache[file] == nil { meshJobs.insert(file) }
            if let band = s.meshes["band"], s.labelDarkBack == true || s.labelCenterBack, meshCache[band + "|in"] == nil { flipJobs.insert(band) }
        }
        let levelJobs = levels
        let innerFiles = Set(levels.values.map(\.file)).filter { meshDataCache[$0] == nil }

        async let art = Parallel.map(Array(artJobs)) { file -> (String, TextureResource, TextureResource?)? in
            guard let (img, mask) = BottleShelf.url(file).flatMap({ decode($0, maxPixels: maxPixels) }),
                  let color = try? await TextureResource(image: img, withName: nil, options: .init(semantic: .color)) else { return nil }
            var alpha: TextureResource?
            if let mask { alpha = try? await TextureResource(image: mask, withName: nil, options: .init(semantic: .raw)) }
            return (file, color, alpha)
        }
        let partJobs = meshJobs.map { (file: $0, inward: false) } + flipJobs.map { (file: $0, inward: true) }
        async let meshes = Parallel.map(partJobs) { job -> (String, MeshResource)? in
            let key = job.inward ? job.file + "|in" : job.file
            guard let d = readMesh(job.file), let m = try? await MeshResource(from: [descriptor(job.inward ? flipped(d) : d, name: key)]) else { return nil }
            return (key, m)
        }
        for (file, data) in await readMeshes(innerFiles) { meshDataCache[file] = data }
        let inners = meshDataCache
        let liquids = await Parallel.map(levelJobs.map { (key: $0.key, job: $0.value) }) { entry -> (String, MeshResource)? in
            let job = entry.job
            guard let inner = inners[job.file], let d = level(inner, job.shape, job.step),
                  let m = try? await MeshResource(from: [descriptor(d, name: entry.key)]) else { return nil }
            return (entry.key, m)
        }
        for (key, m) in liquids { liquidCache[key] = m }
        for (key, m) in await meshes { meshCache[key] = m }
        for (file, color, alpha) in await art { artCache[artKey(file, maxPixels)] = (color, alpha) }
    }

    private static func readMeshes(_ files: Set<String>) async -> [(String, MeshData)] {
        await Parallel.map(Array(files)) { f in readMesh(f).map { (f, $0) } }
    }

    /// Full-size label art is big; only the bottle being looked at keeps its own.
    @MainActor static func dropFullSizeArt(except n: Need) {
        let keep = Set(BottleEntity.artFiles(exprID: n.exprID, batch: n.batch).map { artKey($0, nil) })
        for k in artCache.keys where k.hasSuffix("@0") && !keep.contains(k) { artCache[k] = nil }
    }

    /// Frees what isn't on screen (memory warnings): bottles being drawn hold
    /// on to their own pieces.
    @MainActor static func purge() {
        meshDataCache.removeAll()
        meshCache.removeAll()
        liquidCache.removeAll()
        artCache.removeAll()
    }
}

/// Cuts a triangle mesh with the plane y = h, keeping what's below and closing
/// the cut with a flat top (the liquid's surface).
enum MeshClip {
    static func below(_ m: BottleKit.MeshData, y h: Float) -> BottleKit.MeshData? {
        var pos: [SIMD3<Float>] = []
        var nor: [SIMD3<Float>] = []
        var uv: [SIMD2<Float>] = []
        var idx: [UInt32] = []
        var rim: [SIMD3<Float>] = []

        func add(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ t: SIMD2<Float>) -> UInt32 {
            pos.append(p); nor.append(n); uv.append(t)
            return UInt32(pos.count - 1)
        }
        func lerp(_ a: Int, _ b: Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD2<Float>) {
            let pa = m.positions[a], pb = m.positions[b]
            let t = (h - pa.y) / (pb.y - pa.y)
            let p = pa + (pb - pa) * t
            return (SIMD3(p.x, h, p.z), simd_normalize(m.normals[a] + (m.normals[b] - m.normals[a]) * t), m.uvs[a] + (m.uvs[b] - m.uvs[a]) * t)
        }

        // Whole triangles below the plane reuse their vertices (one copy each).
        var reuse = [Int: UInt32]()
        func keep(_ v: Int) -> UInt32 {
            if let k = reuse[v] { return k }
            let k = add(m.positions[v], m.normals[v], m.uvs[v])
            reuse[v] = k
            return k
        }
        var i = 0
        while i + 2 < m.indices.count {
            let tri = [Int(m.indices[i]), Int(m.indices[i + 1]), Int(m.indices[i + 2])]
            i += 3
            let inside = tri.map { m.positions[$0].y <= h }
            let count = inside.filter { $0 }.count
            if count == 3 {
                for v in tri { idx.append(keep(v)) }
            } else if count == 0 {
                continue
            } else {
                // Walk the triangle's edges, keeping the part below the plane (in order).
                var poly: [(SIMD3<Float>, SIMD3<Float>, SIMD2<Float>)] = []
                for k in 0..<3 {
                    let a = tri[k], b = tri[(k + 1) % 3]
                    if inside[k] { poly.append((m.positions[a], m.normals[a], m.uvs[a])) }
                    if inside[k] != inside[(k + 1) % 3] {
                        let c = lerp(a, b)
                        poly.append(c)
                        rim.append(c.0)
                    }
                }
                guard poly.count >= 3 else { continue }
                let first = add(poly[0].0, poly[0].1, poly[0].2)
                var prev = add(poly[1].0, poly[1].1, poly[1].2)
                for k in 2..<poly.count {
                    let cur = add(poly[k].0, poly[k].1, poly[k].2)
                    idx.append(contentsOf: [first, prev, cur])
                    prev = cur
                }
            }
        }
        guard !idx.isEmpty else { return nil }

        // The surface: a fan round the axis through the cut's points, by angle.
        if rim.count >= 3 {
            let sorted = rim.sorted { atan2($0.x, $0.z) < atan2($1.x, $1.z) }
            let up = SIMD3<Float>(0, 1, 0)
            let c = add(SIMD3(0, h, 0), up, SIMD2(0.5, 0.5))
            var last: UInt32?
            var firstRim: UInt32?
            for p in sorted {
                let v = add(p, up, SIMD2(0.5, 0.5))
                if let l = last { idx.append(contentsOf: [c, v, l]) } else { firstRim = v }
                last = v
            }
            if let l = last, let f = firstRim { idx.append(contentsOf: [c, f, l]) }
        }
        return BottleKit.MeshData(positions: pos, normals: nor, uvs: uv, indices: idx)
    }
}

/// Masks for material opacity. RealityKit reads opacity from a texture's red
/// channel (colour art used directly made dark and blue print see-through).
/// A one-channel grey image came out invisible on device, so masks are plain
/// opaque RGB with the value in every colour channel.
enum TextureMask {
    private static func make(_ img: CGImage, _ value: (UInt8, UInt8, UInt8, UInt8) -> UInt8, skipOpaque: Bool) -> CGImage? {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let px = ctx.data?.assumingMemoryBound(to: UInt8.self),
              let out = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let q = out.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var opaque = true
        for i in 0..<(w * h) {
            let v = value(px[i * 4], px[i * 4 + 1], px[i * 4 + 2], px[i * 4 + 3])
            if v < 250 { opaque = false }
            q[i * 4] = v
            q[i * 4 + 1] = v
            q[i * 4 + 2] = v
            q[i * 4 + 3] = 255
        }
        if skipOpaque && opaque { return nil }
        return out.makeImage()
    }

    /// The image's alpha; nil when the image is fully opaque.
    static func alpha(of img: CGImage) -> CGImage? {
        make(img, { _, _, _, a in a }, skipOpaque: true)
    }

    /// Brightness (additive glows drawn as transparency).
    static func luminance(of img: CGImage) -> CGImage? {
        make(img, { r, g, b, _ in max(r, max(g, b)) }, skipOpaque: false)
    }
}
