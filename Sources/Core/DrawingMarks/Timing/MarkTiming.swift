import CoreGraphics
import Foundation

/// How long a mark takes and how far it moves the next one's start, in seconds at pace 1.
public struct MarkDuration: Sendable, Hashable {
    public var dur: Double
    public var adv: Double

    public init(dur: Double, adv: Double) {
        self.dur = dur
        self.adv = adv
    }
}

/// The pacer's estimates. They read the raw points, so they can differ from what is painted.
public enum MarkTiming {
    public static let marqueeDuration = 0.55
    public static let eraseDuration = 0.4
    public static let repaintPace = 0.55
    public static let glideDuration = 0.5

    private static func rawLength(_ pts: [CGPoint]?) -> Double {
        guard let pts else { return 0 }
        return HandGeometry.length(pts)
    }

    /// `natural(m)`: `together` zeroes the advance and keeps the duration.
    public static func natural(_ m: Mark, pen: PenConfig = .screen) -> MarkDuration {
        let alone = naturalAlone(m, pen: pen)
        return m.together == true ? MarkDuration(dur: alone.dur, adv: 0) : alone
    }

    private static func naturalAlone(_ m: Mark, pen: PenConfig) -> MarkDuration {
        var dur = 0.3
        switch m.kind {
        case .edit:
            let e = m.estimate ?? editEstimate(kind: m.op?.kind, touched: nil, pen: pen)
            return MarkDuration(dur: e, adv: e)
        case .line:
            if m.dash != nil, m.marquee != nil { return MarkDuration(dur: marqueeDuration, adv: marqueeDuration * 0.8) }
            let l = rawLength(m.pts)
            dur = m.dash != nil ? Swift.min(0.9, 0.2 + l / 900) : pen.duration(forLength: l)
        case .arrow:
            let d = pen.duration(forLength: rawLength(m.pts))
            return MarkDuration(dur: d + 0.16, adv: d + 0.1)
        case .circle, .ellipse:
            let rx = (m.r.truthy ?? m.rx).truthy ?? 10, ry = (m.r.truthy ?? m.ry).truthy ?? 10
            dur = m.outline == false ? 0.3 : pen.duration(forLength: Double.pi * (rx + ry) * 1.06)
        case .rect:
            dur = m.outline == false ? 0.3 : pen.duration(forLength: 2 * (abs(m.w ?? 0) + abs(m.h ?? 0)))
        case .poly:
            if m.marquee != nil, m.outline == false { return MarkDuration(dur: marqueeDuration, adv: 0) }
            let closed = (m.pts ?? []) + (m.pts?.first.map { [$0] } ?? [])
            dur = m.outline == false ? 0.3 : pen.duration(forLength: rawLength(closed))
        case .path:
            let d = m.d
            if d == nil || JS.hasLowercaseCommands(d!) {
                dur = 0.4
            } else {
                let numbers = JS.numbers(in: d!)
                var pts: [CGPoint] = []
                var i = 0
                while i + 1 < numbers.count {
                    pts.append(CGPoint(x: numbers[i], y: numbers[i + 1]))
                    i += 2
                }
                dur = pen.duration(forLength: rawLength(pts))
            }
        case .dot:
            return MarkDuration(dur: 0.25, adv: 0.06)
        case .highlight:
            dur = 0.35
        case .text, .label3d:
            let n = Double(JS.length(m.text ?? "undefined"))
            return MarkDuration(dur: 0.4 + n * 0.015, adv: (0.35 + n * 0.012) * 0.7)
        case .molecule:
            dur = 0.6
        case .stage3d:
            return MarkDuration(dur: 0.35, adv: 0.12)
        case .image:
            return MarkDuration(dur: 0.5, adv: 0.3)
        case .window:
            return MarkDuration(dur: 0.45, adv: 0.3)
        case .part3d:
            return MarkDuration(dur: 0.65, adv: 0.12)
        case .motion3d, .camera3d, .tick3d:
            return MarkDuration(dur: 0, adv: 0)
        default:
            break
        }
        return MarkDuration(dur: dur, adv: dur * 0.7)
    }

    /// The screen canvas draws one ink stroke at a time: `adv = max(adv, dur + 0.03)` for anything with an outline but
    /// dots and a 3D part's copies and groups. It overrides `together`'s zero on outlined marks.
    public static func sequential(_ m: Mark, pen: PenConfig = .screen) -> MarkDuration {
        let nat = natural(m, pen: pen)
        let partCopy = m.kind == .part3d && (m.copyOf?.isTruthy == true || m.partKind == "group")
        if m.outline != false, m.kind != .dot, !partCopy {
            return MarkDuration(dur: nat.dur, adv: Swift.max(nat.adv, nat.dur + 0.03))
        }
        return nat
    }

    /// `n>1 ? min(0.05, 0.5/(n−1)) : 0`; brisk `min(0.03, 0.3/(n−1))`.
    public static func eraseStagger(count n: Int, brisk: Bool) -> Double {
        n > 1 ? Swift.min(brisk ? 0.03 : 0.05, (brisk ? 0.3 : 0.5) / Double(n - 1)) : 0
    }

    /// An edit's length at pace 1. `touched` nil means not yet known.
    public static func editEstimate(kind: EditKind?, touched: [Mark]?, pen: PenConfig = .screen) -> Double {
        if kind == .turn { return 0 }
        if let touched, touched.isEmpty { return kind == .startOver ? 0.02 : 0.05 }
        switch kind {
        case .erase:
            guard let touched else { return 0.6 }
            return eraseDuration + eraseStagger(count: touched.count, brisk: false) * Double(touched.count - 1)
        case .startOver:
            guard let touched else { return 0.7 }
            return eraseDuration + eraseStagger(count: touched.count, brisk: true) * Double(touched.count - 1)
        case .move, .moveTo, .scale:
            return glideDuration
        case .highlight:
            return 0.6
        case .recolor, .restyle:
            guard let touched else { return 0.6 }
            var t = 0.0, end = 0.0
            for m in touched {
                let nat = natural(m, pen: pen)
                end = Swift.max(end, t + nat.dur * repaintPace)
                t += nat.adv * repaintPace
            }
            return Swift.max(0.3, end)
        default:
            return 0.3
        }
    }

    /// The unpaced step estimate of `draw()`.
    public static func stepEstimate(_ m: Mark) -> Double {
        switch m.kind {
        case .dot: return 0.05
        case .text, .label3d: return 0.3 + Double(JS.length(m.text ?? "undefined")) * 0.01
        case .molecule: return 0.6
        case .part3d, .stage3d: return 0.12
        case .motion3d, .camera3d, .tick3d: return 0
        case .edit: return m.estimate ?? 0.3
        default: return 0.3
        }
    }

    public static let unpacedStepBudget = 2.6
}

/// The cursor's flight before a mark's ink. Reset only with a new stream.
public struct PenFlightTracker: Sendable, Hashable {
    public private(set) var penAt: CGPoint?
    public private(set) var landsAt = 0.0

    public init() {}

    /// How long the pen flies to reach this mark; 0 for marks the pen does not visit, and those do not move it.
    public mutating func flight(toward m: Mark) -> Double {
        if m.role == .type || m.role == .copy || m.role == .open || m.role == .handoff || (m.role == .button && m.kind == .dot) { return 0 }
        if m.kind == .dot, (m.r.truthy ?? 3) < 1 { return 0 }
        guard let box = MarkBoxes.markBox(m) else { return 0 }
        let centre = box.centre
        let from = penAt
        penAt = centre
        guard let from else { return 0.45 }
        let far = MarkMath.distance(from, centre)
        return far < 110 ? 0 : Swift.min(0.55, 0.2 + far / 2400)
    }

    /// Applies the barrier to a clock: the mark waits for the last landing, and a flight moves the landing. Returns the ink's start.
    public mutating func start(for m: Mark, clock: Double) -> Double {
        let flight = flight(toward: m)
        var start = Swift.max(clock, landsAt)
        if flight > 0 {
            start += flight
            landsAt = start
        }
        return start
    }
}
