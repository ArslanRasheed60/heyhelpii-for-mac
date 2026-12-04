public struct CanvasPoint: Sendable, Equatable, Codable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

public struct CanvasBox: Sendable, Equatable, Codable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public var center: CanvasPoint {
        CanvasPoint((minX + maxX) / 2, (minY + maxY) / 2)
    }

    /// The bounds of the points that exist, padded by half the pen size.
    public static func enclosing(_ points: [CanvasPoint?], pad: Double = 1.5) -> CanvasBox? {
        let present = points.compactMap { $0 }
        guard let first = present.first else { return nil }
        var box = CanvasBox(minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)
        for point in present.dropFirst() {
            box.minX = min(box.minX, point.x)
            box.minY = min(box.minY, point.y)
            box.maxX = max(box.maxX, point.x)
            box.maxY = max(box.maxY, point.y)
        }
        return CanvasBox(minX: box.minX - pad, minY: box.minY - pad, maxX: box.maxX + pad, maxY: box.maxY + pad)
    }
}

/// A mark's `role`. An open set: programs and helpers may use roles the session has no rule for.
public struct MarkRole: RawRepresentable, Hashable, Sendable, Codable, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        rawValue = value
    }

    public static let point: MarkRole = "point"
    public static let target: MarkRole = "target"
    public static let hover: MarkRole = "hover"
    public static let type: MarkRole = "type"
    public static let copy: MarkRole = "copy"
    public static let open: MarkRole = "open"
    public static let handoff: MarkRole = "handoff"
    public static let button: MarkRole = "button"
    public static let ring: MarkRole = "ring"
    public static let frame: MarkRole = "frame"
    public static let underline: MarkRole = "underline"
    public static let check: MarkRole = "check"
    public static let cross: MarkRole = "cross"
    public static let strike: MarkRole = "strike"
    public static let scroll: MarkRole = "scroll"
    public static let label: MarkRole = "label"
    public static let num: MarkRole = "num"
    public static let connect: MarkRole = "connect"
    public static let trace: MarkRole = "trace"
    public static let paper: MarkRole = "paper"
    public static let photo: MarkRole = "photo"
    public static let source: MarkRole = "source"
    public static let tie: MarkRole = "tie"
    public static let cheer: MarkRole = "cheer"
    public static let key: MarkRole = "key"
    public static let sfx: MarkRole = "sfx"
    public static let tourJob: MarkRole = "tourjob"
    public static let tourTuck: MarkRole = "tourtuck"
    public static let tourAsks: MarkRole = "tourasks"
    public static let tourNotch: MarkRole = "tournotch"
    public static let tourFade: MarkRole = "tourfade"
}

/// A program edit carried by an `edit` mark.
public struct EditOperation: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case turn, erase, startOver, move, moveTo, scale, highlight, recolor, restyle, other
    }

    public var kind: Kind
    /// The new turn's number. `turn` only.
    public var turn: Int?
    /// Marks of earlier turns from this index on were never drawn. `turn` only.
    public var keep: Int?
    /// The mark indices the edit resolved to, when the mapping layer knows them. `nil` means not known.
    public var touched: [Int]?

    public init(kind: Kind, turn: Int? = nil, keep: Int? = nil, touched: [Int]? = nil) {
        self.kind = kind
        self.turn = turn
        self.keep = keep
        self.touched = touched
    }
}

/// What the session needs to know about one mark. Another package maps real marks onto this, so nothing here
/// depends on the mark model. Lengths are canvas units, never points.
public struct PacedMark: Sendable, Equatable {
    /// `do`, with the raw values `natural()` reads.
    public enum Shape: Sendable, Equatable {
        case line(points: [CanvasPoint?], dash: Bool = false, marquee: Bool = false)
        case arrow(points: [CanvasPoint?])
        case circle(radius: Double?, radiusX: Double? = nil, radiusY: Double? = nil)
        case ellipse(radius: Double? = nil, radiusX: Double?, radiusY: Double?)
        case rect(width: Double?, height: Double?)
        case poly(points: [CanvasPoint?], marquee: Bool = false)
        /// `nil` is an absent `d`, which the engine reads as lowercase text.
        case path(data: String?)
        case dot(radius: Double?)
        case highlight
        case text(String)
        case label3d(String)
        case molecule
        case stage3d
        case image
        case window
        case scene3d
        case part3d(isCopyOrGroup: Bool = false)
        case motion3d
        case camera3d
        case tick3d
        case edit(EditOperation)
        case other(String)
    }

    /// The fields only the host action list reads.
    public struct HostAction: Sendable, Equatable {
        public var ring: Double?
        public var box: [Double]?
        public var label: String?
        public var payload: String?
        /// A photo's search text.
        public var query: String?
        /// A web address carried by text, which also makes that text a button.
        public var link: String?

        public init(
            ring: Double? = nil, box: [Double]? = nil, label: String? = nil, payload: String? = nil,
            query: String? = nil, link: String? = nil
        ) {
            self.ring = ring
            self.box = box
            self.label = label
            self.payload = payload
            self.query = query
            self.link = link
        }
    }

    public var shape: Shape
    public var role: MarkRole?
    /// `false` only for `outline === false`.
    public var outline: Bool
    public var together: Bool
    public var hasFill: Bool
    public var fillAlpha: Double?
    /// `markBox(m)`: drives flights and the on-card test. `nil` where the engine returns null, which makes the mark
    /// flightless. The mapping layer computes it from the real mark.
    public var box: CanvasBox?
    public var at: CanvasPoint?
    /// `nil`: the recorder fills in the current step.
    public var step: Int?
    /// `nil`: the recorder fills in the current turn.
    public var turn: Int?
    /// `m.stage != null`: it stands on a 3D stage, which makes it a card mark.
    public var hasStage: Bool
    public var isSourcePlate: Bool
    public var action: HostAction
    /// The real painted geometry. `nil` falls back to an estimate from `shape`, which is exact only for marks the
    /// painter draws without wobble.
    public var painted: PaintedGeometry?
    /// `__est`: how long an edit takes at pace 1. `nil` makes the session plan it on arrival.
    public var editEstimate: Double?

    public init(
        _ shape: Shape,
        role: MarkRole? = nil,
        outline: Bool = true,
        together: Bool = false,
        hasFill: Bool = false,
        fillAlpha: Double? = nil,
        box: CanvasBox? = nil,
        at: CanvasPoint? = nil,
        step: Int? = nil,
        turn: Int? = nil,
        hasStage: Bool = false,
        isSourcePlate: Bool = false,
        action: HostAction = HostAction(),
        painted: PaintedGeometry? = nil,
        editEstimate: Double? = nil
    ) {
        self.shape = shape
        self.role = role
        self.outline = outline
        self.together = together
        self.hasFill = hasFill
        self.fillAlpha = fillAlpha
        self.box = box
        self.at = at
        self.step = step
        self.turn = turn
        self.hasStage = hasStage
        self.isSourcePlate = isSourcePlate
        self.action = action
        self.painted = painted
        self.editEstimate = editEstimate
    }

    public var editOperation: EditOperation? {
        if case .edit(let operation) = shape { return operation }
        return nil
    }

    public var isTurnMark: Bool { editOperation?.kind == .turn }

    public var isEdit: Bool { editOperation != nil }

    public var isDot: Bool {
        if case .dot = shape { return true }
        return false
    }

    /// `role:'button'`, or text with a link.
    public var isButtonMark: Bool {
        if role == .button { return true }
        if case .text = shape, action.link != nil { return true }
        return false
    }

    public var isHostSpot: Bool {
        isDot && fillAlpha == 0 && !outline
    }

    var stepKey: StepKey { StepKey(step: step, turn: turn) }
}

/// `turn/step` when there is a turn, else just the step.
public struct StepKey: Hashable, Sendable {
    public var step: Int?
    public var turn: Int?

    public init(step: Int?, turn: Int?) {
        self.step = step
        self.turn = turn
    }
}
