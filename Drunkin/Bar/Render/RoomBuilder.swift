import CoreGraphics
import Foundation
import ImageIO
import Metal
import RealityKit
import UIKit

/// Turns the web app's room (RoomScene) into RealityKit entities with the
/// same materials: physical wood, reeded panels with their normal map, brass,
/// antique mirror, lamp faces, and the additive glows as luminance-keyed
/// transparent quads (RealityKit has no additive blending).
enum RoomBuilder {
    private static var textureCache: [String: TextureResource] = [:]

    static func build(_ s: RoomScene) -> Entity {
        let root = Entity()
        root.name = "room"
        var meshCache: [String: [(MeshResource, SIMD3<Float>?)]] = [:]
        // The web app orders the room's see-through layers (glows behind the
        // cabinet, washes, glass) by renderOrder; without a fixed order RealityKit
        // re-sorts overlapping planes each frame and they flicker as dark squares.
        let group = ModelSortGroup(depthPass: nil)
        for (n, m) in s.meshes.enumerated() {
            guard let g = s.geometries[m.geometry] else { continue }
            let parts: [(MeshResource, SIMD3<Float>?)]
            if let cached = meshCache[m.geometry] {
                parts = cached
            } else {
                parts = meshes(g, name: m.geometry, splitByColor: m.material.vertexColors)
                meshCache[m.geometry] = parts
            }
            for (mesh, tint) in parts {
                let e = ModelEntity(mesh: mesh, materials: [material(m.material, s, tint: tint)])
                e.transform = Transform(matrix: matrix(m.matrix))
                if m.material.transparent || m.material.additive {
                    e.components.set(ModelSortGroupComponent(group: group, order: Int32(m.renderOrder * 1000 + n)))
                }
                root.addChild(e)
            }
        }
        for l in s.lights where l.kind == "point" {
            let p = PointLight()
            p.light.color = BottleEntity.color(l.color, .orange)
            // three.js candela-ish units → RealityKit lumens, tuned by eye.
            p.light.intensity = l.intensity * 1600
            p.light.attenuationRadius = l.distance > 0 ? l.distance : 8
            p.position = SIMD3(l.position[0], l.position[1], l.position[2])
            root.addChild(p)
        }
        return root
    }

    /// Room textures tile (wood, reeds), as three.js RepeatWrapping does.
    static func tx(_ t: TextureResource) -> MaterialParameters.Texture {
        let d = MTLSamplerDescriptor()
        d.sAddressMode = .repeat
        d.tAddressMode = .repeat
        d.minFilter = .linear
        d.magFilter = .linear
        d.mipFilter = .linear
        d.maxAnisotropy = 4
        return .init(t, sampler: .init(d))
    }

    static func matrix(_ a: [Float]) -> simd_float4x4 {
        guard a.count == 16 else { return matrix_identity_float4x4 }
        // three.js stores column-major, as simd does.
        return simd_float4x4(SIMD4(a[0], a[1], a[2], a[3]), SIMD4(a[4], a[5], a[6], a[7]),
                             SIMD4(a[8], a[9], a[10], a[11]), SIMD4(a[12], a[13], a[14], a[15]))
    }

    private static func floats(_ b64: String?) -> [Float] {
        guard let b64, let d = Data(base64Encoded: b64) else { return [] }
        return d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    private static func uints(_ b64: String?) -> [UInt32] {
        guard let b64, let d = Data(base64Encoded: b64) else { return [] }
        return d.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
    }

    /// One mesh, or one per vertex colour (RealityKit materials can't read
    /// vertex colours; the decor's few colours become a tint each).
    static func meshes(_ g: RoomScene.Geometry, name: String, splitByColor: Bool) -> [(MeshResource, SIMD3<Float>?)] {
        let p = floats(g.position), n = floats(g.normal), t = floats(g.uv), c = floats(g.color)
        let count = g.count
        guard p.count >= count * 3 else { return [] }
        var idx = uints(g.index)
        if idx.isEmpty { idx = (0..<UInt32(count)).map { $0 } }
        let pos = (0..<count).map { SIMD3(p[$0 * 3], p[$0 * 3 + 1], p[$0 * 3 + 2]) }
        let nor = n.count >= count * 3 ? (0..<count).map { SIMD3(n[$0 * 3], n[$0 * 3 + 1], n[$0 * 3 + 2]) } : nil
        let uv = t.count >= count * 2 ? (0..<count).map { SIMD2(t[$0 * 2], t[$0 * 2 + 1]) } : nil

        func resource(_ indices: [UInt32], _ label: String) -> MeshResource? {
            var d = MeshDescriptor(name: label)
            d.positions = MeshBuffers.Positions(pos)
            if let nor { d.normals = MeshBuffers.Normals(nor) }
            if let uv { d.textureCoordinates = MeshBuffers.TextureCoordinates(uv) }
            d.primitives = .triangles(indices)
            return try? MeshResource.generate(from: [d])
        }

        guard splitByColor, g.colorSize >= 3, c.count >= count * g.colorSize else {
            return resource(idx, name).map { [($0, nil)] } ?? []
        }
        var groups: [SIMD3<Int>: [UInt32]] = [:]
        var i = 0
        while i + 2 < idx.count {
            let v = Int(idx[i])
            let key = SIMD3(Int(c[v * g.colorSize] * 31), Int(c[v * g.colorSize + 1] * 31), Int(c[v * g.colorSize + 2] * 31))
            groups[key, default: []].append(contentsOf: idx[i...(i + 2)])
            i += 3
        }
        // Each colour gets only its own vertices (not a copy of the whole mesh).
        return groups.compactMap { key, list in
            var remap = [UInt32: UInt32]()
            var gp: [SIMD3<Float>] = [], gn: [SIMD3<Float>] = [], gt: [SIMD2<Float>] = []
            let local: [UInt32] = list.map { v in
                if let k = remap[v] { return k }
                let k = UInt32(gp.count)
                remap[v] = k
                gp.append(pos[Int(v)])
                if let nor { gn.append(nor[Int(v)]) }
                if let uv { gt.append(uv[Int(v)]) }
                return k
            }
            var d = MeshDescriptor(name: "\(name)-\(key.x)-\(key.y)-\(key.z)")
            d.positions = MeshBuffers.Positions(gp)
            if !gn.isEmpty { d.normals = MeshBuffers.Normals(gn) }
            if !gt.isEmpty { d.textureCoordinates = MeshBuffers.TextureCoordinates(gt) }
            d.primitives = .triangles(local)
            return (try? MeshResource.generate(from: [d])).map { ($0, SIMD3(Float(key.x) / 31, Float(key.y) / 31, Float(key.z) / 31)) }
        }
    }

    static func material(_ m: RoomScene.Material, _ s: RoomScene, tint: SIMD3<Float>?) -> Material {
        var color = BottleEntity.color(m.color, .white)
        if let tint {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            color = UIColor(red: r * CGFloat(tint.x), green: g * CGFloat(tint.y), blue: b * CGFloat(tint.z), alpha: 1)
        }
        let map = m.map.flatMap { texture($0, s, .color) }
        if m.type == "MeshBasicMaterial" {
            var u = UnlitMaterial()
            u.color = map.map { .init(tint: color, texture: tx($0)) } ?? .init(tint: color)
            if m.additive {
                // Brightness becomes coverage, so black stays invisible as it does added.
                let lum = m.map.flatMap { texture($0, s, .luminance) }
                u.blending = .transparent(opacity: .init(scale: min(1, m.opacity), texture: lum.map { tx($0) }))
            } else if let mask = m.map.flatMap({ texture($0, s, .alpha) }) {
                u.blending = .transparent(opacity: .init(scale: m.opacity, texture: tx(mask)))
            } else if m.transparent || m.opacity < 1 {
                u.blending = .transparent(opacity: .init(floatLiteral: m.opacity))
            }
            if #available(iOS 18.0, *) { u.faceCulling = m.doubleSided ? .none : (m.backSide ? .front : .back) }
            return u
        }
        var p = PhysicallyBasedMaterial()
        // Thin clear glass (decor glassware): no diffuse colour of its own, only
        // reflections, or it reads as frosted (same as the bottles).
        let glassy = m.transparent && m.opacity < 0.35 && m.map == nil && m.metalness < 0.1
        p.baseColor = map.map { .init(tint: color, texture: tx($0)) } ?? .init(tint: glassy ? UIColor(white: 0.04, alpha: 1) : color)
        p.roughness = .init(floatLiteral: glassy ? 0.02 : m.roughness)
        p.metallic = .init(floatLiteral: m.metalness)
        p.clearcoat = .init(floatLiteral: glassy ? 1 : m.clearcoat)
        if glassy { p.specular = 1.0 }
        if let id = m.normalMap, let tex = texture(id, s, .normal) { p.normal = .init(texture: tx(tex)) }
        if let e = m.emissive, e != "#000000", m.emissiveIntensity > 0 {
            // A vertex-coloured glow (the decanters' whiskey) glows in its own colour.
            p.emissiveColor = .init(color: tint != nil ? color : BottleEntity.color(e))
            p.emissiveIntensity = m.emissiveIntensity
        }
        if m.transparent {
            if let mask = m.map.flatMap({ texture($0, s, .alpha) }) {
                p.blending = .transparent(opacity: .init(scale: m.opacity, texture: tx(mask)))
            } else if m.opacity < 0.999 {
                p.blending = .transparent(opacity: .init(floatLiteral: glassy ? max(m.opacity, 0.12) : m.opacity))
            }
        } else if m.alphaTest > 0, let mask = m.map.flatMap({ texture($0, s, .alpha) }) {
            p.blending = .transparent(opacity: .init(scale: 1, texture: tx(mask)))
            p.opacityThreshold = m.alphaTest
        }
        p.faceCulling = m.doubleSided ? .none : (m.backSide ? .front : .back)
        return p
    }

    enum TexKind: String { case color, alpha, luminance, normal }

    static func texture(_ id: String, _ s: RoomScene, _ kind: TexKind) -> TextureResource? {
        let key = "\(id)|\(kind.rawValue)"
        if let t = textureCache[key] { return t }
        guard let t = s.textures[id], let comma = t.url.firstIndex(of: ","),
              let data = Data(base64Encoded: String(t.url[t.url.index(after: comma)...])),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              var img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        if t.wrap, t.repeat_.count == 2, t.repeat_[0] > 1.01 || t.repeat_[1] > 1.01, let tiled = tile(img, Int(t.repeat_[0].rounded()), Int(t.repeat_[1].rounded())) {
            img = tiled
        }
        let out: CGImage?
        switch kind {
        case .color, .normal: out = img
        case .alpha: out = TextureMask.alpha(of: img)
        case .luminance: out = TextureMask.luminance(of: img)
        }
        guard let out else { return nil }
        let semantic: TextureResource.Semantic = kind == .color ? .color : kind == .normal ? .normal : .raw
        guard let tex = try? TextureResource.generate(from: out, options: .init(semantic: semantic)) else { return nil }
        textureCache[key] = tex
        return tex
    }

    /// RealityKit has no texture repeat on a material; bake it in.
    private static func tile(_ img: CGImage, _ nx: Int, _ ny: Int) -> CGImage? {
        let nx = max(1, min(nx, 8)), ny = max(1, min(ny, 8))
        let w = img.width * nx, h = img.height * ny
        guard w * h <= 4096 * 4096,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for x in 0..<nx { for y in 0..<ny { ctx.draw(img, in: CGRect(x: x * img.width, y: y * img.height, width: img.width, height: img.height)) } }
        return ctx.makeImage()
    }
}
