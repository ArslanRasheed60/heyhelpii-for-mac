import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite("Opacity and presence rules")
struct VisibilityRuleTests {
    private let display = CursorDisplay(frame: CGRect(x: 0, y: 0, width: 1440, height: 900))

    private func inputs(
        mode: BuddyNavigationMode = .followingCursor, onScreen: Bool = true, _ change: (inout CompanionCursorState) -> Void = { _ in }
    ) -> CursorVisibilityInputs {
        var companion = CompanionCursorState()
        change(&companion)
        return CursorVisibilityInputs(
            companion: companion, mode: mode, display: display, isCursorOnThisScreen: onScreen, cursorOpacity: 0.8,
            systemCursorVisibilityOpacity: 0.5)
    }

    /// Rule 1: `cursorOpacity × helpiiCursorGoodbyeOpacity`.
    @Test func goodbyeWinsWhileIdle() {
        let opacity = inputs {
            $0.isHelpiiCursorSayingGoodbye = true
            $0.helpiiCursorGoodbyeOpacity = 0.25
        }.triangleOpacity
        #expect(close(opacity, 0.2))
    }

    @Test func goodbyeDoesNotApplyWhileVoiceIsBusy() {
        let opacity = inputs {
            $0.isHelpiiCursorSayingGoodbye = true
            $0.helpiiCursorGoodbyeOpacity = 0.25
            $0.voiceState = .listening
        }.triangleOpacity
        #expect(opacity == 0.8)
    }

    /// Rule 2: docked idle is zero, unless a streamed bubble shows.
    @Test func dockedIdleIsZero() {
        let opacity = inputs {
            $0.isHelpiiCursorDocked = true
            $0.hasUserCompletedFirstVoiceTurn = true
        }.triangleOpacity
        #expect(opacity == 0)
    }

    @Test func dockedIdleWithAStreamedBubble() {
        let opacity = inputs {
            $0.isHelpiiCursorDocked = true
            $0.hasUserCompletedFirstVoiceTurn = true
            $0.showStreamedCursorBubble = true
            $0.streamedCursorBubbleOpacity = 0.5
        }.triangleOpacity
        #expect(close(opacity, 0.4))
    }

    @Test func dockedBeforeTheFirstVoiceTurnIsNotDockedIdle() {
        let opacity = inputs { $0.isHelpiiCursorDocked = true }.triangleOpacity
        #expect(close(opacity, 0.4))
    }

    /// Rule 3: hiding applies only idle, following, not flying, with no streamed bubble.
    @Test func systemVisibilityAppliesInTheIdleFollowCase() {
        #expect(close(inputs().triangleOpacity, 0.4))
    }

    /// "the companion stays visible even if the system cursor is hidden".
    @Test(arguments: [CompanionVoiceState.listening, .processing, .responding])
    func busyVoiceStaysVisible(voice: CompanionVoiceState) {
        #expect(inputs { $0.voiceState = voice }.triangleOpacity == 0.8)
    }

    @Test(arguments: [BuddyNavigationMode.navigatingToTarget, .pointingAtTarget])
    func navigationStaysVisible(mode: BuddyNavigationMode) {
        #expect(inputs(mode: mode).triangleOpacity == 0.8)
    }

    @Test func flyingAndBubbleStayVisible() {
        #expect(inputs { $0.isHelpiiCursorFlying = true }.triangleOpacity == 0.8)
        #expect(inputs { $0.showStreamedCursorBubble = true }.triangleOpacity == 0.8)
    }

    /// `mode != following`: present.
    @Test func presenceWhenNavigating() {
        #expect(inputs(mode: .navigatingToTarget, onScreen: false).isPresent)
        #expect(inputs(mode: .pointingAtTarget, onScreen: false).isPresent)
    }

    /// `mode == following`: `isCursorOnThisScreen`.
    @Test func presenceWhenFollowing() {
        #expect(inputs(onScreen: true).isPresent)
        #expect(!inputs(onScreen: false).isPresent)
    }

    /// Annotation on another display: absent.
    @Test func presenceWithAnnotationElsewhere() {
        let elsewhere = CGRect(x: 2000, y: 0, width: 100, height: 100)
        #expect(!inputs { $0.activeAnnotationDisplayFrame = elsewhere }.isPresent)
        #expect(inputs { $0.activeAnnotationDisplayFrame = display.frame }.isPresent)
        let inside = CGRect(x: 100, y: 100, width: 50, height: 50)
        #expect(inputs { $0.activeAnnotationDisplayFrame = inside }.isPresent)
    }

    /// "If `detectedElementScreenLocation` is set, absent."
    @Test func presenceWithADetectedElement() {
        #expect(!inputs { $0.detectedElementScreenLocation = .zero }.isPresent)
    }

    @Test func dockedHidden() {
        #expect(!inputs().isDockedHidden)
        #expect(inputs { $0.isHelpiiCursorDocked = true }.isDockedHidden)
        #expect(!inputs {
            $0.isHelpiiCursorDocked = true
            $0.hasUserCompletedFirstVoiceTurn = true
        }.isDockedHidden)
        #expect(inputs {
            $0.isHelpiiCursorDocked = true
            $0.hasUserCompletedFirstVoiceTurn = true
            $0.voiceState = .responding
        }.isDockedHidden)
    }

    @Test func alwaysOnVoiceOwning() {
        #expect(inputs { $0.isAlwaysOnVoiceModeEnabled = true }.isAlwaysOnVoiceOwning)
        #expect(!inputs(mode: .pointingAtTarget) { $0.isAlwaysOnVoiceModeEnabled = true }.isAlwaysOnVoiceOwning)
        #expect(!inputs {
            $0.isAlwaysOnVoiceModeEnabled = true
            $0.isHelpiiCursorFlying = true
        }.isAlwaysOnVoiceOwning)
        #expect(!inputs {
            $0.isAlwaysOnVoiceModeEnabled = true
            $0.isNotchTextInputActive = true
        }.isAlwaysOnVoiceOwning)
    }

    /// Stand-in opacity: "`0` unless present, pen not on canvas, no active permission coach, not always-on-voice-owning,
    /// and also one of: voice idle, voice responding, docked-hidden, `mode != following`, flying, streamed bubble."
    @Test func standInGates() {
        #expect(close(inputs().standInOpacity, 0.4))
        #expect(inputs(onScreen: false).standInOpacity == 0)

        var onCanvas = inputs()
        onCanvas.isScreenDrawingPenOnCanvas = true
        #expect(onCanvas.standInOpacity == 0)

        var coach = inputs()
        coach.isShowingPermissionCoach = true
        #expect(coach.standInOpacity == 0)

        #expect(inputs { $0.isAlwaysOnVoiceModeEnabled = true }.standInOpacity == 0)
    }

    /// Listening and processing replace the triangle unless something else keeps it.
    @Test func standInOneOf() {
        #expect(inputs { $0.voiceState = .listening }.standInOpacity == 0)
        #expect(inputs { $0.voiceState = .processing }.standInOpacity == 0)
        #expect(inputs { $0.voiceState = .responding }.standInOpacity == 0.8)
        #expect(inputs(mode: .navigatingToTarget) { $0.voiceState = .listening }.standInOpacity == 0.8)
        #expect(inputs {
            $0.voiceState = .listening
            $0.isHelpiiCursorFlying = true
        }.standInOpacity == 0.8)
        #expect(inputs {
            $0.voiceState = .listening
            $0.showStreamedCursorBubble = true
        }.standInOpacity == 0.8)
        #expect(inputs {
            $0.voiceState = .listening
            $0.isHelpiiCursorDocked = true
        }.standInOpacity == 0.8)
    }

    @Test func triangleStageGate() {
        var held = inputs()
        held.isThinkingDotsHoldingCursorBody = true
        #expect(held.triangleStageOpacity == 0)
        #expect(close(held.standInOpacity, 0.4))
        #expect(close(inputs().triangleStageOpacity, 0.4))
    }

    /// Step 8 of the pointer tick.
    @Test func followFreezeRule() {
        #expect(!inputs().isBodyFrozenByFollowRule)
        #expect(inputs { $0.isCursorDetached = true }.isBodyFrozenByFollowRule)
        let docked: (inout CompanionCursorState) -> Void = {
            $0.isHelpiiCursorDocked = true
            $0.hasUserCompletedFirstVoiceTurn = true
        }
        #expect(inputs(docked).isBodyFrozenByFollowRule)
        #expect(!inputs { docked(&$0); $0.isHelpiiCursorFlying = true }.isBodyFrozenByFollowRule)
        #expect(!inputs { docked(&$0); $0.voiceState = .listening }.isBodyFrozenByFollowRule)
        #expect(!inputs { docked(&$0); $0.showStreamedCursorBubble = true }.isBodyFrozenByFollowRule)
        #expect(!inputs { $0.isHelpiiCursorDocked = true }.isBodyFrozenByFollowRule)
    }

    @Test func compatibilityMode() {
        #expect(!CompanionCursorState().isCompatibilityModeActive)
        var secure = CompanionCursorState()
        secure.isSecureCommerceCompatibilityModeActive = true
        #expect(secure.isCompatibilityModeActive)
        var capture = CompanionCursorState()
        capture.isSystemCaptureCompatibilityModeActive = true
        #expect(capture.isCompatibilityModeActive)
    }
}

@Suite("System cursor visibility")
struct SystemCursorVisibilityTests {
    private let mouse = CGPoint(x: 10, y: 10)

    @Test func startsVisibleAndProbesOnTheFirstTick() {
        var logic = SystemCursorVisibilityLogic(now: 100, mouse: mouse)
        #expect(logic.isBuddyVisibleForSystemCursor)
        let tick = logic.tick(now: 100.1, mouse: mouse, systemCursorVisible: true)
        #expect(tick.startsFullscreenProbe)
        #expect(tick.visibilityChange == nil)
    }

    /// "next = now + 1.0", and never two in flight.
    @Test func probeInterval() {
        var logic = SystemCursorVisibilityLogic(now: 100, mouse: mouse)
        #expect(logic.tick(now: 100.1, mouse: mouse, systemCursorVisible: true).startsFullscreenProbe)
        #expect(!logic.tick(now: 100.2, mouse: mouse, systemCursorVisible: true).startsFullscreenProbe)
        #expect(!logic.tick(now: 101.2, mouse: mouse, systemCursorVisible: true).startsFullscreenProbe)
        logic.fullscreenProbeFinished(isFullscreen: false)
        #expect(!logic.tick(now: 101.0, mouse: mouse, systemCursorVisible: true).startsFullscreenProbe)
        #expect(logic.tick(now: 101.1, mouse: mouse, systemCursorVisible: true).startsFullscreenProbe)
    }

    @Test func systemCursorHiddenHides() {
        var logic = SystemCursorVisibilityLogic(now: 100, mouse: mouse)
        #expect(logic.tick(now: 100.1, mouse: mouse, systemCursorVisible: false).visibilityChange == false)
        #expect(logic.tick(now: 100.2, mouse: mouse, systemCursorVisible: false).visibilityChange == nil)
        #expect(logic.tick(now: 100.3, mouse: mouse, systemCursorVisible: true).visibilityChange == true)
    }

    @Test func missingSymbolIsVisible() {
        var logic = SystemCursorVisibilityLogic(now: 100, mouse: mouse)
        #expect(logic.tick(now: 100.1, mouse: mouse, systemCursorVisible: nil).visibilityChange == nil)
        #expect(logic.isBuddyVisibleForSystemCursor)
    }

    @Test func fullscreenIdleHides() {
        var logic = SystemCursorVisibilityLogic(now: 100, mouse: mouse)
        _ = logic.tick(now: 100.1, mouse: mouse, systemCursorVisible: true)
        logic.fullscreenProbeFinished(isFullscreen: true)
        // Entering fullscreen stamps the mouse clock on the next tick.
        #expect(logic.tick(now: 100.5, mouse: mouse, systemCursorVisible: true).visibilityChange == nil)
        #expect(logic.mouseLastMovedAt == 100.5)
        #expect(logic.tick(now: 103.4, mouse: mouse, systemCursorVisible: true).visibilityChange == nil)
        #expect(logic.tick(now: 103.5, mouse: mouse, systemCursorVisible: true).visibilityChange == false)
    }

    /// Moving the mouse restores it, by exact inequality.
    @Test func mouseMoveRestores() {
        var logic = SystemCursorVisibilityLogic(now: 100, mouse: mouse)
        _ = logic.tick(now: 100.125, mouse: mouse, systemCursorVisible: true)
        logic.fullscreenProbeFinished(isFullscreen: true)
        _ = logic.tick(now: 100.25, mouse: mouse, systemCursorVisible: true)
        #expect(logic.tick(now: 103.25, mouse: mouse, systemCursorVisible: true).visibilityChange == false)
        let moved = CGPoint(x: mouse.x + 0.25, y: mouse.y)
        #expect(logic.tick(now: 103.5, mouse: moved, systemCursorVisible: true).visibilityChange == true)
        #expect(logic.mouseLastMovedAt == 103.5)
    }

    @Test func leavingFullscreenRestoresAndStamps() {
        var logic = SystemCursorVisibilityLogic(now: 100, mouse: mouse)
        _ = logic.tick(now: 100.125, mouse: mouse, systemCursorVisible: true)
        logic.fullscreenProbeFinished(isFullscreen: true)
        _ = logic.tick(now: 100.25, mouse: mouse, systemCursorVisible: true)
        #expect(logic.tick(now: 103.25, mouse: mouse, systemCursorVisible: true).visibilityChange == false)
        logic.fullscreenProbeFinished(isFullscreen: false)
        #expect(logic.tick(now: 103.5, mouse: mouse, systemCursorVisible: true).visibilityChange == true)
        #expect(logic.mouseLastMovedAt == 103.5)
    }

    @Test func notFullscreenNeverHidesForIdle() {
        var logic = SystemCursorVisibilityLogic(now: 100, mouse: mouse)
        #expect(logic.tick(now: 200, mouse: mouse, systemCursorVisible: true).visibilityChange == nil)
    }

    /// "target opacity is 1 or 0. If either ... differs from the target by more than 0.001, it animates both inside
    /// `withAnimation(.easeInOut(duration: 0.22))`."
    @Test func opacityDecision() {
        let hide = SystemCursorVisibilityLogic.opacityChange(visible: false, presentationOpacity: 1, viewOpacity: 1)
        #expect(hide == CursorValueAnimation(target: 0, duration: 0.22, curve: .easeInEaseOut))
        #expect(SystemCursorVisibilityLogic.opacityChange(visible: true, presentationOpacity: 1, viewOpacity: 1) == nil)
        #expect(SystemCursorVisibilityLogic.opacityChange(visible: true, presentationOpacity: 0.9995, viewOpacity: 1) == nil)
        #expect(SystemCursorVisibilityLogic.opacityChange(visible: true, presentationOpacity: 1, viewOpacity: 0.99)?.target == 1)
    }

    /// `CGCursorIsVisible` exists on this system; the value itself depends on the session.
    @Test func symbolResolves() {
        #expect(SystemCursorSymbol.isVisible() != nil)
    }
}

@Suite("Fullscreen probe")
struct FullscreenProbeTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let app = FullscreenProbeSnapshot.FrontmostApplication(isThisProcess: false, bundleIdentifier: "com.example")

    private func window(
        fullScreen: Bool? = false, position: CGPoint? = .zero, size: CGSize? = CGSize(width: 1440, height: 900),
        close: Bool = false, minimize: Bool = false
    ) -> FullscreenProbeSnapshot.Window {
        FullscreenProbeSnapshot.Window(
            isFullScreen: fullScreen, position: position, size: size, hasCloseButton: close, hasMinimizeButton: minimize)
    }

    private func snapshot(
        trusted: Bool = true, app: FullscreenProbeSnapshot.FrontmostApplication? = nil,
        window: FullscreenProbeSnapshot.Window?
    ) -> FullscreenProbeSnapshot {
        FullscreenProbeSnapshot(
            isProcessTrusted: trusted, frontmostApplication: app ?? self.app, window: window, displayBounds: [bounds])
    }

    @Test func axFullScreenIsTrue() {
        #expect(snapshot(window: window(fullScreen: true, position: nil, size: nil, close: true)).isFrontmostWindowFullscreen)
    }

    /// "Without Accessibility trust the fullscreen branch never fires."
    @Test func untrustedIsFalse() {
        #expect(!snapshot(trusted: false, window: window(fullScreen: true)).isFrontmostWindowFullscreen)
    }

    @Test func noFrontmostAppOrOurselvesIsFalse() {
        let none = FullscreenProbeSnapshot(
            isProcessTrusted: true, frontmostApplication: nil, window: window(fullScreen: true), displayBounds: [bounds])
        #expect(!none.isFrontmostWindowFullscreen)
        let ourselves = FullscreenProbeSnapshot.FrontmostApplication(isThisProcess: true, bundleIdentifier: nil)
        #expect(!snapshot(app: ourselves, window: window(fullScreen: true)).isFrontmostWindowFullscreen)
    }

    @Test func noWindowIsFalse() {
        #expect(!snapshot(window: nil).isFrontmostWindowFullscreen)
    }

    /// "Bundle ID `com.apple.finder`: false", after the `AXFullScreen` test.
    @Test func finderFrameMatchDoesNotCount() {
        let finder = FullscreenProbeSnapshot.FrontmostApplication(isThisProcess: false, bundleIdentifier: "com.apple.finder")
        #expect(!snapshot(app: finder, window: window()).isFrontmostWindowFullscreen)
        #expect(snapshot(app: finder, window: window(fullScreen: true)).isFrontmostWindowFullscreen)
    }

    /// Frame match needs neither close nor minimize button.
    @Test func frameMatch() {
        #expect(snapshot(window: window()).isFrontmostWindowFullscreen)
        #expect(!snapshot(window: window(close: true)).isFrontmostWindowFullscreen)
        #expect(!snapshot(window: window(minimize: true)).isFrontmostWindowFullscreen)
        #expect(!snapshot(window: window(position: nil)).isFrontmostWindowFullscreen)
    }

    /// "within 2 pt on origin x, origin y, width and height".
    @Test func frameTolerance() {
        #expect(snapshot(window: window(position: CGPoint(x: 2, y: -2))).isFrontmostWindowFullscreen)
        #expect(!snapshot(window: window(position: CGPoint(x: 2.5, y: 0))).isFrontmostWindowFullscreen)
        #expect(snapshot(window: window(size: CGSize(width: 1438, height: 902))).isFrontmostWindowFullscreen)
        #expect(!snapshot(window: window(size: CGSize(width: 1437, height: 900))).isFrontmostWindowFullscreen)
    }
}

private final class FakeCursorEnvironment: SystemCursorEnvironment {
    var mouseLocation = CGPoint.zero
    var visible: Bool? = true
    var probeCompletions: [(Bool) -> Void] = []

    func probeFrontmostWindowFullscreen(completion: @escaping (Bool) -> Void) { probeCompletions.append(completion) }
    func systemCursorIsVisible() -> Bool? { visible }
}

@Suite("Visibility monitor")
struct SystemCursorVisibilityMonitorTests {
    /// "a repeating timer at 0.1 s with tolerance 0.02". "The last cancel invalidates the timer."
    @Test func timerRunsWhileSubscribed() {
        let scheduler = ManualCursorScheduler()
        let monitor = SystemCursorVisibilityMonitor(environment: FakeCursorEnvironment(), scheduler: scheduler)
        let first = monitor.subscribe { _ in }
        let second = monitor.subscribe { _ in }
        #expect(monitor.isRunning)
        #expect(scheduler.pendingDelays.count == 1)
        #expect(close(scheduler.pendingDelays[0], 0.1))
        #expect(scheduler.pendingTolerances == [0.02])
        first.cancel()
        #expect(monitor.isRunning)
        second.cancel()
        #expect(!monitor.isRunning)
        #expect(scheduler.pendingTaskCount == 0)
    }

    @Test func everyHandlerHearsChanges() {
        let scheduler = ManualCursorScheduler()
        let environment = FakeCursorEnvironment()
        let monitor = SystemCursorVisibilityMonitor(environment: environment, scheduler: scheduler)
        var heardA: [Bool] = []
        var heardB: [Bool] = []
        let a = monitor.subscribe { heardA.append($0) }
        let b = monitor.subscribe { heardB.append($0) }
        scheduler.advance(by: 0.1)
        #expect(heardA.isEmpty)
        environment.visible = false
        scheduler.advance(by: 0.1)
        #expect(heardA == [false])
        #expect(heardB == [false])
        #expect(!monitor.isBuddyVisibleForSystemCursor)
        a.cancel()
        b.cancel()
    }

    /// The probe runs off main and reports back; the cached value then feeds the idle rule.
    @Test func probeResultFeedsTheFullscreenRule() {
        let scheduler = ManualCursorScheduler()
        let environment = FakeCursorEnvironment()
        let monitor = SystemCursorVisibilityMonitor(environment: environment, scheduler: scheduler)
        var heard: [Bool] = []
        let subscription = monitor.subscribe { heard.append($0) }
        scheduler.advance(by: 0.1)
        #expect(environment.probeCompletions.count == 1)
        environment.probeCompletions[0](true)
        scheduler.advance(by: 3.5)
        #expect(heard == [false])
        subscription.cancel()
    }
}

@Suite("Fullscreen host display")
struct FullscreenHostDisplayTests {
    private let main = FullscreenProbeSnapshot.HostDisplay(identifier: 1, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982))
    private let side = FullscreenProbeSnapshot.HostDisplay(identifier: 7, bounds: CGRect(x: 1512, y: -200, width: 2560, height: 1440))
    private var displays: [FullscreenProbeSnapshot.HostDisplay] { [main, side] }

    private func probe(
        trusted: Bool = true, ours: Bool = false, bundle: String? = "com.example", fullScreen: Bool? = false,
        frame: CGRect? = CGRect(x: 1512, y: -200, width: 2560, height: 1440), close: Bool = false, minimize: Bool = false,
        hasWindow: Bool = true
    ) -> UInt32? {
        let window = FullscreenProbeSnapshot.Window(
            isFullScreen: fullScreen, position: frame?.origin, size: frame?.size, hasCloseButton: close, hasMinimizeButton: minimize)
        return FullscreenProbeSnapshot(
            isProcessTrusted: trusted, frontmostApplication: .init(isThisProcess: ours, bundleIdentifier: bundle),
            window: hasWindow ? window : nil, displayBounds: displays.map(\.bounds)
        ).fullscreenHostDisplay(among: displays)
    }

    /// The screen holding the window's centre, not its corner. This window starts on the main screen but its centre is
    /// on the side one.
    @Test func axFullScreenPicksTheScreenUnderTheCentre() {
        #expect(probe(fullScreen: true, frame: CGRect(x: 1400, y: 0, width: 1000, height: 600), close: true) == 7)
        #expect(probe(fullScreen: true, frame: CGRect(x: 100, y: 100, width: 800, height: 600), close: true) == 1)
    }

    /// Finder counts when AX says full screen; only the frame match skips it.
    @Test func finderCountsOnlyThroughAXFullScreen() {
        #expect(probe(bundle: "com.apple.finder", fullScreen: true, frame: main.bounds) == 1)
        #expect(probe(bundle: "com.apple.finder", fullScreen: false, frame: main.bounds) == nil)
    }

    @Test func buttonlessScreenSizedWindowCounts() {
        #expect(probe(frame: side.bounds.insetBy(dx: 1, dy: 1)) == 7)
        #expect(probe(frame: CGRect(x: 2, y: -2, width: 1514, height: 980)) == 1)
        #expect(probe(frame: CGRect(x: 3, y: 0, width: 1512, height: 982)) == nil)
        #expect(probe(frame: CGRect(x: 0, y: 0, width: 1512, height: 979)) == nil)
    }

    @Test func aCloseOrMinimizeButtonRulesOutTheFrameMatch() {
        #expect(probe(frame: main.bounds, close: true) == nil)
        #expect(probe(frame: main.bounds, minimize: true) == nil)
    }

    /// A full-screen window whose centre is on no screen falls through to the frame match.
    @Test func offScreenCentreFallsThrough() {
        #expect(probe(fullScreen: true, frame: CGRect(x: -5000, y: 0, width: 100, height: 100)) == nil)
        #expect(probe(fullScreen: nil, frame: side.bounds) == 7)
    }

    @Test func untrustedOursOrWindowlessIsNoHost() {
        #expect(probe(trusted: false, fullScreen: true) == nil)
        #expect(probe(ours: true, fullScreen: true) == nil)
        #expect(probe(fullScreen: true, hasWindow: false) == nil)
        #expect(probe(fullScreen: true, frame: nil) == nil)
    }
}
