import CoreMotion
import RealityKit
import SwiftUI
import UIKit

/// The bottle page's spinning bottle, native: drag to spin (it keeps turning
/// with your flick and settles), tilt the phone and it leans with you.
struct NativeBottleView: UIViewRepresentable {
    var exprID: String
    var bottle: BottleValue?
    var showFPS = false

    static var isAvailable: Bool { BottleKit.isAvailable }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = StageView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(.clear)
        view.backgroundColor = .clear
        view.renderOptions.formUnion([.disableMotionBlur, .disableDepthOfField, .disableCameraGrain])
        if showFPS { view.debugOptions.insert(.showStatistics) }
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

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private weak var view: StageView?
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
        private var lastTime: CFTimeInterval = 0
        private var sharpen: Task<Void, Never>?
        private let motion = CMMotionManager()

        func attach(_ view: StageView) {
            self.view = view
            view.scene.addAnchor(anchor)
            turn()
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
            pan.delegate = self
            let link = CADisplayLink(target: LinkTarget { [weak self] in self?.tick($0) }, selector: #selector(LinkTarget.fire(_:)))
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            self.link = link
            motion.deviceMotionUpdateInterval = 1 / 60
            // Only while it can be seen: not under another page or tab.
            view.onWindow = { [weak self] on in
                guard let self else { return }
                self.lastTime = 0
                self.link?.isPaused = !on
                self.anchor.isEnabled = on
                if on, self.motion.isDeviceMotionAvailable {
                    self.motion.startDeviceMotionUpdates()
                } else {
                    self.motion.stopDeviceMotionUpdates()
                }
            }
        }

        func stop() {
            link?.invalidate()
            link = nil
            sharpen?.cancel()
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
            // The shelf's own copy of the labels, already on the GPU, opens the
            // page without a wait; the full-size ones take over when they're
            // ready, a blink later.
            let need = BottleKit.Need(exprID: exprID, batch: nil, fill: BottleEntity.drawnFill(bottle))
            let sharp = BottleKit.hasArt(need, maxPixels: nil)
            if sharp || BottleKit.hasArt(need, maxPixels: 512) { stand(exprID, bottle, maxPixels: sharp ? nil : 512) }
            sharpen?.cancel()
            guard !sharp else { return }
            sharpen = Task { [weak self] in
                await BottleKit.prepare([need], maxPixels: nil)
                guard !Task.isCancelled, let self, let now = self.shown, now.0 == exprID else { return }
                BottleKit.dropFullSizeArt(except: need)
                var b = bottle
                if let fill = now.2 { b?.fill = fill }
                self.stand(exprID, b, maxPixels: nil)
            }
        }

        /// Puts the bottle on the turntable, turned as the last one was.
        private func stand(_ exprID: String, _ bottle: BottleValue?, maxPixels: Int?) {
            guard let e = BottleEntity.make(exprID: exprID, bottle: bottle, detail: true, maxPixels: maxPixels),
                  let shape = BottleKit.shape(BottleKit.manifest?.expressions[exprID]?.shape) else { return }
            bottleEntity?.removeFromParent()
            e.position = SIMD3(0, -shape.height / 2, 0)
            turntable.addChild(e)
            bottleEntity = e
            // Frame the whole bottle with a little room, like the web app's detail view.
            let fov = Float(30 * Double.pi / 180)
            let dist = (shape.height * 0.62) / tan(fov / 2) + shape.maxR
            // A touch above the bottle's middle, looking slightly down, as the
            // web app's detail view sits (not up at it from the base).
            camera.look(at: SIMD3(0, 0, 0), from: SIMD3(0, shape.height * 0.16, dist), relativeTo: nil)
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
                guard g.state == .ended else { return }
                velocity = Float(g.velocity(in: view).x) / Float(max(view.bounds.width, 1)) * .pi * 2 / 60
            }
        }

        private func tick(_ link: CADisplayLink) {
            let dt = Float(lastTime == 0 ? 1 / 60 : min(0.05, link.timestamp - lastTime))
            lastTime = link.timestamp
            let f = dt * 60
            if !dragging {
                spin += velocity * f
                velocity *= pow(0.95, f)
                if abs(velocity) < 0.0005 { velocity = 0 }
            }
            var leaning = false
            if let g = motion.deviceMotion?.gravity {
                let target = SIMD2<Float>(Float(g.x) * 0.35, Float(g.y + 0.6) * 0.25)
                leaning = simd_distance(target, tilt) > 0.004
                if leaning { tilt += (target - tilt) * (1 - pow(0.92, f)) }
            }
            // Full rate while it turns; a slow look at the tilt sensor when it stands still.
            let busy = dragging || velocity != 0 || leaning
            let rate = busy ? CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120) : CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
            if link.preferredFrameRateRange != rate { link.preferredFrameRateRange = rate }
            guard busy else { return }
            turn()
        }

        private func turn() {
            turntable.orientation = simd_quatf(angle: tilt.x, axis: [0, 0, 1]) * simd_quatf(angle: -tilt.y, axis: [1, 0, 0]) * simd_quatf(angle: spin, axis: [0, 1, 0])
        }

        /// Up and down still scrolls the page; only a sideways drag turns the bottle.
        nonisolated func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated {
                guard let pan = g as? UIPanGestureRecognizer, let view else { return true }
                let v = pan.velocity(in: view)
                return abs(v.x) > abs(v.y)
            }
        }
    }
}
