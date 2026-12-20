import Foundation
import ImageIO
import RealityKit
import UIKit

/// Native bottles, drawn from what the web app's own bottle code exported at
/// build time (web-embed/export): each shape's meshes and each whiskey's
/// label, band, tag and cap art. Built into the app as `BottleKit/` by the
/// TestFlight workflow; absent in CI test builds (the app then draws 2D).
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
    }

    static let root: URL? = Bundle.main.url(forResource: "BottleKit", withExtension: nil)

    static let manifest: Manifest? = {
        guard let url = root?.appendingPathComponent("manifest.json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }()

    static var isAvailable: Bool { manifest != nil }

    static func shape(_ key: String?) -> ShapeInfo? {
        guard let m = manifest else { return nil }
        return m.shapes[key ?? "classic"] ?? m.shapes["classic"]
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
        guard let url = root?.appendingPathComponent("meshes").appendingPathComponent(file),
              let d = try? Data(contentsOf: url), d.count >= 8 else { return nil }
        let m: MeshData? = d.withUnsafeBytes { raw in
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
        if let m { meshDataCache[file] = m }
        return m
    }

    static func resource(_ data: MeshData, name: String) -> MeshResource? {
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(data.positions)
        d.normals = MeshBuffers.Normals(data.normals)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(data.uvs)
        d.primitives = .triangles(data.indices)
        return try? MeshResource.generate(from: [d])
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
        guard var data = meshData(file) else { return nil }
        data.normals = data.normals.map { -$0 }
        var idx = data.indices
        var i = 0
        while i + 2 < idx.count { idx.swapAt(i + 1, i + 2); i += 3 }
        data.indices = idx
        guard let r = resource(data, name: key) else { return nil }
        meshCache[key] = r
        return r
    }

    // MARK: Liquid

    private static var liquidCache: [String: MeshResource] = [:]

    /// The liquid at a fill level: the bottle's interior cut flat at the
    /// exported fill height (the web app quantises fill to 1/50 too).
    static func liquid(_ shape: ShapeInfo, fill: Double) -> MeshResource? {
        let step = max(0, min(50, Int((fill * 50).rounded())))
        guard step > 0, let file = shape.meshes["inner"] else { return nil }
        let key = "\(file)#\(step)"
        if let m = liquidCache[key] { return m }
        guard let inner = meshData(file), step < shape.fillHeights.count else { return nil }
        let h = shape.fillHeights[step]
        let top = inner.positions.reduce(-Float.infinity) { max($0, $1.y) }
        let data = h >= top - 0.0005 ? inner : MeshClip.below(inner, y: h)
        guard let data, let r = resource(data, name: key) else { return nil }
        liquidCache[key] = r
        return r
    }

    // MARK: Textures

    private static var textureCache: [String: TextureResource] = [:]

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
        let key = "\(file)@\(maxPixels ?? 0)"
        if let t = artCache[key] { return t }
        guard let url = root?.appendingPathComponent("art").appendingPathComponent(file),
              let (img, alpha) = decode(url, maxPixels: maxPixels),
              let tex = try? TextureResource.generate(from: img, options: .init(semantic: .color)) else { return nil }
        let mask = alpha.flatMap { try? TextureResource.generate(from: $0, options: .init(semantic: .raw)) }
        let out = (tex, mask)
        artCache[key] = out
        return out
    }

    /// Reads a label image and its transparency mask. Pure CPU work, safe off
    /// the main thread.
    private static func decode(_ url: URL, maxPixels: Int?) -> (CGImage, CGImage?)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = maxPixels.map({ CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                                 kCGImageSourceThumbnailMaxPixelSize: $0] as CFDictionary) }) ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return nil }
        return (img, TextureMask.alpha(of: img))
    }

    /// Gets the shelf's label art ready before the bar is built: images are
    /// decoded in parallel off the main thread and handed to the GPU without
    /// blocking it, so building the bottles only picks textures out of the
    /// cache. Without this, a full bar froze the app for a couple of seconds
    /// at launch.
    @MainActor static func prepare(_ files: Set<String>, maxPixels: Int) async {
        guard let dir = root?.appendingPathComponent("art") else { return }
        let todo = files.filter { artCache["\($0)@\(maxPixels)"] == nil }
        guard !todo.isEmpty else { return }
        let decoded = await withTaskGroup(of: (String, CGImage, CGImage?)?.self) { group in
            for file in todo {
                group.addTask {
                    decode(dir.appendingPathComponent(file), maxPixels: maxPixels).map { (file, $0.0, $0.1) }
                }
            }
            var out: [(String, CGImage, CGImage?)] = []
            for await item in group { if let item { out.append(item) } }
            return out
        }
        for (file, img, alpha) in decoded {
            guard !Task.isCancelled else { return }
            let key = "\(file)@\(maxPixels)"
            guard artCache[key] == nil,
                  let tex = try? await TextureResource(image: img, options: .init(semantic: .color)) else { continue }
            var mask: TextureResource?
            if let alpha { mask = try? await TextureResource(image: alpha, options: .init(semantic: .raw)) }
            artCache[key] = (tex, mask)
        }
    }

    /// Frees cached GPU resources (memory warnings).
    static func purge() {
        meshCache.removeAll()
        liquidCache.removeAll()
        textureCache.removeAll()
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
