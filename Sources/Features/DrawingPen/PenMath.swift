import CoreGraphics
import CursorMotionKit
import Foundation

extension CGPoint {
    static func - (point: CGPoint, other: CGPoint) -> CGVector {
        CGVector(dx: point.x - other.x, dy: point.y - other.y)
    }

    static func + (point: CGPoint, offset: CGVector) -> CGPoint {
        CGPoint(x: point.x + offset.dx, y: point.y + offset.dy)
    }
}

extension CGVector {
    static func + (lhs: CGVector, rhs: CGVector) -> CGVector { CGVector(dx: lhs.dx + rhs.dx, dy: lhs.dy + rhs.dy) }

    static func - (lhs: CGVector, rhs: CGVector) -> CGVector { CGVector(dx: lhs.dx - rhs.dx, dy: lhs.dy - rhs.dy) }

    static func * (vector: CGVector, scalar: CGFloat) -> CGVector {
        CGVector(dx: vector.dx * scalar, dy: vector.dy * scalar)
    }

    static func / (vector: CGVector, scalar: CGFloat) -> CGVector {
        CGVector(dx: vector.dx / scalar, dy: vector.dy / scalar)
    }

    var length: CGFloat { hypot(dx, dy) }
}

/// `ScreenDrawingUnitBezier`: a CSS-style easing as six polynomial coefficients.
public struct PenUnitBezier: Sendable, Hashable {
    let ax: Double
    let bx: Double
    let cx: Double
    let ay: Double
    let by: Double
    let cy: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        cx = 3 * x1
        bx = 3 * (x2 - x1) - cx
        ax = 1 - cx - bx
        cy = 3 * y1
        by = 3 * (y2 - y1) - cy
        ay = 1 - cy - by
    }

    public init(_ ease: PenStrokeEase) {
        self.init(x1: ease.x1, y1: ease.y1, x2: ease.x2, y2: ease.y2)
    }

    private func x(_ t: Double) -> Double { ((ax * t + bx) * t + cx) * t }

    private func y(_ t: Double) -> Double { ((ay * t + by) * t + cy) * t }

    private func dx(_ t: Double) -> Double { (3 * ax * t + 2 * bx) * t + cx }

    /// The eased value at input `x`, clamped to 0…1.
    public func value(at input: Double) -> Double { y(solve(min(1, max(0, input)))) }

    private func solve(_ target: Double) -> Double {
        var t = target
        for _ in 0..<PenConstants.newtonSteps {
            let error = x(t) - target
            if abs(error) < PenConstants.solveTolerance { return t }
            let slope = dx(t)
            if abs(slope) < PenConstants.solveTolerance { break }
            t -= error / slope
        }
        var low = 0.0
        var high = 1.0
        t = target
        for _ in 0..<PenConstants.bisectionSteps {
            let current = x(t)
            if abs(current - target) < PenConstants.solveTolerance { return t }
            if target <= current { high = t } else { low = t }
            t = (low + high) / 2
        }
        return t
    }
}

/// The critically damped chase of the ink tip, shared by the trajectory and the follower.
public enum PenChase {
    public static func smoothTime(distance: CGFloat) -> CGFloat {
        PenConstants.chaseSmoothBase
            + PenConstants.chaseSmoothRange * min(1, distance / PenConstants.chaseSmoothDistance)
    }

    /// `2π / smooth`, in radians per second.
    public static func angularFrequency(distance: CGFloat) -> CGFloat {
        2 * .pi / smoothTime(distance: distance)
    }

    public struct Step: Sendable, Hashable {
        /// Offset from the target after the step.
        public var offset: CGVector
        public var velocity: CGVector
    }

    /// An exact critically damped step for the frequency the current distance gives.
    public static func step(position: CGPoint, velocity: CGVector, target: CGPoint, dt: Double) -> Step {
        let delta = position - target
        let w = angularFrequency(distance: delta.length)
        let dt = CGFloat(dt)
        let decay = exp(-w * dt)
        let c = velocity + delta * w
        return Step(offset: (delta + c * dt) * decay, velocity: (velocity - c * (w * dt)) * decay)
    }
}

/// Where the ink tip is on a timed polyline.
enum PenPolyline {
    static func cumulativeLengths(_ points: [CGPoint]) -> [CGFloat] {
        var lengths: [CGFloat] = []
        lengths.reserveCapacity(points.count)
        for (index, point) in points.enumerated() {
            lengths.append(index == 0 ? 0 : lengths[index - 1] + (point - points[index - 1]).length)
        }
        return lengths
    }

    /// `nil` only when there are no points. A polyline of no length holds its first point.
    static func tip(
        points: [CGPoint], lengths: [CGFloat], beginTime: Double, duration: Double, timing: PenUnitBezier, at t: Double
    ) -> CGPoint? {
        guard points.count > 1, let total = lengths.last, total > 0 else { return points.first }
        let progress = min(1, max(0, (t - beginTime) / duration))
        let distance = CGFloat(timing.value(at: progress)) * total
        var k = 1
        while k < points.count - 1, lengths[k] < distance { k += 1 }
        let span = max(0.001, lengths[k] - lengths[k - 1])
        let f = min(1, max(0, (distance - lengths[k - 1]) / span))
        return CGPoint(
            x: points[k - 1].x + (points[k].x - points[k - 1].x) * f,
            y: points[k - 1].y + (points[k].y - points[k - 1].y) * f)
    }
}

/// Conversions between ink, pen and global points.
public enum PenCoordinates {
    /// `(clamp(ink.x × ppu + 8, 20, width − 20), clamp(ink.y × ppu + 12, 20, height − 20))`, local.
    public static func penPoint(ink: CGPoint, pointsPerUnit: CGFloat, in size: CGSize) -> CGPoint {
        CursorPlacement.parkPosition(CGPoint(x: ink.x * pointsPerUnit, y: ink.y * pointsPerUnit), in: size)
    }

    /// `(minX + ink.x × ppu, maxY − ink.y × ppu)`: on the ink line, no offset and no clamp.
    public static func followerGlobal(ink: CGPoint, pointsPerUnit: CGFloat, frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + ink.x * pointsPerUnit, y: frame.maxY - ink.y * pointsPerUnit)
    }

    public static func global(fromLocal local: CGPoint, frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + local.x, y: frame.maxY - local.y)
    }

    public static func local(fromGlobal global: CGPoint, frame: CGRect) -> CGPoint {
        CGPoint(x: global.x - frame.minX, y: frame.maxY - global.y)
    }
}
