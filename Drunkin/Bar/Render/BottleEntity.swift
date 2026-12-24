import RealityKit
import UIKit

/// One native 3D bottle, built like the web app's BottleModel.jsx: liquid at
/// its fill level, glass, label, neck band or foot band, tag, and closure
/// (cap, cork, wax collar, cast figure), with the same material settings.
enum BottleEntity {
    static func color(_ hex: String?, _ fallback: UIColor = .white) -> UIColor {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return fallback }
        return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }

    // MARK: Materials (parts.js)

    /// Clear glass: no diffuse colour of its own (a white base reads as frosted
    /// once it's blended over the whiskey), only a faint tint and its
    /// reflections, as the web app's glass looks.
    static func glass(_ s: BottleKit.ShapeInfo, empty: Bool, dim: Bool) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        var tint = UIColor(white: 0.04, alpha: 1)
        if let t = s.tint { tint = mix(UIColor(white: 0.04, alpha: 1), color(t.color), CGFloat(t.amount)) }
        m.baseColor = .init(tint: empty ? color("#2a2622") : tint)
        m.roughness = .init(floatLiteral: empty ? 0.5 : 0.02)
        m.metallic = 0.0
        m.clearcoat = 1.0
        m.clearcoatRoughness = .init(floatLiteral: empty ? 0.6 : 0.02)
        m.specular = 1.0
        var opacity: Float = dim ? 0.05 : empty ? 0.35 : 0.14
        if let t = s.tint, !dim { opacity = max(opacity, Float(t.amount) * 0.8) }
        m.blending = .transparent(opacity: .init(floatLiteral: opacity))
        m.faceCulling = .none
        return m
    }

    static func liquid(_ hex: String, shape s: BottleKit.ShapeInfo, dim: Bool, seeThrough: Bool = false) -> PhysicallyBasedMaterial {
        var c = color(s.shelfLiquid ?? hex)
        if let t = s.tint {
            var h: CGFloat = 0, sat: CGFloat = 0, l: CGFloat = 0, a: CGFloat = 0
            c.getHue(&h, saturation: &sat, brightness: &l, alpha: &a)
            if l > 0.8 { c = mix(c, mix(.white, color(t.color), CGFloat(t.amount)), 0.5) }
        }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: c)
        m.emissiveColor = .init(color: c)
        m.emissiveIntensity = 0.35
        m.roughness = 0.2
        m.clearcoat = 0.3
        if dim {
            m.blending = .transparent(opacity: 0.12)
            m.faceCulling = .none
        } else if seeThrough {
            // Light passes through bourbon (the web app's transmission): what's
            // behind it, a back label above all, shows through tinted amber.
            m.blending = .transparent(opacity: 0.62)
            m.emissiveIntensity = 0.5
            m.faceCulling = .back
        } else {
            m.faceCulling = .none
        }
        return m
    }

    /// Labels keep their partly transparent print (paper bands, foil, fine
    /// type); they're drawn after the glass (see `make`), as in the web app.
    static func paper(_ tex: TextureResource?, mask: TextureResource? = nil, clear: Bool, tint: UIColor? = nil, dim: Bool, roughness: Float? = nil) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        if let tex {
            m.baseColor = .init(tint: tint ?? .white, texture: .init(tex))
            if let mask {
                m.blending = .transparent(opacity: .init(scale: dim ? 0.12 : 1, texture: .init(mask)))
                m.opacityThreshold = 0.02
            } else if dim {
                m.blending = .transparent(opacity: 0.12)
            }
        } else {
            m.baseColor = .init(tint: tint ?? UIColor(white: 0.93, alpha: 1))
        }
        m.roughness = .init(floatLiteral: roughness ?? (clear ? 0.3 : 0.78))
        m.faceCulling = .none
        return m
    }

    static func cap(kind: String, color hex: String?, art: TextureResource?, dim: Bool) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        let c = color(hex, color("#2a1f14"))
        switch kind {
        case "foil": m.metallic = 0.65; m.roughness = 0.32
        case "wax": m.roughness = 0.28; m.clearcoat = 0.8
        case "horse": m.metallic = 0.9; m.roughness = 0.32
        case "dip": m.roughness = 0.4; m.clearcoat = 0.6; m.clearcoatRoughness = 0.3
        default: m.roughness = 0.55; m.metallic = 0.1
        }
        if let art {
            m.baseColor = .init(tint: .white, texture: .init(art))
            m.metallic = 0.35
            m.roughness = 0.4
            m.textureCoordinateTransform = .init(offset: SIMD2(0.5, 0))
        } else {
            m.baseColor = .init(tint: c)
        }
        if dim { m.blending = .transparent(opacity: 0.12) }
        m.faceCulling = .none
        return m
    }

    static func stopperGlass(dim: Bool) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color("#eef3f4"))
        m.roughness = 0.03
        m.clearcoat = 1.0
        m.clearcoatRoughness = 0.03
        m.blending = .transparent(opacity: .init(floatLiteral: dim ? 0.05 : 0.35))
        m.faceCulling = .none
        return m
    }

    // MARK: Build

    /// The art files a shelf bottle draws (label, band, tag, cap), for
    /// `BottleKit.prepare`.
    static func artFiles(exprID: String, batch: String?) -> [String] {
        guard var art = BottleKit.manifest?.expressions[exprID] else { return [] }
        if let batch, let b = art.batches?[batch] {
            art.label = b.label ?? art.label
            art.band = b.band ?? art.band
        }
        return [art.label, art.band, art.tagKind == nil ? nil : art.tag, art.cap].compactMap { $0 }
    }

    /// How full a bottle is drawn: what's written down for an open one.
    static func drawnFill(_ b: BottleValue?) -> Double {
        guard let b else { return 1 }
        return b.status == .empty ? 0 : b.status == .sealed ? 1 : b.fill
    }

    /// A bottle entity, or nil when the bundle has no art for this whiskey.
    /// `maxPixels`: the size its label art is drawn from; nil for full size.
    static func make(exprID: String, bottle: BottleValue?, batch: String? = nil, dim: Bool = false, detail: Bool = false, maxPixels px: Int? = 512) -> Entity? {
        guard let man = BottleKit.manifest, var art = man.expressions[exprID], let s = BottleKit.shape(art.shape) else { return nil }
        if let batch, let b = art.batches?[batch] {
            art.label = b.label ?? art.label
            art.band = b.band ?? art.band
        }
        let empty = bottle?.status == .empty
        let fill = drawnFill(bottle)
        let root = Entity()
        root.name = "bottle:\(exprID)"
        // Draw order inside a bottle, as BottleModel.jsx's renderOrder: the
        // whiskey, then the glass, then the paper on top of the glass.
        let group = ModelSortGroup(depthPass: nil)
        // A back label (label2.center, e.g. Elmer T. Lee's portrait) goes first,
        // so it shows through the whiskey and glass in front of it.
        let darkBack = s.labelDarkBack ?? false
        let order: [String: Int32] = ["liquid": 1, "glass": 2, "label": 3, "band": s.labelCenterBack ? 0 : 3, "backInk": 0, "tag": 3, "cap": 4, "cork": 4, "collar": 4, "figure": 4]
        func part(_ name: String, _ mesh: MeshResource?, _ mat: Material) {
            guard let mesh else { return }
            let e = ModelEntity(mesh: mesh, materials: [mat])
            e.name = name
            e.components.set(ModelSortGroupComponent(group: group, order: order[name] ?? 0))
            root.addChild(e)
        }
        if fill > 0.005 { part("liquid", BottleKit.liquid(s, fill: fill), liquid(art.liquid, shape: s, dim: dim, seeThrough: detail || s.labelCenterBack)) }
        part("glass", BottleKit.mesh(s.meshes["glass"]), glass(s, empty: empty, dim: dim))
        part("label", BottleKit.mesh(s.meshes["label"]),
             paper(BottleKit.texture(art.label, maxPixels: px), mask: BottleKit.alpha(art.label, maxPixels: px), clear: art.labelClear, tint: s.shelfLabel.map { color($0) }, dim: dim))
        if s.meshes["band"] != nil, darkBack {
            // A black back label: its print faces out the back, and from the
            // front, through the whiskey, it is plain black paper.
            part("band", BottleKit.mesh(s.meshes["band"]), paper(BottleKit.texture(art.band, maxPixels: px), mask: BottleKit.alpha(art.band, maxPixels: px), clear: art.bandClear, dim: dim, roughness: 0.8))
            var ink = UnlitMaterial(color: UIColor(red: 0.02, green: 0.012, blue: 0.008, alpha: 1))
            if dim { ink.blending = .transparent(opacity: 0.12) }
            part("backInk", BottleKit.insideOut(s.meshes["band"]), ink)
        } else if s.meshes["band"] != nil {
            part("band", s.labelCenterBack ? BottleKit.insideOut(s.meshes["band"]) : BottleKit.mesh(s.meshes["band"]), paper(BottleKit.texture(art.band, maxPixels: px), mask: BottleKit.alpha(art.band, maxPixels: px), clear: art.bandClear, dim: dim, roughness: 0.8))
        }
        if let tk = art.tagKind, art.tag != nil {
            part("tag", BottleKit.mesh(s.meshes[tk == "cask" ? "tagCask" : "tagCard"]), paper(BottleKit.texture(art.tag, maxPixels: px), mask: BottleKit.alpha(art.tag, maxPixels: px), clear: false, dim: dim, roughness: 0.85))
        }
        let capMat: Material = s.cap.glass ? stopperGlass(dim: dim) : cap(kind: s.cap.kind, color: art.capColor, art: BottleKit.texture(art.cap, maxPixels: px), dim: dim)
        part("cap", BottleKit.mesh(s.meshes["cap"]), capMat)
        if s.meshes["cork"] != nil {
            var cork = PhysicallyBasedMaterial()
            cork.baseColor = .init(tint: color("#c9a67a"))
            cork.roughness = 0.9
            part("cork", BottleKit.mesh(s.meshes["cork"]), cork)
        }
        if s.meshes["collar"] != nil {
            part("collar", BottleKit.mesh(s.meshes["collar"]), cap(kind: "wax", color: art.collarColor, art: nil, dim: dim))
        }
        if s.meshes["figure"] != nil {
            var fig = PhysicallyBasedMaterial()
            fig.baseColor = .init(tint: color(s.cap.figureColor ?? "#7f6a45"))
            fig.metallic = 0.8
            fig.roughness = 0.45
            part("figure", BottleKit.mesh(s.meshes["figure"]), fig)
        }
        return root
    }
}
