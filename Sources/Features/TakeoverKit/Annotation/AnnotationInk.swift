import CoreGraphics
import Foundation

public struct AnnotationInkSample: Sendable, Equatable {
    public var point: CGPoint
    public var time: TimeInterval

    public init(point: CGPoint, time: TimeInterval) {
        self.point = point
        self.time = time
    }
}

/// One run of connected segments at one gray level. `level` is out of 128.
public struct AnnotationInkRun: Sendable, Equatable {
    public var level: Int
    public var points: [CGPoint]
}

/// The comet tail's math, separate from drawing.
public enum AnnotationInk {
    public static let sampleSpacing: Double = 2.5
    public static let maximumSamplesPerSegment = 48
    public static let knotFloor: Double = 0.0001
    public static let grayLevels = 128.0

    /// Some point is still within the fade.
    public static func isAlive(strokes: [AnnotationStroke], now: TimeInterval, fade: TimeInterval) -> Bool {
        guard fade > 0 else { return false }
        return strokes.contains { $0.pointTimes.contains { now - $0 <= fade } }
    }

    /// Point alpha: `max(0, 1 - age / fade)`.
    public static func alpha(pointTime: TimeInterval, now: TimeInterval, fade: TimeInterval) -> Double {
        guard fade > 0 else { return 0 }
        return max(0, 1 - (now - pointTime) / fade)
    }

    /// The tail still on screen plus the point just before it, so the oldest live segment keeps its start.
    public static func visibleRange(times: [TimeInterval], now: TimeInterval, fade: TimeInterval) -> Range<Int>? {
        guard fade > 0, let first = times.firstIndex(where: { now - $0 < fade }) else { return nil }
        return max(0, first - 1)..<times.count
    }

    /// Time interpolates along the samples.
    public static func smoothed(points: [CGPoint], times: [TimeInterval]) -> [AnnotationInkSample] {
        guard points.count == times.count, let first = points.first else { return [] }
        guard points.count > 1 else { return [AnnotationInkSample(point: first, time: times[0])] }
        var output = [AnnotationInkSample(point: first, time: times[0])]
        for index in 0..<(points.count - 1) {
            let p1 = points[index], p2 = points[index + 1]
            let p0 = index > 0 ? points[index - 1] : CGPoint(x: 2 * p1.x - p2.x, y: 2 * p1.y - p2.y)
            let p3 = index + 2 < points.count ? points[index + 2] : CGPoint(x: 2 * p2.x - p1.x, y: 2 * p2.y - p1.y)
            let samples = min(maximumSamplesPerSegment, max(1, Int((AnnotationEngine.distance(p1, p2) / sampleSpacing).rounded())))
            for step in 1...samples {
                let fraction = Double(step) / Double(samples)
                output.append(AnnotationInkSample(
                    point: catmullRom(p0, p1, p2, p3, fraction: fraction),
                    time: times[index] + (times[index + 1] - times[index]) * fraction))
            }
        }
        return output
    }

    private static func catmullRom(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, fraction: Double) -> CGPoint {
        func knot(_ a: CGPoint, _ b: CGPoint) -> Double { max(knotFloor, AnnotationEngine.distance(a, b).squareRoot()) }
        func mix(_ a: CGPoint, _ b: CGPoint, _ ta: Double, _ tb: Double, _ t: Double) -> CGPoint {
            let w = (t - ta) / (tb - ta)
            return CGPoint(x: a.x + (b.x - a.x) * w, y: a.y + (b.y - a.y) * w)
        }
        let t0 = 0.0
        let t1 = t0 + knot(p0, p1)
        let t2 = t1 + knot(p1, p2)
        let t3 = t2 + knot(p2, p3)
        let t = t1 + (t2 - t1) * fraction
        let a1 = mix(p0, p1, t0, t1, t)
        let a2 = mix(p1, p2, t1, t2, t)
        let a3 = mix(p2, p3, t2, t3, t)
        let b1 = mix(a1, a2, t0, t2, t)
        let b2 = mix(a2, a3, t1, t3, t)
        return mix(b1, b2, t1, t2, t)
    }

    /// Segments grouped by `round(mean alpha × 128)`. Consecutive equal levels stroke together; level 0 draws nothing.
    public static func runs(samples: [AnnotationInkSample], now: TimeInterval, fade: TimeInterval) -> [AnnotationInkRun] {
        guard samples.count >= 2 else { return [] }
        var runs: [AnnotationInkRun] = []
        for index in 0..<(samples.count - 1) {
            let a = alpha(pointTime: samples[index].time, now: now, fade: fade)
            let b = alpha(pointTime: samples[index + 1].time, now: now, fade: fade)
            let level = Int((((a + b) / 2) * grayLevels).rounded())
            if let last = runs.indices.last, runs[last].level == level {
                runs[last].points.append(samples[index + 1].point)
            } else {
                runs.append(AnnotationInkRun(level: level, points: [samples[index].point, samples[index + 1].point]))
            }
        }
        return runs.filter { $0.level > 0 }
    }

    /// Ink bounds inset by `-(width / 2 + 2)`. nil with no points.
    public static func inkRect(samples: [AnnotationInkSample], lineWidth: CGFloat) -> CGRect? {
        guard !samples.isEmpty else { return nil }
        let inset = -(lineWidth / 2 + 2)
        return AnnotationGesture.boundingBox(of: samples.map(\.point)).insetBy(dx: inset, dy: inset)
    }
}
