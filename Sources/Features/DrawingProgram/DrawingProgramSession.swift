import Drawing3DKernel
import DrawingMarks
import DrawingPacing
import Foundation

/// A live drawing: `DrawingSession` with JavaScriptCore behind it and the real marks kept beside the paced ones.
///
/// All the rules live in `DrawingSession`, `ProgramRunner` and `StatementScanner`; this adds the evaluator and the
/// marks. Use `session` for everything else on the bridge.
public struct DrawingProgramSession: Sendable {
    public var session: DrawingSession
    public let ledger: ProgramLedger

    public init(
        clock: any DrawingClock,
        host: CanvasHost = CanvasHost(),
        limits: ProgramLimits = ProgramLimits(),
        hooks: DrawingSession.Hooks = DrawingSession.Hooks(),
        quirks: DrawingSession.Quirks = DrawingSession.Quirks()
    ) {
        let ledger = ProgramLedger()
        self.ledger = ledger
        session = DrawingSession(
            clock: clock,
            makeEvaluator: { options in
                JSProgramEvaluator(environment: JSProgramEvaluator.Environment(
                    config: CanvasConfig(width: options.w, height: options.h, displayWidth: options.width, ink: options.ink),
                    host: host, limits: limits, ledger: ledger))
            },
            hooks: hooks,
            quirks: quirks)
    }

    @discardableResult
    public mutating func beginStream(_ options: StreamOptions) -> Bool {
        ledger.reset()
        return session.beginStream(options)
    }

    /// `code` is everything received for this turn so far, and must stay append-only.
    @discardableResult
    public mutating func feed(code: String, done: Bool = false) -> DrawingPacing.ProgramAnalysis? {
        session.feed(code: code, done: done)
    }

    /// The real mark behind a `MarkRelease`'s index, for the painter.
    public func mark(at index: Int) -> Mark? { ledger.mark(at: index) }

    public func tick3d(stage: String, ticks: [TickEntry], dt: Double?) -> [Float]? {
        ledger.tickScope()?.tick3d(stage: stage, ticks: ticks, dt: dt)
    }
}

/// A whole program, once, in a fresh scope.
public enum DrawingProgram {
    public struct Result {
        public var marks: [Mark]
        public var paced: ProgramOutput
        public var directives: [ProgramDirective]
        public var shapeRequests: [ShapeRequest]
        public var error: String?
    }

    public static func run(_ code: String, environment: JSProgramEvaluator.Environment) -> Result {
        let ledger = ProgramLedger()
        var environment = environment
        environment.ledger = ledger
        let run = ProgramRunner(evaluator: JSProgramEvaluator(environment: environment)).runWhole(code)
        return Result(marks: ledger.marks, paced: run.output, directives: ledger.directives, shapeRequests: ledger.shapeRequests, error: run.error)
    }
}
