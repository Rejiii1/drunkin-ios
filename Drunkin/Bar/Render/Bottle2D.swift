import SwiftUI
import UIKit

/// The web app's 2D bottle (BottleSvg.jsx), exported at build time as two
/// images per whiskey: without liquid and full. Any fill level is the full one
/// clipped at the level over the empty one, exactly where BottleSvg draws it.
enum Bottle2D {
    // BottleSvg's drawing: viewBox 0 0 100 160, base at y = 154, 125 units per shape unit.
    static let viewH: CGFloat = 160
    static let base: CGFloat = 154
    static let scale: CGFloat = 125
    static let aspect: CGFloat = 0.625

    /// Finished pictures at the size they're shown. The system empties it when memory runs short.
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 48 << 20
        return c
    }()

    struct Request: Hashable {
        var exprID: String
        /// The level in fiftieths, as finely as the web app draws it.
        var step: Int
        /// Height in pixels.
        var pixels: Int
        /// The picture it's drawn from: a new one when the bottle is redrawn.
        var art: String?

        init(exprID: String, fill: Double, height: CGFloat, scale: CGFloat) {
            self.exprID = exprID
            step = fill <= 0.005 ? 0 : max(1, min(50, Int((fill * 50).rounded())))
            pixels = min(480, max(1, Int((height * scale).rounded())))
            art = BottleKit.manifest?.expressions[exprID]?.bottle2dFull
        }

        fileprivate var key: NSString { "\(exprID)|\(step)|\(pixels)|\(art ?? "")" as NSString }
        /// The same picture at whatever size was drawn last.
        fileprivate var anySizeKey: NSString { "\(exprID)|\(step)" as NSString }
    }

    static func cached(_ r: Request) -> UIImage? { cache.object(forKey: r.key) }

    /// Another screen's copy of the same picture, to show while this size is drawn.
    static func anySize(_ r: Request) -> UIImage? { cache.object(forKey: r.anySizeKey) }

    /// Reads, fills and sizes a bottle's picture off the main thread, so a
    /// list never stops to decode one while it scrolls.
    static func load(_ r: Request) async -> UIImage? {
        if let i = cached(r) { return i }
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let img = draw(r) else { return nil }
            cache.setObject(img, forKey: r.key, cost: r.pixels * r.pixels * 3)
            cache.setObject(img, forKey: r.anySizeKey, cost: r.pixels * r.pixels * 3)
            return img
        }.value
    }

    private static func draw(_ r: Request) -> UIImage? {
        guard let art = BottleKit.manifest?.expressions[r.exprID] else { return nil }
        func read(_ file: String?) -> UIImage? { file.flatMap(BottleShelf.url).flatMap { UIImage(contentsOfFile: $0.path) } }
        let size = CGSize(width: (CGFloat(r.pixels) * aspect).rounded(), height: CGFloat(r.pixels))
        let box = CGRect(origin: .zero, size: size)
        let empty = read(art.bottle2dEmpty)
        let full = r.step > 0 ? read(art.bottle2dFull) : nil
        guard empty != nil || full != nil else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .high
            empty?.draw(in: box)
            guard let full else { return }
            let top = liquidTop(r.exprID, fill: Double(r.step) / 50) * size.height
            ctx.cgContext.clip(to: CGRect(x: 0, y: top, width: size.width, height: size.height - top))
            full.draw(in: box)
        }
    }

    static func available(_ exprID: String) -> Bool {
        BottleKit.manifest?.expressions[exprID]?.bottle2dFull != nil
    }

    /// Where the liquid's top sits, as a fraction of the image height from the top.
    static func liquidTop(_ exprID: String, fill: Double) -> CGFloat {
        guard let art = BottleKit.manifest?.expressions[exprID], let s = BottleKit.shape(art.shape), !s.fillHeights.isEmpty else { return 1 }
        let i = max(0, min(s.fillHeights.count - 1, Int((fill * Double(s.fillHeights.count - 1)).rounded())))
        return (base - CGFloat(s.fillHeights[i]) * scale) / viewH
    }
}

/// The picture a row is waiting for or showing.
@MainActor @Observable
private final class Bottle2DPicture {
    private(set) var image: UIImage?
    @ObservationIgnored private(set) var request: Bottle2D.Request?

    func load(_ r: Bottle2D.Request) async {
        guard request != r || image == nil, let i = await Bottle2D.load(r), !Task.isCancelled else { return }
        request = r
        image = i
    }
}

struct Bottle2DView: View {
    var exprID: String
    var fill: Double
    var height: CGFloat
    @Environment(\.displayScale) private var scale
    @State private var picture = Bottle2DPicture()

    var body: some View {
        let r = Bottle2D.Request(exprID: exprID, fill: fill, height: height, scale: scale)
        // Until this one is ready: the bottle's last level here, or its picture from another screen.
        let loaded = picture.image
        let image = Bottle2D.cached(r) ?? (picture.request?.exprID == exprID ? loaded : nil) ?? Bottle2D.anySize(r)
        Group {
            if let image { Image(uiImage: image).resizable() } else { Color.clear }
        }
        .frame(width: height * Bottle2D.aspect, height: height)
        .task(id: r) { await picture.load(r) }
        .accessibilityElement()
        .accessibilityLabel("Bottle, about \(Int((fill * 100).rounded())) percent full")
    }
}

/// A bottle picture anywhere in the app: the exported 2D bottle when the build
/// has it, else the simple drawn one.
struct BottleThumb: View {
    var expr: ExpressionInfo
    var brand: BrandInfo?
    var bottle: BottleValue?
    var height: CGFloat

    var body: some View {
        let fill = bottle?.status == .empty ? 0 : (bottle == nil || bottle?.status == .sealed) ? 1 : (bottle?.fill ?? 1)
        if Bottle2D.available(expr.id) {
            Bottle2DView(exprID: expr.id, fill: fill, height: height)
        } else {
            BottleArt(look: BottleLook(expr: expr, brand: brand, bottle: bottle), height: height, showLabel: height >= 60)
        }
    }
}

/// The web app's Glencairn (PourSheet.jsx): tulip bowl, short stem, heavy
/// foot; the whiskey's level follows the pour size.
struct GlencairnView: View {
    var oz: Double
    var liquid: Color
    var rocks = false

    private static let bowl = "M17,4 L43,4 C43.6,20 52,36 52,49 C52,60 45,66.5 36,68 L24,68 C15,66.5 8,60 8,49 C8,36 16.4,20 17,4 Z"
    private static let glass = "M17,4 L43,4 C43.6,20 52,36 52,49 C52,60 45,66.5 36,68 L24,68 C15,66.5 8,60 8,49 C8,36 16.4,20 17,4 M36,68 C35.4,72 35,76 35.2,80 C35.6,84 49,86 50,91.5 L50,94 Q50,96 48,96 L12,96 Q10,96 10,94 L10,91.5 C11,86 24.4,84 24.8,80 C25,76 24.6,72 24,68"

    var body: some View {
        Canvas { ctx, size in
            let k = size.height / 100
            let t = CGAffineTransform(translationX: (size.width - 60 * k) / 2, y: 0).scaledBy(x: k, y: k)
            let glassPath = SVGPath.parse(Self.glass).applying(t)
            let inner = SVGPath.parse(Self.bowl)
                .applying(CGAffineTransform(translationX: 30, y: 36).scaledBy(x: 0.94, y: 0.94).translatedBy(x: -30, y: -36))
                .applying(t)
            let h: Double = oz > 0.01 ? 28 * pow(min(oz, 3.5) / 3, 0.75) : 0
            let y = 68.5 - h
            if h > 0 {
                let glow = Path(ellipseIn: CGRect(x: 4, y: 92, width: 52, height: 8)).applying(t)
                ctx.fill(glow, with: .radialGradient(Gradient(colors: [liquid.opacity(0.55), liquid.opacity(0)]),
                                                     center: CGPoint(x: glow.boundingRect.midX, y: glow.boundingRect.midY),
                                                     startRadius: 0, endRadius: 26 * k))
            }
            ctx.fill(glassPath, with: .color(Color(red: 1, green: 0.94, blue: 0.86).opacity(0.07)))
            ctx.drawLayer { layer in
                layer.clip(to: inner)
                let r = CGRect(x: 0, y: y, width: 60, height: 70 - y).applying(t)
                layer.fill(Path(r), with: .linearGradient(Gradient(stops: [
                    .init(color: liquid.opacity(0.85), location: 0),
                    .init(color: Color(red: 1, green: 0.83, blue: 0.54).opacity(0.85), location: 0.3),
                    .init(color: liquid, location: 0.5),
                    .init(color: liquid.opacity(0.75), location: 1),
                ]), startPoint: CGPoint(x: r.minX, y: r.midY), endPoint: CGPoint(x: r.maxX, y: r.midY)))
                if h > 0 {
                    layer.fill(Path(CGRect(x: 0, y: y - 0.4, width: 60, height: 0.9).applying(t)), with: .color(.white.opacity(0.4)))
                }
                if rocks {
                    let cubes: [(Double, Double, Double)] = [(19, max(36, y - 5), -12), (29, max(40, y - 2), 9)]
                    for (x, yy, a) in cubes {
                        let spin = CGAffineTransform(translationX: x + 5, y: yy + 5).rotated(by: a * .pi / 180).translatedBy(x: -(x + 5), y: -(yy + 5))
                        let cube = Path(roundedRect: CGRect(x: x, y: yy, width: 11, height: 11), cornerRadius: 2.4).applying(spin).applying(t)
                        layer.fill(cube, with: .color(.white.opacity(0.16)))
                        layer.stroke(cube, with: .color(.white.opacity(0.5)), lineWidth: 0.5 * k)
                    }
                }
            }
            let b = glassPath.boundingRect
            ctx.fill(glassPath, with: .linearGradient(Gradient(stops: [
                .init(color: .white.opacity(0.28), location: 0), .init(color: .white.opacity(0.06), location: 0.18),
                .init(color: .white.opacity(0.05), location: 0.8), .init(color: .white.opacity(0.22), location: 1),
            ]), startPoint: CGPoint(x: b.minX, y: b.midY), endPoint: CGPoint(x: b.maxX, y: b.midY)))
            ctx.stroke(glassPath, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 0.7 * k, lineJoin: .round))
            ctx.stroke(SVGPath.parse("M12.5,44 C12.5,32 16.5,20 18.6,8").applying(t), with: .color(.white.opacity(0.3)),
                       style: StrokeStyle(lineWidth: 1.6 * k, lineCap: .round))
            ctx.stroke(SVGPath.parse("M26.5,70 L26.5,80").applying(t), with: .color(.white.opacity(0.14)),
                       style: StrokeStyle(lineWidth: 1.4 * k, lineCap: .round))
            ctx.stroke(SVGPath.parse("M13,93 L47,93").applying(t), with: .color(.white.opacity(0.12)), lineWidth: 1 * k)
        }
        .aspectRatio(0.6, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Absolute M, L, C, Q, Z only: enough for the web app's glass outlines.
enum SVGPath {
    static func parse(_ d: String) -> Path {
        var tokens: [String] = []
        var num = ""
        for ch in d {
            if ch.isLetter {
                if !num.isEmpty { tokens.append(num); num = "" }
                tokens.append(String(ch))
            } else if ch == "," || ch == " " {
                if !num.isEmpty { tokens.append(num); num = "" }
            } else if ch == "-" && !num.isEmpty {
                tokens.append(num)
                num = "-"
            } else {
                num.append(ch)
            }
        }
        if !num.isEmpty { tokens.append(num) }
        var p = Path()
        var i = 0
        var cmd = "M"
        func n() -> CGFloat {
            defer { i += 1 }
            return i < tokens.count ? CGFloat(Double(tokens[i]) ?? 0) : 0
        }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter {
                cmd = tokens[i]
                i += 1
                if cmd == "Z" { p.closeSubpath(); continue }
            }
            switch cmd {
            case "M":
                p.move(to: CGPoint(x: n(), y: n()))
                cmd = "L"
            case "L":
                p.addLine(to: CGPoint(x: n(), y: n()))
            case "C":
                let c1 = CGPoint(x: n(), y: n()), c2 = CGPoint(x: n(), y: n()), e = CGPoint(x: n(), y: n())
                p.addCurve(to: e, control1: c1, control2: c2)
            case "Q":
                let c1 = CGPoint(x: n(), y: n()), e = CGPoint(x: n(), y: n())
                p.addQuadCurve(to: e, control: c1)
            default:
                i += 1
            }
        }
        return p
    }
}
