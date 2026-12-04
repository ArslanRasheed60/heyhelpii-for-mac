import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

private final class ControllerHarness {
    let scheduler = ManualCursorScheduler()
    let controller: CursorPerformanceController
    var commands: [CursorLayerCommand] = []

    init(model: CGPoint = CGPoint(x: 100, y: 100), attach: Bool = true, lifetime: Double? = 0.4) {
        controller = CursorPerformanceController(model: model, scheduler: scheduler, stepLifetimeSeconds: lifetime)
        controller.sink = { [unowned self] in self.commands.append($0) }
        if attach {
            for role in OverlayCursorStageRole.allCases { controller.stageDidAttach(role) }
        }
        commands.removeAll()
    }

    func flight(to end: CGPoint = CGPoint(x: 900, y: 100), completion: @escaping () -> Void = {}) -> PointingFlightPath {
        let path = PointingFlightPath(from: controller.bodyMotion.model, to: end)
        controller.startFlight(path: path, tint: .green, startRotationDegrees: -35, completion: completion)
        return path
    }
}

@Suite("Follow and snap")
struct FollowSnapTests {
    @Test func bothMoversStartAtTheModelWithTheFollowSpring() {
        let harness = ControllerHarness()
        #expect(harness.controller.bubbleMotion.model == CGPoint(x: 100, y: 100))
        #expect(harness.controller.bodyMotion.model == CGPoint(x: 100, y: 100))
        #expect(harness.controller.bubbleMotion.spring == .follow)
        #expect(harness.controller.bodyMotion.spring == .follow)
        #expect(harness.controller.flightTriangleRestingRotationDegrees == -35)
    }

    /// "Return if `model == p` and no plan is active."
    @Test func followingTheSamePointDoesNothing() {
        let harness = ControllerHarness()
        harness.controller.follow(to: CGPoint(x: 100, y: 100), at: harness.scheduler.now, role: .body)
        #expect(harness.commands.isEmpty)
        #expect(harness.controller.followAnimationSerial == 0)
    }

    @Test func bodyFollowAddsAnAdditiveSpring() {
        let harness = ControllerHarness()
        let now = harness.scheduler.now
        harness.controller.follow(to: CGPoint(x: 200, y: 150), at: now, role: .body)
        #expect(harness.controller.followAnimationSerial == 1)
        #expect(harness.commands.count == 3)
        #expect(harness.commands[0] == .setMoverModelPosition(.navigation, CGPoint(x: 200, y: 150)))
        #expect(harness.commands[1] == .setMoverModelPosition(.body, CGPoint(x: 200, y: 150)))
        guard case .addMoverAnimation(.body, .spring(let spec)) = harness.commands[2] else {
            Issue.record("expected a spring on the body")
            return
        }
        #expect(spec.key == "cursor.follow.1")
        #expect(spec.fromOffset == CGVector(dx: -100, dy: -50))
        #expect(spec.beginTime == now)
        #expect(spec.duration == 0.4)
    }

    /// "Because each step has its own key, retargeting adds springs on top of each other."
    @Test func eachStepHasItsOwnKey() {
        let harness = ControllerHarness()
        harness.controller.follow(to: CGPoint(x: 200, y: 100), at: harness.scheduler.now, role: .bubble)
        harness.controller.follow(to: CGPoint(x: 300, y: 100), at: harness.scheduler.now, role: .bubble)
        let keys = harness.commands.compactMap { command -> String? in
            if case .addMoverAnimation(_, let animation) = command { animation.key } else { nil }
        }
        #expect(keys == ["cursor.follow.1", "cursor.follow.2"])
    }

    /// "For body or navigation also cancel the flight and sync the navigation mover's `modelPosition`." A bubble follow
    /// does neither, and leaves the body's motion alone.
    @Test func bubbleFollowLeavesTheBodyAlone() {
        let harness = ControllerHarness()
        harness.controller.follow(to: CGPoint(x: 200, y: 100), at: harness.scheduler.now, role: .bubble)
        #expect(harness.controller.bodyMotion.model == CGPoint(x: 100, y: 100))
        #expect(harness.commands.first == .setMoverModelPosition(.bubble, CGPoint(x: 200, y: 100)))
        #expect(!harness.commands.contains(.setMoverModelPosition(.navigation, CGPoint(x: 200, y: 100))))
    }

    /// "If the plan was interrupted, `removeAllAnimations` on the mover layer." Velocity is non-zero: keyframes.
    @Test func interruptingAPlanRemovesAnimationsAndUsesKeyframes() {
        let harness = ControllerHarness()
        _ = harness.flight()
        harness.scheduler.advance(by: 0.1)
        harness.commands.removeAll()
        harness.controller.follow(to: CGPoint(x: 500, y: 500), at: harness.scheduler.now, role: .body)
        #expect(harness.commands.contains(.removeAllMoverAnimations(.body)))
        guard case .addMoverAnimation(.body, .keyframes(let spec))? = harness.commands.last else {
            Issue.record("expected keyframes")
            return
        }
        #expect(spec.offsets.count == 49)  // ceil(0.4 × 120) intervals
        #expect(harness.controller.activeFlightPath == nil)
    }

    /// `setWithoutSpring`; body also cancels the flight; `removeAllAnimations`, `modelPosition = p`; sync navigation.
    @Test func snap() {
        let harness = ControllerHarness()
        _ = harness.flight()
        harness.commands.removeAll()
        harness.controller.snap(to: CGPoint(x: 5, y: 6), role: .body)
        #expect(harness.controller.bodyMotion.model == CGPoint(x: 5, y: 6))
        #expect(harness.controller.bodyMotion.plan == nil)
        #expect(harness.controller.activeFlightPath == nil)
        #expect(harness.commands == [
            .removeAllMoverAnimations(.body), .setMoverModelPosition(.body, CGPoint(x: 5, y: 6)),
            .setMoverModelPosition(.navigation, CGPoint(x: 5, y: 6)),
        ])
    }

    /// "if `isBubbleChasingBody`, also `follow(p, now, bubble)`".
    @Test func snapDrawsTheBubbleAlongWhenChasing() {
        let harness = ControllerHarness()
        harness.controller.setBubbleChasingBody(true)
        harness.commands.removeAll()
        harness.controller.snap(to: CGPoint(x: 5, y: 6), role: .body)
        #expect(harness.controller.bubbleMotion.model == CGPoint(x: 5, y: 6))
        #expect(harness.commands.contains(.setMoverModelPosition(.bubble, CGPoint(x: 5, y: 6))))
    }

    /// "If a marked position exists it is consumed, and if equal nothing moves. Otherwise the body snaps."
    @Test func statePositionMarks() {
        let harness = ControllerHarness()
        harness.controller.markStatePositionWrittenWithoutMoving(CGPoint(x: 7, y: 7))
        harness.controller.statePositionDidChange(CGPoint(x: 7, y: 7))
        #expect(harness.controller.bodyMotion.model == CGPoint(x: 100, y: 100))
        #expect(harness.controller.statePositionWrittenWithoutMoving == nil)

        harness.controller.statePositionDidChange(CGPoint(x: 8, y: 8))
        #expect(harness.controller.bodyMotion.model == CGPoint(x: 8, y: 8))

        harness.controller.markStatePositionWrittenWithoutMoving(CGPoint(x: 1, y: 1))
        harness.controller.statePositionDidChange(CGPoint(x: 2, y: 2))
        #expect(harness.controller.bodyMotion.model == CGPoint(x: 2, y: 2))
        #expect(harness.controller.statePositionWrittenWithoutMoving == nil)
    }

    /// Without a stage the motion still updates, and nothing is commanded.
    @Test func noStageNoCommands() {
        let harness = ControllerHarness(attach: false)
        harness.controller.follow(to: CGPoint(x: 200, y: 100), at: harness.scheduler.now, role: .body)
        harness.controller.snap(to: CGPoint(x: 1, y: 1), role: .bubble)
        #expect(harness.commands.isEmpty)
        #expect(harness.controller.bodyMotion.model == CGPoint(x: 200, y: 100))
        #expect(harness.controller.followAnimationSerial == 1)
    }

    /// The navigation stage has no motion of its own.
    @Test func navigationReadsTheBody() {
        let harness = ControllerHarness()
        harness.controller.follow(to: CGPoint(x: 300, y: 100), at: harness.scheduler.now, role: .body)
        #expect(
            harness.controller.state(of: .navigation, at: harness.scheduler.now)
                == harness.controller.state(of: .body, at: harness.scheduler.now))
    }
}

@Suite("Performance flight")
struct PerformanceFlightTests {
    /// Steps 1 to 3: generations bump, the body plan goes in, the model becomes the end.
    @Test func startInstallsTheBodyPlan() {
        let harness = ControllerHarness()
        let flightBefore = harness.controller.flightGeneration
        let settleBefore = harness.controller.flightTriangleSettleGeneration
        let path = harness.flight()
        #expect(harness.controller.flightGeneration == flightBefore + 1)
        #expect(harness.controller.flightTriangleSettleGeneration == settleBefore + 1)
        #expect(harness.controller.activeFlightPath == path)
        #expect(harness.controller.activeFlightBeginTime == harness.scheduler.now)
        #expect(harness.controller.bodyMotion.model == CGPoint(x: 900, y: 100))
        #expect(harness.controller.isBodyPlanActive)

        let plan = try! #require(harness.controller.bodyMotion.plan)
        #expect(plan.stepSeconds == 1.0 / 120)
        #expect(plan.positions.count == path.poses().count)
        #expect(plan.beginTime == harness.scheduler.now)
    }

    @Test func layerCommandOrder() {
        let harness = ControllerHarness()
        _ = harness.flight()
        #expect(harness.commands[0] == .setMoverModelPosition(.navigation, CGPoint(x: 900, y: 100)))
        #expect(harness.commands[1] == .removeAllMoverAnimations(.body))
        #expect(harness.commands[2] == .setMoverModelPosition(.body, CGPoint(x: 900, y: 100)))
        guard case .addMoverAnimation(.body, .keyframes(let plan)) = harness.commands[3] else {
            Issue.record("expected the body plan")
            return
        }
        #expect(plan.key == "cursor.plan")
        #expect(plan.offsets.last == .zero)
        #expect(harness.commands[4] == .setStandInTint(.green))
        #expect(harness.commands[5] == .showStandIn)
        guard case .applyFlightVisuals(let visuals) = harness.commands[6] else {
            Issue.record("expected flight visuals")
            return
        }
        #expect(visuals.beginTime == harness.scheduler.now)
        #expect(harness.controller.isFlightTriangleShown)
        #expect(harness.controller.flightTriangleRestingRotationDegrees == visuals.restingRotationDegrees)
    }

    /// "Start rotation is the resting rotation if already shown, otherwise `triangleRotation + hoverExtra`."
    @Test func startRotation() {
        let harness = ControllerHarness()
        let path = PointingFlightPath(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 900, y: 100))
        harness.controller.startFlight(path: path, tint: .blue, startRotationDegrees: -29) {}
        guard case .applyFlightVisuals(let first)? = harness.commands.last else {
            Issue.record("expected flight visuals")
            return
        }
        #expect(first.keyframes[0].rotationDegrees == -29)

        let resting = harness.controller.flightTriangleRestingRotationDegrees
        harness.controller.startFlight(path: path, tint: .blue, startRotationDegrees: -29) {}
        guard case .applyFlightVisuals(let second)? = harness.commands.last else {
            Issue.record("expected flight visuals")
            return
        }
        #expect(second.keyframes[0].rotationDegrees == resting)
    }

    /// The body plan traces the path: at any moment of the flight the body is at the pose for that time, and the start and
    /// end are the path's own.
    @Test func theBodyPlanTracesThePath() {
        let harness = ControllerHarness()
        let path = harness.flight()
        let begin = harness.scheduler.now
        #expect(close(harness.controller.bodyMotion.position(at: begin), path.startPosition))
        for elapsed in [0.1, 0.25, 0.5, 0.75, 0.95] {
            let expected = path.pose(atProgress: elapsed / path.duration).position
            #expect(close(harness.controller.bodyMotion.position(at: begin + elapsed), expected, tolerance: 0.05))
        }
        #expect(harness.controller.bodyMotion.position(at: begin + path.duration + 1) == path.endPosition)
    }

    /// "One-shot timer at `(totalFrames + 1)/60`, tolerance 0 ... checks `flightGeneration`, clears path and timer, calls
    /// completion."
    @Test func completionTimer() {
        let harness = ControllerHarness()
        var completed = 0
        let path = harness.flight { completed += 1 }
        #expect(close(path.completionDelay, 61.0 / 60))
        #expect(harness.scheduler.pendingTolerances.last == 0)
        harness.scheduler.advance(by: 1.0)
        #expect(completed == 0)
        harness.scheduler.advance(by: 1.0 / 60 + 1e-9)
        #expect(completed == 1)
        #expect(harness.controller.activeFlightPath == nil)
    }

    @Test func cancellingStopsCompletion() {
        let harness = ControllerHarness()
        var completed = 0
        _ = harness.flight { completed += 1 }
        harness.controller.cancelFlight()
        harness.scheduler.advance(by: 5)
        #expect(completed == 0)
    }

    @Test func aNewFlightReplacesTheOld() {
        let harness = ControllerHarness()
        var first = 0
        var second = 0
        _ = harness.flight { first += 1 }
        _ = harness.flight(to: CGPoint(x: 100, y: 800)) { second += 1 }
        harness.scheduler.advance(by: 5)
        #expect(first == 0)
        #expect(second == 1)
    }

    /// Stop flight: "read the position, freeze the stand-in at the pose for the elapsed time ..., and snap the body there."
    @Test func stopMidFlightFreezesAtThePose() {
        let harness = ControllerHarness()
        let path = harness.flight()
        harness.scheduler.advance(by: 0.5)
        harness.commands.removeAll()
        let expectedPosition = harness.controller.bodyMotion.position(at: harness.scheduler.now)
        harness.controller.stopFlight()
        let pose = path.pose(atProgress: 0.5 / path.duration)
        #expect(harness.commands.first == .freezeStandIn(
            rotationDegrees: pose.rotationDegrees, scale: pose.scale, shadowRadius: (pose.scale - 1) * 20 + 8))
        #expect(harness.controller.flightTriangleRestingRotationDegrees == pose.rotationDegrees)
        #expect(harness.controller.bodyMotion.model == expectedPosition)
        #expect(harness.controller.bodyMotion.plan == nil)
        #expect(harness.controller.activeFlightPath == nil)
    }

    /// "keep the resting rotation if elapsed < 1/60".
    @Test func stopInTheFirstFrameKeepsTheRestingRotation() {
        let harness = ControllerHarness()
        let path = PointingFlightPath(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 900, y: 100))
        harness.controller.startFlight(path: path, tint: .blue, startRotationDegrees: -35) {}
        harness.controller.settle(toRotationDegrees: -35, animated: true)
        harness.commands.removeAll()
        let resting = harness.controller.flightTriangleRestingRotationDegrees
        harness.scheduler.advance(by: 0.01)
        harness.controller.stopFlight()
        guard case .freezeStandIn(let rotation, let scale, _)? = harness.commands.first else {
            Issue.record("expected a freeze")
            return
        }
        #expect(rotation == resting)
        #expect(scale > 1)
    }

    /// "Always cancel the flight generation, path and timer", even with no plan running.
    @Test func stopWithNoPlanOnlyCancels() {
        let harness = ControllerHarness()
        let generation = harness.controller.flightGeneration
        harness.controller.stopFlight()
        #expect(harness.controller.flightGeneration == generation + 1)
        #expect(harness.commands.isEmpty)
    }

    /// Bubble chase: dt = 1/120 until `planEnd + 3.0`, "or stop early when past `planEnd` with distance < 0.3 and speed
    /// < 4, snapping the last sample to the target."
    @Test func bubbleChasesTheBodyPlan() {
        let harness = ControllerHarness()
        harness.controller.setBubbleChasingBody(true)
        _ = harness.flight()
        let body = try! #require(harness.controller.bodyMotion.plan)
        let bubble = try! #require(harness.controller.bubbleMotion.plan)
        #expect(bubble.stepSeconds == 1.0 / 120)
        #expect(bubble.beginTime == body.beginTime)
        #expect(bubble.endTime >= body.endTime)
        #expect(bubble.endTime < body.endTime + 3.0)
        #expect(bubble.positions.last == CGPoint(x: 900, y: 100))
        #expect(harness.controller.bubbleMotion.model == CGPoint(x: 900, y: 100))
        // It trails the body: starts at the bubble's own position, lags mid flight.
        #expect(bubble.positions.first == CGPoint(x: 100, y: 100))
        #expect(bubble.sample(at: body.beginTime + 0.3).position.x < body.sample(at: body.beginTime + 0.3).position.x)
    }

    /// Setting the flag while the body has no plan follows the body's target.
    @Test func chasingWithNoPlanFollows() {
        let harness = ControllerHarness()
        harness.controller.follow(to: CGPoint(x: 400, y: 100), at: harness.scheduler.now, role: .body)
        harness.commands.removeAll()
        harness.controller.setBubbleChasingBody(true)
        #expect(harness.controller.bubbleMotion.model == CGPoint(x: 400, y: 100))
        #expect(harness.controller.bubbleMotion.plan == nil)
        #expect(harness.commands.contains(.setMoverModelPosition(.bubble, CGPoint(x: 400, y: 100))))
    }

    @Test func settingTheSameChaseFlagAgainDoesNothing() {
        let harness = ControllerHarness()
        harness.controller.setBubbleChasingBody(false)
        #expect(harness.commands.isEmpty)
    }
}

@Suite("Stand-in flight visuals")
struct StandInVisualsTests {
    private let path = PointingFlightPath(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 900, y: 100))

    /// "Keyframes: time 0 and time 0.015666… hold rotation-start at scale 1, shadow radius 8."
    @Test func holdKeyframes() {
        let visuals = StandInFlightVisuals(path: path, poses: path.poses(), beginTime: 5, startRotationDegrees: -35)
        #expect(visuals.keyframes[0] == .init(time: 0, rotationDegrees: -35, scale: 1, shadowRadius: 8))
        #expect(visuals.keyframes[1] == .init(time: 0.94 / 60, rotationDegrees: -35, scale: 1, shadowRadius: 8))
        #expect(CursorConstants.flightKeyframeHoldLead == 0.94 / 60)
        #expect(close(CursorConstants.flightKeyframeHoldLead, 0.0156666, tolerance: 1e-6))
    }

    /// "Then each pose with time ≥ 1/60: (rotation, scale) and shadow radius (scale − 1) × 20 + 8."
    @Test func poseKeyframes() {
        let poses = path.poses()
        let visuals = StandInFlightVisuals(path: path, poses: poses, beginTime: 5, startRotationDegrees: -35)
        // Poses 0 and 1 are earlier than 1/60; everything from pose 2 on is kept.
        #expect(visuals.keyframes.count == 2 + poses.count - 2)
        let third = visuals.keyframes[2]
        #expect(close(third.time, 1.0 / 60))
        #expect(third.rotationDegrees == poses[2].rotationDegrees)
        #expect(third.scale == poses[2].scale)
        #expect(close(third.shadowRadius, (poses[2].scale - 1) * 20 + 8))
        let peak = visuals.keyframes[2 + 60 - 2]
        #expect(close(peak.scale, 1.3))
        #expect(close(peak.shadowRadius, 14))
    }

    /// "Key times are `t / duration`", "`beginTime = begin`, `duration = totalFrames / 60`".
    @Test func timing() {
        let visuals = StandInFlightVisuals(path: path, poses: path.poses(), beginTime: 5, startRotationDegrees: -35)
        #expect(visuals.beginTime == 5)
        #expect(visuals.duration == 1)
        #expect(visuals.keyTimes.first == 0)
        #expect(close(visuals.keyTimes.last!, 1))
        #expect(visuals.keyTimes == visuals.keyTimes.sorted())
    }

    /// "`flightTriangleRestingRotationDegrees` = last pose's rotation."
    @Test func restingRotation() {
        let poses = path.poses()
        let visuals = StandInFlightVisuals(path: path, poses: poses, beginTime: 0, startRotationDegrees: -35)
        #expect(visuals.restingRotationDegrees == poses.last?.rotationDegrees)
        #expect(StandInFlightVisuals(path: path, poses: [], beginTime: 0, startRotationDegrees: -35).restingRotationDegrees == -35)
    }

    /// Normalize "into (−90, 270]".
    @Test(arguments: [
        (-35.0, -35.0), (-90.0, 270.0), (-89.0, -89.0), (270.0, 270.0), (271.0, -89.0), (630.0, 270.0), (-450.0, 270.0),
        (725.0, 5.0),
    ])
    func normalization(input: Double, expected: Double) {
        #expect(StandInSettleAnimation.normalized(input) == expected)
    }

    /// `transform.rotation.z` from normalized current to target in radians, 0.3 s, `easeInEaseOut`, key `cursor.settle`.
    @Test func settleAnimation() {
        let animation = StandInSettleAnimation(fromDegrees: 90, toDegrees: -35)
        #expect(StandInSettleAnimation.key == "cursor.settle")
        #expect(StandInSettleAnimation.keyPath == "transform.rotation.z")
        #expect(close(animation.fromRadians, .pi / 2))
        #expect(close(animation.toRadians, -0.6108652, tolerance: 1e-6))
        #expect(animation.duration == 0.3)
        #expect(animation.curve == .easeInEaseOut)
        #expect(animation.modelRotationDegrees == -35)
    }
}

@Suite("Settling the stand-in")
struct StandInSettleTests {
    private func flown() -> ControllerHarness {
        let harness = ControllerHarness()
        _ = harness.flight()
        harness.commands.removeAll()
        return harness
    }

    @Test func settleWithoutAStandInDoesNothing() {
        let harness = ControllerHarness()
        let generation = harness.controller.flightTriangleSettleGeneration
        harness.controller.settle(toRotationDegrees: -35, animated: true)
        #expect(harness.commands.isEmpty)
        #expect(harness.controller.flightTriangleSettleGeneration == generation)
    }

    /// "Not animated: hide stand-in immediately", hosted triangle alpha 1, and 0.034 s later clear it.
    @Test func notAnimatedHidesAtOnce() {
        let harness = flown()
        harness.controller.settle(toRotationDegrees: -35, animated: false)
        #expect(!harness.controller.isFlightTriangleShown)
        #expect(harness.commands == [.restoreHostedTriangle])
        harness.scheduler.advance(by: 0.033)
        #expect(harness.commands == [.restoreHostedTriangle])
        harness.scheduler.advance(by: 0.001)
        #expect(harness.commands == [.restoreHostedTriangle, .clearStandIn])
    }

    /// Animated: the rotation settles over 0.3 s, then the stand-in hides if the generation matches.
    @Test func animatedHidesAfterTheSettle() {
        let harness = flown()
        let resting = harness.controller.flightTriangleRestingRotationDegrees
        harness.controller.settle(toRotationDegrees: -35, animated: true)
        #expect(harness.commands == [
            .settleStandIn(
                StandInSettleAnimation(fromDegrees: StandInSettleAnimation.normalized(resting), toDegrees: -35))
        ])
        #expect(harness.controller.flightTriangleRestingRotationDegrees == -35)
        #expect(harness.controller.isFlightTriangleShown)
        harness.scheduler.advance(by: 0.3)
        #expect(!harness.controller.isFlightTriangleShown)
        #expect(harness.commands.last == .restoreHostedTriangle)
        harness.scheduler.advance(by: 0.034)
        #expect(harness.commands.last == .clearStandIn)
    }

    /// A new flight during the settle bumps the generation, so the old hide does nothing.
    @Test func aNewFlightKeepsTheStandIn() {
        let harness = flown()
        harness.controller.settle(toRotationDegrees: -35, animated: true)
        _ = harness.flight(to: CGPoint(x: 100, y: 700))
        harness.scheduler.advance(by: 0.3)
        #expect(harness.controller.isFlightTriangleShown)
    }

    /// The 0.034 s clear checks it was not shown again.
    @Test func showingAgainCancelsTheClear() {
        let harness = flown()
        harness.controller.settle(toRotationDegrees: -35, animated: false)
        _ = harness.flight(to: CGPoint(x: 100, y: 700))
        harness.commands.removeAll()
        harness.scheduler.advance(by: 0.034)
        #expect(!harness.commands.contains(.clearStandIn))
    }

    /// Clamp to 0…1; "if it differs from the model"; fades only when the detached look shows.
    @Test func standInOpacity() {
        let harness = ControllerHarness()
        harness.controller.setStandInOpacity(1)
        #expect(harness.commands.isEmpty)
        harness.controller.setStandInOpacity(2)
        #expect(harness.commands.isEmpty)
        harness.controller.setStandInOpacity(0.5)
        #expect(harness.commands == [.setStandInOpacity(0.5, fade: nil)])

        harness.controller.showDetachedLook(tint: .blue, rotationDegrees: -35, isHovered: false, entering: true)
        harness.commands.removeAll()
        harness.controller.setStandInOpacity(-1)
        #expect(harness.commands == [
            .setStandInOpacity(0, fade: CursorValueAnimation(target: 0, duration: 0.25, curve: .easeIn))
        ])
    }

    /// "cursor.standInFade" animates only with the look.
    @Test func constantsOfTheFade() {
        #expect(CursorLayerCommand.standInFadeKey == "cursor.standInFade")
        #expect(CursorConstants.standInFadeDuration == 0.25)
        #expect(CursorConstants.standInHideDelay == 0.034)
        #expect(CursorConstants.settleDuration == 0.3)
    }
}

@Suite("Detached look")
struct DetachedLookTests {
    /// Base: hover (if hovered rotate 6°, scale 1.083), pulse identity, bloom scale 1.2, bloom shadow opacity 1, radius 28,
    /// triangle rotation, scale 1, shadow radius 14.
    @Test func base() {
        let base = DetachedLookBase(isHovered: true, triangleRotationDegrees: -35)
        #expect(base.hoverRotationDegrees == 6)
        #expect(base.hoverScale == 1.083)
        #expect(base.pulseScale == 1)
        #expect(base.bloomScale == 1.2)
        #expect(base.bloomShadowOpacity == 1)
        #expect(base.bloomShadowRadius == 28)
        #expect(base.triangleRotationDegrees == -35)
        #expect(base.triangleScale == 1)
        #expect(base.triangleShadowRadius == 14)
        let unhovered = DetachedLookBase(isHovered: false, triangleRotationDegrees: 0)
        #expect(unhovered.hoverRotationDegrees == 0)
        #expect(unhovered.hoverScale == 1)
    }

    /// Enter: CASpring(0.4, 0.75) on bloom scale 1→1.2, radius 0→28, opacity 0→1, triangle glow 8→14.
    @Test func enterAnimations() {
        let plan = DetachedLookPlan(tint: .red, rotationDegrees: -35, isHovered: false, entering: true, now: 50)
        let summary = plan.enterAnimations.map { [$0.key, $0.keyPath, "\($0.from)", "\($0.to)"] }
        #expect(summary == [
            ["cursor.detachedEnterScale", "transform.scale", "1.0", "\(Double(CGFloat(1.2)))"],
            ["cursor.detachedEnterBloomRadius", "shadowRadius", "0.0", "28.0"],
            ["cursor.detachedEnterBloomOpacity", "shadowOpacity", "0.0", "1.0"],
            ["cursor.detachedEnterGlow", "shadowRadius", "8.0", "14.0"],
        ])
        #expect(plan.enterAnimations.map(\.layer) == [.bloom, .bloom, .bloom, .triangle])
        #expect(plan.enterAnimations.allSatisfy { $0.spring == .standInEnter })
    }

    /// Pulse "begins now, or now + 0.9 if entering": all 0.9 s, pulse scale 1→1.03333, glow 14→22, bloom 28→36.
    @Test func pulse() {
        let entering = DetachedLookPlan(tint: .red, rotationDegrees: -35, isHovered: false, entering: true, now: 50)
        #expect(entering.pulseAnimations.allSatisfy { $0.beginTime == 50.9 && $0.duration == 0.9 })
        let again = DetachedLookPlan(tint: .red, rotationDegrees: -35, isHovered: false, entering: false, now: 50)
        #expect(again.enterAnimations.isEmpty)
        #expect(again.pulseAnimations.allSatisfy { $0.beginTime == 50 })
        #expect(again.pulseAnimations.map(\.key) == [
            "cursor.detachedPulseScale", "cursor.detachedPulseGlow", "cursor.detachedPulseBloom",
        ])
        #expect(close(again.pulseAnimations[0].to, 1.03333, tolerance: 1e-5))
        #expect(CursorConstants.detachedPulseScale.bitPattern == 0x3ff0_8888_8888_8889)
        #expect(again.pulseAnimations[1].from == 14)
        #expect(again.pulseAnimations[1].to == 22)
        #expect(again.pulseAnimations[2].from == 28)
        #expect(again.pulseAnimations[2].to == 36)
    }

    @Test func hover() {
        let hovered = DetachedHoverAnimation(isHovered: true)
        #expect(hovered.rotationDegrees == 6)
        #expect(hovered.scale == 1.083)
        #expect(hovered.spring == .standInHover)
        let rest = DetachedHoverAnimation(isHovered: false)
        #expect(rest.rotationDegrees == 0)
        #expect(rest.scale == 1)
        #expect(DetachedHoverAnimation.key == "cursor.detachedHover")
    }

    /// Exit: spring(0.4, 0.75) to rest, hover spring to identity.
    @Test func exit() {
        let plan = DetachedExitPlan()
        #expect(plan.animations.map(\.key) == [
            "cursor.detachedExitPulse", "cursor.detachedExitScale", "cursor.detachedExitBloomRadius",
            "cursor.detachedExitBloomOpacity", "cursor.detachedExitGlow",
        ])
        #expect(plan.animations.map(\.to) == [1, 1, 0, 0, 8])
        #expect(plan.animations.allSatisfy { $0.spring == .standInEnter })
        #expect(plan.hoverSpring == .standInHover)
        #expect(DetachedExitPlan.hoverKey == "cursor.detachedExitHover")
    }

    @Test func controllerShowsTheLook() {
        let harness = ControllerHarness()
        let lookGeneration = harness.controller.detachedLookGeneration
        let settleGeneration = harness.controller.flightTriangleSettleGeneration
        harness.controller.showDetachedLook(tint: .yellow, rotationDegrees: -35, isHovered: true, entering: true)
        #expect(harness.controller.isDetachedLookShown)
        #expect(harness.controller.isFlightTriangleShown)
        #expect(harness.controller.detachedLookGeneration == lookGeneration + 1)
        #expect(harness.controller.flightTriangleSettleGeneration == settleGeneration + 1)
        #expect(harness.controller.wantedDetachedLook?.isHovered == true)
        #expect(harness.commands[0] == .setStandInTint(.yellow))
        guard case .applyDetachedLook(let plan) = harness.commands[1] else {
            Issue.record("expected the look")
            return
        }
        #expect(plan.enterAnimations.count == 4)
        #expect(harness.commands[2] == .showStandIn)
    }

    /// Without a stage the wanted look is remembered; attaching applies it without entering.
    @Test func wantedLookAppliesOnAttach() {
        let harness = ControllerHarness(attach: false)
        harness.controller.showDetachedLook(tint: .yellow, rotationDegrees: -35, isHovered: false, entering: true)
        #expect(!harness.controller.isDetachedLookShown)
        #expect(harness.commands.isEmpty)
        harness.controller.stageDidAttach(.body)
        #expect(harness.controller.isDetachedLookShown)
        let plan = harness.commands.compactMap { command -> DetachedLookPlan? in
            if case .applyDetachedLook(let plan) = command { plan } else { nil }
        }.first
        #expect(plan?.enterAnimations.isEmpty == true)
    }

    @Test func hoverCommandsOnlyWhileShown() {
        let harness = ControllerHarness()
        harness.controller.setDetachedHover(true)
        #expect(harness.commands.isEmpty)
        harness.controller.showDetachedLook(tint: .blue, rotationDegrees: -35, isHovered: false, entering: false)
        harness.commands.removeAll()
        harness.controller.setDetachedHover(true)
        #expect(harness.commands == [.animateDetachedHover(DetachedHoverAnimation(isHovered: true))])
        #expect(harness.controller.wantedDetachedLook?.isHovered == true)
    }

    /// "after the settling duration, if generations match, hide the stand-in".
    @Test func exitHidesAfterSettling() {
        let harness = ControllerHarness()
        harness.controller.showDetachedLook(tint: .blue, rotationDegrees: -35, isHovered: false, entering: false)
        harness.commands.removeAll()
        harness.controller.exitDetachedLook()
        #expect(harness.commands == [.exitDetachedLook(DetachedExitPlan())])
        #expect(harness.controller.wantedDetachedLook == nil)
        #expect(!harness.controller.isDetachedLookShown)
        #expect(harness.controller.isFlightTriangleShown)
        harness.scheduler.advance(by: CursorSpring.standInEnter.settlingDuration)
        #expect(!harness.controller.isFlightTriangleShown)
        #expect(harness.commands.contains(.restoreHostedTriangle))
    }

    /// A look shown again during the exit keeps the stand-in.
    @Test func showingAgainDuringExitKeepsTheStandIn() {
        let harness = ControllerHarness()
        harness.controller.showDetachedLook(tint: .blue, rotationDegrees: -35, isHovered: false, entering: false)
        harness.controller.exitDetachedLook()
        harness.controller.showDetachedLook(tint: .blue, rotationDegrees: -35, isHovered: false, entering: true)
        harness.scheduler.advance(by: 2)
        #expect(harness.controller.isFlightTriangleShown)
    }

    @Test func reapplyRules() {
        let harness = ControllerHarness()
        harness.controller.reapplyDetachedLook(force: true)
        #expect(harness.commands.isEmpty)

        harness.controller.showDetachedLook(tint: .blue, rotationDegrees: -35, isHovered: false, entering: false)
        harness.commands.removeAll()
        harness.controller.reapplyDetachedLook(force: false)
        #expect(harness.commands.isEmpty)
        harness.controller.reapplyDetachedLook(force: true)
        #expect(!harness.commands.isEmpty)
    }

    /// `onDidMoveToWindow`: "reapply float, reapply pulse if missing".
    @Test func movingWindowsRestoresLostAnimations() {
        let harness = ControllerHarness()
        harness.controller.setFloating(true)
        harness.controller.showDetachedLook(tint: .blue, rotationDegrees: -35, isHovered: false, entering: false)
        harness.commands.removeAll()
        harness.controller.bodyMoverDidMoveToWindow(
            floatTargetsCarryingAnimation: [.contentHosting, .flightTriangle, .triangleHosting], hasPulseAnimation: true)
        #expect(harness.commands.isEmpty)
        harness.controller.bodyMoverDidMoveToWindow(floatTargetsCarryingAnimation: [.contentHosting], hasPulseAnimation: false)
        #expect(harness.commands.contains(.addFloat(.flightTriangle, FloatAnimation(beginTime: harness.controller.detachedFloatBeginTime))))
        #expect(harness.commands.contains { if case .applyDetachedLook = $0 { true } else { false } })
    }
}

@Suite("Float")
struct FloatTests {
    /// "from −4·s to +4·s with `s = +1` if the superlayer's contents are flipped else −1, duration 1.6 s".
    @Test func animationValues() {
        let animation = FloatAnimation(beginTime: 3)
        #expect(animation.duration == 1.6)
        #expect(animation.beginTime == 3)
        #expect(FloatAnimation.key == "detachedCursorFloat")
        #expect(FloatAnimation.keyPath == "transform.translation.y")
        let flipped = FloatAnimation.range(superlayerContentsAreFlipped: true)
        #expect(flipped.from == -4)
        #expect(flipped.to == 4)
        let plain = FloatAnimation.range(superlayerContentsAreFlipped: false)
        #expect(plain.from == 4)
        #expect(plain.to == -4)
    }

    /// "if `|y| > 0.01` add `transform.translation.y` from y to 0, additive, 0.25 s, `easeOut`".
    @Test func settleThreshold() {
        #expect(FloatAnimation.settleOffset(presentationOffset: 3) == 3)
        #expect(FloatAnimation.settleOffset(presentationOffset: -0.02) == -0.02)
        #expect(FloatAnimation.settleOffset(presentationOffset: 0.01) == nil)
        #expect(FloatAnimation.settleKey == "cursor.detachedFloatSettle")
        #expect(CursorConstants.floatSettleDuration == 0.25)
    }

    /// "Applied to the triangle hosting layer and flight triangle layer (unless paused), and the content hosting layer."
    @Test func startingFloatsAllTargetsInPhase() {
        let harness = ControllerHarness()
        harness.scheduler.advance(by: 2)
        harness.controller.setFloating(true)
        let begin = harness.scheduler.now
        #expect(harness.controller.detachedFloatBeginTime == begin)
        #expect(Set(harness.commands) == Set([
            CursorLayerCommand.addFloat(.triangleHosting, FloatAnimation(beginTime: begin)),
            .addFloat(.flightTriangle, FloatAnimation(beginTime: begin)),
            .addFloat(.contentHosting, FloatAnimation(beginTime: begin)),
        ]))
    }

    /// While paused only the content floats; `detachedFloatBeginTime` "is reset only if none of the targets already has
    /// the animation", which keeps the common phase on unpause.
    @Test func pauseAndResumeKeepsThePhase() {
        let harness = ControllerHarness()
        harness.controller.setFloating(true)
        let begin = harness.controller.detachedFloatBeginTime
        harness.commands.removeAll()

        harness.scheduler.advance(by: 1)
        harness.controller.setTriangleFloatPaused(true)
        #expect(Set(harness.commands) == [.stopFloat(.triangleHosting), .stopFloat(.flightTriangle)])
        harness.commands.removeAll()

        harness.scheduler.advance(by: 1)
        harness.controller.setTriangleFloatPaused(false)
        #expect(Set(harness.commands) == [
            .addFloat(.triangleHosting, FloatAnimation(beginTime: begin)),
            .addFloat(.flightTriangle, FloatAnimation(beginTime: begin)),
        ])
        #expect(harness.controller.detachedFloatBeginTime == begin)
    }

    @Test func pausedAtStartFloatsOnlyContent() {
        let harness = ControllerHarness()
        harness.controller.setTriangleFloatPaused(true)
        #expect(harness.commands.isEmpty)
        harness.controller.setFloating(true)
        #expect(harness.commands == [.addFloat(.contentHosting, FloatAnimation(beginTime: harness.scheduler.now))])
    }

    @Test func stoppingFloatsEverything() {
        let harness = ControllerHarness()
        harness.controller.setFloating(true)
        harness.commands.removeAll()
        harness.controller.setFloating(false)
        #expect(Set(harness.commands) == [
            .stopFloat(.triangleHosting), .stopFloat(.flightTriangle), .stopFloat(.contentHosting),
        ])
        harness.commands.removeAll()
        harness.controller.setFloating(false)
        #expect(harness.commands.isEmpty)
    }

    @Test func aFreshStartResetsThePhase() {
        let harness = ControllerHarness()
        harness.controller.setFloating(true)
        harness.controller.setFloating(false)
        harness.scheduler.advance(by: 1)
        harness.controller.setFloating(true)
        #expect(harness.controller.detachedFloatBeginTime == harness.scheduler.now)
    }
}

@Suite("Stage lifecycle")
struct StageLifecycleTests {
    /// "Stage attach: assign weak ref, sync model; for body also `isFlightTriangleShown = false`, hosted alpha 1."
    @Test func attachSyncs() {
        let harness = ControllerHarness(attach: false)
        harness.controller.stageDidAttach(.bubble)
        harness.controller.stageDidAttach(.navigation)
        harness.controller.stageDidAttach(.body)
        #expect(harness.commands == [
            .setMoverModelPosition(.bubble, CGPoint(x: 100, y: 100)),
            .setMoverModelPosition(.navigation, CGPoint(x: 100, y: 100)),
            .setMoverModelPosition(.body, CGPoint(x: 100, y: 100)),
            .restoreHostedTriangle,
        ])
    }

    @Test func detachStopsCommands() {
        let harness = ControllerHarness()
        harness.controller.stageDidDetach(.body)
        harness.commands.removeAll()
        harness.controller.snap(to: .zero, role: .body)
        #expect(!harness.commands.contains(.setMoverModelPosition(.body, .zero)))
    }

    /// "`settleGeneration += 1`, snap bubble and body to their current position, cancel flight, restore hosted triangle
    /// alpha, hide the stand-in".
    @Test func teardown() {
        let harness = ControllerHarness()
        _ = harness.flight()
        harness.scheduler.advance(by: 0.5)
        let position = harness.controller.state(of: .body, at: harness.scheduler.now).position
        let generation = harness.controller.flightTriangleSettleGeneration
        harness.commands.removeAll()
        harness.controller.teardown()
        #expect(harness.controller.flightTriangleSettleGeneration == generation + 1)
        #expect(harness.controller.bodyMotion.model == position)
        #expect(harness.controller.activeFlightPath == nil)
        #expect(!harness.controller.isFlightTriangleShown)
        #expect(Array(harness.commands.suffix(2)) == [.restoreHostedTriangle, .clearStandIn])
    }
}
