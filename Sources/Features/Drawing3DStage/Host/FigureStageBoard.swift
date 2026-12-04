import CoreGraphics
import Drawing3DKernel
import Foundation
import QuartzCore

/// When a painted element begins, parsed from its animation.
public struct ElementTiming: Sendable, Equatable {
    public var start: Double?
    public var duration: Double?
    public init(start: Double? = nil, duration: Double? = nil) {
        self.start = start
        self.duration = duration
    }
}

/// The painter's side of 3D: routes `scene3d`, `part3d`, `label3d`, `motion3d`, `tick3d`, `camera3d` and removals to
/// stages. Hosting is injected so the routing runs without a GPU.
public final class FigureStageBoard {
    public struct Environment {
        public var canvasSize: CGSize
        public var now: () -> Double
        public var meshes: StageMeshProviding
        public var measure: LabelMeasuring
        public var knobs: StageKnobs
        /// The drawing session's `tick3d`.
        public var tickProvider: ((String, [(String, Double)], Double) -> [Float]?)?
        /// Makes the visible side of a stage. `nil` runs the model alone.
        public var makeHost: ((FigureStageModel) -> FigureStageHost?)?

        public init(canvasSize: CGSize, now: @escaping () -> Double, meshes: StageMeshProviding, measure: LabelMeasuring,
                    knobs: StageKnobs = StageKnobs(), tickProvider: ((String, [(String, Double)], Double) -> [Float]?)? = nil,
                    makeHost: ((FigureStageModel) -> FigureStageHost?)? = nil) {
            self.canvasSize = canvasSize
            self.now = now
            self.meshes = meshes
            self.measure = measure
            self.knobs = knobs
            self.tickProvider = tickProvider
            self.makeHost = makeHost
        }
    }

    public private(set) var stages: [String: FigureStageModel] = [:]
    public private(set) var hosts: [String: FigureStageHost] = [:]
    public var onStageCreated: ((FigureStageModel, FigureStageHost?) -> Void)?
    public var onStageGone: ((FigureStageModel, FigureStageHost?) -> Void)?
    private let environment: Environment

    public init(environment: Environment) { self.environment = environment }

    // MARK: Stage

    @discardableResult
    public func paintStage(_ spec: StageSpec, fadeIn: (duration: Double, delay: Double)? = nil) -> FigureStageModel {
        removeStage(id: spec.id)
        var resolved = spec
        if resolved.canvas.width <= 0 { resolved.canvas = environment.canvasSize }
        let model = FigureStageModel(spec: resolved, measure: environment.measure, knobs: environment.knobs, now: environment.now)
        model.tickProvider = environment.tickProvider
        stages[spec.id] = model
        let host = environment.makeHost?(model)
        hosts[spec.id] = host
        onStageCreated?(model, host)
        if let fadeIn { host?.fadeIn(duration: fadeIn.duration, delay: fadeIn.delay) }
        return model
    }

    public func removeStage(id: String) {
        guard let model = stages[id] else { return }
        let host = hosts[id]
        host?.invalidate()
        stages[id] = nil
        hosts[id] = nil
        onStageGone?(model, host)
    }

    public func clear() { for id in Array(stages.keys) { removeStage(id: id) } }

    /// A follow-up reply carried `code`.
    public func holdAllStill() {
        for (id, model) in stages {
            model.holdStill()
            hosts[id]?.startLink()
        }
    }

    // MARK: Children

    private func begin(_ timing: ElementTiming) -> Double { timing.start ?? environment.now() }

    public func paintPart(_ spec: PartSpec, stage: String, timing: ElementTiming = ElementTiming()) {
        guard let model = stages[stage] else { return }
        model.addPart(spec, start: begin(timing), duration: timing.duration ?? 0.65, meshes: environment.meshes)
        hosts[stage]?.startLink()
    }

    public func paintLabel(_ spec: LabelSpec, stage: String, timing: ElementTiming = ElementTiming()) {
        guard let model = stages[stage] else { return }
        model.addLabel(spec, start: begin(timing), duration: timing.duration ?? 0.65)
        hosts[stage]?.startLink()
    }

    public func paintMotion(_ op: MotionOp, stage: String, timing: ElementTiming = ElementTiming()) {
        guard let model = stages[stage] else { return }
        model.addMotion(op, start: begin(timing))
        hosts[stage]?.startLink()
    }

    public func paintTick(id: String, stage: String, timing: ElementTiming = ElementTiming()) {
        guard let model = stages[stage] else { return }
        model.addTick(id: id, start: begin(timing))
        hosts[stage]?.startLink()
    }

    public func paintCamera(_ op: CameraOp, stage: String, timing: ElementTiming = ElementTiming()) {
        guard let model = stages[stage] else { return }
        model.applyCamera(op, start: begin(timing))
        hosts[stage]?.startLink()
    }

    public func removePart(id: String, stage: String) { stages[stage]?.removePart(id: id); hosts[stage]?.startLink() }
    public func removeLabel(id: String, stage: String) { stages[stage]?.removeLabel(id: id); hosts[stage]?.startLink() }
    public func removeTick(id: String, stage: String) { stages[stage]?.removeTick(id: id); hosts[stage]?.startLink() }

    // MARK: The kernel's marks

    /// A mark straight from `FigureRun`. Figure parts are `three`, by construction of the placement pipeline.
    public func apply(_ mark: FigureMark, timing: ElementTiming = ElementTiming()) {
        switch mark {
        case .stage(let m):
            func rect(_ r: FigureRect) -> CGRect { CGRect(x: r.x, y: r.y, width: r.width, height: r.height) }
            let camera: RecipeValue = .object(["tilt": .number(m.camera.tilt), "fov": .number(m.camera.fieldOfView), "spin": .number(m.camera.spin)])
            paintStage(StageSpec(id: m.id, rect: rect(m.rect), camera: camera, card: m.card.map(rect), canvas: environment.canvasSize, ink: m.ink, look: m.look),
                       fadeIn: timing.duration.map { ($0, max(0, (timing.start ?? environment.now()) - environment.now())) })
        case .part(let m):
            paintPart(PartSpec(id: m.id, kind: m.kind, params: m.params, at: SIMD3<Float>(m.pos), rotate: SIMD3<Float>(m.rotate3), scale: Float(m.scale3),
                               material: m.material, parent: m.parent, three: true, recipe: m.recipe, name: m.name), stage: m.stage, timing: timing)
        case .label(let m):
            paintLabel(LabelSpec(id: m.id, point: m.point.map { SIMD3<Float>($0) }, follow: m.follow, text: m.text, side: m.side?.rawValue,
                                 fontSize: m.size), stage: m.stage, timing: timing)
        case .tick(let m): paintTick(id: m.id, stage: m.stage, timing: timing)
        case .motion(let m): paintMotion(m.op, stage: m.stage, timing: timing)
        case .camera(let m): paintCamera(m.op, stage: m.stage, timing: timing)
        }
    }
}
