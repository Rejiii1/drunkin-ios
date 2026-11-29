import SwiftUI

/// A generic bottle silhouette. No brand art: shape, liquid color and fill only.
struct BottleShape: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let neckW = w * 0.3, neckTop = h * 0.08, shoulder = h * 0.34
        let neckX = r.minX + (w - neckW) / 2
        var p = Path()
        p.move(to: CGPoint(x: neckX, y: r.minY + neckTop))
        p.addLine(to: CGPoint(x: neckX + neckW, y: r.minY + neckTop))
        p.addLine(to: CGPoint(x: neckX + neckW, y: r.minY + h * 0.22))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + shoulder),
                       control: CGPoint(x: r.maxX, y: r.minY + h * 0.24))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - w * 0.1))
        p.addQuadCurve(to: CGPoint(x: r.maxX - w * 0.1, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + w * 0.1, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - w * 0.1), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + shoulder))
        p.addQuadCurve(to: CGPoint(x: neckX, y: r.minY + h * 0.22),
                       control: CGPoint(x: r.minX, y: r.minY + h * 0.24))
        p.closeSubpath()
        return p
    }
}

struct BottleArt: View {
    var bottle: BottleFacts
    var height: CGFloat = 64

    private var liquid: Color {
        Color(hexString: bottle.liquidHex) ?? Color(hex: bottle.type.liquid)
    }

    /// The liquid can only rise to the shoulder, so a full bottle looks full.
    private var level: CGFloat {
        let f = bottle.status == .finished ? 0 : CGFloat(min(1, max(0, bottle.fill)))
        return f * 0.66
    }

    var body: some View {
        let width = height * 0.42
        ZStack(alignment: .bottom) {
            BottleShape().fill(Theme.card2.opacity(0.9))
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(liquid.gradient)
                    .frame(height: height * level)
            }
            .frame(width: width, height: height)
            .mask(BottleShape())
            BottleShape().stroke(Theme.cream.opacity(0.55), lineWidth: 1)
            RoundedRectangle(cornerRadius: 2)
                .fill(bottle.status == .sealed ? Theme.gold : Theme.muted)
                .frame(width: width * 0.34, height: height * 0.09)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: width, height: height)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch bottle.status {
        case .sealed: "Sealed bottle"
        case .finished: "Finished bottle"
        case .open: "Open bottle, about \(Int((bottle.fill * 100).rounded())) percent full"
        }
    }
}
