import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite("Initial state and appear")
struct MachineAppearTests {
    /// "`cursorPosition = local(mouse) + (35, 25)`, `isCursorOnThisScreen = contains(mouse)`, controller models at the same
    /// point."
    @Test func initialState() {
        let harness = Harness(mouseLocal: CGPoint(x: 100, y: 200), appear: false)
        #expect(harness.state.cursorPosition == CGPoint(x: 135, y: 225))
        #expect(harness.state.isCursorOnThisScreen)
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 135, y: 225))
        #expect(harness.performance.bubbleMotion.model == CGPoint(x: 135, y: 225))
        #expect(harness.state.triangleRotationDegrees == -35)
        #expect(harness.state.buddyNavigationMode == .followingCursor)
        #expect(harness.state.cursorOpacity == 0)
        #expect(harness.performance.presentation.cursorOpacity == 0)
    }

    @Test func offScreenPointerIsNotOnThisScreen() {
        let harness = Harness(mouseLocal: CGPoint(x: 2000, y: 200), appear: false)
        #expect(!harness.state.isCursorOnThisScreen)
    }

    /// "the first-appearance animation runs on the screen with the pointer: `cursorOpacity` to 1 via `easeIn(2.0)` with a
    /// follow-up after 2.0 s; otherwise opacity is set to 1 at once."
    @Test func firstAppearanceFadesIn() {
        let harness = Harness(isFirstAppearance: true, appear: false)
        harness.machine.appear()
        #expect(harness.state.cursorOpacity == 1)
        #expect(harness.performance.presentation.cursorOpacity == 1)
        #expect(harness.state.hasStartedWelcomeAnimation)
        #expect(harness.outputs.contains(
            .animate(.cursorOpacity, CursorValueAnimation(target: 1, duration: 2, curve: .easeIn))))
        #expect(!harness.outputs.contains(.startWelcomeAnimation))
        harness.scheduler.advance(by: 2)
        #expect(harness.outputs.contains(.startWelcomeAnimation))
    }

    @Test func otherAppearancesAreImmediate() {
        let notFirst = Harness(isFirstAppearance: false, appear: false)
        notFirst.machine.appear()
        #expect(notFirst.state.cursorOpacity == 1)
        #expect(!notFirst.outputs.contains { if case .animate(.cursorOpacity, _) = $0 { true } else { false } })

        let otherScreen = Harness(mouseLocal: CGPoint(x: 2000, y: 200), isFirstAppearance: true, appear: false)
        otherScreen.machine.appear()
        #expect(otherScreen.state.cursorOpacity == 1)
        #expect(!otherScreen.state.hasStartedWelcomeAnimation)
        otherScreen.scheduler.advance(by: 3)
        #expect(!otherScreen.outputs.contains(.startWelcomeAnimation))
    }

    /// On appear the rendered position is published and detached applies without entering.
    @Test func appearPublishesAndAppliesDetached() {
        var companion = CompanionCursorState()
        companion.isCursorDetached = true
        let harness = Harness(companion: companion, appear: false)
        harness.machine.appear()
        #expect(harness.outputs.contains { if case .renderedPositionChanged(.some) = $0 { true } else { false } })
        #expect(harness.state.detachedCursorFloatOffset == 4)
        let plan = harness.layerCommands.compactMap { command -> DetachedLookPlan? in
            if case .applyDetachedLook(let plan) = command { plan } else { nil }
        }.first
        #expect(plan?.enterAnimations.isEmpty == true)
    }
}

@Suite("Pointer tick: following")
struct MachineFollowTests {
    /// Step 6: "`target = local + (35, 25)`".
    @Test func followsWithTheOffset() {
        let harness = Harness()
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 335, y: 425))
        #expect(harness.performance.bubbleMotion.model == CGPoint(x: 335, y: 425))
    }

    /// The body springs: it does not reach the target at once, and spring steps are additive.
    @Test func bodySpringsTowardsTheTarget() {
        let harness = Harness()
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        let at = harness.performance.state(of: .body, at: harness.now)
        #expect(close(at.position, CGPoint(x: 135, y: 225)))
        harness.scheduler.advance(by: 0.1)
        let later = harness.performance.state(of: .body, at: harness.now).position
        let g = CursorSpring.follow.displacementResponse(at: 0.1).value
        #expect(close(later, CGPoint(x: 335 - 200 * g, y: 425 - 200 * g)))
        harness.scheduler.advance(by: 1)
        #expect(close(harness.performance.state(of: .body, at: harness.now).position, CGPoint(x: 335, y: 425)))
    }

    /// `cursorPosition` is not written while following; only the movers move.
    @Test func followDoesNotWriteTheStatePosition() {
        let harness = Harness()
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        #expect(harness.state.cursorPosition == CGPoint(x: 135, y: 225))
    }

    /// "There is no screen-edge flip or clamp on the follow target."
    @Test func noClampAtTheEdge() {
        let harness = Harness()
        harness.movePointer(local: CGPoint(x: 1439, y: 899))
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 1474, y: 924))
    }

    /// Step 5: `if !contains, stop`.
    @Test func pointerOffThisDisplayStops() {
        let harness = Harness()
        harness.movePointer(local: CGPoint(x: 2000, y: 400))
        #expect(!harness.state.isCursorOnThisScreen)
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 135, y: 225))
    }

    /// "Crossing to another display teleports (snap), with no flight across displays."
    @Test func enteringSnaps() {
        let harness = Harness(mouseLocal: CGPoint(x: 2000, y: 200))
        harness.clearOutputs()
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        #expect(harness.state.isCursorOnThisScreen)
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 335, y: 425))
        #expect(harness.performance.bodyMotion.steps.isEmpty)
        #expect(harness.performance.bubbleMotion.steps.isEmpty)
        #expect(close(harness.performance.state(of: .body, at: harness.now).position, CGPoint(x: 335, y: 425)))
        #expect(harness.layerCommands.contains(.removeAllMoverAnimations(.body)))
        #expect(!harness.layerCommands.contains { if case .addMoverAnimation = $0 { true } else { false } })
    }

    /// Step 10: the rendered position is published when the model moved.
    @Test func publishesWhenTheModelMoves() {
        let harness = Harness()
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        #expect(harness.outputs.contains(.renderedPositionChanged(CGPoint(x: 335, y: 900 - 425))))
        harness.clearOutputs()
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        #expect(!harness.outputs.contains { if case .renderedPositionChanged = $0 { true } else { false } })
    }

    /// Step 8: "Stop if `isCursorDetached`", while the bubble role still follows.
    @Test func detachedFreezesTheBodyOnly() {
        var companion = CompanionCursorState()
        companion.isCursorDetached = true
        let harness = Harness(companion: companion)
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 135, y: 225))
        #expect(harness.performance.bubbleMotion.model == CGPoint(x: 335, y: 425))
    }

    /// Step 8: "or if `isHelpiiCursorDocked && !flying && hasUserCompletedFirstVoiceTurn && voice == idle &&
    /// !showStreamedCursorBubble`".
    @Test func dockedIdleFreezesTheBodyOnly() {
        var companion = CompanionCursorState()
        companion.isHelpiiCursorDocked = true
        companion.hasUserCompletedFirstVoiceTurn = true
        let harness = Harness(companion: companion)
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 135, y: 225))
        #expect(harness.performance.bubbleMotion.model == CGPoint(x: 335, y: 425))
    }

    /// "Any change of the `PerformanceCursorFollowRuleInputs` also forces a tick with `isMoved = false`."
    @Test func aRuleChangeForcesATick() {
        var companion = CompanionCursorState()
        companion.isHelpiiCursorDocked = true
        companion.hasUserCompletedFirstVoiceTurn = true
        let harness = Harness(companion: companion)
        harness.setMouse(local: CGPoint(x: 300, y: 400))
        harness.companion.isHelpiiCursorDocked = false
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 335, y: 425))
    }

    /// "Voice leaving idle while docked-hidden and in follow mode ...: `cursorPosition = local(mouse) + (35, 25)` ... so the
    /// companion appears next to the pointer without travelling."
    @Test func voiceLeavingIdleSeatsBesideThePointer() {
        var companion = CompanionCursorState()
        companion.isHelpiiCursorDocked = true
        companion.hasUserCompletedFirstVoiceTurn = true
        let harness = Harness(companion: companion)
        harness.setMouse(local: CGPoint(x: 700, y: 600))
        harness.companion.voiceState = .listening
        #expect(harness.state.cursorPosition == CGPoint(x: 735, y: 625))
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 735, y: 625))
        #expect(harness.performance.bodyMotion.steps.isEmpty)
    }

    /// "or the streamed bubble turning on while docked-idle".
    @Test func streamedBubbleSeatsBesideThePointer() {
        var companion = CompanionCursorState()
        companion.isHelpiiCursorDocked = true
        companion.hasUserCompletedFirstVoiceTurn = true
        let harness = Harness(companion: companion)
        harness.setMouse(local: CGPoint(x: 700, y: 600))
        harness.companion.showStreamedCursorBubble = true
        #expect(harness.state.cursorPosition == CGPoint(x: 735, y: 625))
        #expect(harness.performance.bodyMotion.steps.isEmpty)
    }

    @Test func voiceChangeNotDockedDoesNotReseat() {
        let harness = Harness()
        harness.setMouse(local: CGPoint(x: 700, y: 600))
        harness.companion.voiceState = .listening
        #expect(harness.state.cursorPosition == CGPoint(x: 135, y: 225))
    }

    /// "If `isMoved && isShakeToDetachEnabled`: add a shake sample, test; on detection detach and stop."
    @Test func shakeRequestsDetach() {
        var companion = CompanionCursorState()
        companion.isShakeToDetachEnabled = true
        let harness = Harness(mouseLocal: CGPoint(x: 100, y: 200), companion: companion)
        harness.clearOutputs()
        for index in 0..<7 {
            harness.scheduler.advance(by: 0.02)
            harness.movePointer(local: CGPoint(x: index % 2 == 0 ? 140 : 100, y: 200))
        }
        #expect(!harness.outputs.contains { if case .requestDetach = $0 { true } else { false } })
        let modelBefore = harness.performance.bodyMotion.model
        harness.scheduler.advance(by: 0.02)
        harness.movePointer(local: CGPoint(x: 100, y: 200))
        let rect = ShakeDetector.detachRect(bodyLocal: modelBefore, display: harness.display)
        #expect(harness.outputs.contains(.requestDetach(globalRect: rect)))
        #expect(rect.size == CGSize(width: 44, height: 44))
        // "on detection detach and stop": the body does not move on this tick, the samples are gone, the bubble did.
        #expect(harness.performance.bodyMotion.model == modelBefore)
        #expect(harness.performance.bubbleMotion.model == CGPoint(x: 135, y: 225))
        #expect(harness.performance.shake.samples.isEmpty)
        #expect(harness.performance.shake.lastDetectedAt == harness.now)
    }

    @Test func shakeIsOffByDefault() {
        let harness = Harness()
        for index in 0..<12 {
            harness.scheduler.advance(by: 0.02)
            harness.movePointer(local: CGPoint(x: index % 2 == 0 ? 140 : 100, y: 200))
        }
        #expect(harness.performance.shake.samples.isEmpty)
        #expect(!harness.outputs.contains { if case .requestDetach = $0 { true } else { false } })
    }

    /// Forced ticks never sample. "If `isMoved && ...`"
    @Test func forcedTicksDoNotSample() {
        var companion = CompanionCursorState()
        companion.isShakeToDetachEnabled = true
        let harness = Harness(companion: companion)
        harness.machine.pointerTick(global: harness.mouseGlobal, isMoved: false)
        #expect(harness.performance.shake.samples.isEmpty)
    }

    /// The detector gate: "voice idle, on this screen". Sampling goes on; detection does not.
    @Test func noDetectionWhileVoiceIsBusy() {
        var companion = CompanionCursorState()
        companion.isShakeToDetachEnabled = true
        companion.voiceState = .listening
        let harness = Harness(companion: companion)
        for index in 0..<10 {
            harness.scheduler.advance(by: 0.02)
            harness.movePointer(local: CGPoint(x: index % 2 == 0 ? 140 : 100, y: 200))
        }
        #expect(!harness.performance.shake.samples.isEmpty)
        #expect(!harness.outputs.contains { if case .requestDetach = $0 { true } else { false } })
    }

    /// `onStateChange` fires once per outer event, after everything it caused.
    @Test func stateChangesAreReportedOncePerEvent() {
        let harness = Harness()
        var reported: [CursorOverlayState] = []
        harness.machine.onStateChange = { reported.append($0) }
        harness.detect(global: CGPoint(x: 1000, y: 500))
        #expect(reported.count == 1)
        #expect(reported[0].buddyNavigationMode == .navigatingToTarget)
        harness.machine.pointerTick(global: harness.mouseGlobal, isMoved: true)
        #expect(reported.count == 1)
    }
}

@Suite("Machine visibility")
struct MachineVisibilityTests {
    /// Animates both inside `easeInOut(0.22)`, only on a real change.
    @Test func systemCursorHidden() {
        let harness = Harness()
        harness.machine.systemCursorVisibilityChanged(false)
        #expect(harness.state.systemCursorVisibilityOpacity == 0)
        #expect(harness.performance.presentation.systemCursorVisibilityOpacity == 0)
        #expect(harness.outputs.contains(
            .animate(.systemCursorVisibilityOpacity, CursorValueAnimation(target: 0, duration: 0.22, curve: .easeInEaseOut))))
        harness.clearOutputs()
        harness.machine.systemCursorVisibilityChanged(false)
        #expect(!harness.outputs.contains { if case .animate = $0 { true } else { false } })
    }

    /// "Hiding is not unconditional."
    @Test func hidingAppliesOnlyWhenIdleFollowing() {
        let harness = Harness()
        harness.machine.systemCursorVisibilityChanged(false)
        #expect(harness.machine.visibilityInputs.triangleOpacity == 0)
        harness.companion.voiceState = .responding
        #expect(harness.machine.visibilityInputs.triangleOpacity == 1)
    }

    /// The stand-in opacity reaches the stage after each event, and mid flight it stays visible.
    @Test func standInOpacityFollowsTheRules() {
        let harness = Harness()
        harness.machine.systemCursorVisibilityChanged(false)
        #expect(harness.layerCommands.contains(.setStandInOpacity(0, fade: nil)))
        harness.clearOutputs()
        harness.detect(global: CGPoint(x: 1000, y: 500))
        #expect(harness.layerCommands.contains(.setStandInOpacity(1, fade: nil)))
    }

    /// Global `(minX + x, minY + height − (y + floatOffset))`, with the float offset only when detached and idle.
    @Test func renderedPosition() {
        let harness = Harness()
        #expect(harness.machine.renderedPosition == CGPoint(x: 135, y: 675))
        harness.companion.isCursorDetached = true
        #expect(harness.machine.renderedPosition == CGPoint(x: 135, y: 671))
        harness.companion.voiceState = .listening
        #expect(harness.machine.renderedPosition == CGPoint(x: 135, y: 675))
    }

    @Test func renderedPositionIsNilWhenAbsent() {
        let harness = Harness(mouseLocal: CGPoint(x: 2000, y: 200))
        #expect(harness.machine.renderedPosition == nil)
    }

    @Test func placementsRecomputeOnlyWithAPanel() {
        let display = CursorDisplay(
            frame: Harness.frame, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
        let harness = Harness(mouseLocal: CGPoint(x: 1300, y: 200), display: display)
        harness.machine.setStreamedCursorBubbleSize(CGSize(width: 200, height: 50))
        #expect(harness.state.panelPlacements == CursorAdjacentPanelPlacements())

        harness.companion.showStreamedCursorBubble = true
        #expect(harness.state.panelPlacements.streamedCursorBubble.isFlippedLeft)
        // Anchored at the bubble mover's target: 1335; cursorX = 1300; origin = 1300 − 12 − 200.
        #expect(harness.state.panelPlacements.streamedCursorBubble.originOffsetFromAnchor.x == CGFloat(1088 - 1335))
        #expect(harness.state.panelPlacements.onboardingVideo.isFlippedLeft)

        harness.movePointer(local: CGPoint(x: 300, y: 200))
        #expect(!harness.state.panelPlacements.streamedCursorBubble.isFlippedLeft)
        #expect(harness.state.panelPlacements.streamedCursorBubble.originOffsetFromAnchor == CGPoint(x: 10, y: 18))
    }

    /// The prompt's measured size stores and recomputes, with fit width 316.
    @Test func promptSizePlacesThePrompt() {
        let harness = Harness(mouseLocal: CGPoint(x: 1130, y: 200))
        harness.companion.showOnboardingPrompt = true
        harness.machine.setBubbleSize(CGSize(width: 100, height: 40))
        #expect(harness.state.bubbleSize == CGSize(width: 100, height: 40))
        // Anchor 1165, origin 1175, room right 1432 − 1175 = 257: not 316, though the prompt is only 100 wide.
        #expect(harness.state.panelPlacements.onboardingPrompt.isFlippedLeft)
        #expect(harness.state.panelPlacements.onboardingPrompt.originOffsetFromAnchor.x == CGFloat(1130 - 12 - 100 - 1165))
    }

    @Test func followRuleInputsMirrorTheMachine() {
        var companion = CompanionCursorState()
        companion.voiceState = .responding
        companion.isCursorDetached = true
        let harness = Harness(companion: companion)
        let inputs = harness.machine.followRuleInputs
        #expect(inputs.voiceState == .responding)
        #expect(inputs.isCursorDetached)
        #expect(inputs.buddyNavigationMode == .followingCursor)
        #expect(!inputs.isReturningToCursor)
        #expect(!inputs.isParkedAtAnnotationMark)
    }

    @Test func viewStateMirrorsTheMachine() {
        let harness = Harness(reduceMotion: true)
        harness.companion.isCursorDetached = true
        let view = harness.machine.performanceViewState
        #expect(view.screenFrame == Harness.frame)
        #expect(view.isCursorOnThisScreen)
        #expect(view.buddyNavigationMode == .followingCursor)
        #expect(view.triangleRotationDegrees == -35)
        #expect(view.buddyFlightScale == 1)
        #expect(view.reduceMotion)
        #expect(view.detachedCursorFloatOffset == 4)
        #expect(!view.isHelpiiDockFlightActive)
        #expect(!view.isHelpiiDockSettleActive)
        #expect(!view.isScreenDrawingPenOnCanvas)
        #expect(!view.isShowingPermissionCoach)
    }

    @Test func thinkingDotsHoldReachesTheStageGate() {
        let harness = Harness()
        harness.machine.setThinkingDotsHoldingCursorBody(true)
        #expect(harness.performance.presentation.isThinkingDotsHoldingCursorBody)
        #expect(harness.machine.visibilityInputs.triangleStageOpacity == 0)
        #expect(harness.machine.visibilityInputs.standInOpacity == 1)
    }

    @Test func permissionCoachHidesTheBody() {
        let harness = Harness()
        harness.machine.setPermissionCoachShowing(true)
        #expect(harness.machine.visibilityInputs.triangleStageOpacity == 0)
    }
}

@Suite("Machine subscriptions and teardown")
struct MachineLifecycleTests {
    private final class FakeSystem: PointerEventSystem {
        var mouseLocation = CGPoint(x: 100, y: 700)
        var pressedMouseButtons = 0
        var isApplicationActive = false
        var removed = 0
        func installMonitors(mask: UInt64) {}
        func removeMonitors() { removed += 1 }
    }

    private final class FakeCursor: SystemCursorEnvironment {
        var mouseLocation = CGPoint.zero
        var visible: Bool? = true
        func probeFrontmostWindowFullscreen(completion: @escaping (Bool) -> Void) {}
        func systemCursorIsVisible() -> Bool? { visible }
    }

    /// "rate `max(60, maximumFramesPerSecond ...)`, `includesButtonChanges = false`. The monitor subscription is set at the
    /// same time, the current monitor value is applied, and one tick runs."
    @Test func appearSubscribesAndDisappearCancels() {
        let scheduler = ManualCursorScheduler()
        let system = FakeSystem()
        let cursor = FakeCursor()
        let source = PointerEventSource(system: system, scheduler: scheduler)
        let monitor = SystemCursorVisibilityMonitor(environment: cursor, scheduler: scheduler)
        let display = CursorDisplay(frame: Harness.frame, maximumFramesPerSecond: 120)
        let environment = CursorOverlayMachine.Environment(
            scheduler: scheduler, mouseLocation: { system.mouseLocation }, pointerSource: source,
            visibilityMonitor: monitor)
        let machine = CursorOverlayMachine(
            display: display, isFirstAppearance: false, companion: CompanionCursorState(), environment: environment)
        var outputs: [CursorOverlayOutput] = []
        machine.output = { outputs.append($0) }
        machine.appear()
        #expect(source.subscriberCount == 1)
        #expect(monitor.isRunning)

        // A moved sample reaches the tick. The interval at 120 Hz is under 1/60.
        system.mouseLocation = CGPoint(x: 300, y: 500)
        source.globalMonitorReceived(eventTypeRawValue: 5)
        #expect(machine.performance.bodyMotion.model == CGPoint(x: 335, y: 425))
        scheduler.advance(by: 1.0 / 120)
        system.mouseLocation = CGPoint(x: 310, y: 500)
        source.globalMonitorReceived(eventTypeRawValue: 5)
        #expect(machine.performance.bodyMotion.model == CGPoint(x: 345, y: 425))

        // Button events are not asked for.
        let model = machine.performance.bodyMotion.model
        system.mouseLocation = CGPoint(x: 800, y: 500)
        source.globalMonitorReceived(eventTypeRawValue: 1)
        #expect(machine.performance.bodyMotion.model == model)

        // The monitor's change reaches the view handler.
        cursor.visible = false
        scheduler.advance(by: 0.1)
        #expect(machine.state.systemCursorVisibilityOpacity == 0)

        machine.disappear(isRebuildingForDisplayChange: false)
        #expect(source.subscriberCount == 0)
        #expect(!monitor.isRunning)
        #expect(system.removed == 1)
        #expect(outputs.contains(.renderedPositionChanged(nil)))
        #expect(outputs.contains(.managerTeardown))
    }

    /// "if not rebuilding for a display change and not preserving the intro video, run manager teardown".
    @Test(arguments: [(true, false), (false, true)])
    func disappearSkipsManagerTeardown(rebuilding: Bool, preserving: Bool) {
        let harness = Harness()
        harness.machine.disappear(isRebuildingForDisplayChange: rebuilding, preservesIntroVideo: preserving)
        #expect(!harness.outputs.contains(.managerTeardown))
    }

    @Test func disappearInvalidatesAndStopsTheFlight() {
        var companion = CompanionCursorState()
        companion.isCursorDetached = true
        let harness = Harness(companion: companion)
        harness.detect(global: CGPoint(x: 1000, y: 500))
        #expect(harness.scheduler.pendingTaskCount > 0)
        harness.machine.disappear(isRebuildingForDisplayChange: true)
        let position = harness.state.cursorPosition
        harness.scheduler.advance(by: 2)
        #expect(harness.state.cursorPosition == position)
    }
}
