/// The speed of the pen: `pen(L) = clamp(base + L/per, min, max)`, with `L` in canvas units.
public struct PenProfile: Sendable, Equatable {
    public var per: Double
    public var base: Double
    public var minimum: Double
    public var maximum: Double
    public var curve: AnimationCurve

    public init(per: Double, base: Double, minimum: Double, maximum: Double, curve: AnimationCurve) {
        self.per = per
        self.base = base
        self.minimum = minimum
        self.maximum = maximum
        self.curve = curve
    }

    public static let screen = PenProfile(per: 1400, base: 0.25, minimum: 0.3, maximum: 1.4, curve: .screenPen)
    /// The engine's own default.
    public static let engineDefault = PenProfile(per: 600, base: 0, minimum: 0.14, maximum: 0.7, curve: .defaultPen)

    public func duration(forLength length: Double) -> Double {
        max(minimum, min(maximum, base + length / per))
    }
}

/// `natural(m)`: the pacer's estimate of a mark's stroke time and of how far it pushes the next mark.
///
/// It reads the raw point list. The painter reads the real centreline and for arrows and text uses different numbers
/// again (`PaintedGeometry`), so the two are kept apart deliberately.
public struct NaturalTiming: Sendable, Equatable {
    public var dur: Double
    public var adv: Double

    public init(dur: Double, adv: Double) {
        self.dur = dur
        self.adv = adv
    }

    private static let writingAdvanceFactor = 0.7  // Adv = 0.7·dur on most rows
    private static let fillDuration = 0.3
    private static let circleLengthFactor = 1.06
    private static let defaultRadius = 10.0

    /// `together` zeroes the advance before the sequential rule runs, so on the canvas it only bites on outline-less
    /// marks and dots.
    public static func of(_ mark: PacedMark, pen: PenProfile = .screen) -> NaturalTiming {
        let alone = natural(mark, pen: pen)
        return mark.together ? NaturalTiming(dur: alone.dur, adv: 0) : alone
    }

    /// What the pacer receives on the screen canvas: `adv = max(adv, dur + 0.03)` for ink strokes.
    public static func sequential(_ mark: PacedMark, pen: PenProfile = .screen) -> NaturalTiming {
        let timing = of(mark, pen: pen)
        guard takesSequentialSpacing(mark) else { return timing }
        return NaturalTiming(dur: timing.dur, adv: max(timing.adv, timing.dur + PacingConstants.sequentialClearance))
    }

    private static func takesSequentialSpacing(_ mark: PacedMark) -> Bool {
        guard mark.outline else { return false }
        switch mark.shape {
        case .dot, .part3d(isCopyOrGroup: true):
            return false
        default:
            return true
        }
    }

    private static func natural(_ mark: PacedMark, pen: PenProfile) -> NaturalTiming {
        switch mark.shape {
        case .edit(let operation):
            let estimate = mark.editEstimate ?? editEstimate(kind: operation.kind, touched: nil, pen: pen)
            return NaturalTiming(dur: estimate, adv: estimate)
        case .line(let points, let dash, let marquee):
            if dash && marquee {
                return NaturalTiming(
                    dur: PacingConstants.marqueeDuration,
                    adv: PacingConstants.marqueeDuration * PacingConstants.marqueeAdvanceFactor
                )
            }
            let length = polylineLength(points)
            return scaled(dash ? min(0.9, 0.2 + length / 900) : pen.duration(forLength: length))
        case .arrow(let points):
            let stroke = pen.duration(forLength: polylineLength(points))
            return NaturalTiming(dur: stroke + 0.16, adv: stroke + 0.1)
        case .circle(let radius, let radiusX, let radiusY), .ellipse(let radius, let radiusX, let radiusY):
            guard mark.outline else { return scaled(fillDuration) }
            let rx = firstNonZero(radius, radiusX) ?? defaultRadius
            let ry = firstNonZero(radius, radiusY) ?? defaultRadius
            return scaled(pen.duration(forLength: .pi * (rx + ry) * circleLengthFactor))
        case .rect(let width, let height):
            guard mark.outline else { return scaled(fillDuration) }
            return scaled(pen.duration(forLength: 2 * (abs(width ?? 0) + abs(height ?? 0))))
        case .poly(let points, let marquee):
            if marquee && !mark.outline { return NaturalTiming(dur: PacingConstants.marqueeDuration, adv: 0) }
            guard mark.outline else { return scaled(fillDuration) }
            return scaled(pen.duration(forLength: polylineLength(points + (points.first.map { [$0] } ?? []))))
        case .path(let data):
            if hasLowercaseCommand(data) { return scaled(0.4) }
            return scaled(pen.duration(forLength: polylineLength(pathPoints(data))))
        case .dot:
            return NaturalTiming(dur: 0.25, adv: 0.06)
        case .highlight:
            return scaled(0.35)
        case .text(let text), .label3d(let text):
            let count = Double(text.utf16.count)
            return NaturalTiming(dur: 0.4 + count * 0.015, adv: (0.35 + count * 0.012) * writingAdvanceFactor)
        case .molecule:
            return scaled(0.6)
        case .stage3d:
            return NaturalTiming(dur: 0.35, adv: 0.12)
        case .image:
            return NaturalTiming(dur: 0.5, adv: 0.3)
        case .window:
            return NaturalTiming(dur: 0.45, adv: 0.3)
        case .part3d:
            return NaturalTiming(dur: 0.65, adv: 0.12)
        case .motion3d, .camera3d, .tick3d:
            return NaturalTiming(dur: 0, adv: 0)
        case .scene3d, .other:
            return scaled(fillDuration)
        }
    }

    private static func scaled(_ dur: Double) -> NaturalTiming {
        NaturalTiming(dur: dur, adv: dur * writingAdvanceFactor)
    }

    private static func firstNonZero(_ a: Double?, _ b: Double?) -> Double? {
        if let a, a != 0 { return a }
        if let b, b != 0 { return b }
        return nil
    }

    // MARK: Edit estimate

    public static func eraseStagger(count: Int, brisk: Bool) -> Double {
        guard count > 1 else { return 0 }
        let stagger = brisk ? PacingConstants.briskEraseStagger : PacingConstants.eraseStagger
        let spread = brisk ? PacingConstants.briskEraseSpread : PacingConstants.eraseSpread
        return min(stagger, spread / Double(count - 1))
    }

    /// How long an edit takes at pace 1, given the marks it touches. `touched == nil` means not known yet.
    public static func editEstimate(
        kind: EditOperation.Kind?, touched: [PacedMark]?, pen: PenProfile = .screen
    ) -> Double {
        if kind == .turn { return 0 }
        if touched?.isEmpty == true { return kind == .startOver ? 0.02 : 0.05 }
        switch kind {
        case .erase:
            guard let count = touched?.count else { return 0.6 }
            return PacingConstants.eraseDuration + eraseStagger(count: count, brisk: false) * Double(count - 1)
        case .startOver:
            guard let count = touched?.count else { return 0.7 }
            return PacingConstants.eraseDuration + eraseStagger(count: count, brisk: true) * Double(count - 1)
        case .move, .moveTo, .scale:
            return PacingConstants.glideDuration
        case .highlight:
            return 0.6
        case .recolor, .restyle:
            guard let touched else { return 0.6 }
            var time = 0.0
            var end = 0.0
            for mark in touched {
                let timing = of(mark, pen: pen)
                end = max(end, time + timing.dur * PacingConstants.repaintPace)
                time += timing.adv * PacingConstants.repaintPace
            }
            return max(0.3, end)
        case .turn, .other, .none:
            return 0.3
        }
    }

    // MARK: Geometry

    /// Missing points break the polyline without adding length.
    static func polylineLength(_ points: [CanvasPoint?]) -> Double {
        var length = 0.0
        for index in points.indices.dropFirst() {
            if let a = points[index - 1], let b = points[index] {
                let segment = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
                if segment.isFinite { length += segment }
            }
        }
        return length
    }

    private static func hasLowercaseCommand(_ data: String?) -> Bool {
        let units = Array((data ?? "undefined").utf8)
        var index = 0
        while index < units.count {
            let unit = units[index]
            if unit == UInt8(ascii: "e"), index + 1 < units.count, units[index + 1] == UInt8(ascii: "-") {
                index += 2  // exponents are not commands
                continue
            }
            if (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(unit) { return true }
            index += 1
        }
        return false
    }

    /// Pairs of numbers from the path data, in order, whatever the commands between them.
    private static func pathPoints(_ data: String?) -> [CanvasPoint?] {
        let numbers = pathNumbers(data ?? "")
        var points: [CanvasPoint?] = []
        var index = 0
        while index + 1 < numbers.count {
            points.append(CanvasPoint(numbers[index], numbers[index + 1]))
            index += 2
        }
        return points
    }

    /// Scans for an optional minus, optional digits, an optional point, then at least one digit.
    static func pathNumbers(_ data: String) -> [Double] {
        let units = Array(data.utf8)
        let isDigit = { (unit: UInt8) in (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(unit) }
        var numbers: [Double] = []
        var index = 0
        while index < units.count {
            let start = index
            var cursor = index
            if units[cursor] == UInt8(ascii: "-") { cursor += 1 }
            let digitsStart = cursor
            while cursor < units.count, isDigit(units[cursor]) { cursor += 1 }
            let hasWhole = cursor > digitsStart
            if cursor + 1 < units.count, units[cursor] == UInt8(ascii: "."), isDigit(units[cursor + 1]) {
                cursor += 1
                while cursor < units.count, isDigit(units[cursor]) { cursor += 1 }
            } else if !hasWhole {
                index = start + 1
                continue
            }
            if let value = Double(String(decoding: units[start..<cursor], as: UTF8.self)) {
                numbers.append(value)
            }
            index = cursor
        }
        return numbers
    }
}

/// How long a line lasts when no audio length is known. `decisions: System speech line length`
public enum LineLengthEstimate {
    public static func seconds(forWords words: Int) -> Double {
        let estimate = PacingConstants.estimatedLineBase + PacingConstants.estimatedLinePerWord * Double(words)
        return min(PacingConstants.estimatedLineMaximum, max(PacingConstants.estimatedLineMinimum, estimate))
    }

    /// Words come from `split(whereSeparator: \.isWhitespace)` on Characters, not the JS `\s` rule the engine's own
    /// word count uses.
    public static func seconds(forText text: String) -> Double {
        seconds(forWords: text.split(whereSeparator: \.isWhitespace).count)
    }
}
