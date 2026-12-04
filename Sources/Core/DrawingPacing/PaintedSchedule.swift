/// A CSS-style timing curve as its four control numbers.
public struct AnimationCurve: Sendable, Equatable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    public static let screenPen = AnimationCurve(0.35, 0.2, 0.55, 0.95)
    public static let defaultPen = AnimationCurve(0.4, 0.1, 0.3, 1)
    public static let easeOut = AnimationCurve(0, 0, 0.58, 1)
    public static let editMotion = AnimationCurve(0.455, 0.03, 0.515, 0.955)  // Host curve for edits
}

public enum AnimationName: String, Sendable, Equatable, Codable {
    case pen, marquee, fadein, pop, swipe, write, grow, set
}

/// One stroke of the real centreline.
public enum PaintedStroke: Sendable, Equatable {
    /// A centreline too short to outline: nothing is painted and its duration is 0.
    case empty
    case plain(length: Double)
    /// Each piece draws its own `pen`. The pieces start spread over `span = min(0.9, 0.2 + len/900)`.
    case dashed(length: Double, pieceLengths: [Double])
}

/// One sequential run of a `path` mark.
public enum PaintedPathRun: Sendable, Equatable {
    case stroke(PaintedStroke)
    /// A run with no length: a `pop` that takes 0.04 s of the sequence.
    case point
}

/// What the painter actually draws for a mark, as far as timing cares. Lengths come from the real wobbled centreline,
/// not the raw points `NaturalTiming` reads.
public enum PaintedGeometry: Sendable, Equatable {
    case line(PaintedStroke)
    case marqueeLine
    case arrow(shaft: PaintedStroke, headLength: Double, hasLabel: Bool = false)
    /// Circle, ellipse, rect or poly. `outline == nil` is `outline:false`.
    case shape(outline: PaintedStroke?, hasFill: Bool)
    case marqueeTint
    case path(runs: [PaintedPathRun], outline: Bool = true, hasFill: Bool = false)
    case dot
    case highlight
    /// Text or `label3d`. `characterCount` is the painted length in UTF-16 units. Use `writtenText` for style `caps`.
    case text(characterCount: Int)
    case molecule
    case image
    case window
    case stage3d
    case part3d
    /// `tick3d`, `motion3d` or `camera3d`.
    case instant
    /// A kind the painter does not know: an error in the engine, nothing painted.
    case unpainted

    public static func writtenText(_ text: String, caps: Bool = false) -> PaintedGeometry {
        guard caps else { return .text(characterCount: text.utf16.count) }
        return .text(characterCount: max(0, 2 * text.uppercased().utf16.count - 1))
    }
}

/// One animation of a mark, unscaled and relative to the mark's ink start.
public struct PaintedStep: Sendable, Equatable {
    public var name: AnimationName
    public var duration: Double
    public var offset: Double

    public init(name: AnimationName, duration: Double, offset: Double) {
        self.name = name
        self.duration = duration
        self.offset = offset
    }
}

/// The animations a mark declares and the `D` it reports for `placed`. Offsets inside a mark are not scaled by pace.
public struct PaintPlan: Sendable, Equatable {
    public var steps: [PaintedStep]
    public var duration: Double
    /// How far painting moves the painter's clock. An arrow leaves it at the head's start. A paced mark resets the clock
    /// on release, so only the whole-card path sees this.
    public var clockShift: Double

    public init(steps: [PaintedStep], duration: Double, clockShift: Double = 0) {
        self.steps = steps
        self.duration = duration
        self.clockShift = clockShift
    }
}

extension PaintedGeometry {
    private static let washDuration = 0.35
    private static let washDelayUnderOutline = 0.18
    private static let fillOnlyReturn = 0.3
    private static let pathPointPop = 0.2
    private static let pathPointAdvance = 0.04
    private static let arrowLabelFade = 0.3

    public func plan(pen: PenProfile = .screen) -> PaintPlan {
        switch self {
        case .line(let stroke):
            let drawn = Self.steps(of: stroke, at: 0, pen: pen)
            return PaintPlan(steps: drawn.steps, duration: drawn.duration)
        case .marqueeLine:
            return PaintPlan(
                steps: [PaintedStep(name: .marquee, duration: PacingConstants.marqueeDuration, offset: 0)],
                duration: PacingConstants.marqueeDuration)
        case .arrow(let shaft, let headLength, let hasLabel):
            let drawnShaft = Self.steps(of: shaft, at: 0, pen: pen)
            // The head starts after the shaft's unscaled time, whatever the pace. pacing Example M
            let headOffset = drawnShaft.duration
            let drawnHead = Self.steps(of: .plain(length: headLength), at: headOffset, pen: pen)
            var steps = drawnShaft.steps + drawnHead.steps
            if hasLabel {
                steps.append(
                    PaintedStep(
                        name: .fadein, duration: Self.arrowLabelFade, offset: headOffset + drawnHead.duration))
            }
            return PaintPlan(steps: steps, duration: drawnHead.duration, clockShift: headOffset)
        case .shape(let outline, let hasFill):
            var steps: [PaintedStep] = []
            if hasFill {
                steps.append(
                    PaintedStep(
                        name: .fadein, duration: Self.washDuration,
                        offset: outline == nil ? 0 : Self.washDelayUnderOutline))
            }
            guard let outline else { return PaintPlan(steps: steps, duration: Self.fillOnlyReturn) }
            let drawn = Self.steps(of: outline, at: 0, pen: pen)
            return PaintPlan(steps: steps + drawn.steps, duration: drawn.duration)
        case .marqueeTint:
            return PaintPlan(
                steps: [PaintedStep(name: .marquee, duration: PacingConstants.marqueeDuration, offset: 0)],
                duration: Self.fillOnlyReturn)
        case .path(let runs, let outline, let hasFill):
            var steps: [PaintedStep] = []
            if hasFill {
                steps.append(
                    PaintedStep(
                        name: .fadein, duration: Self.washDuration, offset: outline ? Self.washDelayUnderOutline : 0))
            }
            guard outline, !runs.isEmpty else { return PaintPlan(steps: steps, duration: Self.fillOnlyReturn) }
            var total = 0.0
            for run in runs {
                switch run {
                case .point:
                    steps.append(PaintedStep(name: .pop, duration: Self.pathPointPop, offset: total))
                    total += Self.pathPointAdvance
                case .stroke(let stroke):
                    let drawn = Self.steps(of: stroke, at: total, pen: pen)
                    steps += drawn.steps
                    total += drawn.duration
                }
            }
            return PaintPlan(steps: steps, duration: total)
        case .dot:
            return PaintPlan(steps: [PaintedStep(name: .pop, duration: 0.25, offset: 0)], duration: 0.12)
        case .highlight:
            return PaintPlan(steps: [PaintedStep(name: .swipe, duration: 0.35, offset: 0)], duration: 0.35)
        case .text(let count):
            let count = Double(count)
            return PaintPlan(
                steps: [PaintedStep(name: .write, duration: 0.4 + 0.015 * count, offset: 0)],
                duration: 0.35 + 0.012 * count)
        case .molecule:
            return PaintPlan(steps: [PaintedStep(name: .fadein, duration: 0.6, offset: 0)], duration: 0.6)
        case .image:
            return PaintPlan(steps: [PaintedStep(name: .fadein, duration: 0.5, offset: 0)], duration: 0.5)
        case .window:
            return PaintPlan(steps: [PaintedStep(name: .fadein, duration: 0.45, offset: 0)], duration: 0.45)
        case .stage3d:
            return PaintPlan(steps: [PaintedStep(name: .fadein, duration: 0.35, offset: 0)], duration: 0.12)
        case .part3d:
            return PaintPlan(steps: [PaintedStep(name: .grow, duration: 0.65, offset: 0)], duration: 0.12)
        case .instant:
            return PaintPlan(steps: [PaintedStep(name: .set, duration: 0.01, offset: 0)], duration: 0)
        case .unpainted:
            return PaintPlan(steps: [], duration: 0)
        }
    }

    private static func steps(
        of stroke: PaintedStroke, at offset: Double, pen: PenProfile
    ) -> (steps: [PaintedStep], duration: Double) {
        switch stroke {
        case .empty:
            return ([], 0)
        case .plain(let length):
            let duration = pen.duration(forLength: length)
            return ([PaintedStep(name: .pen, duration: duration, offset: offset)], duration)
        case .dashed(let length, let pieceLengths):
            let span = min(0.9, 0.2 + length / 900)
            let pieceCount = Double(max(1, pieceLengths.count))
            let steps = pieceLengths.enumerated().map { index, pieceLength in
                PaintedStep(
                    name: .pen, duration: pen.duration(forLength: pieceLength),
                    offset: offset + span * Double(index) / pieceCount)
            }
            return (steps, span)
        }
    }
}

extension PacedMark {
    /// The painter's geometry when the mapping layer gave none: raw values standing in for the real centreline.
    /// Exact for fills, dots and text; an estimate for anything the painter wobbles.
    public func resolvedPaintedGeometry() -> PaintedGeometry {
        if let painted { return painted }
        switch shape {
        case .line(let points, let dash, let marquee):
            if dash && marquee { return .marqueeLine }
            let length = NaturalTiming.polylineLength(points)
            return .line(dash ? .dashed(length: length, pieceLengths: [length]) : .plain(length: length))
        case .arrow(let points):
            // Every normal head is short enough to get the pen's floor. pacing Example M
            return .arrow(shaft: .plain(length: NaturalTiming.polylineLength(points)), headLength: 0)
        case .circle(let radius, let radiusX, let radiusY), .ellipse(let radius, let radiusX, let radiusY):
            guard outline else { return .shape(outline: nil, hasFill: hasFill) }
            let rx = radius.flatMap { $0 != 0 ? $0 : nil } ?? radiusX.flatMap { $0 != 0 ? $0 : nil } ?? 10
            let ry = radius.flatMap { $0 != 0 ? $0 : nil } ?? radiusY.flatMap { $0 != 0 ? $0 : nil } ?? 10
            return .shape(outline: .plain(length: .pi * (rx + ry) * 1.06), hasFill: hasFill)
        case .rect(let width, let height):
            guard outline else { return .shape(outline: nil, hasFill: hasFill) }
            return .shape(outline: .plain(length: 2 * (abs(width ?? 0) + abs(height ?? 0))), hasFill: hasFill)
        case .poly(let points, let marquee):
            if marquee && !outline { return .marqueeTint }
            guard outline else { return .shape(outline: nil, hasFill: hasFill) }
            let closed = points + (points.first.map { [$0] } ?? [])
            return .shape(outline: .plain(length: NaturalTiming.polylineLength(closed)), hasFill: hasFill)
        case .path:
            return .path(runs: [.stroke(.plain(length: naturalPathLength))], outline: outline, hasFill: hasFill)
        case .dot:
            return .dot
        case .highlight:
            return .highlight
        case .text(let text), .label3d(let text):
            return .writtenText(text)
        case .molecule:
            return .molecule
        case .image:
            return .image
        case .window:
            return .window
        case .stage3d:
            return .stage3d
        case .part3d:
            return .part3d
        case .motion3d, .camera3d, .tick3d:
            return .instant
        case .scene3d, .edit, .other:
            return .unpainted
        }
    }

    private var naturalPathLength: Double {
        guard case .path(let data) = shape else { return 0 }
        let numbers = NaturalTiming.pathNumbers(data ?? "")
        var points: [CanvasPoint?] = []
        var index = 0
        while index + 1 < numbers.count {
            points.append(CanvasPoint(numbers[index], numbers[index + 1]))
            index += 2
        }
        return NaturalTiming.polylineLength(points)
    }
}

/// An animation as declared to the host: both numbers rounded to 2 decimals. The host begins it at declaration time
/// plus `delay`.
public struct DeclaredAnimation: Sendable, Equatable {
    public var name: AnimationName
    public var duration: Double
    public var delay: Double
    public var curve: AnimationCurve
    /// The same step before scaling and rounding.
    public var step: PaintedStep
}

/// `placed[i]`, both ends rounded to 3 decimals.
public struct PlacedInterval: Sendable, Equatable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var length: Double { end - start }
}

/// When a mark's ink runs, ready for a painter.
public struct PaintedSchedule: Sendable, Equatable {
    /// `st0`, unrounded.
    public var start: Double
    public var scale: Double
    public var animations: [DeclaredAnimation]
    public var placed: PlacedInterval
    /// `D·s`, unrounded: what `placed` measures from `st0`.
    public var placedDuration: Double
    /// When the last animation really ends. `placed` understates arrows: it measures only the head's length from `st0`.
    public var realEnd: Double

    public init(plan: PaintPlan, start: Double, pace: Double, declaredAt: Double, pen: PenProfile = .screen) {
        let scale = max(pace, PacingConstants.painterPaceFloor)
        self.start = start
        self.scale = scale
        animations = plan.steps.map { step in
            DeclaredAnimation(
                name: step.name,
                duration: JSNumeric.fixed(step.duration * scale, places: 2),
                delay: JSNumeric.fixed(start + step.offset - declaredAt, places: 2),
                curve: step.name == .pen ? pen.curve : .easeOut,
                step: step
            )
        }
        placed = PlacedInterval(
            start: JSNumeric.fixed(start, places: 3),
            end: JSNumeric.fixed(start + plan.duration * scale, places: 3)
        )
        placedDuration = plan.duration * scale
        realEnd = plan.steps.reduce(start + plan.duration * scale) { end, step in
            max(end, start + step.offset + step.duration * scale)
        }
    }
}

/// How long an edit takes at pace `p` when the marks it touches are not known.
///
/// With known marks the session works it out from them. Without an editor plugged in, `highlight` always ends up here,
/// because its timing depends on the marks the editor would draw for it.
public enum EditTiming {
    /// `estimate` is the pace-1 estimate. Erase, start over and glides.
    public static func took(kind: EditOperation.Kind, count: Int?, estimate: Double, pace: Double) -> Double {
        if count == 0 { return 0 }
        switch kind {
        case .turn:
            return 0
        case .erase, .startOver:
            let brisk = kind == .startOver
            let touched = count ?? 1
            return PacingConstants.eraseDuration * pace
                + NaturalTiming.eraseStagger(count: touched, brisk: brisk) * Double(touched - 1)
        case .move, .moveTo, .scale:
            return PacingConstants.glideDuration * pace
        case .highlight, .recolor, .restyle, .other:
            return estimate * pace
        }
    }
}
