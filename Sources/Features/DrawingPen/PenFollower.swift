import CoreGraphics
import CursorMotionKit
import Foundation

/// `ScreenDrawingPenFollower`: the cursor chasing one stroke when the pen cannot be used. One per overlay.
///
/// No flights, no turn, no scale and no (8, 12) offset. Each new stroke restarts it outright, keeping only the velocity.
public final class PenFollower: CursorPenStrokeFollower {
    public private(set) var strokePoints: [CGPoint] = []
    public private(set) var cumulativeLengths: [CGFloat] = []
    public private(set) var strokeStartTime = 0.0
    public private(set) var strokeDurationSeconds = PenConstants.minimumStrokeDuration
    public private(set) var penTiming = PenUnitBezier(PenConstants.followerDefaultCurve)
    public private(set) var velocity = CGVector.zero
    public private(set) var lastStepTime: Double?

    public init() {}

    public func begin(stroke: PenStrokeMessage, localPoints: [CGPoint]) {
        strokePoints = localPoints
        cumulativeLengths = PenPolyline.cumulativeLengths(localPoints)
        strokeStartTime = stroke.startTime
        strokeDurationSeconds = max(PenConstants.minimumStrokeDuration, stroke.durationSeconds)
        penTiming = PenUnitBezier(stroke.ease)
        lastStepTime = nil
    }

    /// On the done step the position is the target itself.
    public func step(now t: Double, from position: CGPoint) -> (position: CGPoint, isDone: Bool) {
        let elapsed = lastStepTime.map { t - $0 } ?? PenConstants.followerFirstStep
        let dt = min(PenConstants.followerMaximumStep, max(0, elapsed))
        lastStepTime = t

        let target =
            PenPolyline.tip(
                points: strokePoints, lengths: cumulativeLengths, beginTime: strokeStartTime,
                duration: strokeDurationSeconds, timing: penTiming, at: t) ?? position
        let step = PenChase.step(position: position, velocity: velocity, target: target, dt: dt)
        velocity = step.velocity

        let isDone =
            t >= strokeStartTime + strokeDurationSeconds
            && step.offset.length < PenConstants.followerSettleDistance
            && velocity.length < PenConstants.followerSettleSpeed
        if isDone {
            velocity = .zero
            return (target, true)
        }
        return (target + step.offset, false)
    }
}
