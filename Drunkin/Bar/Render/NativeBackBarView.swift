import RealityKit
import SwiftUI
import UIKit

/// The back bar, drawn natively with RealityKit: the room the web app's code
/// built (RoomCompiler), the bottles from BottleKit, and the web app's camera
/// rig (BackBar.jsx Rig): drag sideways 1:1, flick to glide, rubber-band at
/// the ends, jump to a bay from the chips. Everything heavy is read and sent
/// to the GPU off the main thread, and nothing runs while nothing moves.
struct NativeBackBarView: UIViewRepresentable {
    var data: BarData
    var arrange: String
    var decor: String
    var showcases: Bool
    var quality: String
    var showFPS: Bool
    var insetTop: CGFloat
    var insetBottom: CGFloat
    var focus: BarFocus?
    var onEvent: (BarSceneEvent) -> Void

    static var isAvailable: Bool { BottleKit.isAvailable && RoomCompiler.isAvailable }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ARView {
        let view = StageView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(UIColor(red: 0.043, green: 0.031, blue: 0.024, alpha: 1))
        view.renderOptions.formUnion([.disableMotionBlur, .disableDepthOfField, .disableCameraGrain])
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
        private weak var view: StageView?
        private let anchor = AnchorEntity(world: .zero)
        private let camera = PerspectiveCamera()
        private let keyLight = PointLight()
        private var room: Entity?
        private var roomLook: Int?
        private var roomScene: RoomScene?
        /// The room now standing (RoomCompiler's key for it).
        private var roomKey: String?
        private var slots: [String: RoomScene.Placed] = [:]
        private var bottles: [String: (entity: Entity, key: String)] = [:]
        private var link: CADisplayLink?
        private var lastTime: CFTimeInterval = 0
        private var compileTask: Task<Void, Never>?
        private var asked: Ask?
        private var lastFocus: Int?
        private var watchers: [NSObjectProtocol] = []
        private let tapFeel = UIImpactFeedbackGenerator(style: .light)
        private let holdFeel = UIImpactFeedbackGenerator(style: .medium)
        private let moveFeel = UISelectionFeedbackGenerator()
        /// The bar as it last looked, shown over the view until the real one
        /// has been built, so opening the app never shows an empty room.
        private var cover: UIImageView?
        private var shownOnce = false
        private static var coverURL: URL { RoomCompiler.cacheDir.appendingPathComponent("bar-cover.jpg") }

        /// What the bar was last asked to show; drawing it again is only worth it when this changes.
        private struct Ask: Equatable {
            var revision: Int
            var arrange: String
            var decor: String
            var showcases: Bool
        }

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
        /// Bottles on their way somewhere; each eases to its place and is done.
        private var moving = Set<String>()

        private let fov: Float = 38
        private var minX: Float = 0
        private var maxX: Float = 0
        private var yLow: Float = 0
        private var dist: Float = 9
        private var unit: Float = 0.01
        private var visibleW: Float = 4

        init(_ parent: NativeBackBarView) { self.parent = parent }

        func attach(_ view: StageView) {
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
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            view.addGestureRecognizer(pan)
            let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
            view.addGestureRecognizer(tap)
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(onHold(_:)))
            hold.minimumPressDuration = 0.5
            view.addGestureRecognizer(hold)

            let link = CADisplayLink(target: LinkTarget { [weak self] in self?.tick($0) }, selector: #selector(LinkTarget.fire(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            self.link = link

            // Covered by a page or another tab, the bar leaves the window: it
            // stops drawing until the moment it starts sliding back into view.
            view.onWindow = { [weak self] on in
                guard let self else { return }
                self.anchor.isEnabled = on
                if on { self.lifted = nil; self.setSharpness(); self.wake() } else { self.rest() }
            }
            view.onResize = { [weak self] in self?.frame() }
            let center = NotificationCenter.default
            for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
                watchers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.setSharpness() }
                })
            }
            watchers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { BottleKit.purge() }
            })
        }

        func stop() {
            link?.invalidate()
            link = nil
            compileTask?.cancel()
            watchers.forEach { NotificationCenter.default.removeObserver($0) }
            watchers = []
        }

        /// The clock only runs while something moves; the rest of the time the
        /// bar costs no work at all.
        private func wake() {
            guard let link, link.isPaused, anchor.isEnabled else { return }
            lastTime = 0
            link.isPaused = false
        }

        private func rest() { link?.isPaused = true }

        /// How many pixels the bar is drawn with. Auto is every one the screen
        /// has, easing off when the phone is hot or saving power.
        private func setSharpness() {
            guard let view else { return }
            let full = view.traitCollection.displayScale > 0 ? view.traitCollection.displayScale : 3
            let info = ProcessInfo.processInfo
            let strained = info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical
            let scale: CGFloat
            switch parent.quality {
            case "high": scale = full
            case "medium": scale = min(full, 2)
            case "low": scale = min(full, 1.5)
            default: scale = strained ? min(full, 2) : full
            }
            if view.contentScaleFactor != scale { view.contentScaleFactor = scale }
        }

        // MARK: Data

        func update(_ p: NativeBackBarView) {
            parent = p
            setSharpness()
            if let view, view.debugOptions.contains(.showStatistics) != p.showFPS {
                if p.showFPS { view.debugOptions.insert(.showStatistics) } else { view.debugOptions.remove(.showStatistics) }
            }
            let ask = Ask(revision: p.data.revision, arrange: p.arrange, decor: p.decor == "auto" ? "some" : p.decor, showcases: p.showcases)
            if ask != asked {
                let rearranged = asked != nil && (asked?.arrange != ask.arrange || asked?.decor != ask.decor || asked?.showcases != ask.showcases)
                asked = ask
                build(ask, data: p.data, fade: rearranged)
            }
            if let f = p.focus, f.token != lastFocus {
                lastFocus = f.token
                focus(on: f.key)
            }
            frame()
        }

        private func build(_ ask: Ask, data: BarData, fade: Bool) {
            compileTask?.cancel()
            compileTask = Task { [weak self] in
                // A pour shows at once on the bottle it came out of; whether
                // the shelf itself has to change is worked out after.
                if let s = self?.roomScene {
                    await BottleKit.prepare(Self.needs(s, data), maxPixels: 512)
                    guard !Task.isCancelled else { return }
                    await self?.placeBottles(s, final: false)
                }
                guard !Task.isCancelled else { return }
                let out = await RoomCompiler.shared.compile(data, arrange: ask.arrange, decor: ask.decor, showcases: ask.showcases, have: self?.roomKey)
                guard !Task.isCancelled else { return }
                switch out {
                case .same:
                    return
                case .failed:
                    // With a room already up, an older layout beats none.
                    if self?.roomScene == nil { self?.parent.onEvent(.failed("room")) }
                case .built(let scene, let key):
                    async let room = RoomBuilder.prepare(scene)
                    async let art: Void = BottleKit.prepare(Self.needs(scene, data), maxPixels: 512)
                    let ready = await room
                    await art
                    guard !Task.isCancelled else { return }
                    await self?.apply(scene, ready, key: key, fade: fade)
                }
            }
        }

        private static func needs(_ s: RoomScene, _ data: BarData) -> Set<BottleKit.Need> {
            Set(s.placed.map { p in
                let b = p.bottleId.flatMap { data.bottleByID[$0] }
                return BottleKit.Need(exprID: p.exprId, batch: p.batch, fill: p.dead ? 0 : BottleEntity.drawnFill(b))
            })
        }

        private func apply(_ scene: RoomScene, _ ready: RoomBuilder.Prepared, key: String, fade: Bool) async {
            // Another arrangement: the old one fades out over the new, rather
            // than bottles jumping about.
            var old: UIView?
            if fade, shownOnce, let view, let snap = view.snapshotView(afterScreenUpdates: false) {
                snap.frame = view.bounds
                view.addSubview(snap)
                old = snap
            }
            defer {
                if let old {
                    UIView.animate(withDuration: 0.3, delay: 0.06, options: [.allowUserInteraction, .curveEaseOut], animations: { old.alpha = 0 }, completion: { _ in old.removeFromSuperview() })
                }
            }
            var s = scene
            s.dropPayload()
            carry = nil
            if roomLook != s.look {
                let r = RoomBuilder.build(s, ready)
                room?.removeFromParent()
                anchor.addChild(r)
                room = r
                roomLook = s.look
            }
            roomScene = s
            slots = Dictionary(s.placed.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            await placeBottles(s, final: true)
            guard !Task.isCancelled else { return }
            roomKey = key
            parent.onEvent(.chips(s.secs.map { BarChip(key: $0.key, label: $0.key == "bunker" ? "Bunker" : $0.key == "dead" ? "Dead" : $0.label) }))
            bay = nil
            frame()
            wake()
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
                // Only as the app opens: at the first bay, nothing lifted.
                guard let self, let view = self.view, view.window != nil, view.bounds.width > 0,
                      let x = self.x, abs(x - self.minX) < 0.01, self.moving.isEmpty else { return }
                view.snapshot(saveToHDR: false) { image in
                    guard let image else { return }
                    let url = Self.coverURL
                    DispatchQueue.global(qos: .utility).async { try? image.jpegData(compressionQuality: 0.8)?.write(to: url, options: .atomic) }
                }
            }
        }

        /// Bottles are native and keyed by what they look like, so a pour
        /// rebuilds one bottle, not the wall. Done in slices, letting touches
        /// and frames through between them. Not `final`: the bar has changed
        /// but its room hasn't been worked out yet, so bottles that are gone
        /// wait for that.
        private func placeBottles(_ s: RoomScene, final: Bool) async {
            var start = CACurrentMediaTime()
            var seen = Set<String>()
            for p in s.placed {
                if CACurrentMediaTime() - start > 0.02 {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    start = CACurrentMediaTime()
                }
                seen.insert(p.id)
                let b = p.bottleId.flatMap { parent.data.bottleByID[$0] }
                if !final, p.bottleId != nil, b == nil || (b?.status == .empty) != p.dead { continue }
                let step = Int((BottleEntity.drawnFill(b) * 50).rounded())
                let key = "\(p.exprId)|\(p.batch ?? "")|\(b?.status.rawValue ?? "")|\(step)|\(p.dead)|\(BottleKit.version(p.exprId))"
                if let existing = bottles[p.id], existing.key == key {
                    if lifted != p.id, carry == nil { settle(p.id) }
                    continue
                }
                var value = b
                if p.dead { value?.status = .empty }
                guard let e = BottleEntity.make(exprID: p.exprId, bottle: value, batch: p.batch) else { continue }
                let shape = BottleKit.shape(BottleKit.manifest?.expressions[p.exprId]?.shape)
                let holder = Entity()
                holder.name = "slot:\(p.id)"
                holder.addChild(e)
                holder.position = bottles[p.id]?.entity.position ?? SIMD3(p.x, p.y, 0)
                holder.scale = SIMD3(repeating: s.consts.BOTTLE_SCALE)
                let h = shape?.height ?? 1
                holder.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: [s.consts.SPACING * 0.92 / s.consts.BOTTLE_SCALE, h, 0.5]).offsetBy(translation: [0, h / 2, 0])]))
                holder.addChild(shadow(radius: (shape?.maxR ?? 0.1) * 1.45, fill: b?.fill ?? 1))
                bottles[p.id]?.entity.removeFromParent()
                anchor.addChild(holder)
                bottles[p.id] = (holder, key)
                if lifted != p.id, carry == nil { settle(p.id) }
            }
            guard final else { return }
            for (id, b) in bottles where !seen.contains(id) {
                b.entity.removeFromParent()
                bottles[id] = nil
                moving.remove(id)
            }
        }

        /// Sends a bottle back to its own place on the shelf.
        private func settle(_ id: String) {
            guard let b = bottles[id], let p = slots[id] else { return }
            if simd_distance(b.entity.position, SIMD3(p.x, p.y, 0)) > 0.0005 {
                moving.insert(id)
                wake()
            }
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
            guard let view, let s = roomScene, view.bounds.width > 0 else { return }
            let H = Float(max(view.bounds.height, 1)), W = Float(max(view.bounds.width, 1))
            let portrait = W / H < 0.8
            let top = max(portrait ? 0.2 : (H < 760 ? 0.3 : 0.24), (Float(parent.insetTop) + 10) / H)
            let bottom = max(portrait ? 0.05 : 0.06, (Float(parent.insetBottom) + 8) / H)
            let viewH = s.consts.CEIL - s.consts.FLOOR
            let visibleH = viewH / max(0.2, 1 - top - bottom)
            let was = (minX, maxX, yLow, dist)
            dist = visibleH / (2 * tan(fov * .pi / 360))
            visibleW = visibleH * (W / H)
            let offset = ((top - bottom) * visibleH) / 2
            yLow = s.consts.FLOOR + viewH / 2 + offset
            let edge = s.consts.GAP / 2 + 0.2 / 2 + 0.04
            minX = min(visibleW / 2 - edge, s.width / 2)
            maxX = max(s.width - visibleW / 2 + edge, s.width / 2)
            unit = visibleW / W
            if x == nil { x = minX; target = minX }
            if !dragging { target = max(minX, min(maxX, target)) }
            if was != (minX, maxX, yLow, dist) {
                aim()
                wake()
            }
        }

        private func focus(on key: String) {
            guard let sec = roomScene?.secs.first(where: { $0.key == key }) else { return }
            let w = sec.end - sec.start
            target = max(minX, min(maxX, w > visibleW ? sec.start + visibleW / 2 - 0.1 : sec.start + w / 2))
            vel = 0
            wake()
        }

        private func aim() {
            guard let x else { return }
            camera.look(at: SIMD3(x, yLow - 0.05, 0), from: SIMD3(x, yLow + 0.35, dist), relativeTo: nil)
            keyLight.position.x = x - 0.6
        }

        private func tick(_ link: CADisplayLink) {
            let now = link.timestamp
            let dt = Float(lastTime == 0 ? 1 / 60 : min(0.05, now - lastTime))
            lastTime = now
            guard var cx = x else { rest(); return }
            let f = min(dt * 60, 3)
            if dragging {
                let k = 1 - exp(-dt / 0.02)
                cx += (rubber(target) - cx) * k
            } else {
                scrollWithCarry(dt)
                if abs(vel) > 0.0004 {
                    target += vel * f
                    vel *= pow(0.95, f)
                    if target < minX || target > maxX { vel *= pow(0.6, f) }
                } else { vel = 0 }
                let back = 1 - pow(0.82, f)
                if target < minX { target += (minX - target) * back }
                if target > maxX { target += (maxX - target) * back }
                let k: Float = vel != 0 ? 1 : 1 - pow(0.002, dt)
                cx += (target - cx) * k
                if vel == 0, abs(target - cx) < 0.0004 { cx = target }
            }
            x = cx
            aim()
            if let s = roomScene {
                let here = Self.bayAt(s.secs, cx)
                if here != bay {
                    bay = here
                    if let here { parent.onEvent(.bay(here)) }
                }
            }
            easeBottles(now, dt)
            let inside = target >= minX - 0.0005 && target <= maxX + 0.0005
            if !dragging, vel == 0, cx == target, inside, moving.isEmpty, carry == nil { rest() }
        }

        /// Pulled past either end, the shelf gives less and less.
        private func rubber(_ v: Float) -> Float {
            v < minX ? minX - (minX - v) * 0.45 : v > maxX ? maxX + (v - maxX) * 0.45 : v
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
                wake()
            case .changed:
                target += -Float(px - lastPanX) * unit
                lastPanX = px
                samples.append((px, now))
                while samples.count > 2, now - samples[0].t > 0.1 { samples.removeFirst() }
            default:
                guard dragging else { return }
                dragging = false
                // From where the shelf is drawn: past an end that's not where the finger would have it.
                target = rubber(target)
                if g.state == .ended, let a = samples.first, let b = samples.last, b.t > a.t, now - b.t < 0.08 {
                    let pxPerMs = Float(b.x - a.x) / Float((b.t - a.t) * 1000)
                    vel = max(-0.6, min(0.6, -pxPerMs * 16.7 * unit))
                }
                wake()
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
            // A tap on a gliding shelf stops it, as in any list.
            if abs(vel) >= 0.004 {
                vel = 0
                target = x ?? target
                return
            }
            // One bottle at a time: a second tap mustn't open two pages.
            guard lifted == nil, let view, let id = slot(at: g.location(in: view)), let p = slots[id] else { return }
            tapFeel.impactOccurred()
            lifted = id
            moving.insert(id)
            liftedAt = CACurrentMediaTime()
            wake()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.parent.onEvent(.select(p.exprId))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.lifted == id else { return }
                self.lifted = nil
                self.wake()
            }
        }

        /// A held bottle (BackBar.jsx `pick`): on a company shelf it lifts and
        /// follows the finger while the others make room; dropped in a new spot it
        /// saves the order, let go where it was and it pours. Elsewhere, holding pours.
        private struct Carry {
            var id: String
            var spots: [SIMD2<Float>]
            var ids: [String]
            var from: Int
            var at: Int
            var moved = false
            var start: CGPoint
            var finger: CGPoint
        }
        private var carry: Carry?

        @objc private func onHold(_ g: UILongPressGestureRecognizer) {
            guard let view else { return }
            let pt = g.location(in: view)
            switch g.state {
            case .began:
                guard lifted == nil, let id = slot(at: pt), let s = roomScene, let p = slots[id], !p.dead else { return }
                holdFeel.impactOccurred()
                vel = 0
                target = x ?? target
                guard let key = p.reorder else {
                    parent.onEvent(.pour(p.exprId))
                    return
                }
                let group = s.placed.filter { $0.reorder == key }
                let ids = group.map(\.id)
                guard let from = ids.firstIndex(of: id) else { return }
                carry = Carry(id: id, spots: group.map { SIMD2($0.x, $0.y) }, ids: ids, from: from, at: from, start: pt, finger: pt)
                moveFeel.prepare()
                moving.insert(id)
                wake()
            case .changed:
                guard var c = carry else { return }
                c.finger = pt
                if !c.moved, hypot(pt.x - c.start.x, pt.y - c.start.y) >= 6 { c.moved = true }
                carry = c
                followFinger()
            default:
                guard let c = carry else { return }
                carry = nil
                if g.state == .ended, c.moved, c.at != c.from {
                    // Each bottle's place is now the one it was moved to; the
                    // saved order brings the room round to the same thing.
                    for (i, id) in c.ids.enumerated() {
                        slots[id]?.x = c.spots[i].x
                        slots[id]?.y = c.spots[i].y
                    }
                    let exprs = c.ids.compactMap { slots[$0]?.exprId }
                    parent.onEvent(.reorder(exprs))
                } else if g.state == .ended, !c.moved, let p = slots[c.id] {
                    parent.onEvent(.pour(p.exprId))
                }
                moving.formUnion(c.ids)
                wake()
            }
        }

        /// Makes room for the held bottle at the spot nearest the finger.
        private func followFinger() {
            guard var c = carry, c.moved, let w = worldPoint(c.finger, z: 0.55) else { return }
            // Rows are further apart than bottles, so height counts for less.
            var best = c.at, d = Float.infinity
            for (i, s) in c.spots.enumerated() {
                let dist = hypot(s.x - w.x, (s.y - w.y) * 0.45)
                if dist < d { d = dist; best = i }
            }
            guard best != c.at else { return }
            c.at = best
            var next = c.ids.filter { $0 != c.id }
            next.insert(c.id, at: best)
            c.ids = next
            carry = c
            moveFeel.selectionChanged()
            moving.formUnion(next)
        }

        /// A shelf can be wider than the screen: holding a bottle near an edge moves along it.
        private func scrollWithCarry(_ dt: Float) {
            guard let c = carry, c.moved, let view else { return }
            let zone: CGFloat = 48
            let pull: CGFloat = c.finger.x < zone ? -(zone - c.finger.x) / zone : c.finger.x > view.bounds.width - zone ? (c.finger.x - view.bounds.width + zone) / zone : 0
            guard pull != 0 else { return }
            target = max(minX, min(maxX, target + Float(max(-1, min(1, pull))) * 3 * dt))
            followFinger()
        }

        /// Where a screen point meets the plane z = `z` in the bar.
        private func worldPoint(_ pt: CGPoint, z: Float) -> SIMD3<Float>? {
            guard let view, let ray = view.ray(through: pt), abs(ray.direction.z) > 1e-4 else { return nil }
            let t = (z - ray.origin.z) / ray.direction.z
            return ray.origin + ray.direction * t
        }

        /// Moves every bottle that isn't in its place a step nearer to it, at
        /// the same pace whatever the screen's frame rate: a tapped one slides
        /// off the shelf toward you and turns once, a held one follows the
        /// finger, its neighbours slide along to make room.
        private func easeBottles(_ now: CFTimeInterval, _ dt: Float) {
            guard !moving.isEmpty else { return }
            let k = 1 - pow(Float(0.0008), dt)
            let held = carry
            let finger = held.flatMap { $0.moved ? worldPoint($0.finger, z: 0.55) : nil }
            for id in moving {
                guard let b = bottles[id], let p = slots[id] else { moving.remove(id); continue }
                var goal = SIMD3<Float>(p.x, p.y, 0)
                var pace = k
                if let held, let i = held.ids.firstIndex(of: id) {
                    if id == held.id {
                        goal = finger.map { SIMD3($0.x, $0.y + 0.12, 0.55) } ?? SIMD3(p.x, p.y + 0.12, 0.4)
                        pace = 1 - pow(Float(0.0000001), dt)
                    } else {
                        goal = SIMD3(held.spots[i].x, held.spots[i].y, 0)
                    }
                } else if id == lifted {
                    goal = SIMD3(p.x, p.y + 0.18, 1.2)
                }
                let at = b.entity.position
                let up = id == lifted || id == held?.id
                let turn: Float = id == lifted ? Float(min(1, (now - liftedAt) / 0.6)) * .pi * 2 : 0
                b.entity.orientation = simd_quatf(angle: turn, axis: [0, 1, 0])
                if !up, simd_distance(at, goal) < 0.001 {
                    b.entity.position = goal
                    if held == nil { moving.remove(id) }
                } else {
                    b.entity.position = at + (goal - at) * pace
                }
            }
        }
    }
}

/// An ARView that says when it comes on and off screen and when its size changes.
final class StageView: ARView {
    var onWindow: ((Bool) -> Void)?
    var onResize: (() -> Void)?
    private var size = CGSize.zero

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindow?(window != nil)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != size else { return }
        size = bounds.size
        onResize?()
    }
}

/// A display link holds on to its target; this lets go of whoever is behind it.
final class LinkTarget: NSObject {
    private let run: @MainActor (CADisplayLink) -> Void
    init(_ run: @escaping @MainActor (CADisplayLink) -> Void) { self.run = run }
    @objc func fire(_ link: CADisplayLink) { MainActor.assumeIsolated { run(link) } }
}
