import CoreGraphics
import Drawing3DKernel
import Foundation
import simd

/// `scene3d` as the painter reads it.
public struct StageSpec: Sendable, Equatable {
    public var id: String
    public var rect: CGRect
    public var camera: RecipeValue?
    public var card: CGRect?
    public var canvas: CGSize
    public var ink: String
    public var look: String?

    public init(id: String, rect: CGRect, camera: RecipeValue? = nil, card: CGRect? = nil, canvas: CGSize,
                ink: String = "#FFFFFF", look: String? = nil) {
        self.id = id
        self.rect = rect
        self.camera = camera
        self.card = card
        self.canvas = canvas
        self.ink = ink
        self.look = look
    }
}

/// Frame-driver decision.
public struct FrameDecision: Equatable {
    public var preferredRate: Double
    public var shouldDraw: Bool
}

/// Everything one frame hands the renderer and the words painter.
public struct StageFrameOutput {
    public var items: [DrawItem]
    public var capsules: [StageCapsule]
    public var words: [LabelWords]
}

/// Time comes in through `now`, ticks through `tickProvider`, so it can be driven in a test.
///
/// The scene's size is the object rectangle: the scene is built with `{x, y, w, h}`, and aspect and silhouette agree
/// with the rectangle the object is folded into, extents offset by the object rectangle's origin.
public final class FigureStageModel {
    public let identifier: String
    public let rects: StageRects
    public let scene: FigureScene
    public let ink: String
    public let inkRGBA: SIMD4<Float>
    public let haloRGBA: SIMD4<Float>
    public let look: StageLookKind
    public let knobs: StageKnobs
    public var now: () -> Double
    /// (stage id, [(tick id, seconds since it started)], dt) → flat 14-number records.
    public var tickProvider: ((String, [(String, Double)], Double) -> [Float]?)?
    public var onInteractiveRectChange: ((CGRect?) -> Void)?
    public var onPartClicked: ((StageClick) -> Void)?
    public private(set) var placement: CGAffineTransform = .identity

    public private(set) var labels: [StageLabel] = []
    public private(set) var ticks: [String: Double] = [:]
    public private(set) var lastTickTime: Double?
    public private(set) var heldStillSince: Double?
    public private(set) var turnRestartedAt = -Double.infinity
    public private(set) var hasBegunRestingSwing = false
    public private(set) var viewYaw: Double
    public private(set) var labelsAreGliding = false
    public private(set) var lastFrameTimestamp: Double = 0
    public private(set) var simulatedTime: Double?
    public private(set) var interactiveRect: CGRect?
    public private(set) var pressPoint: CGPoint?
    public private(set) var lastDragPoint: CGPoint?
    public private(set) var dragTravel: CGFloat = 0
    public private(set) var isDragging = false
    public private(set) var userTookControl = false
    public private(set) var lastHandTime = -Double.infinity
    public private(set) var relayoutAfterTurn = false
    public private(set) var viewExtent: CGRect?
    private var lastBoxEaseTime: Double?
    private let restYaw: Double
    private let measure: LabelMeasuring

    public init(spec: StageSpec, measure: LabelMeasuring, knobs: StageKnobs = StageKnobs(environment: [:]), now: @escaping () -> Double) {
        identifier = spec.id
        rects = StageRects(rect: spec.rect, card: spec.card, canvas: spec.canvas)
        scene = FigureScene(id: spec.id, size: rects.objectRect.size, camera: SceneCamera(value: spec.camera), knobs: knobs)
        ink = spec.ink
        inkRGBA = StageColor.parse(spec.ink) ?? SIMD4(1, 1, 1, 1)
        haloRGBA = LabelLayout.halo(ink: spec.ink)
        look = spec.look == "studio" ? .studio : .illustrated
        self.knobs = knobs
        self.now = now
        self.measure = measure
        restYaw = knobs.restYawDegrees * Double.pi / 180
        viewYaw = restYaw
        scene.setRestingYaw(restYaw)
    }

    // MARK: Elements

    @discardableResult
    public func addPart(_ spec: PartSpec, start: Double, duration: Double, meshes: StageMeshProviding) -> Bool {
        if simulatedTime == nil { simulatedTime = now() }
        return scene.addPart(spec, start: start, duration: duration, meshes: meshes)
    }

    public func removePart(id: String) { scene.removePart(id: id) }

    public func addLabel(_ spec: LabelSpec, start: Double, duration: Double) {
        labels.removeAll { old in
            if old.spec.id == spec.id { return true }
            if let follow = spec.follow, old.spec.follow == follow { return true }
            if let a = spec.point, let b = old.spec.point, distance(a, b) < 0.02 { return true }
            return false
        }
        labels.append(StageLabel(spec: spec, start: start, duration: duration, measure: measure))
    }

    public func removeLabel(id: String) { labels.removeAll { $0.spec.id == id } }
    public func addMotion(_ op: MotionOp, start: Double) { scene.addMotion(op, start: start) }
    public func addTick(id: String, start: Double) { ticks[id] = start }

    public func removeTick(id: String) {
        ticks[id] = nil
        if ticks.isEmpty { scene.clearTickState() }
    }

    /// `distance` is not a `CameraOp` field because `view()` never sends it.
    public func applyCamera(_ op: CameraOp, start: Double) {
        scene.applyCameraSettings(op)
        if let turn = op.turn {
            viewYaw = restYaw + turn * Double.pi / 180
            scene.setRestingYaw(viewYaw)
            scene.beginFrontSwing(start: start, yaw: viewYaw, speed: 1.4, minDuration: 0.6, maxDuration: 2.0)
        }
        if let spin = op.spin, spin != 0 {
            heldStillSince = nil
            turnRestartedAt = start
            hasBegunRestingSwing = false
        }
    }

    /// Later follow-ups hold as before.
    public static let clickAnswerWindow: Double = 30
    public private(set) var partClickedAt: Double?

    /// A follow-up added a program.
    public func holdStill() {
        let t = now()
        if let clicked = partClickedAt {
            partClickedAt = nil
            if t - clicked < Self.clickAnswerWindow { return }
        }
        guard heldStillSince == nil else { return }
        heldStillSince = t
        if !userTookControl && scene.camera.spin != 0 {
            scene.beginFrontSwing(start: t, yaw: viewYaw, speed: 1.6, minDuration: 0.35, maxDuration: 1.0)
        }
    }

    // MARK: Frame driver

    public var buildEnd: Double {
        let parts = scene.nodes.values.map { $0.growStart + $0.growDuration }.max() ?? -Double.infinity
        let words = labels.map { $0.start + $0.duration }.max() ?? -Double.infinity
        return max(parts, words)
    }

    public func isBuilding(at t: Double) -> Bool { t < buildEnd + 0.3 }

    public func isInteracting(at t: Double) -> Bool {
        isDragging || relayoutAfterTurn || labelsAreGliding || t < lastHandTime + 1.2 || !scene.highlightStarts.isEmpty
    }

    public func frameRate(at t: Double) -> Double {
        isBuilding(at: t) || isInteracting(at: t) ? 60 : knobs.turnFramesPerSecond
    }

    /// Skip test and the long-gap catch-up. Call once per link fire.
    public func acceptFrame(timestamp: Double, now t: Double) -> FrameDecision {
        let rate = frameRate(at: t)
        let gap = timestamp - lastFrameTimestamp
        guard gap >= 1 / rate - 0.002 else { return FrameDecision(preferredRate: rate, shouldDraw: false) }
        if lastFrameTimestamp > 0 && gap > 1, let simulated = simulatedTime, t - simulated > 1 {
            simulatedTime = t - 1
        }
        lastFrameTimestamp = timestamp
        return FrameDecision(preferredRate: rate, shouldDraw: true)
    }

    public func shouldPause(at t: Double) -> Bool {
        !isBuilding(at: t) && !isInteracting(at: t) && scene.isAtRest(at: t) && ticks.isEmpty && t > buildEnd + 0.5
    }

    // MARK: Ticks

    func runTicks(at t: Double) {
        guard !ticks.isEmpty, let provider = tickProvider else { return }
        let entries = ticks.filter { $0.value <= t }.map { ($0.key, t - $0.value) }.sorted { $0.0 < $1.0 }
        let dt = min(0.1, max(1.0 / 120, t - (lastTickTime ?? t - 1.0 / 60)))
        lastTickTime = t
        if let flat = provider(identifier, entries, dt) { scene.applyTickRecords(flat) }
    }

    // MARK: Turn

    func spinScale(at t: Double) -> Double {
        if userTookControl { return 0 }
        if knobs.keepTurning { return 1 }
        if heldStillSince != nil { return 0 }
        let idle = t - max(buildEnd, turnRestartedAt) - 20
        if idle > 0 {
            if !hasBegunRestingSwing {
                hasBegunRestingSwing = true
                if scene.camera.spin != 0 {
                    scene.beginFrontSwing(start: t, yaw: viewYaw, speed: 0.6, minDuration: 2.5, maxDuration: 6)
                }
            }
            return 0
        }
        hasBegunRestingSwing = false
        return 1
    }

    func turnScene(to t: Double) {
        func step(_ time: Double) {
            scene.spinScale = spinScale(at: time)
            scene.update(to: time)
        }
        if var simulated = simulatedTime, t > simulated {
            let dt = 1.0 / 60
            while t - simulated > dt {
                simulated += dt
                step(simulated)
            }
            simulatedTime = t
            step(t)
        } else {
            step(t)
        }
    }

    // MARK: One frame

    /// The extent labels avoid, in canvas units.
    public func avoidedExtent() -> CGRect? {
        let extent = viewExtent ?? scene.settledExtent ?? scene.currentViewExtent()
        return extent?.offsetBy(dx: rects.objectRect.minX, dy: rects.objectRect.minY)
    }

    /// `px` is drawable width / outerRect width. Ticks, the turn, the settle, label layout, box ease, then interactive rect.
    public func frame(now t: Double, px: CGFloat) -> StageFrameOutput {
        runTicks(at: t)
        turnScene(to: t)
        let items = scene.drawItems()

        if relayoutAfterTurn && !isDragging && abs(scene.dragThetaDelta) < 0.03 && abs(scene.dragPhiDelta) < 0.03 {
            relayoutAfterTurn = false
            viewExtent = scene.currentViewExtent()
            for label in labels { label.slot = nil }
        }

        var capsules: [StageCapsule] = []
        var words: [LabelWords] = []
        if !labels.isEmpty, let extent = avoidedExtent() {
            for label in labels {
                if let world = scene.anchor(follow: label.spec.follow, point: label.spec.point) {
                    let p = scene.projectLive(world)
                    label.dot = CGPoint(x: p.x + rects.objectRect.minX, y: p.y + rects.objectRect.minY)
                }
            }
            LabelLayout.layOut(labels: labels, extent: extent, labelArea: rects.labelArea)
            labelsAreGliding = LabelLayout.easeBoxes(labels: labels, now: t, lastEase: lastBoxEaseTime)
            lastBoxEaseTime = t
            for label in labels where t >= label.start {
                capsules += LabelLayout.capsules(label: label, now: t, origin: rects.outerRect.origin, px: px, ink: inkRGBA, halo: haloRGBA)
                if let w = LabelLayout.words(label: label, ink: inkRGBA) { words.append(w) }
            }
        } else {
            labelsAreGliding = false
        }
        updateInteractiveRect(at: t)
        return StageFrameOutput(items: items, capsules: capsules, words: words)
    }

    // MARK: Interactive rect

    func computeInteractiveRect(at t: Double) -> CGRect {
        guard t >= buildEnd + 0.3 else { return rects.rect.insetBy(dx: -10, dy: -10) }
        var out = avoidedExtent() ?? rects.rect
        for label in labels {
            if let box = label.shownBox { out = out.union(box) }
        }
        return out.insetBy(dx: -10, dy: -10)
    }

    /// On a change, the interactive rect goes out again through the new placement.
    public func setPlacement(_ transform: CGAffineTransform, at t: Double) {
        guard transform != placement else { return }
        placement = transform
        updateInteractiveRect(at: t)
    }

    func updateInteractiveRect(at t: Double) {
        let next = computeInteractiveRect(at: t).applying(placement)
        if let old = interactiveRect,
           abs(old.minX - next.minX) < 1, abs(old.minY - next.minY) < 1, abs(old.width - next.width) < 1, abs(old.height - next.height) < 1 {
            return
        }
        interactiveRect = next
        onInteractiveRectChange?(next)
    }

    // MARK: Pointer

    public func pointerDown(at p: CGPoint) {
        pressPoint = p
        lastDragPoint = p
        dragTravel = 0
    }

    public func pointerDragged(to p: CGPoint) {
        guard let last = lastDragPoint else { return }
        let dx = p.x - last.x, dy = p.y - last.y
        lastDragPoint = p
        dragTravel += hypot(dx, dy)
        if dragTravel > 3 {
            isDragging = true
            userTookControl = true
            scene.isUserDragging = true
        }
        if isDragging {
            let h = max(1, scene.size.height)
            scene.dragThetaDelta -= 2 * Double.pi * Double(dx / h)
            scene.dragPhiDelta -= 2 * Double.pi * Double(dy / h)
            lastHandTime = now()
        }
    }

    /// `pick` answers for the point alone, as a test's fake does. Live clicks use `pickEach`.
    public func pointerUp(at p: CGPoint, pick: (CGPoint, [CGPoint]) -> String?) {
        pointerUp(at: p, pickEach: { points in [pick(points[0], Array(points.dropFirst()))] })
    }

    /// `pickEach` is the GPU pick: one part or nil for each point, the click first, then the label dots, in canvas units.
    public func pointerUp(at p: CGPoint, pickEach: ([CGPoint]) -> [String?]) {
        defer { pressPoint = nil; lastDragPoint = nil }
        if isDragging {
            isDragging = false
            scene.isUserDragging = false
            lastHandTime = now()
            relayoutAfterTurn = true
            return
        }
        guard let click = hitTest(at: p, pickEach: pickEach) else { return }
        if let id = click.partID { scene.highlight(partID: id, at: now()) }
        partClickedAt = now()
        onPartClicked?(click)
    }

    func hitTest(at placed: CGPoint, pick: (CGPoint, [CGPoint]) -> String?) -> StageClick? {
        hitTest(at: placed, pickEach: { points in [pick(points[0], Array(points.dropFirst()))] })
    }

    func hitTest(at placed: CGPoint, pickEach: ([CGPoint]) -> [String?]) -> StageClick? {
        // Labels and the object rect stay in built coordinates; the handle reports where the figure now is.
        let p = placed.applying(placement.inverted())
        for label in labels {
            guard let box = label.shownBox else { continue }
            if box.insetBy(dx: -4, dy: -4).contains(p) || hypot(p.x - label.dot.x, p.y - label.dot.y) <= 9 {
                let node = label.spec.follow.flatMap { scene.nodes[$0] }
                return StageClick(name: label.spec.text, partID: node?.id, isLabelled: true)
            }
        }
        guard rects.objectRect.contains(p) else { return nil }
        let placedLabels = labels.filter { $0.shownBox != nil }
        let hits = pickEach([p] + placedLabels.map(\.dot))
        guard let id = hits.first ?? nil else { return nil }
        // After the pick: the nearest label whose dot picked this part or that belongs to it, else the nearest under 40
        // units.
        let reach = { (label: StageLabel) in hypot(label.dot.x - p.x, label.dot.y - p.y) }
        let own = placedLabels.enumerated().filter { index, label in
            (index + 1 < hits.count && hits[index + 1] == id) || label.spec.follow == id
        }.map(\.element)
        let named = own.min { reach($0) < reach($1) } ?? placedLabels.filter { reach($0) < 40 }.min { reach($0) < reach($1) }
        if let named { return StageClick(name: named.spec.text, partID: id, isLabelled: true) }
        return StageClick(name: PartNaming.name(of: scene.nodes[id]), partID: id, isLabelled: false)
    }

    // MARK: Pen waypoints.: the late resolver of the pen stroke the painter makes for each `part3d` and

    /// One point, the part's spot through the settled camera, plus the object rect's origin.
    public func penWaypoints(forPart id: String) -> [CGPoint] {
        guard let node = scene.nodes[id] else { return [] }
        let p = scene.projectSettled(Self.penSpot(node))
        return [CGPoint(x: p.x + rects.objectRect.minX, y: p.y + rects.objectRect.minY)]
    }

    /// The centre of the world box of up to 200 of the part's points under its framing transform; with no mesh, its
    /// origin.
    static func penSpot(_ node: FigureNode) -> SIMD3<Float> {
        let matrix = node.framingWorldMatrix()
        guard let mesh = node.mesh?.mesh else { return StageMath.transform(matrix, .zero) }
        let points = penSamples(samples: mesh.samples, positions: mesh.positions)
        guard !points.isEmpty else { return StageMath.transform(matrix, .zero) }
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for point in points {
            let world = StageMath.transform(matrix, point)
            low = pointwiseMin(low, world)
            high = pointwiseMax(high, world)
        }
        return (low + high) / 2
    }

    /// With a limit of 200: the framing samples (all of them when 200 or fewer, else the first 6, the per-axis
    /// extremes, then every step-th after them up to 194 more); with no samples, every step-th vertex.
    static func penSamples(samples: [SIMD3<Float>], positions: [SIMD3<Float>], limit: Int = 200) -> [SIMD3<Float>] {
        if !samples.isEmpty {
            if samples.count <= limit { return samples }
            let head = min(6, limit)
            let step = max(1, (samples.count - head) / max(1, limit - head))
            return Array(samples.prefix(head)) + stride(from: head, to: samples.count, by: step).prefix(max(0, limit - head)).map { samples[$0] }
        }
        guard !positions.isEmpty else { return [] }
        let step = max(1, positions.count / max(1, limit))
        return stride(from: 0, to: positions.count, by: step).map { positions[$0] }
    }

    public func penWaypoints(forLabel id: String) -> [CGPoint] {
        guard let label = labels.first(where: { $0.spec.id == id }),
              let world = scene.anchor(follow: label.spec.follow, point: label.spec.point) else { return [] }
        let p = scene.projectSettled(world)
        let dot = CGPoint(x: p.x + rects.objectRect.minX, y: p.y + rects.objectRect.minY)
        guard let extent = scene.settledExtent?.offsetBy(dx: rects.objectRect.minX, dy: rects.objectRect.minY) else { return [dot] }
        let slot = label.slot ?? label.requestedSlot ?? LabelLayout.firstWish(dot: dot, extent: extent)
        let area = rects.labelArea, size = label.spec.fontSize, w = label.oneLineWidth
        let start: CGPoint
        switch slot {
        case .left: start = CGPoint(x: max(extent.minX - 22 - w, area.minX), y: dot.y)
        case .right: start = CGPoint(x: min(extent.maxX + 22, area.maxX - w), y: dot.y)
        case .top: start = CGPoint(x: dot.x - w / 2, y: extent.minY - 16 - size * 0.5)
        case .bottom: start = CGPoint(x: dot.x - w / 2, y: extent.maxY + 16 + size * 0.6)
        }
        return [dot, start]
    }
}

extension MotionOp {
    /// `data-op` of a `motion3d` element.
    public init?(value: RecipeValue) {
        guard let o = value.objectValue, let target = o["target"]?.stringValue else { return nil }
        let kind = MotionKind(rawValue: o["kind"]?.stringValue ?? "spin") ?? .spin
        let points = o["points"]?.arrayValue?.compactMap(\.vector3) ?? o["path"]?.arrayValue?.compactMap(\.vector3)
        self.init(target: target, kind: kind, axis: o["axis"]?.vector3, period: o["period"]?.finiteNumber,
                  amount: o["amount"]?.finiteNumber, center: o["center"]?.vector3, points: points,
                  closed: o["closed"]?.boolValue, once: o["once"]?.boolValue, to: o["to"]?.vector3, rot: o["rot"]?.vector3,
                  scale: o["scale"]?.finiteNumber, show: o["show"]?.boolValue, glow: o["glow"]?.finiteNumber,
                  color: o["color"]?.stringValue)
    }
}
