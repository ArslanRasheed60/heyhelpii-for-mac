import AppKit
import CoreGraphics
import DrawingMarks
import DrawingPen
import QuartzCore

/// Timers the painter needs. Injected so tests run without a run loop.
public protocol RenderScheduler: AnyObject {
    @discardableResult @MainActor func schedule(after delay: Double, _ work: @escaping @MainActor () -> Void) -> RenderTimer
}

public protocol RenderTimer: AnyObject {
    func cancel()
}

/// Main run loop timers, common modes.
public final class RunLoopRenderScheduler: RenderScheduler {
    private final class Box: RenderTimer {
        var timer: Timer?
        func cancel() { timer?.invalidate() }
    }

    public init() {}

    @MainActor
    public func schedule(after delay: Double, _ work: @escaping @MainActor () -> Void) -> RenderTimer {
        let box = Box()
        let timer = Timer(timeInterval: Swift.max(0, delay), repeats: false) { _ in MainActor.assumeIsolated { work() } }
        RunLoop.main.add(timer, forMode: .common)
        box.timer = timer
        return box
    }
}

/// The 3D stage host. This package does not depend on `Drawing3DStage`; the host adapts it.
@MainActor
public protocol Canvas3DHost: AnyObject {
    /// The stage's layer, in canvas coordinates, or nil to skip.
    func addStage(unit: Int, node: Scene3DNode) -> CALayer?
    func addPart(unit: Int, node: Part3DNode, spec: ResolvedSpec?)
    func addLabel(unit: Int, node: Label3DNode, spec: ResolvedSpec?)
    func addMarker(unit: Int, node: Marker3DNode, spec: ResolvedSpec?)
    /// Where the pen goes for a part (one point) or a label (its dot, then where its words start), in canvas units;
    /// empty when the unit is unknown. The late resolver of the unit's pen stroke.
    func penWaypoints(unit: Int) -> [CGPoint]
    func removeUnit(_ unit: Int)
    func reset()
    /// After each batch: each stage's layer rect, in canvas coordinates.
    func syncStageRects()
}

/// `(query, completion)`. Photos are the host's own provider.
public typealias PhotoImageProvider = (_ query: String, _ completion: @escaping (CGImage?) -> Void) -> Void

/// One batch of paint: what the old JSON `apply` carried, as native records.
public struct PaintBatch {
    public var marks: [PaintedMark]
    /// Keyed by mark index. Widens a mark's reported end to its real end.
    public var schedules: [Int: any PaintScheduling]
    public var motions: [PaintMotion]
    public var windowUpdates: [WindowUpdate]
    public var removedUnits: [Int]
    /// The moment `AnimationSpec.delay` counts from, on the painter's clock. Nil is now.
    public var declaredAt: Double?

    public init(marks: [PaintedMark] = [], schedules: [Int: any PaintScheduling] = [:], motions: [PaintMotion] = [], windowUpdates: [WindowUpdate] = [], removedUnits: [Int] = [], declaredAt: Double? = nil) {
        self.marks = marks
        self.schedules = schedules
        self.motions = motions
        self.windowUpdates = windowUpdates
        self.removedUnits = removedUnits
        self.declaredAt = declaredAt
    }
}

enum LayerTag {
    static let maskedContainer = "helpiiMaskedContainer"
    static let maskID = "helpiiMaskID"
    static let glowContainer = "helpiiGlowContainer"
    static let glowRadius = "helpiiGlowRadius"
    static let window = "helpiiWindow"
    static let wrapper = "helpiiWrapper"
    static let editOpacity = "helpiiEditOpacity"
    static let editStrokeEnd = "helpiiEditStrokeEnd"
    static let hasTransformMotion = "helpiiHasTransformMotion"
    static let windowInside = "helpiiWindowInside"
    static let windowTitleBar = "helpiiWindowTitleBar"
    static let windowTitle = "helpiiWindowTitle"
    static let windowBorderLine = "helpiiWindowBorderLine"
    static let depth = "helpiiDepth"
}

/// `ScreenDrawingNativePainter`: canvas units on layers.
@MainActor
public final class CanvasPainter {
    public let stageLayer = CALayer()
    public let canvasLayer = CALayer()
    public private(set) var groupLayers: [PaintGroup: CALayer] = [:]
    public private(set) var metrics = CanvasMetrics()
    public private(set) var generation = 0

    public var onPenStrokes: (([PenStrokeInput]) -> Void)?
    public var onMarkTimings: (([MarkPaintTiming]) -> Void)?
    public var photoImageProvider: PhotoImageProvider?
    public weak var stage3D: (any Canvas3DHost)?
    public var removesFinishedPenMasks = true
    public var now: () -> Double
    public var reduceMotion: () -> Bool
    public let textShaper: any CanvasTextShaping
    let scheduler: any RenderScheduler
    /// Where the wash raster runs. Injected in tests so they stay synchronous.
    let washRunner: (@escaping @Sendable () -> Void) -> Void

    struct MaskDefinition {
        var centreline: CGPath
        var points: [CGPoint]
        var lineWidth: Double
        var spec: ResolvedSpec?
    }

    final class Unit {
        let layer: CALayer
        var node: PaintNode
        var maskID: Int?
        var glow: CALayer?

        init(layer: CALayer, node: PaintNode) {
            self.layer = layer
            self.node = node
        }
    }

    var maskDefinitions: [Int: MaskDefinition] = [:]
    var units: [Int: Unit] = [:]
    var lastMaskedContainerByGroup: [PaintGroup: (maskID: Int, container: CALayer)] = [:]
    var containersByMask: [Int: [CALayer]] = [:]
    var pendingMaskRemovals = MaskRemovalQueue<CALayer>()
    var maskRemovalTimer: RenderTimer?
    var cardDragLayers: [(layer: CALayer, position: CGPoint)] = []
    var isolationHiddenLayers: [CALayer] = []
    var fullScreenBackdrop: CALayer?
    var collector = MarkResultCollector()
    /// Test hook: every animation the painter adds. A layer outside a window does not reliably report them back (see `DrawingPen`'s note).
    var onAnimationAdded: ((CALayer, String, CAAnimation) -> Void)?

    public init(textShaper: any CanvasTextShaping = CoreTextShaper(), scheduler: any RenderScheduler = RunLoopRenderScheduler(),
                now: @escaping () -> Double = { CACurrentMediaTime() },
                reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.textShaper = textShaper
        self.scheduler = scheduler
        self.now = now
        self.reduceMotion = reduceMotion
        let queue = DispatchQueue(label: "com.devfamz.helpii.screen-drawing.wash", qos: .userInitiated)
        washRunner = { queue.async(execute: $0) }
        setUpTree()
    }

    /// A synchronous wash, for tests.
    init(textShaper: any CanvasTextShaping, scheduler: any RenderScheduler, now: @escaping () -> Double, reduceMotion: @escaping () -> Bool, washRunner: @escaping (@escaping @Sendable () -> Void) -> Void) {
        self.textShaper = textShaper
        self.scheduler = scheduler
        self.now = now
        self.reduceMotion = reduceMotion
        self.washRunner = washRunner
        setUpTree()
    }

    private func setUpTree() {
        stageLayer.isGeometryFlipped = true
        stageLayer.anchorPoint = .zero
        canvasLayer.anchorPoint = .zero
        stageLayer.addSublayer(canvasLayer)
        for group in PaintGroup.allCases {
            let layer = CALayer()
            layer.anchorPoint = .zero
            groupLayers[group] = layer
            canvasLayer.addSublayer(layer)
        }
    }

    func noActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    // MARK: Lifecycle

    public func configure(canvasWidth w: Double, canvasHeight h: Double, pointsWidth: Double, backing: Double) {
        metrics = CanvasMetrics(canvasWidth: w, canvasHeight: h, pointsWidth: pointsWidth, backing: backing)
        noActions {
            stageLayer.bounds = metrics.stageBounds
            let canvas = CGRect(x: 0, y: 0, width: w, height: h)
            canvasLayer.bounds = canvas
            canvasLayer.position = .zero
            canvasLayer.setAffineTransform(CGAffineTransform(scaleX: metrics.pointsPerUnit, y: metrics.pointsPerUnit))
            for layer in groupLayers.values {
                layer.bounds = canvas
                layer.position = .zero
            }
        }
    }

    public func reset() {
        generation += 1
        noActions {
            for layer in groupLayers.values { layer.sublayers = nil }
            stageLayer.removeAllAnimations()
            stageLayer.opacity = 1
        }
        maskDefinitions.removeAll()
        units.removeAll()
        cardDragLayers.removeAll()
        isolationHiddenLayers.removeAll()
        lastMaskedContainerByGroup.removeAll()
        containersByMask.removeAll()
        fullScreenBackdrop?.removeFromSuperlayer()
        fullScreenBackdrop = nil
        stage3D?.reset()
        pendingMaskRemovals.removeAll()
        maskRemovalTimer?.cancel()
        maskRemovalTimer = nil
    }

    /// From the presentation opacity, default timing, forwards, not removed, key `fadeOut`.
    public func fadeOut(to opacity: Double, duration: Double) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = stageLayer.presentation()?.opacity ?? stageLayer.opacity
        animation.toValue = opacity
        animation.duration = duration
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        add(animation, key: "fadeOut", to: stageLayer)
    }

    func add(_ animation: CAAnimation, key: String, to layer: CALayer) {
        layer.add(animation, forKey: key)
        onAnimationAdded?(layer, key, animation)
    }

    // MARK: Applying a batch

    public func apply(_ batch: PaintBatch) {
        let t = now()
        let declaredAt = batch.declaredAt ?? t
        collector = MarkResultCollector()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for unit in batch.removedUnits { remove(unit) }
        for mark in batch.marks {
            collector.touch(mark.index)
            for mask in mark.masks { register(mask, markIndex: mark.index, declaredAt: declaredAt, now: t) }
            for node in mark.nodes where !node.isGone { build(node, declaredAt: declaredAt, now: t) }
            if let schedule = batch.schedules[mark.index], let begin = collector.windows[mark.index]?.begin {
                collector.widen(mark.index, begin: begin, end: begin + Swift.max(0, schedule.realEnd - schedule.start))
            }
        }
        for update in batch.windowUpdates { applyWindowUpdate(update, now: t) }
        for motion in batch.motions { run(motion, now: t) }
        CATransaction.commit()
        stage3D?.syncStageRects()
        let timings = collector.timings()
        if !timings.isEmpty { onMarkTimings?(timings) }
        let strokes = PenStrokeBatch.strokes(fromTouchedMarks: collector.marksInOrder)
        if !strokes.isEmpty { onPenStrokes?(strokes) }
    }

    /// Masks arrive as `defs`: `MaskDefinition` plus the mark's pen stroke.
    private func register(_ mask: PenMask, markIndex: Int, declaredAt: Double, now t: Double) {
        let spec = ResolvedSpec(mask.animation, declaredAt: declaredAt, now: t)
        maskDefinitions[mask.id] = MaskDefinition(centreline: Self.polyline(mask.centreline), points: mask.centreline, lineWidth: mask.strokeWidth, spec: spec)
        collector.addStroke(markIndex, PenStrokeInput(points: mask.centreline, beginTime: spec.begin, duration: spec.duration, timing: spec.penEase))
    }

    static func polyline(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        if !points.isEmpty { path.addLines(between: points) }
        return path
    }

    static func cgPath(_ path: PaintPath) -> CGPath {
        switch path {
        case .polygon(let points, let closed):
            let out = CGMutablePath()
            guard !points.isEmpty else { return out }
            out.addLines(between: points)
            if closed { out.closeSubpath() }
            return out
        case .data(let d):
            return SVGPath(d).cgPath
        }
    }

    // MARK: Building a node

    func build(_ node: PaintNode, declaredAt: Double, now t: Double) {
        if case .window(let w) = node.content, let unit = units[node.id], unit.layer.value(forKey: LayerTag.window) != nil, unit.layer.superlayer != nil {
            morphWindow(unit: unit, to: w, node: node, now: t)
            return
        }
        remove(node.id)
        let spec = node.animation.map { ResolvedSpec($0, declaredAt: declaredAt, now: t) }
        let group = groupLayers[node.group]!
        let mark = node.markIndex
        if let spec { collector.widen(mark, begin: spec.begin, end: spec.end) }

        switch node.content {
        case .ink(let ink):
            buildInk(ink, node: node, group: group)
        case .halo(let halo):
            buildHalo(halo, node: node, group: group)
        case .fill(let fill):
            buildFill(fill, node: node, group: group, spec: spec)
        case .marqueeTint(let tint):
            buildMarqueeTint(tint, node: node, group: group, spec: spec)
        case .marqueeLine(let line):
            buildMarqueeLine(line, node: node, group: group, spec: spec)
        case .disc(let disc):
            buildDisc(disc, node: node, group: group, spec: spec)
        case .highlight(let highlight):
            buildHighlight(highlight, node: node, group: group, spec: spec)
        case .text(let text):
            buildText(text, node: node, group: group, spec: spec, now: t)
        case .photo(let photo):
            buildPhoto(photo, node: node, group: group, spec: spec, now: t)
        case .window(let window):
            buildWindow(window, node: node, group: group, spec: spec)
        case .scene3D(let scene):
            if let layer = stage3D?.addStage(unit: node.id, node: scene) {
                insert(layer, depth: node.depth, into: group)
                units[node.id] = Unit(layer: layer, node: node)
                if let spec {
                    fade(layer, to: 1, spec: spec)
                    visit(mark, bounds: scene.box.cgRect, spec: spec)
                }
            }
        case .part3D(let part):
            stage3D?.addPart(unit: node.id, node: part, spec: spec)
            visit3D(mark, node: node, spec: spec)
        case .label3D(let label):
            stage3D?.addLabel(unit: node.id, node: label, spec: spec)
            visit3D(mark, node: node, spec: spec)
        case .marker3D(let marker):
            stage3D?.addMarker(unit: node.id, node: marker, spec: spec)
        case .molecule:
            break
        }
        if let transform = node.transform, transform != .identity {
            wrapper(forUnit: node.id)?.setAffineTransform(SVGTransform.affine(transform))
            units[node.id]?.glow?.setAffineTransform(SVGTransform.affine(transform))
        }
    }

    /// A part or label element gives the pen its box-centre visit with its animation, whose late resolver asks the
    /// stage for the part's spot or the label's dot and start.
    func visit3D(_ mark: Int, node: PaintNode, spec: ResolvedSpec?) {
        guard let spec else { return }
        let bounds = node.bounds?.cgRect ?? .zero
        var stroke = PenStrokeSource.centreVisit(bounds: bounds, beginTime: spec.begin, duration: spec.duration, timing: spec.penEase)
        let unit = node.id
        stroke.lateResolver = { [weak stage3D] in stage3D?.penWaypoints(unit: unit) ?? [] }
        collector.addVisit(mark, stroke)
    }

    func visit(_ mark: Int, bounds: CGRect, spec: ResolvedSpec) {
        collector.addVisit(mark, PenStrokeSource.centreVisit(bounds: bounds, beginTime: spec.begin, duration: spec.duration, timing: spec.penEase))
    }

    /// Below the first sibling of greater depth, so a repaint keeps its place. Stands in for the op's `before`.
    func insert(_ layer: CALayer, depth: Double, into group: CALayer) {
        layer.setValue(depth, forKey: LayerTag.depth)
        let existing = (group.sublayers ?? []).map { ($0.value(forKey: LayerTag.depth) as? Double) ?? .infinity }
        group.insertSublayer(layer, at: UInt32(DepthOrder.insertionIndex(depth: depth, existing: existing)))
    }

    func register(_ layer: CALayer, node: PaintNode) -> Unit {
        let unit = Unit(layer: layer, node: node)
        units[node.id] = unit
        return unit
    }

    /// The generic helper: `CABasicAnimation`, backwards fill, removed on completion, key = key path, model set to
    /// `to`.
    func animate(_ layer: CALayer, keyPath: String, from: Any?, to: Any?, spec: ResolvedSpec, setModel: () -> Void) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = spec.duration
        animation.beginTime = spec.begin
        animation.timingFunction = Self.timing(spec.curve)
        animation.fillMode = .backwards
        animation.isRemovedOnCompletion = true
        setModel()
        add(animation, key: keyPath, to: layer)
    }

    func fade(_ layer: CALayer, to target: Float, spec: ResolvedSpec) {
        animate(layer, keyPath: "opacity", from: Float(0), to: target, spec: spec) { layer.opacity = target }
    }

    static func timing(_ c: CubicBezier) -> CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(c.x1), Float(c.y1), Float(c.x2), Float(c.y2))
    }

    func applyFrame(_ layer: CALayer, _ rect: CGRect, anchor: CGPoint) {
        let frame = LayerFrame(rect: rect, anchor: anchor)
        layer.bounds = frame.bounds
        layer.anchorPoint = frame.anchorPoint
        layer.position = frame.position
    }

    // MARK: Teardown

    public func remove(_ id: Int) {
        guard let unit = units.removeValue(forKey: id) else {
            stage3D?.removeUnit(id)
            return
        }
        if let glow = unit.glow {
            deregister(container: glow)
            glow.removeFromSuperlayer()
        }
        stage3D?.removeUnit(id)
        let parent = unit.layer.superlayer
        unit.layer.removeFromSuperlayer()
        if let parent, parent.value(forKey: LayerTag.maskedContainer) != nil, (parent.sublayers ?? []).isEmpty {
            deregister(container: parent)
            let wrapper = parent.superlayer
            parent.removeFromSuperlayer()
            removeEmptyWrapper(wrapper)
        } else {
            removeEmptyWrapper(parent)
        }
    }

    private func removeEmptyWrapper(_ layer: CALayer?) {
        if let layer, layer.value(forKey: LayerTag.wrapper) != nil, (layer.sublayers ?? []).isEmpty { layer.removeFromSuperlayer() }
    }

    func deregister(container: CALayer) {
        guard let id = container.value(forKey: LayerTag.maskID) as? Int else { return }
        containersByMask[id]?.removeAll { $0 === container }
        if containersByMask[id]?.isEmpty == true { containersByMask[id] = nil }
    }

    /// Unit layers for inspection.
    public func layer(forUnit id: Int) -> CALayer? { units[id]?.layer }
    public var unitCount: Int { units.count }
}
