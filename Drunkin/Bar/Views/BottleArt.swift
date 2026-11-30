import SwiftUI

/// Generic bottle silhouettes. No brand artwork: a shape family, the liquid at
/// its fill level, and a plain label in the brand's colors with the name set in type.
enum BottleSilhouette: String, CaseIterable {
    case classic, tall, squat, decanter, round

    /// Maps the web app's shape preset names to a family.
    static func of(_ shape: String?) -> BottleSilhouette {
        let s = (shape ?? "").lowercased()
        if s.isEmpty || s == "classic" { return .classic }
        let squat = ["bookers", "makers", "blantons", "weller", "pappy", "vanwinkle", "michters", "eaglerare", "angels", "girldad"]
        let tall = ["knobcreek", "taylor", "jack", "jdsb", "bulleit", "fourroses", "gins", "overholt", "oldforester", "ofrow", "greenriver"]
        let decanter = ["fitzdec", "b1792", "penelope", "pen", "hillrock", "peerless", "elijah"]
        let round = ["creams", "liqueur", "kahlua", "frangelico", "fireball"]
        if squat.contains(where: { s.hasPrefix($0) }) { return .squat }
        if decanter.contains(where: { s.hasPrefix($0) }) { return .decanter }
        if round.contains(where: { s.hasPrefix($0) }) { return .round }
        if tall.contains(where: { s.hasPrefix($0) }) { return .tall }
        return .classic
    }

    /// Body width as a fraction of height, neck width, shoulder height.
    var proportions: (width: CGFloat, neck: CGFloat, shoulder: CGFloat, neckTop: CGFloat) {
        switch self {
        case .classic: (0.40, 0.13, 0.36, 0.06)
        case .tall: (0.34, 0.11, 0.42, 0.04)
        case .squat: (0.52, 0.16, 0.30, 0.10)
        case .decanter: (0.50, 0.12, 0.24, 0.06)
        case .round: (0.50, 0.12, 0.40, 0.08)
        }
    }
}

struct BottleShape: Shape {
    var silhouette: BottleSilhouette = .classic

    func path(in r: CGRect) -> Path {
        let p = silhouette.proportions
        let w = r.width, h = r.height
        let neckW = h * p.neck
        let neckX = r.midX - neckW / 2
        let top = r.minY + h * p.neckTop
        let shoulderTop = r.minY + h * (p.shoulder - 0.12)
        let shoulder = r.minY + h * p.shoulder
        let corner = min(w * 0.14, 10)
        var path = Path()
        path.move(to: CGPoint(x: neckX, y: top))
        path.addLine(to: CGPoint(x: neckX + neckW, y: top))
        path.addLine(to: CGPoint(x: neckX + neckW, y: shoulderTop))
        if silhouette == .round {
            path.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - h * 0.25), control: CGPoint(x: r.maxX, y: shoulderTop))
            path.addQuadCurve(to: CGPoint(x: r.midX, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
            path.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - h * 0.25), control: CGPoint(x: r.minX, y: r.maxY))
            path.addQuadCurve(to: CGPoint(x: neckX, y: shoulderTop), control: CGPoint(x: r.minX, y: shoulderTop))
        } else {
            let sharp = silhouette == .decanter
            if sharp {
                path.addLine(to: CGPoint(x: r.maxX, y: shoulder))
            } else {
                path.addQuadCurve(to: CGPoint(x: r.maxX, y: shoulder), control: CGPoint(x: r.maxX, y: shoulderTop))
            }
            path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - corner))
            path.addQuadCurve(to: CGPoint(x: r.maxX - corner, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
            path.addLine(to: CGPoint(x: r.minX + corner, y: r.maxY))
            path.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - corner), control: CGPoint(x: r.minX, y: r.maxY))
            path.addLine(to: CGPoint(x: r.minX, y: shoulder))
            if sharp {
                path.addLine(to: CGPoint(x: neckX, y: shoulderTop))
            } else {
                path.addQuadCurve(to: CGPoint(x: neckX, y: shoulderTop), control: CGPoint(x: r.minX, y: shoulderTop))
            }
        }
        path.closeSubpath()
        return path
    }
}

/// Everything needed to draw one bottle.
struct BottleLook: Hashable {
    var silhouette: BottleSilhouette = .classic
    var liquid: Color = Color(hex: 0xB5651D)
    var labelBG: Color = Color(hex: 0xEFE6D2)
    var labelInk: Color = Color(hex: 0x2A1A0A)
    var accent: Color = Theme.amber
    var cap: Color = Color(hex: 0x2A1A0A)
    var wax = false
    var brand = ""
    var name = ""
    var series = ""
    var fill = 1.0
    var sealed = true
    var empty = false

    init() {}

    init(expr: ExpressionInfo?, brand: BrandInfo?, bottle: BottleValue?) {
        let c = expr?.colors ?? brand?.colors
        silhouette = .of(expr?.shape)
        liquid = Color(hexString: Flavor.liquidHex(expr)) ?? liquid
        labelBG = Color(hexString: c?.bg) ?? labelBG
        labelInk = Color(hexString: c?.nameInk ?? c?.ink) ?? labelInk
        if let ink = Color(hexString: c?.ink), c?.bg == nil { labelInk = Theme.cream; labelBG = ink.opacity(0.85) }
        accent = Color(hexString: c?.accent ?? c?.band) ?? accent
        cap = Color(hexString: expr?.cap ?? brand?.cap) ?? cap
        wax = brand?.wax == true
        self.brand = brand?.name ?? ""
        name = expr?.name ?? ""
        series = expr?.series ?? ""
        fill = bottle?.fill ?? 1
        sealed = bottle?.status == .sealed
        empty = bottle?.status == .empty
    }
}

struct BottleArt: View {
    var look: BottleLook
    var height: CGFloat = 80
    var showLabel = true

    var body: some View {
        let p = look.silhouette.proportions
        let width = height * p.width
        let shape = BottleShape(silhouette: look.silhouette)
        let level = look.empty ? 0 : CGFloat(min(1, max(0, look.fill))) * (1 - p.shoulder + 0.06)
        ZStack(alignment: .top) {
            shape.fill(Color.white.opacity(0.07))
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle().fill(look.liquid.gradient).frame(height: height * level)
            }
            .frame(width: width, height: height)
            .mask(shape)
            if showLabel { label(width: width, p: p) }
            shape.stroke(Color.white.opacity(0.35), lineWidth: max(0.5, height / 160))
            capView(width: width, p: p)
        }
        .frame(width: width, height: height)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private func label(width: CGFloat, p: (width: CGFloat, neck: CGFloat, shoulder: CGFloat, neckTop: CGFloat)) -> some View {
        let labelH = height * 0.34
        return VStack(spacing: height / 120) {
            Rectangle().fill(look.accent).frame(height: max(1, height / 70))
            if height >= 90 && !look.brand.isEmpty {
                Text(look.brand.uppercased())
                    .font(.system(size: max(5, height / 22), weight: .bold, design: .serif))
                    .tracking(0.5)
                    .minimumScaleFactor(0.5)
            }
            if height >= 60 {
                Text(look.name)
                    .font(.system(size: max(5, height / 16), weight: .heavy, design: .serif))
                    .minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
            }
            if height >= 120 && !look.series.isEmpty {
                Text(look.series).font(.system(size: max(5, height / 26), weight: .semibold)).minimumScaleFactor(0.5)
            }
            Spacer(minLength: 0)
            Rectangle().fill(look.accent).frame(height: max(1, height / 70))
        }
        .lineLimit(2)
        .foregroundStyle(look.labelInk)
        .padding(.horizontal, width * 0.06)
        .padding(.vertical, height / 80)
        .frame(width: width * 0.86, height: labelH)
        .background(look.labelBG)
        .offset(y: height * (p.shoulder + 0.08))
    }

    private func capView(width: CGFloat, p: (width: CGFloat, neck: CGFloat, shoulder: CGFloat, neckTop: CGFloat)) -> some View {
        let capW = height * p.neck * 1.25
        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: capW * 0.15).fill(look.cap)
                .frame(width: capW, height: height * (p.neckTop + 0.09))
            if look.wax {
                Capsule().fill(look.cap).frame(width: capW * 1.1, height: height * 0.16)
            }
        }
        .opacity(look.empty ? 0.5 : 1)
    }

    private var accessibilityText: String {
        let name = [look.brand, look.name].filter { !$0.isEmpty }.joined(separator: " ")
        if look.empty { return "\(name), empty" }
        if look.sealed { return "\(name), sealed" }
        return "\(name), about \(Int((look.fill * 100).rounded())) percent full"
    }
}

extension Color {
    init?(hexString s: String?) {
        guard let h = Sanitize.hex(s), let v = UInt32(h.dropFirst(), radix: 16) else { return nil }
        self.init(hex: v)
    }
}
