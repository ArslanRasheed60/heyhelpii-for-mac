import CoreGraphics
import Foundation

/// The quadratic arc every companion and pen flight follows.
public struct PointingFlightPath: Sendable, Hashable {
    public struct Pose: Sendable, Hashable {
        public var position: CGPoint
        public var rotationDegrees: Double
        public var scale: CGFloat

        public init(position: CGPoint, rotationDegrees: Double, scale: CGFloat) {
            self.position = position
            self.rotationDegrees = rotationDegrees
            self.scale = scale
        }
    }

    public var startPosition: CGPoint
    public var endPosition: CGPoint
    public var controlPoint: CGPoint
    public var totalFrames: Int

    public init(
        from start: CGPoint, to end: CGPoint,
        minimumDuration: Double = CursorConstants.flightDefaultMinimumDuration,
        minimumArc: CGFloat = CursorConstants.flightDefaultMinimumArc
    ) {
        let distance = hypot(end.x - start.x, end.y - start.y)
        startPosition = start
        endPosition = end
        totalFrames = max(
            1,
            Self.truncatedFrames(
                duration: Self.flightDuration(distance: distance, minimumDuration: minimumDuration)))
        let arc = max(min(distance * CursorConstants.flightArcDistanceFactor, CursorConstants.flightArcCap), minimumArc)
        controlPoint = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 - arc)
    }

    public static func flightDuration(distance: CGFloat, minimumDuration: Double) -> Double {
        min(
            max(Double(distance / CursorConstants.flightSpeedDivisor), minimumDuration),
            CursorConstants.flightMaximumDuration)
    }

    static func truncatedFrames(duration: Double) -> Int { Int(duration / CursorConstants.flightFrameInterval) }

    public var duration: Double { Double(totalFrames) / 60 }

    public var completionDelay: Double { Double(totalFrames + 1) / 60 }

    /// The pose at linear progress, clamped to 0…1.
    public func pose(atProgress progress: Double) -> Pose {
        Self.pose(
            progress: progress, start: startPosition, control: controlPoint, end: endPosition,
            scale: 1 + CursorConstants.flightScaleAmplitude * CGFloat(sin(.pi * min(max(progress, 0), 1))))
    }

    public static func smoothstep(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    static func pose(progress: Double, start: CGPoint, control: CGPoint, end: CGPoint, scale: CGFloat) -> Pose {
        let t = min(max(progress, 0), 1)
        let eased = CGFloat(smoothstep(t))
        let rest = 1 - eased
        let position = CGPoint(
            x: rest * rest * start.x + 2 * rest * eased * control.x + eased * eased * end.x,
            y: rest * rest * start.y + 2 * rest * eased * control.y + eased * eased * end.y)
        let tangent = CGVector(
            dx: 2 * rest * (control.x - start.x) + 2 * eased * (end.x - control.x),
            dy: 2 * rest * (control.y - start.y) + 2 * eased * (end.y - control.y))
        return Pose(
            position: position,
            rotationDegrees: Double(atan2(tangent.dy, tangent.dx)) * 180 / .pi
                + CursorConstants.flightRotationOffsetDegrees,
            scale: scale)
    }

    /// One pose per step, each with rotation unwrapped to within ±180° of the one before. The last sample time is
    /// clamped to the flight's duration.
    public func poses(step: Double = CursorConstants.planSampleStep) -> [Pose] {
        let flightDuration = duration
        let count = max(1, Int((flightDuration / step).rounded(.up)))
        var poses: [Pose] = []
        poses.reserveCapacity(count + 1)
        for index in 0...count {
            var pose = pose(atProgress: min(Double(index) * step, flightDuration) / flightDuration)
            if let previous = poses.last?.rotationDegrees {
                while pose.rotationDegrees - previous > 180 { pose.rotationDegrees -= 360 }
                while pose.rotationDegrees - previous < -180 { pose.rotationDegrees += 360 }
            }
            poses.append(pose)
        }
        return poses
    }
}

/// The frame count and per-tick pose of the 60 Hz timer flight used while detached.
///
/// Unlike the path builder this count has no minimum of one; every caller's minimum duration keeps it above zero.
public struct TimerFlight: Sendable, Hashable {
    public var path: PointingFlightPath
    public var totalFrames: Int

    public init(
        from start: CGPoint, to end: CGPoint,
        minimumDuration: Double = CursorConstants.flightDefaultMinimumDuration,
        minimumArc: CGFloat = CursorConstants.flightDefaultMinimumArc
    ) {
        path = PointingFlightPath(from: start, to: end, minimumDuration: minimumDuration, minimumArc: minimumArc)
        totalFrames = PointingFlightPath.truncatedFrames(
            duration: PointingFlightPath.flightDuration(
                distance: hypot(end.x - start.x, end.y - start.y), minimumDuration: minimumDuration))
    }

    public func pose(atFrame frame: Int) -> PointingFlightPath.Pose {
        path.pose(atProgress: Double(frame) / Double(totalFrames))
    }
}

/// The 84-frame arc from the notch to the pointer, homing on a moving target.
public struct UndockFlight: Sendable, Hashable {
    public var start: CGPoint
    public var startScale: CGFloat
    public var endScale: CGFloat

    public init(
        start: CGPoint, startScale: CGFloat = CursorConstants.dockedBadgeRelativeScale, endScale: CGFloat = 1
    ) {
        self.start = start
        self.startScale = startScale
        self.endScale = endScale
    }

    public static var totalFrames: Int { CursorConstants.undockFrames }

    public func pose(atFrame frame: Int, target: CGPoint) -> PointingFlightPath.Pose {
        let t = Double(frame) / Double(Self.totalFrames)
        let eased = CGFloat(PointingFlightPath.smoothstep(t))
        let control = CGPoint(
            x: start.x + CursorConstants.undockControlOffset.dx,
            y: (start.y + target.y) / 2 + CursorConstants.undockControlOffset.dy)
        return PointingFlightPath.pose(
            progress: t, start: start, control: control, end: target,
            scale: startScale + (endScale - startScale) * eased)
    }

    public static func settledRotation(from rotation: Double) -> Double {
        var delta = (rotation - CursorConstants.restingRotationDegrees)
            .truncatingRemainder(dividingBy: CursorConstants.undockSettleModulus)
        if delta > CursorConstants.undockSettleWrap {
            delta -= CursorConstants.undockSettleModulus
        } else if delta < -CursorConstants.undockSettleWrap {
            delta += CursorConstants.undockSettleModulus
        }
        if delta < 0 { delta += CursorConstants.undockSettleModulus }
        return rotation - delta
    }
}
