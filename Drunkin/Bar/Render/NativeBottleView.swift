import CoreMotion
import RealityKit
import SwiftUI
import UIKit

/// The bottle page's spinning bottle, native: drag to spin (it keeps turning
/// with your flick and settles), tilt the phone and it leans with you.
struct NativeBottleView: UIViewRepresentable {
    var exprID: String
    var bottle: BottleValue?

    static var isAvailable: Bool { BottleKit.isAvailable }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(.clear)
        view.backgroundColor = .clear
        if UserDefaults.standard.bool(forKey: "bar.showFPS") { view.debugOptions.insert(.showStatistics) }
        BarLighting.apply(to: view)
        context.coordinator.attach(view)
        context.coordinator.show(exprID: exprID, bottle: bottle)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        context.coordinator.show(exprID: exprID, bottle: bottle)
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: NSObject {
        private weak var view: ARView?
        private let anchor = AnchorEntity(world: .zero)
        private let turntable = Entity()
        private let camera = PerspectiveCamera()
        private var bottleEntity: Entity?
        private var shown: (String, BottleState?, Double?)?
        private var spin: Float = 0.35
        private var velocity: Float = 0
        private var tilt = SIMD2<Float>(0, 0)
        private var lastPan: CGFloat = 0
        private var dragging = false
        private var link: CADisplayLink?
        private let motion = CMMotionManager()

        func attach(_ view: ARView) {
            self.view = view
            view.scene.addAnchor(anchor)
            anchor.addChild(turntable)
            camera.camera.fieldOfViewInDegrees = 30
            anchor.addChild(camera)

            let key = DirectionalLight()
            key.light.intensity = 1100
            key.light.color = UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
            key.look(at: .zero, from: SIMD3(1.2, 2.4, 2.2), relativeTo: nil)
            anchor.addChild(key)
            let rim = PointLight()
            rim.light.intensity = 5000
            rim.light.attenuationRadius = 8
            rim.light.color = UIColor(red: 1, green: 0.9, blue: 0.78, alpha: 1)
            rim.position = SIMD3(-1.2, 1.6, -1.2)
            anchor.addChild(rim)
            let fillLight = PointLight()
            fillLight.light.intensity = 1500
            fillLight.light.attenuationRadius = 8
            fillLight.position = SIMD3(0.4, 0.6, 2.4)
            anchor.addChild(fillLight)

            let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
            view.addGestureRecognizer(pan)
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link?.add(to: .main, forMode: .common)
            if motion.isDeviceMotionAvailable {
                motion.deviceMotionUpdateInterval = 1 / 60
                motion.startDeviceMotionUpdates()
            }
        }

        func stop() {
            link?.invalidate()
            motion.stopDeviceMotionUpdates()
        }

        func show(exprID: String, bottle: BottleValue?) {
            let key = (exprID, bottle?.status, bottle?.fill)
            if let s = shown, s.0 == key.0, s.1 == key.1, s.2 == key.2 { return }
            // Only the level moved (the fill gauge): swap the whiskey, keep the rest.
            if let s = shown, s.0 == key.0, s.1 == key.1, key.1 == .open, setLevel(exprID, bottle?.fill ?? 0) {
                shown = key
                return
            }
            shown = key
            bottleEntity?.removeFromParent()
            guard let e = BottleEntity.make(exprID: exprID, bottle: bottle, detail: true), let shape = BottleKit.shape(BottleKit.manifest?.expressions[exprID]?.shape) else { return }
            e.position = SIMD3(0, -shape.height / 2, 0)
            turntable.addChild(e)
            bottleEntity = e
            // Frame the whole bottle with a little room, like the web app's detail view.
            let fov = Float(30 * Double.pi / 180)
            let dist = (shape.height * 0.62) / tan(fov / 2) + shape.maxR
            // A touch above the bottle's middle, looking slightly down, as the
            // web app's detail view sits (not up at it from the base).
            camera.position = SIMD3(0, shape.height * 0.16, dist)
            camera.look(at: SIMD3(0, 0, 0), from: camera.position, relativeTo: nil)
        }

        private func setLevel(_ exprID: String, _ fill: Double) -> Bool {
            guard let shape = BottleKit.shape(BottleKit.manifest?.expressions[exprID]?.shape),
                  let liquid = bottleEntity?.findEntity(named: "liquid") as? ModelEntity else { return false }
            if let mesh = BottleKit.liquid(shape, fill: fill) {
                liquid.model?.mesh = mesh
                liquid.isEnabled = true
            } else {
                liquid.isEnabled = false
            }
            return true
        }

        @objc private func onPan(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            let x = g.translation(in: view).x
            switch g.state {
            case .began:
                dragging = true
                lastPan = 0
                velocity = 0
            case .changed:
                let d = Float(x - lastPan) / Float(max(view.bounds.width, 1)) * .pi * 2
                spin += d
                lastPan = x
            default:
                dragging = false
                velocity = Float(g.velocity(in: view).x) / Float(max(view.bounds.width, 1)) * .pi * 2 / 60
            }
        }

        @objc private func tick() {
            if !dragging {
                spin += velocity
                velocity *= 0.95
                if abs(velocity) < 0.0005 { velocity = 0 }
            }
            if let g = motion.deviceMotion?.gravity {
                let target = SIMD2<Float>(Float(g.x) * 0.35, Float(g.y + 0.6) * 0.25)
                tilt += (target - tilt) * 0.08
            }
            turntable.orientation = simd_quatf(angle: tilt.x, axis: [0, 0, 1]) * simd_quatf(angle: -tilt.y, axis: [1, 0, 0]) * simd_quatf(angle: spin, axis: [0, 1, 0])
        }
    }
}
