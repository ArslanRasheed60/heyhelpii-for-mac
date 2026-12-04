/// A rectangle of the drawing canvas: canvas units, top-left origin.
public struct FigureRect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// The marks a figure pushes.
public enum FigureMark: Sendable, Equatable {
    case stage(StageMark)
    case part(PartMark)
    case label(LabelMark)
    case tick(TickMark)
    case motion(MotionMark)
    case camera(CameraMark)
}

public struct StageMark: Sendable, Equatable {
    public var id: String
    public var rect: FigureRect
    public var ink: String
    /// The stage's own paper: only `busy && !windowed`, which the app's pieces make dormant.
    public var card: FigureRect?
    /// The inner area of the program's card this figure stands on.
    public var cardWindow: RecipeValue?
    public var camera: StageCamera
    public var look: String?
}

/// One placement of a part.
public struct PartMark: Sendable, Equatable {
    public var id: String
    public var stage: String
    public var kind: String
    /// Canonical recipe JSON, the kernel's input and cache key. Empty-object recipes still carry `{}`.
    public var recipe: String
    public var pos: SIMD3<Double>
    public var rotate3: SIMD3<Double>
    public var scale3: Double
    /// One material shared by all placements of a part. Colours are already converted; other values pass through.
    public var material: [String: RecipeValue]
    public var parent: String?
    public var name: String?
    /// The part's shape keys, as the state text describes them.
    public var params: [String: RecipeValue]
    /// The first placement's id on a later placement: such a mark keeps the quick rhythm.
    public var copyOf: String?

    public var isGroup: Bool { kind == "group" }
}

public enum LabelSide: String, Sendable {
    case left, right
}

public struct LabelMark: Sendable, Equatable {
    public var id: String
    public var stage: String
    /// The fixed point it follows, when it does not follow a part.
    public var point: SIMD3<Double>?
    public var follow: String?
    public var text: String
    public var side: LabelSide?
    public var size: Double
    public var tone: String
}

public struct TickMark: Sendable, Equatable {
    public var id: String
    public var stage: String
}

public struct MotionMark: Sendable, Equatable {
    public var stage: String
    public var op: MotionOp
}

public struct CameraMark: Sendable, Equatable {
    public var stage: String
    public var op: CameraOp
}

/// Where a figure's marks go. It stands for the program's `push`, its warnings and `__shape3d`.
public protocol FigureMarkSink {
    /// The run's mark count, which pending auto-names are compared against.
    var markCount: Int { get }
    /// Throws once the run has reached its mark limit, which stops the statement.
    mutating func push(_ mark: FigureMark) throws
    mutating func warn(_ message: String)
    /// `__shape3d`: start building this shape now, ahead of the part's beat.
    mutating func requestShape(kind: String, recipeJSON: String)
}

public struct FigureMarkLimitError: Error, Equatable, CustomStringConvertible {
    public let limit: Int
    public var description: String { "too many marks (the limit is \(limit))" }
}

/// A self-contained sink: the marks, warnings and shape requests of one run, with the engine's limits.
public struct FigureMarkLog: FigureMarkSink, Sendable, Equatable {
    public static let markLimit = 2000
    public static let warningLimit = 40

    public private(set) var marks: [FigureMark] = []
    public private(set) var warnings: [String] = []
    public private(set) var shapeRequests: [ShapeRequest] = []
    public let limit: Int

    public struct ShapeRequest: Sendable, Equatable {
        public var kind: String
        public var recipeJSON: String
    }

    public init(limit: Int = markLimit) { self.limit = limit }

    public var markCount: Int { marks.count }

    public mutating func push(_ mark: FigureMark) throws {
        if marks.count >= limit { throw FigureMarkLimitError(limit: limit) }
        marks.append(mark)
    }

    public mutating func warn(_ message: String) {
        if warnings.count < Self.warningLimit && !warnings.contains(message) { warnings.append(message) }
    }

    public mutating func requestShape(kind: String, recipeJSON: String) {
        shapeRequests.append(ShapeRequest(kind: kind, recipeJSON: recipeJSON))
    }

    public var partMarks: [PartMark] {
        marks.compactMap { if case .part(let mark) = $0 { return mark } else { return nil } }
    }
}
