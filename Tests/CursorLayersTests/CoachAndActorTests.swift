import CoreGraphics
import CursorMotionKit
import Foundation
import SwiftUI
import Testing

@testable import CursorLayers

private typealias S = PermissionCoachScript

@Suite struct PermissionCoachScriptTests {
    @Test func enterStartsSmallAndTiltedThenSprings() {
        let pose = S.enterPose(at: CGPoint(x: 50, y: 60))
        #expect(pose.position == CGPoint(x: 50, y: 60))
        #expect(pose.opacity == 0)
        #expect(pose.bubbleOpacity == 0)
        #expect(pose.scale == 0.9)
        #expect(pose.rotationDegrees == -38)
        let step = S.enterStep(reduceMotion: false)
        #expect(step.curve == .spring(response: 0.42, dampingFraction: 0.82))
        let entered = step.change.applied(to: pose)
        #expect(entered.opacity == 1)
        #expect(entered.scale == 1)
        #expect(entered.rotationDegrees == -28)
        #expect(S.enterStep(reduceMotion: true).curve == .easeOut(0.12))
        #expect(S.bubbleEnterDuration(reduceMotion: false) == 0.24)
        #expect(S.bubbleEnterDuration(reduceMotion: true) == 0.12)
    }

    @Test func demonstrationPosesAndTiming() {
        let start = CGPoint(x: 100, y: 100)
        let target = CGPoint(x: 300, y: 250)
        let steps = S.demonstration(start: start, target: target)
        #expect(steps.map(\.wait) == [0.62, 0.26, 0.13, 0.52, 1.42])
        #expect(
            steps.map(\.curve) == [.easeInOut(0.18), .easeInOut(0.2), .easeInOut(0.12), .easeOut(0.48), .easeInOut(0.44)])
        var pose = PermissionCoachPose(position: start, opacity: 1, scale: 1, rotationDegrees: -28)
        pose = steps[0].change.applied(to: pose)
        #expect(pose.position == CGPoint(x: 100, y: 104))
        #expect(pose.rotationDegrees == -26)
        #expect(pose.scale == 1)
        pose = steps[1].change.applied(to: pose)
        #expect(pose.position.y == 101)
        #expect(pose.rotationDegrees == -20)
        #expect(pose.scale == 1.02)
        pose = steps[2].change.applied(to: pose)
        #expect(pose.position.y == 100)
        #expect(pose.scale == 0.93)
        pose = steps[3].change.applied(to: pose)
        #expect(pose.position == target)
        #expect(pose.scale == 1.02)
        #expect(pose.rotationDegrees == -18)
        pose = steps[4].change.applied(to: pose)
        #expect(pose.position == start)
        #expect(pose.scale == 1)
        #expect(pose.rotationDegrees == -26)
    }

    @Test func iconConstants() {
        #expect(S.side == 48)
        #expect(S.bubbleGap == 18)
        #expect(S.shadowOpacity == 0.28)
        #expect(S.shadowRadius == 10)
    }
}

@Suite struct PermissionCoachControllerTests {
    private func make(reduceMotion: Bool = false) -> (PermissionCoachController, ManualCursorScheduler) {
        let scheduler = ManualCursorScheduler()
        let coach = PermissionCoachController(
            screenSize: CGSize(width: 1000, height: 800), scheduler: scheduler, reduceMotion: { reduceMotion })
        coach.animate = { _, body in body() }
        return (coach, scheduler)
    }

    private var request: PermissionCoachController.Request {
        .init(text: "drag me", showsBubble: true, start: CGPoint(x: 5, y: 900), target: CGPoint(x: 500, y: 400))
    }

    @Test func clampsAnchorsToTheScreenWithMargin22() {
        let (coach, _) = make()
        coach.present(request)
        #expect(coach.request?.start == CGPoint(x: 22, y: 778))
        #expect(coach.request?.target == CGPoint(x: 500, y: 400))
    }

    @Test func runsTheDemonstrationInOrderAndLoops() {
        let (coach, scheduler) = make()
        var showing: [Bool] = []
        coach.onShowingChange = { showing.append($0) }
        coach.present(request)
        #expect(showing == [true])
        #expect(coach.pose?.position == CGPoint(x: 22, y: 782))
        #expect(coach.pose?.bubbleOpacity == 1)
        scheduler.advance(by: 0.62)
        #expect(coach.pose?.rotationDegrees == -20)
        scheduler.advance(by: 0.26)
        #expect(coach.pose?.scale == 0.93)
        scheduler.advance(by: 0.13)
        #expect(coach.pose?.position == CGPoint(x: 500, y: 400))
        scheduler.advance(by: 0.52)
        #expect(coach.pose?.position == CGPoint(x: 22, y: 778))
        scheduler.advance(by: 1.42)
        #expect(coach.pose?.position == CGPoint(x: 22, y: 782))  // second pass
    }

    @Test func dismissFadesThenCleansUpAndStopsTheLoop() {
        let (coach, scheduler) = make()
        var showing: [Bool] = []
        coach.onShowingChange = { showing.append($0) }
        coach.present(request)
        coach.dismiss()
        #expect(coach.pose?.opacity == 0)
        scheduler.advance(by: 0.17)
        #expect(coach.pose != nil)
        scheduler.advance(by: 0.02)
        #expect(coach.pose == nil)
        #expect(showing == [true, false])
        scheduler.advance(by: 10)
        #expect(coach.pose == nil)
    }

    @Test func reduceMotionHoldsAfterEntering() {
        let (coach, scheduler) = make(reduceMotion: true)
        coach.present(request)
        let held = coach.pose
        scheduler.advance(by: 5)
        #expect(coach.pose == held)
        #expect(held?.opacity == 1)
    }
}
