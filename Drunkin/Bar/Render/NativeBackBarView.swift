import RealityKit
import SwiftUI
import UIKit

/// The back bar, drawn natively with RealityKit: the room the web app's code
/// built (RoomCompiler), the bottles from BottleKit, and the web app's camera
/// rig (BackBar.jsx Rig): drag sideways 1:1, flick to glide, rubber-band at
/// the ends, jump to a bay from the chips.
struct NativeBackBarView: UIViewRepresentable {
    var data: BarData
    var arrange: String
    var insetTop: CGFloat
    var insetBottom: CGFloat
    var focus: BarFocus?
    /// False while a bottle page (or anything else) covers the bar: it stops drawing.
    var active = true
    var onEvent: (BarSceneEvent) -> Void

    static var isAvailable: Bool { BottleKit.isAvailable && RoomCompiler.isAvailable }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(UIColor(red: 0.043, green: 0.031, blue: 0.024, alpha: 1))
        view.renderOptions.insert(.disableMotionBlur)
        if UserDefaults.standard.bool(forKey: "bar.showFPS") { view.debugOptions.insert(.showStatistics) }
        BarLighting.apply(to: view)
        context.coordinator.attach(view)
        context.coordinator.update(self)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: NativeBackBarView
        private weak var view: ARView?
        private let anchor = AnchorEntity(world: .zero)
        private let camera = PerspectiveCamera()
        private let keyLight = PointLight()
        private var room: Entity?
        private var roomScene: RoomScene?
        private var bottles: [String: (entity: Entity, key: String)] = [:]
        private var link: CADisplayLink?
        private var lastTime: CFTimeInterval = 0
        private var compileTask: Task<Void, Never>?
        private var compiledFor: String?
        private var lastFocus: Int?
        /// The bar as it last looked, shown over the view until the real one
        /// has been built, so opening the app never shows an empty room.
        private var cover: UIImageView?
        private var shownOnce = false
        private static var coverURL: URL { RoomCompiler.cacheDir.appendingPathComponent("bar-cover.jpg") }

        // Rig state (names follow BackBar.jsx).
        private var x: Float?
        private var target: Float = 0
        private var vel: Float = 0
        private var dragging = false
        private var samples: [(x: CGFloat, t: CFTimeInterval)] = []
        private var lastPanX: CGFloat = 0
        private var bay: String?
        private var lifted: String?
        private var liftedAt: CFTimeInterval = 0
        private var moving = Set<String>()

        private var fov: Float = 38
        private var minX: Float = 0
        private var maxX: Float = 0
        private var yLow: Float = 0
        private var dist: Float = 9
        private var unit: Float = 0.01
        private var visibleW: Float = 4

        init(_ parent: NativeBackBarView) { self.parent = parent }

        func attach(_ view: ARView) {
            self.view = view
            if let img = UIImage(contentsOfFile: Self.coverURL.path) {
                let iv = UIImageView(image: img)
                iv.frame = view.bounds
                iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                iv.contentMode = .scaleAspectFill
                iv.clipsToBounds = true
                view.addSubview(iv)
                cover = iv
            }
            view.scene.addAnchor(anchor)
            camera.camera.fieldOfViewInDegrees = fov
            anchor.addChild(camera)

            let sun = DirectionalLight()
            sun.light.intensity = 2400
            sun.light.color = UIColor(red: 1, green: 0.945, blue: 0.867, alpha: 1)
            sun.look(at: .zero, from: SIMD3(2, 6, 6), relativeTo: nil)
            anchor.addChild(sun)
            keyLight.light.intensity = 6 * 1600
            keyLight.light.attenuationRadius = 9
            keyLight.light.color = UIColor(red: 1, green: 0.718, blue: 0.4, alpha: 1)
            keyLight.position = SIMD3(2, 2.5, 3)
            anchor.addChild(keyLight)

            let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
            pan.delegate = self
            view.addGestureRecognizer(pan)
            let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
            view.addGestureRecognizer(tap)
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(onHold(_:)))
            hold.minimumPressDuration = 0.5
            view.addGestureRecognizer(hold)

            link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link?.add(to: .main, forMode: .common)
        }

        func stop() {
            link?.invalidate()
            compileTask?.cancel()
        }

        // MARK: Data

        func update(_ p: NativeBackBarView) {
            parent = p
            if anchor.isEnabled != p.active {
                anchor.isEnabled = p.active
                link?.isPaused = !p.active
                lastTime = 0
            }
            let quality = UserDefaults.standard.string(forKey: "bar.decor") ?? "auto"
            let decor = quality == "auto" ? "some" : quality
            let showcases = UserDefaults.standard.object(forKey: "bar.showcases") as? Bool ?? true
            let key = "\(p.data.fingerprint.hashValue)|\(p.arrange)|\(decor)|\(showcases)"
            if key != compiledFor {
                compiledFor = key
                compileTask?.cancel()
                let data = p.data, arrange = p.arrange
                compileTask = Task { [weak self] in
                    guard let scene = await RoomCompiler.shared.compile(data, arrange: arrange, decor: decor, showcases: showcases) else {
                        self?.parent.onEvent(.failed("room"))
                        return
                    }
                    guard !Task.isCancelled else { return }
                    let files = Set(scene.placed.flatMap { BottleEntity.artFiles(exprID: $0.exprId, batch: $0.batch) })
                    await BottleKit.prepare(files, maxPixels: 512)
                    guard !Task.isCancelled else { return }
                    await self?.apply(scene)
                }
            } else if let s = roomScene {
                placeBottles(s)
            }
            if let f = p.focus, f.token != lastFocus {
                lastFocus = f.token
                focus(on: f.key)
            }
            frame()
        }

        private func apply(_ s: RoomScene) async {
            let layoutChanged = roomScene.map { $0.width != s.width || $0.secs != s.secs || $0.meshes.count != s.meshes.count } ?? true
            if layoutChanged {
                room?.removeFromParent()
                let r = RoomBuilder.build(s)
                anchor.addChild(r)
                room = r
            }
            if !shownOnce {
                // The first build fills the shelf in slices, so the main
                // thread never stalls for long (the splash stays up until
                // it's done). Slices are long and there's no wait between
                // them: short ones with a pause made the build crawl.
                while !placeBottles(s, budget: 0.05) {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                }
            }
            roomScene = s
            parent.onEvent(.chips(s.secs.map { BarChip(key: $0.key, label: $0.key == "bunker" ? "Bunker" : $0.key == "dead" ? "Dead" : $0.label) }))
            placeBottles(s)
            frame()
            if !shownOnce {
                shownOnce = true
                revealAndRemember()
            }
        }

        /// Lifts the cover once the real bar has drawn a frame or two, then
        /// keeps a fresh picture of it for next time.
        private func revealAndRemember() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                LaunchGate.shared.barReady = true
                guard let self, let cover = self.cover else { return }
                self.cover = nil
                UIView.animate(withDuration: 0.25, animations: { cover.alpha = 0 }, completion: { _ in cover.removeFromSuperview() })
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let view = self?.view, view.window != nil, view.bounds.width > 0 else { return }
                view.snapshot(saveToHDR: false) { image in
                    guard let data = image?.jpegData(compressionQuality: 0.8) else { return }
                    let url = Self.coverURL
                    DispatchQueue.global(qos: .utility).async { try? data.write(to: url, options: .atomic) }
                }
            }
        }

        /// Bottles are native and keyed by what they look like, so a pour
        /// rebuilds one bottle, not the wall.
        /// With a `budget` (seconds), stops after that long and returns false;
        /// calling again picks up where it left off.
        @discardableResult
        private func placeBottles(_ s: RoomScene, budget: CFTimeInterval? = nil) -> Bool {
            let start = CACurrentMediaTime()
            var seen = Set<String>()
            for p in s.placed {
                if let budget, CACurrentMediaTime() - start > budget { return false }
                seen.insert(p.id)
                let b = p.bottleId.flatMap { parent.data.bottleByID[$0] }
                let key = "\(p.exprId)|\(p.batch ?? "")|\(b?.status.rawValue ?? "")|\(Int(((b?.fill ?? 1) * 50).rounded()))|\(p.dead)"
                if let existing = bottles[p.id], existing.key == key {
                    if lifted != p.id, carry?.id != p.id { existing.entity.position = SIMD3(p.x, p.y, 0) }
                    continue
                }
                bottles[p.id]?.entity.removeFromParent()
                var value = b
                if p.dead { value?.status = .empty }
                guard let e = BottleEntity.make(exprID: p.exprId, bottle: value, batch: p.batch) else { continue }
                let holder = Entity()
                holder.name = "slot:\(p.id)"
                holder.addChild(e)
                holder.position = SIMD3(p.x, p.y, 0)
                holder.scale = SIMD3(repeating: s.consts.BOTTLE_SCALE)
                let h = BottleKit.shape(BottleKit.manifest?.expressions[p.exprId]?.shape)?.height ?? 1
                holder.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: [s.consts.SPACING * 0.92 / s.consts.BOTTLE_SCALE, h, 0.5]).offsetBy(translation: [0, h / 2, 0])]))
                holder.addChild(shadow(radius: (BottleKit.shape(BottleKit.manifest?.expressions[p.exprId]?.shape)?.maxR ?? 0.1) * 1.45, fill: b?.fill ?? 1))
                anchor.addChild(holder)
                bottles[p.id] = (holder, key)
            }
            for (id, b) in bottles where !seen.contains(id) {
                b.entity.removeFromParent()
                bottles[id] = nil
            }
            return true
        }

        private static var discTexture: TextureResource?

        /// The soft contact shadow under a bottle (BackBar.jsx Footprints).
        private func shadow(radius: Float, fill: Double) -> Entity {
            if Self.discTexture == nil {
                let size = 64
                let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(white: 0, alpha: 1).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
                ctx.drawRadialGradient(grad, startCenter: CGPoint(x: 32, y: 32), startRadius: 0, endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
                Self.discTexture = ctx.makeImage().flatMap { try? TextureResource.generate(from: $0, options: .init(semantic: .color)) }
            }
            var m = UnlitMaterial()
            m.color = .init(tint: .black)
            if let t = Self.discTexture {
                m.blending = .transparent(opacity: .init(scale: Float(0.75 * (0.22 + 0.33 * min(1, fill))) * 1.6, texture: .init(t)))
            }
            let e = ModelEntity(mesh: .generatePlane(width: radius * 2, depth: radius * 2), materials: [m])
            e.position = SIMD3(0, 0.002, 0)
            return e
        }

        // MARK: Camera rig

        private func frame() {
            guard let view, let s = roomScene else { return }
            let H = Float(max(view.bounds.height, 1)), W = Float(max(view.bounds.width, 1))
            let portrait = W / H < 0.8
            let top = max(portrait ? 0.2 : (H < 760 ? 0.3 : 0.24), (Float(parent.insetTop) + 10) / H)
            let bottom = max(portrait ? 0.05 : 0.06, (Float(parent.insetBottom) + 8) / H)
            let viewH = s.consts.CEIL - s.consts.FLOOR
            let visibleH = viewH / (1 - top - bottom)
            dist = visibleH / (2 * tan(fov * .pi / 360))
            visibleW = visibleH * (W / H)
            let offset = ((top - bottom) * visibleH) / 2
            yLow = s.consts.FLOOR + viewH / 2 + offset
            let edge = s.consts.GAP / 2 + 0.2 / 2 + 0.04
            minX = min(visibleW / 2 - edge, s.width / 2)
            maxX = max(s.width - visibleW / 2 + edge, s.width / 2)
            unit = visibleW / W
            if x == nil { x = minX; target = minX }
            target = max(minX, min(maxX, target))
        }

        private func focus(on key: String) {
            guard let sec = roomScene?.secs.first(where: { $0.key == key }) else { return }
            let w = sec.end - sec.start
            target = max(minX, min(maxX, w > visibleW ? sec.start + visibleW / 2 - 0.1 : sec.start + w / 2))
            vel = 0
        }

        @objc private func tick(_ link: CADisplayLink) {
            let now = link.timestamp
            let dt = Float(lastTime == 0 ? 1 / 60 : min(0.05, now - lastTime))
            lastTime = now
            guard var cx = x else { return }
            let f = min(dt * 60, 3)
            if dragging {
                let rb: (Float) -> Float = { v in v < self.minX ? self.minX - (self.minX - v) * 0.45 : v > self.maxX ? self.maxX + (v - self.maxX) * 0.45 : v }
                let k = 1 - exp(-dt / 0.02)
                cx += (rb(target) - cx) * k
            } else {
                if abs(vel) > 0.0004 {
                    target += vel * f
                    vel *= pow(0.95, f)
                    if target < minX || target > maxX { vel *= pow(0.6, f) }
                } else { vel = 0 }
                if target < minX { target += (minX - target) * 0.18 * f }
                if target > maxX { target += (maxX - target) * 0.18 * f }
                let k: Float = abs(vel) > 0.0004 ? 1 : 1 - pow(0.002, dt)
                cx += (target - cx) * k
            }
            x = cx
            camera.position = SIMD3(cx, yLow + 0.35, dist)
            camera.look(at: SIMD3(cx, yLow - 0.05, 0), from: camera.position, relativeTo: nil)
            keyLight.position.x = cx - 0.6
            if let s = roomScene {
                let here = Self.bayAt(s.secs, cx)
                if here != bay {
                    bay = here
                    if let here { parent.onEvent(.bay(here)) }
                }
            }
            animateLift(now)
        }

        static func bayAt(_ secs: [RoomScene.Section], _ x: Float) -> String? {
            var best: String?
            var d = Float.infinity
            for s in secs {
                let dist = x < s.start ? s.start - x : x > s.end ? x - s.end : 0
                if dist < d { d = dist; best = s.key }
            }
            return best
        }

        // MARK: Gestures

        @objc private func onPan(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            let px = g.location(in: view).x
            let now = CACurrentMediaTime()
            switch g.state {
            case .began:
                dragging = true
                vel = 0
                target = x ?? target
                lastPanX = px
                samples = [(px, now)]
            case .changed:
                target += -Float(px - lastPanX) * unit
                lastPanX = px
                samples.append((px, now))
                while samples.count > 2, now - samples[0].t > 0.1 { samples.removeFirst() }
            default:
                dragging = false
                if let a = samples.first, let b = samples.last, b.t > a.t, now - b.t < 0.08 {
                    let pxPerMs = Float(b.x - a.x) / Float((b.t - a.t) * 1000)
                    vel = max(-0.6, min(0.6, -pxPerMs * 16.7 * unit))
                }
            }
        }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }

        private func slot(at point: CGPoint) -> String? {
            guard let view else { return nil }
            var e: Entity? = view.entity(at: point)
            while let cur = e {
                if cur.name.hasPrefix("slot:") { return String(cur.name.dropFirst(5)) }
                e = cur.parent
            }
            return nil
        }

        @objc private func onTap(_ g: UITapGestureRecognizer) {
            guard abs(vel) < 0.004, let view, let id = slot(at: g.location(in: view)),
                  let p = roomScene?.placed.first(where: { $0.id == id }) else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            lifted = id
            moving.insert(id)
            liftedAt = CACurrentMediaTime()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
                self?.parent.onEvent(.select(p.exprId))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.lifted = nil }
            }
        }

        /// A held bottle (BackBar.jsx `pick`): on a company shelf it lifts and
        /// follows the finger while the others make room; dropped in a new spot it
        /// saves the order, let go where it was and it pours. Elsewhere, holding pours.
        private struct Carry {
            var id: String
            var key: String
            var slots: [SIMD2<Float>]
            var ids: [String]
            var from: Int
            var at: Int
            var moved = false
            var start: CGPoint
        }
        private var carry: Carry?

        @objc private func onHold(_ g: UILongPressGestureRecognizer) {
            guard let view else { return }
            let pt = g.location(in: view)
            switch g.state {
            case .began:
                guard let id = slot(at: pt), let s = roomScene, let p = s.placed.first(where: { $0.id == id }), !p.dead else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                guard let key = p.reorder else {
                    parent.onEvent(.pour(p.exprId))
                    return
                }
                let group = s.placed.filter { $0.reorder == key }
                let ids = group.map(\.id)
                guard let from = ids.firstIndex(of: id) else { return }
                carry = Carry(id: id, key: key, slots: group.map { SIMD2($0.x, $0.y) }, ids: ids, from: from, at: from, start: pt)
                dragging = false
                lifted = nil
            case .changed:
                guard var c = carry, let b = bottles[c.id] else { return }
                if !c.moved && hypot(pt.x - c.start.x, pt.y - c.start.y) < 6 { return }
                c.moved = true
                guard let w = worldPoint(pt, z: 0.55) else { carry = c; return }
                b.entity.position = SIMD3(w.x, w.y + 0.12, 0.55)
                // Rows are further apart than bottles, so height counts for less.
                var best = c.at, d = Float.infinity
                for (i, s) in c.slots.enumerated() {
                    let dist = hypot(s.x - w.x, (s.y - w.y) * 0.45)
                    if dist < d { d = dist; best = i }
                }
                if best != c.at {
                    c.at = best
                    var next = c.ids.filter { $0 != c.id }
                    next.insert(c.id, at: best)
                    c.ids = next
                    UISelectionFeedbackGenerator().selectionChanged()
                    for (i, id) in next.enumerated() where id != c.id {
                        bottles[id]?.entity.position = SIMD3(c.slots[i].x, c.slots[i].y, 0)
                    }
                }
                carry = c
            default:
                guard let c = carry else { return }
                carry = nil
                if c.moved, c.at != c.from, let s = roomScene {
                    for (i, id) in c.ids.enumerated() { bottles[id]?.entity.position = SIMD3(c.slots[i].x, c.slots[i].y, 0) }
                    let exprs = c.ids.compactMap { id in s.placed.first { $0.id == id }?.exprId }
                    parent.onEvent(.reorder(exprs))
                } else {
                    if let s = roomScene, let p = s.placed.first(where: { $0.id == c.id }) {
                        bottles[c.id]?.entity.position = SIMD3(p.x, p.y, 0)
                        if !c.moved { parent.onEvent(.pour(p.exprId)) }
                    }
                }
            }
        }

        /// Where a screen point meets the plane z = `z` in the bar.
        private func worldPoint(_ pt: CGPoint, z: Float) -> SIMD3<Float>? {
            guard let view, let ray = view.ray(through: pt), abs(ray.direction.z) > 1e-4 else { return nil }
            let t = (z - ray.origin.z) / ray.direction.z
            return ray.origin + ray.direction * t
        }

        /// A tapped bottle slides off the shelf toward you and turns once.
        private func animateLift(_ now: CFTimeInterval) {
            for id in moving {
                guard let b = bottles[id], let p = roomScene?.placed.first(where: { $0.id == id }) else { moving.remove(id); continue }
                let up = id == lifted
                let tgt = SIMD3<Float>(p.x, p.y + (up ? 0.18 : 0), up ? 1.2 : 0)
                let cur = b.entity.position
                if simd_distance(cur, tgt) < 0.001 && !up {
                    b.entity.position = tgt
                    b.entity.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
                    moving.remove(id)
                    continue
                }
                b.entity.position = cur + (tgt - cur) * 0.18
                let turn: Float = up ? Float(min(1, (now - liftedAt) / 0.6)) * .pi * 2 : 0
                b.entity.orientation = simd_quatf(angle: turn, axis: [0, 1, 0])
            }
        }
    }
}
