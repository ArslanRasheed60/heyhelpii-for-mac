import CoreGraphics
import Drawing3DKernel
import Drawing3DStage
import DrawingMarks
import DrawingRender
import QuartzCore

/// `MarkValue` to `RecipeValue`, which neither package does because neither depends on the other.
public enum RecipeBridge {
    public static func recipe(_ value: MarkValue) -> RecipeValue {
        switch value {
        case .null: .null
        case .bool(let b): .bool(b)
        case .number(let n): .number(n)
        case .string(let s): .string(s)
        case .array(let a): .array(a.map(recipe))
        case .object(let o):
            .object(Dictionary(o.fields.map { ($0.key, recipe($0.value)) }, uniquingKeysWith: { _, last in last }))
        }
    }
}

/// `Canvas3DHost` over `FigureStageBoard`: one board per stream, nodes turned into stage specs, element timing from the
/// painter's resolved animation. Layer insertion order is left to the painter, so stages come back to it as
/// ordinary layers.
@MainActor public final class Stage3DAdapter: Canvas3DHost {
    public typealias TickProvider = (String, [(String, Double)], Double) -> [Float]?

    public var tickProvider: TickProvider?
    /// Builds a host for a stage; nil keeps the model only (offline, or GPU unavailable).
    public var makeHost: ((FigureStageModel, _ pixelsPerUnit: CGFloat) -> FigureStageHost?)?
    /// Builds the shared 3D renderer and its shaders in the background before the first figure.
    public var warmUp: (() -> Void)?
    public var onStageCreated: ((FigureStageModel, FigureStageHost?) -> Void)?
    public var onStageGone: ((FigureStageModel, FigureStageHost?) -> Void)?
    public private(set) var board: FigureStageBoard?

    private let now: () -> Double
    private let measure: any LabelMeasuring
    private let meshes = KernelMeshStore()
    private var units: [Int: (kind: Marker3DKind, stage: String, id: String)] = [:]
    private var stageIDs: [Int: String] = [:]
    private var nextAnonymous = 1

    private enum Marker3DKind { case stage, part, label, tick, other }

    public init(now: @escaping () -> Double, measure: any LabelMeasuring = CoreTextLabelMeasure()) {
        self.now = now
        self.measure = measure
    }

    func configure(canvas: CGSize, pointsPerUnit: Double, backing: Double) {
        var environment = FigureStageBoard.Environment(
            canvasSize: canvas, now: now, meshes: meshes, measure: measure,
            tickProvider: { [weak self] stage, ticks, dt in self?.tickProvider?(stage, ticks, dt) })
        environment.makeHost = { [weak self] model in
            self?.makeHost?(model, CGFloat(pointsPerUnit * backing))
        }
        let board = FigureStageBoard(environment: environment)
        board.onStageCreated = { [weak self] in self?.onStageCreated?($0, $1) }
        board.onStageGone = { [weak self] in self?.onStageGone?($0, $1) }
        self.board = board
    }

    func prebuild(kind: String, recipeJSON: String) { meshes.prebuild(kind: kind, recipeJSON: recipeJSON) }

    /// A follow-up with `code` holds the stage still. 3d
    func holdAllStillIfNeeded(hasCode: Bool) { if hasCode { board?.holdAllStill() } }

    public func addStage(unit: Int, node: Scene3DNode) -> CALayer? {
        guard let board else { return nil }
        let id = node.id ?? "stage\(nextAnonymous)"
        nextAnonymous += 1
        let spec = StageSpec(
            id: id, rect: CGRect(x: node.box.x, y: node.box.y, width: node.box.w, height: node.box.h),
            camera: RecipeBridge.recipe(node.camera), card: node.card.flatMap(Self.rect), canvas: node.canvas,
            ink: node.ink ?? "#FFFFFF", look: node.look?.asString)
        _ = board.paintStage(spec)
        units[unit] = (.stage, id, id)
        stageIDs[unit] = id
        return board.hosts[id]?.layer
    }

    public func addPart(unit: Int, node: Part3DNode, spec resolved: ResolvedSpec?) {
        guard let stage = node.stage else { return }
        let spec = PartSpec(value: RecipeBridge.recipe(node.part))
        board?.paintPart(spec, stage: stage, timing: Self.timing(resolved))
        units[unit] = (.part, stage, spec.id ?? "")
    }

    public func addLabel(unit: Int, node: Label3DNode, spec resolved: ResolvedSpec?) {
        guard let stage = node.stage, let o = node.label.asObject else { return }
        let id = o["id"]?.asString ?? "label\(unit)"
        let spec = LabelSpec(
            id: id, point: o["point"].flatMap(Self.vector), follow: o["follow"]?.asString,
            text: o["text"]?.asString ?? "", side: o["side"]?.asString, fontSize: CGFloat(node.size))
        board?.paintLabel(spec, stage: stage, timing: Self.timing(resolved))
        units[unit] = (.label, stage, id)
    }

    public func addMarker(unit: Int, node: Marker3DNode, spec resolved: ResolvedSpec?) {
        guard let stage = node.stage, let board else { return }
        let timing = Self.timing(resolved)
        let value = RecipeBridge.recipe(node.data)
        switch node.kind {
        case .motion3d:
            if let op = MotionOp(value: value) { board.paintMotion(op, stage: stage, timing: timing) }
        case .camera3d:
            if case .object(let options) = value { board.paintCamera(CameraOp(options: options), stage: stage, timing: timing) }
        case .tick3d:
            if let id = node.data.asString {
                board.paintTick(id: id, stage: stage, timing: timing)
                units[unit] = (.tick, stage, id)
            }
        default: break
        }
    }

    /// The part's or label's pen points from its stage, or none.
    public func penWaypoints(unit: Int) -> [CGPoint] {
        guard let entry = units[unit], let model = board?.stages[entry.stage] else { return [] }
        switch entry.kind {
        case .part: return model.penWaypoints(forPart: entry.id)
        case .label: return model.penWaypoints(forLabel: entry.id)
        default: return []
        }
    }

    public func removeUnit(_ unit: Int) {
        guard let entry = units.removeValue(forKey: unit), let board else { return }
        switch entry.kind {
        case .stage: board.removeStage(id: entry.id)
        case .part: board.removePart(id: entry.id, stage: entry.stage)
        case .label: board.removeLabel(id: entry.id, stage: entry.stage)
        case .tick: board.removeTick(id: entry.id, stage: entry.stage)
        case .other: break
        }
    }

    public func reset() {
        board?.clear()
        board = nil
        units = [:]
        stageIDs = [:]
    }

    /// The layer the stage rects are measured against: the painter's canvas layer.
    public weak var canvasLayer: CALayer?

    /// After every batch: a stage with a real rect gets the uniform affine from its built rect to where its layer now
    /// is, so the handle panel follows a dragged or zoomed card. k = converted width / built width, centres mapped.
    public func syncStageRects() {
        guard let board, let canvasLayer else { return }
        for (id, model) in board.stages {
            let built = model.rects.outerRect
            guard built.width > 0, let layer = board.hosts[id]?.layer, Self.isInside(layer, canvasLayer) else { continue }
            let now = layer.convert(layer.bounds, to: canvasLayer)
            let k = now.width / built.width
            model.setPlacement(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: now.midX - built.midX * k, ty: now.midY - built.midY * k), at: self.now())
        }
    }

    /// Over the stages.
    public var isSettled: Bool {
        guard let board else { return true }
        let t = now()
        return board.stages.values.allSatisfy { $0.buildEnd <= t }
    }

    private static func isInside(_ layer: CALayer, _ ancestor: CALayer) -> Bool {
        var next = layer.superlayer
        while let current = next {
            if current === ancestor { return true }
            next = current.superlayer
        }
        return false
    }

    private static func timing(_ spec: ResolvedSpec?) -> ElementTiming {
        ElementTiming(start: spec?.begin, duration: spec?.duration)
    }

    private static func rect(_ value: MarkValue) -> CGRect? {
        guard let o = value.asObject, let x = o["x"]?.asNumber, let y = o["y"]?.asNumber, let w = o["w"]?.asNumber, let h = o["h"]?.asNumber else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func vector(_ value: MarkValue) -> SIMD3<Float>? {
        guard case .array(let a) = value, a.count >= 3, let x = a[0].asNumber, let y = a[1].asNumber, let z = a[2].asNumber else { return nil }
        return SIMD3(Float(x), Float(y), Float(z))
    }
}
