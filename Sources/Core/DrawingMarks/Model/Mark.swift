import CoreGraphics
import Foundation

/// A mark's `do`. Any other string is kept: it paints nothing and reports an error.
public struct MarkKind: RawRepresentable, Sendable, Hashable, Codable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }

    public static let line: MarkKind = "line"
    public static let arrow: MarkKind = "arrow"
    public static let path: MarkKind = "path"
    public static let circle: MarkKind = "circle"
    public static let ellipse: MarkKind = "ellipse"
    public static let rect: MarkKind = "rect"
    public static let poly: MarkKind = "poly"
    public static let dot: MarkKind = "dot"
    public static let highlight: MarkKind = "highlight"
    public static let text: MarkKind = "text"
    public static let edit: MarkKind = "edit"
    public static let molecule: MarkKind = "molecule"
    public static let image: MarkKind = "image"
    public static let window: MarkKind = "window"
    public static let stage3d: MarkKind = "stage3d"
    public static let part3d: MarkKind = "part3d"
    public static let label3d: MarkKind = "label3d"
    public static let tick3d: MarkKind = "tick3d"
    public static let motion3d: MarkKind = "motion3d"
    public static let camera3d: MarkKind = "camera3d"

    /// No mark is ever made with it.
    static let scene3d: MarkKind = "scene3d"

    /// A kind whose `do` ends in `3d`.
    public var is3D: Bool { rawValue.hasSuffix("3d") }
}

/// What a mark is for. Any other string is kept as given.
public struct MarkRole: RawRepresentable, Sendable, Hashable, Codable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }

    public static let point: MarkRole = "point"
    public static let target: MarkRole = "target"
    public static let hover: MarkRole = "hover"
    public static let type: MarkRole = "type"
    public static let copy: MarkRole = "copy"
    public static let open: MarkRole = "open"
    public static let handoff: MarkRole = "handoff"
    public static let button: MarkRole = "button"
    public static let label: MarkRole = "label"
    public static let num: MarkRole = "num"
    public static let cheer: MarkRole = "cheer"
    public static let frame: MarkRole = "frame"
    public static let ring: MarkRole = "ring"
    public static let underline: MarkRole = "underline"
    public static let check: MarkRole = "check"
    public static let cross: MarkRole = "cross"
    public static let strike: MarkRole = "strike"
    public static let scroll: MarkRole = "scroll"
    public static let connect: MarkRole = "connect"
    public static let trace: MarkRole = "trace"
    public static let tie: MarkRole = "tie"
    public static let paper: MarkRole = "paper"
    public static let photo: MarkRole = "photo"
    public static let source: MarkRole = "source"
    public static let key: MarkRole = "key"
    public static let stage: MarkRole = "stage"
    public static let sfx: MarkRole = "sfx"
    public static let tourJob: MarkRole = "tourjob"
    public static let tourTuck: MarkRole = "tourtuck"
    public static let tourNotch: MarkRole = "tournotch"
    public static let tourFade: MarkRole = "tourfade"
    public static let tourAsks: MarkRole = "tourasks"
}

/// `pen marker pencil brush`, with their sizes and alphas.
public enum Brush: String, Sendable, Hashable, Codable, CaseIterable {
    case pen, marker, pencil, brush

    public var size: Double {
        switch self {
        case .pen: return 2.8
        case .marker: return 8
        case .pencil: return 1.8
        case .brush: return 6
        }
    }

    public var alpha: Double {
        switch self {
        case .pen: return 1
        case .marker: return 0.9
        case .pencil: return 0.85
        case .brush: return 0.95
        }
    }
}

public enum TextAnchor: String, Sendable, Hashable, Codable {
    case start, middle, end
}

/// The text style names: `style` is a free string, and an unknown one falls back to the hand face.
public enum TextStyle {
    public static let hand = "hand"
    public static let title = "title"
    public static let body = "body"
    public static let mono = "mono"
    public static let caps = "caps"
    public static let ui = "ui"
    public static let serif = "serif"
}

/// `[maxW, maxH]`: wrap then shrink. A missing height never limits.
public struct TextFit: Sendable, Hashable, Codable {
    public var width: Double
    public var height: Double
    public init(_ width: Double, _ height: Double = .infinity) {
        self.width = width
        self.height = height
    }
}

/// A text weight as written: a number, or a name the host reads (`bold` 700, `normal` 400).
public struct TextWeight: Sendable, Hashable, Codable, ExpressibleByIntegerLiteral {
    public var label: String
    public init(label: String) { self.label = label }
    public init(_ value: Double) { label = JS.string(value) }
    public init(integerLiteral value: Int) { label = String(value) }

    /// The number the host resolves.
    public var value: Int {
        switch label {
        case "bold": return 700
        case "normal": return 400
        default:
            let digits = label.prefix { $0.isNumber }
            return Int(digits).flatMap { $0 == 0 ? nil : $0 } ?? 400
        }
    }
}

/// `dash`: `true` for the default on-length, or a length.
public enum DashSpec: Sendable, Hashable, Codable {
    case automatic
    case length(Double)

    /// The on-length: `max(8, size×3)` when automatic.
    public func onLength(size: Double) -> Double {
        switch self {
        case .automatic: return Swift.max(8, size * 3)
        case .length(let l): return l
        }
    }
}

/// `bend`: `true` is 0.15; a fraction of the chord; a magnitude above 1 means canvas units.
public enum ArrowBend: Sendable, Hashable, Codable {
    case automatic
    case amount(Double)
}

public struct GlowSpec: Sendable, Hashable, Codable {
    public var opacity: Double
    public var radius: Double
    public init(opacity: Double, radius: Double) {
        self.opacity = opacity
        self.radius = radius
    }
}

/// `marquee: [x, y, w, h, radius]`: the box the host opens a frame to.
public struct MarqueeBox: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var radius: Double
    public init(x: Double, y: Double, w: Double, h: Double, radius: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.radius = radius
    }
}

/// `tieTo: [x, y, w, h, gap, pad]`: the box a tie arrow reaches for.
public struct TieTarget: Sendable, Hashable, Codable {
    public var box: Box
    public var gap: Double
    public var pad: Double
    public init(box: Box, gap: Double, pad: Double) {
        self.box = box
        self.gap = gap
        self.pad = pad
    }
}

/// `__result` of a program's edit mark.
public struct EditResult: Sendable, Hashable, Codable {
    public var ok: Bool
    public var error: String?
    public var touched: [String]
    public var duration: Double
}

/// One mark of a drawing, in canvas units. Options merge onto it key by key, so any option can override a default.
///
/// Property names follow the program's option keys, with these exceptions: `kind` is `do`, `partKind` is a 3D part's `kind`, `motion` is a
/// 3D mark's `op`, and the engine's internal `__` fields have plain names.
public struct Mark: Sendable, Hashable, Codable {
    public var kind: MarkKind

    // Geometry
    public var pts: [CGPoint]?
    public var at: CGPoint?
    public var r: Double?
    public var rx: Double?
    public var ry: Double?
    public var w: Double?
    public var h: Double?
    public var rot: Double?
    public var d: String?
    public var shift: CGPoint?
    public var smooth: Bool?
    public var close: Bool?

    // Text
    public var text: String?
    public var link: String?
    public var style: String?
    public var size: Double?
    public var weight: TextWeight?
    public var anchor: TextAnchor?
    public var baseline: String?
    public var top: Bool?
    public var fit: TextFit?
    public var wrap: Double?
    public var lineHeight: Double?
    public var place: Bool?
    public var knockout: Bool?

    // Ink
    public var tone: String?
    public var fill: String?
    public var fillAlpha: Double?
    public var alpha: Double?
    public var brush: Brush?
    public var outline: Bool?
    public var wash: Bool?
    public var wobble: Double?
    public var bow: String?
    public var jitter: Double?
    public var taper: Double?
    public var glow: GlowSpec?
    public var dash: DashSpec?
    public var dashGap: Double?
    public var marquee: MarqueeBox?
    public var head: Double?
    public var headAngle: Double?
    public var bend: ArrowBend?
    public var label: String?
    public var labelDx: Double?
    public var labelDy: Double?
    public var labelSize: Double?
    public var under: Bool?

    // Program
    public var role: MarkRole?
    public var together: Bool?
    public var snd: String?
    public var step: Double?
    public var turn: Int?
    public var say: String?
    public var piece: String?
    public var payload: String?
    public var ring: Double?
    public var box: Box?
    public var tieTo: TieTarget?

    // Credits and windows
    public var onWindow: CGPoint?
    public var sourceLine: Double?
    public var sourceSize: Double?
    public var sourcePlate: Bool?
    public var inner: Box?
    public var header: Double?
    public var pad: Double?
    public var title: String?
    public var board: String?
    public var bg: String?
    public var tint: String?
    public var tintAlpha: Double?
    public var query: String?
    public var smiles: String?
    public var bond: Double?

    // Edits
    public var op: EditOp?

    // 3D, read by the 3D stage only.
    public var id: String?
    public var stage: String?
    public var partKind: String?
    public var pos: MarkValue?
    public var rotate3: MarkValue?
    public var scale3: MarkValue?
    public var material: MarkValue?
    public var parent: String?
    public var params: MarkValue?
    public var three: MarkValue?
    public var recipe: MarkValue?
    public var name: String?
    public var copyOf: MarkValue?
    public var point: MarkValue?
    public var follow: MarkValue?
    public var side: MarkValue?
    public var ink: String?
    public var card: MarkValue?
    public var cardWindow: Box?
    public var camera: MarkValue?
    public var look: MarkValue?
    public var motion: MarkValue?

    /// Keys this model does not know, kept so nothing a program set is lost.
    public var extra: MarkOptions?

    public var xf: MarkTransform?
    public var xfBeforeZoom: MarkTransform?
    public var dashOverride: DashSpec?
    public var estimate: Double?
    public var isSkipped: Bool = false
    public var isErased: Bool = false
    public var isDropped: Bool = false
    public var isPassed: Bool = false
    public var isTied: Bool = false
    public var isAligned: Bool = false
    public var result: EditResult?
    public var scheduledStart: Double?
    public var scheduledPace: Double?

    public init(kind: MarkKind) { self.kind = kind }

    public init(kind: MarkKind, options: MarkOptions) {
        self.kind = kind
        apply(options)
    }

    /// `do === 'dot' && fillAlpha === 0 && outline === false`: counts as drawn, shows no ink.
    public var isHostSpot: Bool { kind == .dot && fillAlpha == 0 && outline == false }

    static let pointingRoles: Set<MarkRole> = [.point, .target, .hover, .type, .ring, .frame, .underline, .check, .cross, .strike, .scroll, .label, .num, .connect, .trace]

    /// Means nothing once the screen changes.
    public var pointsAtScreen: Bool {
        if kind == .highlight { return true }
        guard let role else { return false }
        return Mark.pointingRoles.contains(role)
    }

    /// Means the same over any screen. A `stage3d` mark itself is not one.
    public var isCardMark: Bool {
        role == .paper || role == .photo || (kind == .image && role != .source) || kind == .scene3d || kind == .part3d || kind == .label3d || stage != nil
    }

    /// The mark's 3D test in `cardsNow`.
    var isCard3D: Bool { kind == .scene3d || kind == .part3d || kind == .label3d || kind == .stage3d || stage != nil }

    /// Neither pointing nor a picture of its own.
    static let notAPictureRoles: Set<MarkRole> = [.cheer, .source, .key, .tie, .sfx, .button, .type, .copy, .open, .handoff]

    /// `turn/step`, the key marks of a beat share. A mark with no turn is known by its step alone.
    var stepKey: String? {
        if let turn, turn != 0 { return String(turn) + "/" + (step.map(JS.string) ?? "undefined") }
        return step.map(JS.string)
    }
}
