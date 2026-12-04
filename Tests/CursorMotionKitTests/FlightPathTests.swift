import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite("Flight path")
struct FlightPathTests {
    private func path(distance: CGFloat, minimumDuration: Double = 0.6) -> PointingFlightPath {
        PointingFlightPath(from: .zero, to: CGPoint(x: distance, y: 0), minimumDuration: minimumDuration)
    }

    /// `duration = min(max(distance / 800, minDuration), 1.4)`, `totalFrames = max(1, Int(duration / (1/60)))`.
    @Test(arguments: [
        (CGFloat(0), 36), (40, 36), (200, 36), (400, 36), (480, 36), (500, 37), (600, 45), (800, 60), (960, 72),
        (1000, 75), (1120, 84), (1200, 84), (2000, 84),
    ])
    func framesForDistance(distance: CGFloat, frames: Int) {
        #expect(path(distance: distance).totalFrames == frames)
    }

    /// Truncation, not rounding: 500 pt asks for 0.625 s, which is 37.5 frames.
    @Test func framesTruncate() {
        let flight = path(distance: 500)
        #expect(flight.totalFrames == 37)
        #expect(close(flight.duration, 37.0 / 60))
    }

    /// Overrides: guided target 0.48, pen fly-home and pen depart 0.35.
    @Test func minimumDurationOverrides() {
        #expect(path(distance: 10, minimumDuration: 0.48).totalFrames == 28)
        #expect(path(distance: 10, minimumDuration: 0.35).totalFrames == 21)
        #expect(path(distance: 400, minimumDuration: 0.35).totalFrames == 30)
    }

    @Test func defaultsAreSixTenthsAndNoArcFloor() {
        let flight = PointingFlightPath(from: .zero, to: CGPoint(x: 5, y: 0))
        #expect(flight.totalFrames == 36)
        #expect(flight.controlPoint == CGPoint(x: 2.5, y: -1))
    }

    @Test(arguments: [
        (CGFloat(40), CGFloat(8)), (200, 40), (400, 80), (600, 80), (800, 80), (960, 80),
    ])
    func arcLift(distance: CGFloat, lift: CGFloat) {
        let flight = PointingFlightPath(from: CGPoint(x: 100, y: 500), to: CGPoint(x: 100 + distance, y: 500))
        #expect(close(flight.controlPoint.y, 500 - lift))
        #expect(close(flight.controlPoint.x, 100 + distance / 2))
    }

    /// `minArc` raises the arc above the distance rule.
    @Test func minimumArc() {
        let flight = PointingFlightPath(from: .zero, to: CGPoint(x: 100, y: 0), minimumArc: 50)
        #expect(flight.controlPoint.y == -50)
        let unaffected = PointingFlightPath(from: .zero, to: CGPoint(x: 1000, y: 0), minimumArc: 50)
        #expect(unaffected.controlPoint.y == -80)
    }

    /// "The arc always bows up on screen, regardless of travel direction."
    @Test(arguments: [
        (CGPoint(x: 500, y: 500), CGPoint(x: 100, y: 500)),
        (CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 500)),
        (CGPoint(x: 100, y: 500), CGPoint(x: 100, y: 100)),
    ])
    func arcBowsUp(start: CGPoint, end: CGPoint) {
        let flight = PointingFlightPath(from: start, to: end)
        #expect(flight.controlPoint.y < (start.y + end.y) / 2)
        #expect(flight.controlPoint.x == (start.x + end.x) / 2)
    }

    /// Actual duration `totalFrames / 60`. Completion at `(totalFrames + 1) / 60`.
    @Test func durationAndCompletion() {
        let flight = path(distance: 800)
        #expect(flight.duration == 1)
        #expect(close(flight.completionDelay, 61.0 / 60))
    }

    @Test func poseAtStartMiddleEnd() {
        let flight = PointingFlightPath(from: CGPoint(x: 100, y: 500), to: CGPoint(x: 900, y: 500))
        let control = flight.controlPoint

        let start = flight.pose(atProgress: 0)
        #expect(start.position == CGPoint(x: 100, y: 500))
        #expect(start.scale == 1)

        // e(0.5) = 0.5, so u = 0.5 and the point is ¼ start + ½ control + ¼ end.
        let middle = flight.pose(atProgress: 0.5)
        #expect(close(middle.position.x, 500))
        #expect(close(middle.position.y, 0.25 * 500 + 0.5 * control.y + 0.25 * 500))
        #expect(close(middle.scale, 1.3))

        let end = flight.pose(atProgress: 1)
        #expect(end.position == CGPoint(x: 900, y: 500))
        #expect(close(end.scale, 1))
    }

    @Test func progressIsClamped() {
        let flight = path(distance: 500)
        #expect(flight.pose(atProgress: -1) == flight.pose(atProgress: 0))
        #expect(flight.pose(atProgress: 2) == flight.pose(atProgress: 1))
    }

    /// `e = t²(3 − 2t)` eases position while scale uses raw `t`: 1 + 0.3 sin(π t).
    @Test func positionEasedScaleRaw() {
        let flight = PointingFlightPath(from: .zero, to: CGPoint(x: 1000, y: 0))
        let t = 0.25
        let e = t * t * (3 - 2 * t)
        #expect(close(PointingFlightPath.smoothstep(t), 0.15625))
        let u = 1 - e
        let pose = flight.pose(atProgress: t)
        #expect(close(pose.position.x, CGFloat(2 * u * e * 500 + e * e * 1000)))
        #expect(close(pose.scale, CGFloat(1 + 0.3 * sin(.pi * 0.25))))
    }

    /// Rotation is `atan2(tangent.y, tangent.x)·180/π + 90`: 0 is pointing up, clockwise from there.
    @Test func rotationFollowsTheHeading() {
        // Mid flight on a level path the tangent is purely horizontal.
        let rightward = PointingFlightPath(from: .zero, to: CGPoint(x: 1000, y: 0)).pose(atProgress: 0.5)
        #expect(close(rightward.rotationDegrees, 90))
        let leftward = PointingFlightPath(from: CGPoint(x: 1000, y: 0), to: .zero).pose(atProgress: 0.5)
        #expect(close(leftward.rotationDegrees, 270))
        // Going straight up the screen, top-left space, the tangent points to −y.
        let upward = PointingFlightPath(from: CGPoint(x: 0, y: 1000), to: .zero).pose(atProgress: 0.5)
        #expect(close(upward.rotationDegrees, 0))
    }

    /// Sample step 1/120, `max(1, ceil(duration / step))` intervals, time `min(i × step, duration)`.
    @Test func poseListSamples() {
        let flight = path(distance: 800)
        let poses = flight.poses()
        #expect(poses.count == 121)
        #expect(poses.first?.position == CGPoint.zero)
        #expect(close(poses.last!.position, CGPoint(x: 800, y: 0)))
        #expect(close(poses[60].scale, 1.3))
    }

    @Test func poseListClampsItsLastSample() {
        let flight = path(distance: 800)
        let poses = flight.poses(step: 0.3)
        // ceil(1 / 0.3) = 4 intervals; the last sample is clamped to 1 s instead of 1.2 s.
        #expect(poses.count == 5)
        #expect(close(poses[4].position, CGPoint(x: 800, y: 0)))
    }

    /// "After the first pose, rotation unwraps to within ±180° of the previous."
    @Test func poseListUnwrapsRotation() {
        // A level leftward arc runs through the −x heading, where raw atan2 jumps from about −89° to about +269°.
        let flight = PointingFlightPath(from: CGPoint(x: 1000, y: 400), to: CGPoint(x: 0, y: 400))
        let poses = flight.poses()
        for (previous, next) in zip(poses, poses.dropFirst()) {
            #expect(abs(next.rotationDegrees - previous.rotationDegrees) <= 180)
        }
        let rawEnd = flight.pose(atProgress: 1).rotationDegrees
        #expect(rawEnd > 180)
        #expect(close(poses.last!.rotationDegrees, rawEnd - 360))
    }

    @Test func timerFlightFrames() {
        let flight = TimerFlight(from: .zero, to: CGPoint(x: 800, y: 0))
        #expect(flight.totalFrames == 60)
        let pose = flight.pose(atFrame: 30)
        #expect(close(pose.scale, 1.3))
        #expect(close(pose.position, flight.path.pose(atProgress: 0.5).position))
    }
}

@Suite("Undock arc")
struct UndockFlightTests {
    @Test func constants() {
        #expect(UndockFlight.totalFrames == 84)
        #expect(CursorConstants.dockedBadgeRelativeScale == 0.6875)
    }

    /// `control = (start.x − 70, (start.y + target.y)/2 − 130)`, quadratic on `e`, `flightScale = 0.6875 + 0.3125·e`.
    @Test func midpoint() {
        let start = CGPoint(x: 800, y: 20)
        let target = CGPoint(x: 400, y: 500)
        let pose = UndockFlight(start: start).pose(atFrame: 42, target: target)
        let control = CGPoint(x: 730, y: 130)
        #expect(close(pose.position.x, 0.25 * 800 + 0.5 * control.x + 0.25 * 400))
        #expect(close(pose.position.y, 0.25 * 20 + 0.5 * control.y + 0.25 * 500))
        #expect(close(pose.scale, 0.84375))
    }

    @Test func endpoints() {
        let start = CGPoint(x: 800, y: 20)
        let target = CGPoint(x: 400, y: 500)
        let flight = UndockFlight(start: start)
        let first = flight.pose(atFrame: 0, target: target)
        #expect(first.position == start)
        #expect(first.scale == 0.6875)
        let last = flight.pose(atFrame: 84, target: target)
        #expect(close(last.position, target))
        #expect(close(last.scale, 1))
    }

    /// Rotation from the tangent "as usual".
    @Test func rotationFromTangent() {
        let start = CGPoint(x: 800, y: 20)
        let target = CGPoint(x: 400, y: 500)
        let pose = UndockFlight(start: start).pose(atFrame: 42, target: target)
        let control = CGPoint(x: 730, y: 130)
        let tangent = CGVector(dx: control.x - start.x + target.x - control.x, dy: control.y - start.y + target.y - control.y)
        #expect(close(pose.rotationDegrees, Double(atan2(tangent.dy, tangent.dx)) * 180 / .pi + 90))
    }

    /// `delta = (rotation + 35) truncatingRemainder 120`, wrap to −60…60, then if negative add 120; `rotation −= delta`.
    @Test(arguments: [
        (-35.0, -35.0),  // already at rest
        (85.0, 85.0),  // 120° of symmetry away: nothing left to turn
        (50.0, -35.0),  // (85 mod 120) wraps to −35, then 85: turns back 85
        (90.0, 85.0),  // 125 mod 120 = 5
        (-40.0, -155.0),  // −5 is negative, so +120 turns it onward by 115
        (205.0, 205.0),
        (-155.0, -155.0),
    ])
    func settleVectors(rotation: Double, settled: Double) {
        #expect(close(UndockFlight.settledRotation(from: rotation), settled))
    }

    /// "That reaches −35 modulo 120 ... it looks like −35."
    @Test func settleAlwaysReachesARestingAngle() {
        for rotation in stride(from: -720.0, through: 720.0, by: 7.3) {
            let settled = UndockFlight.settledRotation(from: rotation)
            let offset = (settled + 35).truncatingRemainder(dividingBy: 120)
            #expect(abs(offset) < 1e-9 || abs(abs(offset) - 120) < 1e-9)
            #expect(settled <= rotation + 1e-9)
            #expect(rotation - settled < 120)
        }
    }
}
