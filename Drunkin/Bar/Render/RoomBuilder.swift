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
        for m in s.meshes {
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
        if m.type == "MeshBasicMaterial" {
            var u = UnlitMaterial()
            if let id = m.map, let tex = texture(id, s, glow: m.additive) {
                u.color = .init(tint: color, texture: tx(tex))
            } else {
                u.color = .init(tint: color)
            }
            if m.additive {
                u.blending = .transparent(opacity: .init(scale: min(1, m.opacity * 1.4), texture: m.map.flatMap { texture($0, s, glow: true) }.map { tx($0) }))
            } else if m.transparent || m.opacity < 1 {
                u.blending = .transparent(opacity: .init(floatLiteral: m.opacity))
            }
            if #available(iOS 18.0, *) { u.faceCulling = m.doubleSided ? .none : (m.backSide ? .front : .back) }
            return u
        }
        var p = PhysicallyBasedMaterial()
        if let id = m.map, let tex = texture(id, s, glow: false) {
            p.baseColor = .init(tint: color, texture: tx(tex))
        } else {
            p.baseColor = .init(tint: color)
        }
        p.roughness = .init(floatLiteral: m.roughness)
        p.metallic = .init(floatLiteral: m.metalness)
        p.clearcoat = .init(floatLiteral: m.clearcoat)
        if let id = m.normalMap, let tex = texture(id, s, glow: false, semantic: .normal) { p.normal = .init(texture: tx(tex)) }
        if let e = m.emissive, e != "#000000", m.emissiveIntensity > 0 {
            p.emissiveColor = .init(color: BottleEntity.color(e))
            p.emissiveIntensity = m.emissiveIntensity
        }
        if m.transparent && m.opacity < 0.999 {
            p.blending = .transparent(opacity: .init(floatLiteral: m.opacity))
        }
        if m.alphaTest > 0 { p.opacityThreshold = m.alphaTest }
        p.faceCulling = m.doubleSided ? .none : (m.backSide ? .front : .back)
        return p
    }

    static func texture(_ id: String, _ s: RoomScene, glow: Bool, semantic: TextureResource.Semantic = .color) -> TextureResource? {
        let key = "\(id)|\(glow)"
        if let t = textureCache[key] { return t }
        guard let t = s.textures[id], let comma = t.url.firstIndex(of: ","),
              let data = Data(base64Encoded: String(t.url[t.url.index(after: comma)...])),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              var img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        if glow, let keyed = luminanceKeyed(img) { img = keyed }
        if t.wrap, t.repeat_.count == 2, t.repeat_[0] > 1.01 || t.repeat_[1] > 1.01, let tiled = tile(img, Int(t.repeat_[0].rounded()), Int(t.repeat_[1].rounded())) {
            img = tiled
        }
        guard let tex = try? TextureResource.generate(from: img, options: .init(semantic: semantic)) else { return nil }
        textureCache[key] = tex
        return tex
    }

    /// Additive glows are drawn as normal transparency: brightness becomes alpha.
    private static func luminanceKeyed(_ img: CGImage) -> CGImage? {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let px = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for i in 0..<(w * h) {
            let r = px[i * 4], g = px[i * 4 + 1], b = px[i * 4 + 2], a = px[i * 4 + 3]
            let lum = UInt8(min(255, (Int(max(r, max(g, b))) * Int(a)) / 255))
            px[i * 4 + 3] = lum
            // keep premultiplied: colour can't exceed alpha
            px[i * 4] = min(r, lum)
            px[i * 4 + 1] = min(g, lum)
            px[i * 4 + 2] = min(b, lum)
        }
        return ctx.makeImage()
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
