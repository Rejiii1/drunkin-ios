import CoreGraphics
import RealityKit
import UIKit

/// The web app lights its back bar with an environment built from a few
/// Lightformers (BackBar.jsx): a dark room with a warm wide panel above and in
/// front, an orange one to the left, a white one to the right and a warm ring
/// behind. This paints the same thing as an equirectangular image for
/// RealityKit, so metal, glass and the antique mirror reflect a dark warm room
/// instead of RealityKit's default grey studio.
@MainActor
enum BarLighting {
    private static var resource: EnvironmentResource?
    private static var loading = false
    private static var waiting: [(EnvironmentResource) -> Void] = []

    static func apply(to view: ARView) {
        if let r = resource {
            set(r, on: view)
            return
        }
        waiting.append { [weak view] r in if let view { set(r, on: view) } }
        guard !loading else { return }
        loading = true
        Task {
            guard let img = image(), let r = try? await EnvironmentResource(equirectangular: img) else {
                loading = false
                return
            }
            resource = r
            waiting.forEach { $0(r) }
            waiting.removeAll()
        }
    }

    private static func set(_ r: EnvironmentResource, on view: ARView) {
        view.environment.lighting.resource = r
        view.environment.lighting.intensityExponent = 1.3
    }

    /// x: longitude (0 … 2π, centre = straight ahead, the camera's view), y: latitude (top = up).
    static func image(width: Int = 512, height: Int = 256) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let W = CGFloat(width), H = CGFloat(height)
        // The web app's warm ambient light (#ffd9b0 at 0.55) shows up as the room's base glow.
        ctx.setFillColor(UIColor(red: 0.3, green: 0.22, blue: 0.15, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        func panel(_ lon: CGFloat, _ lat: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: UIColor) {
            // CoreGraphics' origin is bottom-left: latitude +90° is the top row.
            let cx = (lon / 360 + 0.5) * W, cy = (0.5 + lat / 180) * H
            ctx.setFillColor(c.cgColor)
            ctx.fill(CGRect(x: cx - w / 360 * W / 2, y: cy - h / 180 * H / 2, width: w / 360 * W, height: h / 180 * H))
        }
        // Above and in front: warm, wide (Lightformer at [0, 4, 4], 10 × 2, intensity 3).
        panel(0, 40, 120, 22, UIColor(red: 1, green: 0.82, blue: 0.63, alpha: 1))
        // Left: orange (at [-5, 1, 2], intensity 1.6).
        panel(-70, 10, 40, 30, UIColor(red: 0.95, green: 0.55, blue: 0.22, alpha: 1))
        // Right: white (at [5, 2, 3], intensity 1.2).
        panel(60, 18, 30, 30, UIColor(white: 0.85, alpha: 1))
        // Behind: a warm ring (at [0, 1, -4]).
        ctx.setStrokeColor(UIColor(red: 1, green: 0.69, blue: 0.38, alpha: 1).cgColor)
        ctx.setLineWidth(5)
        ctx.strokeEllipse(in: CGRect(x: W - 40, y: H * 0.55 - 25, width: 50, height: 50))
        ctx.strokeEllipse(in: CGRect(x: -10, y: H * 0.55 - 25, width: 50, height: 50))
        return ctx.makeImage()
    }
}
