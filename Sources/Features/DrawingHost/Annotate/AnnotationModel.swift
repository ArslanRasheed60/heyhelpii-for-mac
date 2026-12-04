import CoreGraphics
import Foundation

public enum AnnotationConstants {
    public static let pollInterval = 1.0 / 60
    public static let startThreshold: CGFloat = 8
    public static let pointSpacing: CGFloat = 1.5
    public static let lineWidth: CGFloat = 8
    public static let defaultViewWidth: CGFloat = 16
    public static let fadeSeconds = 1.0
    public static let defaultViewFade = 2.0
    public static let dwellRadius: CGFloat = 12
    public static let dwellMinimum = 0.35
    public static let baseAlpha: CGFloat = 0.55
    public static let panelLevel = 1000
    public static let collectionBehaviorRawValue: UInt = 0x1 | 0x10 | 0x100
    public static let timerDeferral = 1.5
    public static let smoothingSpacing = 2.5
    public static let smoothingCap = 48
    public static let knotFloor = 0.0001
    public static let maskLevels = 128.0
    public static let minimumHold = 0.5
    public static let screenshotUnderAlpha: CGFloat = 0.22
    public static let screenshotUnderScale: CGFloat = 1.35
    public static let screenshotAlpha: CGFloat = 0.55
    public static let screenshotJPEG = 0.8
    public static let twinCount = 4

    /// Cursor colour choices 0…3.
    public static let colorChoices: [(r: CGFloat, g: CGFloat, b: CGFloat)] = [
        (1, 0.298, 0.298), (0.2, 0.502, 1), (0.831, 0.627, 0.090), (0.149, 0.761, 0.506),
    ]
}

public struct DwellEvent: Sendable, Equatable {
    public var location: CGPoint
    public var duration: Double
}

/// `AnnotationStroke`, in global AppKit points.
public struct AnnotationStroke: Sendable, Equatable {
    public var points: [CGPoint]
    public var pointTimes: [Double]
    public var startTime: Double
    public var endTime: Double
    public var dwellEvents: [DwellEvent] = []
}

/// The state machine without panels or timers: Idle → Armed → Inking → Ended.
public struct AnnotationSession: Sendable {
    public private(set) var strokes: [AnnotationStroke] = []
    public private(set) var isWatching = false
    public private(set) var holdStart: CGPoint?
    public private(set) var hasStarted = false
    private var lastSampled: CGPoint?
    private var dwellAnchor: CGPoint?
    private var dwellAnchorTime = 0.0

    public init() {}

    public mutating func start(at location: CGPoint) {
        self = AnnotationSession()
        isWatching = true
        holdStart = location
    }

    public enum SampleResult: Sendable, Equatable {
        case ignored
        /// The stroke just began: create overlays, then update.
        case strokeStarted
        case updated
    }

    public mutating func sample(_ p: CGPoint, at t: Double) -> SampleResult {
        guard isWatching else { return .ignored }
        if !hasStarted {
            guard let holdStart, distance(p, holdStart) >= AnnotationConstants.startThreshold else { return .ignored }
            hasStarted = true
            strokes.append(AnnotationStroke(points: [holdStart, p], pointTimes: [t, t], startTime: t, endTime: t))
            lastSampled = p
            dwellAnchor = p
            dwellAnchorTime = t
            return .strokeStarted
        }
        trackDwell(p, at: t)
        if lastSampled == nil || distance(p, lastSampled!) >= AnnotationConstants.pointSpacing {
            strokes[strokes.count - 1].points.append(p)
            strokes[strokes.count - 1].pointTimes.append(t)
            strokes[strokes.count - 1].endTime = t
            lastSampled = p
        }
        return .updated
    }

    private mutating func trackDwell(_ p: CGPoint, at t: Double) {
        guard let anchor = dwellAnchor else {
            dwellAnchor = p
            dwellAnchorTime = t
            return
        }
        if distance(p, anchor) > AnnotationConstants.dwellRadius {
            recordDwell(at: t)
            dwellAnchor = p
            dwellAnchorTime = t
        }
    }

    private mutating func recordDwell(at t: Double) {
        guard let anchor = dwellAnchor, !strokes.isEmpty, t - dwellAnchorTime >= AnnotationConstants.dwellMinimum else { return }
        strokes[strokes.count - 1].dwellEvents.append(DwellEvent(location: anchor, duration: t - dwellAnchorTime))
    }

    /// Release: strokes stay for the turn to read.
    public mutating func end(at t: Double) {
        recordDwell(at: t)
        isWatching = false
        holdStart = nil
        hasStarted = false
        lastSampled = nil
        dwellAnchor = nil
    }

    public mutating func cancel() { self = AnnotationSession() }

    /// Fade positive and any point still within it.
    public func isInkAlive(now: Double, fade: Double = AnnotationConstants.fadeSeconds) -> Bool {
        fade > 0 && strokes.contains { $0.pointTimes.contains { now - $0 < fade } }
    }
}

func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

/// One smoothed point with its time. Centripetal Catmull-Rom [I from the shape of the math].
public struct SmoothedPoint: Sendable, Equatable {
    public var point: CGPoint
    public var time: Double
}

public enum AnnotationSmoothing {
    /// Phantom endpoints `2·p − q`, knots `sqrt(hypot)` floored at 0.0001, samples per segment
    /// `min(48, max(1, round(distance / 2.5)))`, time interpolated along the samples.
    public static func smooth(points: [CGPoint], times: [Double]) -> [SmoothedPoint] {
        guard points.count > 2, points.count == times.count else {
            return zip(points, times).map { SmoothedPoint(point: $0, time: $1) }
        }
        let first = CGPoint(x: 2 * points[0].x - points[1].x, y: 2 * points[0].y - points[1].y)
        let n = points.count
        let last = CGPoint(x: 2 * points[n - 1].x - points[n - 2].x, y: 2 * points[n - 1].y - points[n - 2].y)
        let all = [first] + points + [last]
        var out = [SmoothedPoint(point: points[0], time: times[0])]
        for i in 1..<(all.count - 2) {
            let (p0, p1, p2, p3) = (all[i - 1], all[i], all[i + 1], all[i + 2])
            let samples = min(AnnotationConstants.smoothingCap, max(1, Int((Double(distance(p1, p2)) / AnnotationConstants.smoothingSpacing).rounded())))
            let t0 = 0.0
            let t1 = t0 + knot(p0, p1), t2 = t1 + knot(p1, p2), t3 = t2 + knot(p2, p3)
            for s in 1...samples {
                let f = Double(s) / Double(samples)
                let t = t1 + (t2 - t1) * f
                let point = catmull(p0, p1, p2, p3, t0, t1, t2, t3, t)
                out.append(SmoothedPoint(point: point, time: times[i - 1] + (times[i] - times[i - 1]) * f))
            }
        }
        return out
    }

    private static func knot(_ a: CGPoint, _ b: CGPoint) -> Double {
        max(AnnotationConstants.knotFloor, Double(distance(a, b)).squareRoot())
    }

    private static func catmull(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t0: Double, _ t1: Double, _ t2: Double, _ t3: Double, _ t: Double) -> CGPoint {
        func mix(_ a: CGPoint, _ b: CGPoint, _ ta: Double, _ tb: Double) -> CGPoint {
            let w = CGFloat((t - ta) / (tb - ta))
            return CGPoint(x: a.x + (b.x - a.x) * w, y: a.y + (b.y - a.y) * w)
        }
        let a1 = mix(p0, p1, t0, t1), a2 = mix(p1, p2, t1, t2), a3 = mix(p2, p3, t2, t3)
        let b1 = mix(a1, a2, t0, t2), b2 = mix(a2, a3, t1, t3)
        return mix(b1, b2, t1, t2)
    }

    /// Point alpha `max(0, 1 − (now − t) / fade)`. Segment level `round(mean × 128)`.
    public static func alpha(at time: Double, now: Double, fade: Double) -> Double { max(0, 1 - (now - time) / fade) }
    public static func level(_ a: Double, _ b: Double) -> Int { Int((((a + b) / 2) * AnnotationConstants.maskLevels).rounded()) }
}
