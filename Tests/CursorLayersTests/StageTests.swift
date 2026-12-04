import AppKit
import CursorMotionKit
import QuartzCore
import SwiftUI
import Testing

@testable import CursorLayers

@MainActor
private func stages() -> OverlayCursorStageSet {
    func view() -> NSView {
        let view = NSView(frame: .zero)
        view.wantsLayer = true
        return view
    }
    return OverlayCursorStageSet(
        screenSize: CGSize(width: 1440, height: 900), bubbleContent: view(), navigationContent: view(),
        bodyContent: view(), triangleContent: view())
}

@Suite @MainActor struct StageTests {
    @Test func stagesAreScreenSizedFlippedAndTransparentToTheMouse() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let set = stages()
        for role in OverlayCursorStageRole.allCases {
            let stage = set.stage(role)
            #expect(stage.frame.size == CGSize(width: 1440, height: 900))
            #expect(stage.isFlipped)
            #expect(stage.hitTest(NSPoint(x: 10, y: 10)) == nil)
            #expect(stage.layer?.masksToBounds == false)
            let mover = stage.moverView
            #expect(mover.frame == CGRect(origin: .zero, size: role.canvasSize))
            #expect(mover.hitTest(NSPoint(x: 10, y: 10)) == nil)
            #expect(mover.layer?.masksToBounds == false)
            #expect(mover.contentHostingView.autoresizingMask == [.width, .height])
            #expect(mover.contentHostingView.frame == mover.bounds)
        }
    }

    @Test func onlyTheBodyMoverCarriesTheTriangles() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let set = stages()
        #expect(set.bubble.moverView.flightTriangleView == nil)
        #expect(set.navigation.moverView.triangleHostingView == nil)
        let body = set.body.moverView
        // z order: triangle hosting, flight triangle, content hosting.
        #expect(body.subviews == [body.triangleHostingView!, body.flightTriangleView!, body.contentHostingView])
        #expect(body.flightTriangleView?.hitTest(NSPoint(x: 10, y: 10)) == nil)
    }

    @Test func positionWritesATranslationFromTheAnchorAndSkipsNoChange() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let set = stages()
        let mover = set.body.moverView
        mover.setModelPosition(CGPoint(x: 500, y: 400))
        let transform = mover.layer!.sublayerTransform
        #expect(transform.m41 == CGFloat(320))
        #expect(abs(transform.m42) == CGFloat(290))
    }

    @Test func ySignIsMeasuredFromTheLayerTree() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let superlayer = CALayer()
        let mover = CALayer()
        let content = CALayer()
        superlayer.addSublayer(mover)
        mover.addSublayer(content)
        #expect(MoverYSign.measure(mover: mover, content: content) == 1)
        // A geometry-flipped mover maps +100 to a smaller superlayer y, so −1, restoring the transform it borrowed.
        mover.bounds = CGRect(x: 0, y: 0, width: 360, height: 260)
        mover.isGeometryFlipped = true
        mover.sublayerTransform = CATransform3DMakeTranslation(3, 4, 0)
        #expect(MoverYSign.measure(mover: mover, content: content) == -1)
        #expect(mover.sublayerTransform.m41 == CGFloat(3))
        #expect(mover.sublayerTransform.m42 == CGFloat(4))
        #expect(MoverYSign.measure(mover: superlayer, content: content) == nil)  // no superlayer
    }

    @Test func aMoverOutOfAnyTreeFallsBackToPlusOne() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let set = stages()
        #expect(set.body.moverView.ySign() == 1)
    }

    @Test func springAnimationCarriesItsParameters() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let motion = MoverMotion(model: .zero, stepLifetimeSeconds: 0.5)
        let step = MoverMotion.Step(beginTime: 7, displacement: CGVector(dx: 10, dy: 20), velocity: .zero)
        let spec = MoverAnimation.follow(step: step, motion: motion, serial: 3)
        #expect(spec.key == "cursor.follow.3")
        let animation = try #require(MoverAnimationBuilder.animation(for: spec, ySign: -1) as? CASpringAnimation)
        #expect(animation.keyPath == "sublayerTransform.translation")
        #expect(animation.isAdditive)
        #expect((animation.fromValue as? NSValue)?.sizeValue == CGSize(width: 10, height: -20))
        #expect((animation.toValue as? NSValue)?.sizeValue == .zero)
        #expect(close(animation.stiffness, CursorSpring.follow.stiffness, tolerance: 1e-6))
        #expect(close(animation.damping, CursorSpring.follow.damping, tolerance: 1e-6))
        #expect(animation.mass == 1)
        #expect(close(animation.beginTime, 7))
        #expect(close(animation.duration, 0.5))
        #expect(animation.isRemovedOnCompletion)
    }

    @Test func movingStepBecomesAdditiveLinearKeyframes() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let motion = MoverMotion(model: .zero, stepLifetimeSeconds: 0.5)
        let step = MoverMotion.Step(
            beginTime: 7, displacement: CGVector(dx: 10, dy: 20), velocity: CGVector(dx: 100, dy: 0))
        let spec = MoverAnimation.follow(step: step, motion: motion, serial: 4)
        let animation = try #require(MoverAnimationBuilder.animation(for: spec, ySign: 1) as? CAKeyframeAnimation)
        #expect(animation.isAdditive)
        #expect(animation.calculationMode == .linear)
        #expect(animation.values?.count == 61)  // ceil(0.5 × 120) intervals
        #expect((animation.values?.first as? NSValue)?.sizeValue == CGSize(width: 10, height: 20))
    }

    @Test func planKeyframesAreRelativeToTheEnd() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let plan = MoverMotion.Plan(
            beginTime: 2, stepSeconds: 1.0 / 120, positions: [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 5), CGPoint(x: 10, y: 30)])
        let animation = try #require(
            MoverAnimationBuilder.animation(for: .plan(plan), ySign: -1) as? CAKeyframeAnimation)
        #expect((animation.values?.first as? NSValue)?.sizeValue == CGSize(width: -10, height: 30))
        #expect((animation.values?.last as? NSValue)?.sizeValue == .zero)
        #expect(close(animation.beginTime, 2))
    }

    @Test func standInCommandsSwapTheTrianglesHard() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let set = stages()
        let body = set.body.moverView
        set.apply(.showStandIn)
        #expect(body.triangleHostingView?.alphaValue == 0)
        #expect(body.flightTriangleView?.triangle.isShown == true)
        set.apply(.restoreHostedTriangle)
        #expect(body.triangleHostingView?.alphaValue == 1)
        #expect(body.flightTriangleView?.triangle.isShown == true)  // hidden only by the later clear
        set.apply(.clearStandIn)
        #expect(body.flightTriangleView?.triangle.isShown == false)
    }

    @Test func floatCommandsTargetTheThreeLayers() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let set = stages()
        let spec = FloatAnimation(beginTime: 1)
        set.apply(.addFloat(.triangleHosting, spec))
        set.apply(.addFloat(.contentHosting, spec))
        #expect(set.floatTargetsCarryingAnimation == [.triangleHosting, .contentHosting])
        set.apply(.addFloat(.flightTriangle, spec))
        #expect(set.floatTargetsCarryingAnimation == Set(FloatTarget.allCases))
        set.apply(.stopFloat(.triangleHosting))
        #expect(set.floatTargetsCarryingAnimation == [.flightTriangle, .contentHosting])
    }

    @Test func standInOpacityCommandReachesTheFlightViewLayer() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let set = stages()
        set.apply(.setStandInOpacity(0.25, fade: nil))
        #expect(set.body.moverView.flightTriangleView?.layer?.opacity == 0.25)
    }

    @Test func moverAnimationsLandOnTheMoverLayerUnderTheirKey() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let set = stages()
        let motion = MoverMotion(model: .zero, stepLifetimeSeconds: 0.5)
        let step = MoverMotion.Step(beginTime: 7, displacement: CGVector(dx: 10, dy: 20), velocity: .zero)
        set.apply(.addMoverAnimation(.bubble, .follow(step: step, motion: motion, serial: 9)))
        #expect(set.bubble.moverView.layer?.animation(forKey: "cursor.follow.9") != nil)
        set.apply(.removeAllMoverAnimations(.bubble))
        #expect(set.bubble.moverView.layer?.animation(forKey: "cursor.follow.9") == nil)
    }
}

@Suite @MainActor struct ControllerTests {
    @Test func startAttachesStagesAndPositionsMovers() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness()
        h.controller.start()
        // mouse (400, 500) global on a 900 tall display: local (400, 400), follow target (435, 425).
        #expect(h.machine.state.cursorPosition == CGPoint(x: 435, y: 425))
        #expect(h.bodyMover.modelPosition == CGPoint(x: 435, y: 425))
        #expect(h.controller.stages.bubble.moverView.modelPosition == CGPoint(x: 435, y: 425))
        #expect(h.machine.performance.attachedStages == Set(OverlayCursorStageRole.allCases))
        #expect(h.controller.surface.snapshot.overlay.cursorOpacity == 1)
    }

    @Test func aFlightRunsOnTheStandInAndHandsBack() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness()
        h.controller.start()
        var companion = h.machine.companion
        companion.detectedElementDisplayFrame = ControllerHarness.frame
        companion.detectedElementScreenLocation = CGPoint(x: 1000, y: 200)
        companion.detectedElementBubbleText = "here"
        h.controller.update(companion: companion)
        #expect(h.machine.state.buddyNavigationMode == .navigatingToTarget)
        #expect(h.bodyMover.layer?.animation(forKey: "cursor.plan") != nil)
        #expect(h.flight.triangle.animation(forKey: "cursor.flight") != nil)
        #expect(h.bodyMover.triangleHostingView?.alphaValue == 0)
        #expect(h.flight.isShown)

        // About 641 pt: 48 frames, completion at 49/60 s, then a 0.3 s settle and the 0.034 s hide.
        h.scheduler.advance(by: 0.82)
        #expect(h.machine.state.buddyNavigationMode == .pointingAtTarget)
        #expect(h.flight.triangle.animation(forKey: "cursor.settle") != nil)
        #expect(h.bodyMover.triangleHostingView?.alphaValue == 0)
        h.scheduler.advance(by: 0.3)
        #expect(h.bodyMover.triangleHostingView?.alphaValue == 1)
        #expect(h.flight.isShown)
        h.scheduler.advance(by: 0.05)
        #expect(h.flight.isShown == false)
    }

    @Test func detachingShowsTheLookAndFloatsTheHostingLayers() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness()
        h.controller.start()
        var companion = h.machine.companion
        companion.isCursorDetached = true
        h.controller.update(companion: companion)
        #expect(h.flight.isShown)
        #expect(h.flight.bloom.animation(forKey: "cursor.detachedEnterScale") != nil)
        #expect(h.flight.pulse.animation(forKey: "cursor.detachedPulseScale") != nil)
        #expect(h.controller.stages.floatTargetsCarryingAnimation == Set(FloatTarget.allCases))
        companion.isDetachedCursorHovered = true
        h.controller.update(companion: companion)
        #expect(h.flight.hover.animation(forKey: "cursor.detachedHover") != nil)
        companion.isCursorDetached = false
        h.controller.update(companion: companion)
        #expect(h.flight.bloom.animation(forKey: "cursor.detachedExitScale") != nil)
        #expect(h.controller.stages.floatTargetsCarryingAnimation.isEmpty)
    }

    @Test func nonLayerOutputsReachTheHost() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness()
        h.controller.start()
        h.controller.stop(isRebuildingForDisplayChange: false)
        #expect(h.outputs.contains(.managerTeardown))
    }

    @Test func rebuildingSkipsTheManagerTeardown() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness()
        h.controller.start()
        h.controller.stop(isRebuildingForDisplayChange: true)
        #expect(!h.outputs.contains(.managerTeardown))
        #expect(h.machine.output == nil)
        #expect(h.machine.performance.attachedStages.isEmpty)
    }

    @Test func firstAppearanceFadesInThenWelcomes() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness(isFirstAppearance: true)
        h.controller.start()
        #expect(h.machine.state.showWelcome == false)
        h.scheduler.advance(by: 2)
        #expect(h.machine.state.showWelcome)
        h.scheduler.advance(by: 0.03 * 16)
        #expect(h.machine.state.welcomeText == "hi, im heyhelpii")
        #expect(h.controller.surface.snapshot.surface.welcomeBubbleOpacity == 1)
        h.scheduler.advance(by: 2.01)
        #expect(h.controller.surface.snapshot.surface.welcomeBubbleOpacity == 0)
        h.scheduler.advance(by: 0.5)
        #expect(h.machine.state.showWelcome == false)
    }

    @Test func aManagerCanSkipTheWelcome() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness(isFirstAppearance: true)
        h.controller.shouldStartWelcome = { false }
        h.controller.start()
        h.scheduler.advance(by: 3)
        #expect(h.machine.state.showWelcome == false)
    }

    @Test func animatedValuesWriteTheirTargetBeforeThePublish() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness()
        let model = h.controller.surface
        model.animate(
            .guidedTargetRevealProgress, CursorValueAnimation(target: 1, duration: 0.42, curve: .easeOut))
        #expect(model.snapshot.overlay.guidedTargetRevealProgress == 1)
        model.animate(.cursorOpacity, CursorValueAnimation(target: 0.5, duration: 2, curve: .easeIn))
        #expect(model.snapshot.visibility.cursorOpacity == 0.5)
        #expect(model.snapshot.overlay.cursorOpacity == 0.5)
    }

    @Test func guidedPulseTimeIsStampedWhenItStarts() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let h = ControllerHarness()
        h.controller.start()
        let id = UUID()
        h.machine.guidedTargetChanged(GuidedTargetFlight(id: id, globalPoint: CGPoint(x: 800, y: 300)))
        h.scheduler.advance(by: 3)
        h.controller.refresh()
        #expect(h.machine.state.isGuidedTargetPulseRunning)
        let began = h.controller.surface.snapshot.guidedPulseBeganAtMediaTime
        #expect(began > 1000)
        #expect(began <= h.scheduler.now)
    }
}

/// The real `NSHostingView` content, laid out without a window. This proves the SwiftUI graph builds and reaches the
/// representables; it does not prove anything about how it looks on screen.
@Suite @MainActor struct HostedContentSmokeTests {
    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(allSubviews)
    }

    private func controller(_ companion: CompanionCursorState) -> (CursorOverlayController, NSView) {
        let scheduler = ManualCursorScheduler()
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let machine = CursorOverlayMachine(
            display: CursorDisplay(frame: frame), isFirstAppearance: false, companion: companion,
            environment: CursorOverlayMachine.Environment(scheduler: scheduler, mouseLocation: { CGPoint(x: 400, y: 500) }),
            stepLifetimeSeconds: 0.5)
        let controller = CursorOverlayController(
            machine: machine, scheduler: scheduler, audioLevel: CursorAudioLevelModel(), reduceMotion: { false })
        controller.start()
        let root = controller.rootHostingView
        root.frame = frame
        root.layoutSubtreeIfNeeded()
        return (controller, root)
    }

    @Test func rootHostsTheThreeStagesInOrder() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let (controller, root) = controller(CompanionCursorState())
        let views = allSubviews(of: root)
        let stages = views.compactMap { $0 as? OverlayCursorStageView }
        #expect(stages.count == 3)
        #expect(stages.contains { $0 === controller.stages.body })
        #expect(controller.stages.body.moverView.triangleHostingView is NSHostingView<AnyView>)
        controller.stop(isRebuildingForDisplayChange: true)
    }

    @Test func processingReachesTheDotsViewAndListeningTheBars() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        var companion = CompanionCursorState()
        companion.voiceState = .processing
        let (thinking, _) = controller(companion)
        let body = try #require(thinking.stages.body.moverView.contentHostingView as NSView?)
        body.frame = CGRect(origin: .zero, size: OverlayCursorStageRole.body.canvasSize)
        body.layoutSubtreeIfNeeded()
        #expect(allSubviews(of: body).contains { $0 is CursorThinkingDotsView })
        thinking.stop(isRebuildingForDisplayChange: true)

        companion.voiceState = .listening
        let (listening, _) = controller(companion)
        let bars = listening.stages.body.moverView.contentHostingView
        bars.frame = CGRect(origin: .zero, size: OverlayCursorStageRole.body.canvasSize)
        bars.layoutSubtreeIfNeeded()
        #expect(allSubviews(of: bars).contains { $0 is CursorWaveformBarsView })
        #expect(!allSubviews(of: bars).contains { $0 is CursorThinkingDotsView })
        listening.stop(isRebuildingForDisplayChange: true)
    }
}
