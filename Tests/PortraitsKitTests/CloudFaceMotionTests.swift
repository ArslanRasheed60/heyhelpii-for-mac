import AppKit
import SwiftUI
import Testing
@testable import PortraitsKit

/// The legacy cloud face's motion and `HomeSpaceLivelyFace`.
@MainActor
@Suite struct CloudFaceMotionTests {
    typealias M = HomeSpaceCloudFaceMotion

    @Test func aWorkingFaceSwaysAndBobsAHappyOneBreathes() {
        #expect(M.rotationDegrees(mood: .running, frozen: false, isSwayPhaseForward: true) == 1.2)
        #expect(M.rotationDegrees(mood: .running, frozen: false, isSwayPhaseForward: false) == -1.2)
        #expect(M.rotationDegrees(mood: .running, frozen: true, isSwayPhaseForward: true) == 0)
        #expect(M.rotationDegrees(mood: .happy, frozen: false, isSwayPhaseForward: true) == 0)
        #expect(M.scale(mood: .happy, frozen: false, isBreathPhaseIn: true) == 1.008)
        #expect(M.scale(mood: .happy, frozen: false, isBreathPhaseIn: false) == 0.994)
        #expect(M.scale(mood: .happy, frozen: true, isBreathPhaseIn: true) == 1)
        #expect(M.scale(mood: .running, frozen: false, isBreathPhaseIn: true) == 1)
        #expect(M.bobOffset(faceSize: 22, isBobbing: true) == -0.88)
        #expect(M.bobOffset(faceSize: 22, isBobbing: false) == 0)
        #expect(M.bobs(mood: .running, frozen: false) && !M.bobs(mood: .happy, frozen: false) && !M.bobs(mood: .running, frozen: true))
        #expect(M.breathes(mood: .happy, frozen: false) && !M.breathes(mood: .sleepy, frozen: false))
        #expect(M.sleepPulses(mood: .sleepy, frozen: false) && !M.sleepPulses(mood: .sleepy, frozen: true))
    }

    @Test func sadAndSleepyFacesAreDulledAndFaded() {
        #expect(AgentCloudFaceMood.allCases.map(M.saturation) == [1, 1, 0.35, 0.6])
        #expect(AgentCloudFaceMood.allCases.map(M.opacity) == [1, 1, 0.72, 0.8])
    }

    @Test func theTimingsAreTheSpecifiedOnes() {
        #expect(M.bobSeconds == 1.5 && M.swaySeconds == 1.7 && M.breathSeconds == 1.9 && M.sleepPulseSeconds == 1.8 && M.settleSeconds == 0.3)
        #expect(M.idleWait(mood: .running) == 1.6...3.2)
        for mood in [AgentCloudFaceMood.happy, .sad, .sleepy] { #expect(M.idleWait(mood: mood) == 2.8...6.0) }
        #expect(M.expressionBlinkSeconds == 0.13 && M.expressionGazeSeconds == 0.4 && M.restingShiftSeconds == 0.16)
        #expect(M.glanceOutSeconds == 0.2 && M.glanceHold == 0.6...0.95 && M.glanceBackSeconds == 0.28 && M.glanceRestSeconds == 0.4)
        #expect(M.blinkClosedSeconds == 0.13 && M.blinkOpenSeconds == 0.2 && M.doubleBlinkCount == 2)
    }

    @Test func theRollPicksTheIdleAction() {
        #expect(M.idleAction(roll: 0, mood: .running) == .changeExpression)
        #expect(M.idleAction(roll: 0.33, mood: .running) == .changeExpression)
        #expect(M.idleAction(roll: 0.34, mood: .running) == .shiftRestingGaze)
        #expect(M.idleAction(roll: 0.65, mood: .running) == .shiftRestingGaze)
        #expect(M.idleAction(roll: 0.67, mood: .running) == .glance)
        #expect(M.idleAction(roll: 0.87, mood: .running) == .glance)
        #expect(M.idleAction(roll: 0.89, mood: .running) == .doubleBlink)
        #expect(M.idleAction(roll: 0.23, mood: .happy) == .changeExpression)
        #expect(M.idleAction(roll: 0.24, mood: .happy) == .shiftRestingGaze)
        #expect(M.idleAction(roll: 0.57, mood: .happy) == .glance)
        #expect(M.idleAction(roll: 0.79, mood: .happy) == .doubleBlink)
        #expect(M.idleAction(roll: 1, mood: .sad) == .doubleBlink)
    }

    @Test func eachMoodHasItsExpressions() {
        #expect(M.expressions(mood: .running) == [.neutral, .focused, .quizzical, .surprised])
        #expect(M.expressions(mood: .happy) == [.neutral, .happy, .quizzical, .happySoft])
        #expect(M.expressions(mood: .sad) == [.neutral])
        #expect(M.expressions(mood: .sleepy) == [.neutral])
    }

    @Test func glancesAndRestingGazeStayInTheirRanges() {
        #expect(M.glance(towardTrailing: true, reachX: 0.062, reachY: -0.036) == CGSize(width: 0.062, height: -0.036))
        #expect(M.glance(towardTrailing: false, reachX: 0.045, reachY: 0) == CGSize(width: -0.045, height: 0))
        #expect(M.restingGaze(direction: 1, jitterX: 0.045, jitterY: 0.03) == CGSize(width: 0.095, height: 0.03))
        #expect(M.restingGaze(direction: -0.5, jitterX: 0, jitterY: 0) == CGSize(width: -0.025, height: 0))
        // The largest glance is the rig's full deflection; nothing leaves the unit disc.
        #expect(M.rigGaze(offsetFraction: CGSize(width: 0.062, height: 0)) == CGPoint(x: 1, y: 0))
        let far = M.rigGaze(offsetFraction: CGSize(width: 0.095, height: 0.03))
        #expect(abs(hypot(far.x, far.y) - 1) < 1e-9)
        let near = M.rigGaze(offsetFraction: CGSize(width: -0.031, height: 0.0155))
        #expect(abs(near.x + 0.5) < 1e-9 && abs(near.y - 0.25) < 1e-9)
    }

    @Test func theEyesTurnTowardThePointer() {
        let right = M.pointerGaze(offsetFromCentre: CGSize(width: 300, height: 0), faceSize: 22)
        #expect(right.x > 0.99 && abs(right.y) < 0.05)
        let downLeft = M.pointerGaze(offsetFromCentre: CGSize(width: -200, height: 200), faceSize: 22)
        #expect(downLeft.x < -0.6 && downLeft.y > 0.6)
        let up = M.pointerGaze(offsetFromCentre: CGSize(width: 0, height: -100), faceSize: 22)
        #expect(abs(up.x) < 1e-9 && up.y < -0.99)
        #expect(abs(hypot(downLeft.x, downLeft.y) - 1) < 1e-9)
        #expect(M.pointerGaze(offsetFromCentre: .zero, faceSize: 0) == .zero)
    }

    @Test func aLivelyFaceTakesThePlaceOfAStillOne() {
        let host = NSHostingView(rootView: HomeSpaceLivelyFace(seed: "helpii:pat", mood: .running, faceSize: 22))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize == CGSize(width: 22, height: 22))
    }

    @Test func thePointerReaderIgnoresPointsOutsideTheWindow() {
        let reader = HomeSpacePointerGazeReader.ReaderView(frame: NSRect(x: 100, y: 100, width: 22, height: 22))
        reader.faceSize = 22
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        content.addSubview(reader)
        let window = NSWindow(contentRect: content.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = content
        defer { reader.stop() }
        #expect(window.acceptsMouseMovedEvents)
        let toTheRight = reader.gaze(forWindowPoint: CGPoint(x: 390, y: 111))
        #expect((toTheRight?.x ?? 0) > 0.99)
        // The window's y grows upward: a point above the face looks up (negative y for the rig).
        #expect((reader.gaze(forWindowPoint: CGPoint(x: 111, y: 290))?.y ?? 0) < -0.9)
        #expect(reader.gaze(forWindowPoint: CGPoint(x: 500, y: 111)) == nil)
        // It never takes a click.
        #expect(content.hitTest(CGPoint(x: 111, y: 111)) === content)
    }
}
