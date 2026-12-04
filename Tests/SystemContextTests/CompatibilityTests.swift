import Foundation
import CoreGraphics
import Testing
@testable import SystemContext

@Suite struct MatcherTests {
    @Test(arguments: ["com.apple.AppStore", "com.apple.appstoreagent", "com.apple.commerce.foo", "COM.APPLE.STOREKIT.x", "com.apple.storeuid"])
    func commercePrefixes(id: String) { #expect(SecureCommerceMatcher.matches(bundleIdentifier: id)) }

    @Test func commerceNonMatches() {
        #expect(!SecureCommerceMatcher.matches(bundleIdentifier: "com.apple.finder"))
        #expect(!SecureCommerceMatcher.matches(bundleIdentifier: nil))
        #expect(SecureCommerceMatcher.prefixes.count == 8)
    }

    @Test func toolIdentification() {
        #expect(ScreenshotToolMatcher.isTool(.init(bundleIdentifier: "com.apple.ScreenCaptureUI")))
        #expect(ScreenshotToolMatcher.isTool(.init(bundleIdentifier: "com.apple.screenshot.launcher")))
        #expect(!ScreenshotToolMatcher.isTool(.init(bundleIdentifier: "com.x.y", localizedName: "Screenshot")), "bundle id is the whole answer")
        #expect(ScreenshotToolMatcher.isTool(.init(bundleIdentifier: nil, localizedName: "screenshot")))
        #expect(ScreenshotToolMatcher.isTool(.init(bundleIdentifier: nil, localizedName: "x", executableName: "ScreenCaptureUI")))
        #expect(!ScreenshotToolMatcher.isTool(.init(bundleIdentifier: nil, localizedName: "x")))
    }

    @Test func toolWindowSizeAndAlpha() {
        let none: (Int32) -> RunningAppInfo? = { _ in nil }
        func w(_ width: CGFloat, _ height: CGFloat, alpha: Double? = nil) -> WindowListEntry {
            .init(alpha: alpha, ownerName: "Screenshot", bounds: CGRect(x: 0, y: 0, width: width, height: height))
        }
        #expect(ScreenshotToolMatcher.isToolWindow(w(8, 8), app: none))
        #expect(!ScreenshotToolMatcher.isToolWindow(w(3, 100), app: none))
        #expect(!ScreenshotToolMatcher.isToolWindow(w(4, 15), app: none), "area 60 is under 64")
        #expect(ScreenshotToolMatcher.isToolWindow(w(4, 16), app: none))
        #expect(!ScreenshotToolMatcher.isToolWindow(w(8, 8, alpha: 0.01), app: none))
        let byPID = WindowListEntry(ownerPID: 9, ownerName: "other", bounds: CGRect(x: 0, y: 0, width: 8, height: 8))
        #expect(ScreenshotToolMatcher.isToolWindow(byPID) { _ in .init(bundleIdentifier: "com.apple.screenshot") })
        #expect(!ScreenshotToolMatcher.isToolWindow(byPID, app: none))
    }

    @Test func shortcut() {
        func hit(_ code: Int, cmd: Bool = true, shift: Bool = true, opt: Bool = false, fn: Bool = false, rep: Bool = false) -> Bool {
            ScreenshotToolMatcher.isScreenshotShortcut(keyCode: code, command: cmd, shift: shift, option: opt, function: fn, isAutorepeat: rep)
        }
        #expect(hit(21) && hit(23))
        #expect(!hit(20), "Cmd+Shift+3 has no entry")
        #expect(!hit(21, opt: true) && !hit(21, fn: true) && !hit(21, rep: true) && !hit(21, shift: false) && !hit(21, cmd: false))
    }

    @Test func teardownOrder() {
        #expect(CompatibilityTeardownStep.allCases.first == .postDismissPanel)
        #expect(CompatibilityTeardownStep.allCases.last == .markOverlayHidden)
        #expect(CompatibilityTeardownStep.spatialGuidanceClearReason == "overlay_hide:system_capture_compatibility")
    }
}

@MainActor
@Suite struct CompatibilityModeTests {
    let tool = RunningAppInfo(bundleIdentifier: "com.apple.screenshot", localizedName: "Screenshot", processIdentifier: 5)
    let store = RunningAppInfo(bundleIdentifier: "com.apple.AppStore", processIdentifier: 6)
    let finder = RunningAppInfo(bundleIdentifier: "com.apple.finder", processIdentifier: 7)
    var toolWindow: WindowListEntry { .init(ownerName: "screenshot", bounds: CGRect(x: 0, y: 0, width: 100, height: 100)) }

    struct Rig {
        let host: FakeHost, env: FakeEnvironment, events: FakeEvents, clock: ManualClock, modes: CompatibilityModes
    }

    func rig(front: RunningAppInfo? = nil, showInRecordings: Bool = false) async -> Rig {
        let host = FakeHost()
        host.isShowInScreenRecordingsEnabled = showInRecordings
        let env = FakeEnvironment()
        env.frontmost = front
        let events = FakeEvents()
        let clock = ManualClock(auto: false)
        let modes = CompatibilityModes(host: host, environment: env,
                                       captureUI: FakeCaptureUI { CaptureUISnapshot() }, events: events, clock: clock)
        modes.start()
        await eventually { clock.sleeperCount == 1 } // the entry poll is asleep
        return Rig(host: host, env: env, events: events, clock: clock, modes: modes)
    }

    @Test func commerceEnterLeave() async {
        let r = await rig()
        r.events.activate(store)
        #expect(r.modes.isSecureCommerceActive && r.modes.isAnyActive)
        #expect(r.host.steps == CompatibilityTeardownStep.allCases)
        #expect(!r.host.isOverlayVisible)
        #expect(r.host.calls.contains("stopInput"))
        r.host.calls.removeAll(); r.host.steps.removeAll()
        r.events.activate(store)
        #expect(r.host.steps.isEmpty, "enter is a no-op when active")
        r.events.activate(finder)
        #expect(!r.modes.isSecureCommerceActive)
        #expect(r.host.calls == ["startInput", "showOverlay", "restoreHandoff"])
        #expect(r.host.isOverlayVisible)
        r.modes.stop()
    }

    @Test func commerceAtStartIsEvaluatedAndHoldsGate() async {
        let r = await rig(front: store)
        #expect(r.modes.isSecureCommerceActive)
        r.host.calls.removeAll()
        r.host.isOnboarded = false
        r.host.hasAccessibilityPermission = false
        r.events.activate(nil)
        #expect(!r.modes.isSecureCommerceActive)
        #expect(r.host.calls == ["restoreHandoff"], "no accessibility, not onboarded: no monitors, no overlay")
        r.modes.stop()
    }

    @Test func showInRecordingsSkipsEntry() async {
        let r = await rig(showInRecordings: true)
        r.host.calls.removeAll()
        r.events.activate(tool)
        #expect(!r.modes.isSystemCaptureActive)
        #expect(r.host.calls == ["pickerWatch", "reapply"], "picker watch still runs")
        r.modes.stop()
    }

    @Test func exitRequiresBothDurationsAndNoToolWindow() async {
        let r = await rig()
        r.events.activate(tool)
        #expect(r.modes.isSystemCaptureActive)
        #expect(r.host.steps == CompatibilityTeardownStep.allCases)
        await eventually { r.clock.sleeperCount == 3 } // entry, exit poll, hard timeout
        // 0.72 s: still under both limits' combination
        for _ in 0..<4 {
            r.clock.advance(by: 0.18)
            await eventually { r.clock.sleeperCount == 3 }
        }
        #expect(r.modes.isSystemCaptureActive)
        r.clock.advance(by: 0.18) // 0.90 s since start and signal
        await eventually { !r.modes.isSystemCaptureActive }
        #expect(r.host.isOverlayVisible, "overlay restored")
        #expect(r.modes.forceExitedDate == nil, "normal exit sets no block")
        r.modes.stop()
    }

    @Test func toolWindowKeepsModeOnAndRefreshesSignal() async {
        let r = await rig()
        r.env.windows = [toolWindow]
        r.events.activate(tool)
        #expect(r.modes.didObserveToolActivity)
        await eventually { r.clock.sleeperCount == 3 }
        for _ in 0..<10 {
            r.clock.advance(by: 0.18)
            await eventually { r.clock.sleeperCount == 3 }
        }
        #expect(r.modes.isSystemCaptureActive)
        r.env.windows = []
        // Signal was refreshed at the last pass, so 0.65 s more must elapse: three passes stay on.
        for _ in 0..<3 {
            r.clock.advance(by: 0.18)
            await eventually { r.clock.sleeperCount == 3 }
            #expect(r.modes.isSystemCaptureActive)
        }
        r.clock.advance(by: 0.18)
        await eventually { !r.modes.isSystemCaptureActive }
        r.modes.stop()
    }

    @Test func hardTimeoutForcesExitAndBlocksReentry() async {
        let r = await rig()
        r.env.windows = [toolWindow]
        r.events.activate(tool)
        await eventually { r.clock.sleeperCount == 3 }
        r.clock.advance(by: 60)
        await eventually { !r.modes.isSystemCaptureActive }
        #expect(r.modes.forceExitedDate == r.clock.now())
        r.events.activate(tool)
        #expect(!r.modes.isSystemCaptureActive, "blocked under 60 s")
        r.clock.advance(by: 59.9)
        r.events.activate(tool)
        #expect(!r.modes.isSystemCaptureActive)
        r.clock.advance(by: 0.1)
        r.events.activate(tool)
        #expect(r.modes.isSystemCaptureActive, "60 s is not under 60")
        r.modes.stop()
    }

    @Test func voicePressForceExitsAndBlocks() async {
        let r = await rig()
        r.modes.voiceShortcutPressed()
        #expect(r.modes.forceExitedDate == nil, "no-op when inactive")
        r.modes.screenshotShortcutPressed()
        #expect(r.modes.isSystemCaptureActive)
        #expect(r.host.calls.contains("pickerWatch") && r.host.calls.contains("staleWatch"))
        r.modes.voiceShortcutPressed()
        #expect(!r.modes.isSystemCaptureActive)
        #expect(r.modes.forceExitedDate != nil)
        r.modes.screenshotShortcutPressed()
        #expect(!r.modes.isSystemCaptureActive)
        r.modes.stop()
    }

    @Test func launchNeedsActiveFrontmostOrWindow() async {
        let r = await rig()
        r.events.launch(tool)
        #expect(!r.modes.isSystemCaptureActive)
        #expect(r.host.calls.contains("pickerWatch"))
        var active = tool
        active.isActive = true
        r.events.launch(active)
        #expect(r.modes.isSystemCaptureActive)
        r.modes.stop()
        let f = await rig(front: tool)
        f.events.launch(tool)
        #expect(f.modes.isSystemCaptureActive)
        f.modes.stop()
    }

    @Test func terminateSetsFlagOnlyWhenActive() async {
        let r = await rig()
        r.events.terminate(tool)
        #expect(!r.modes.mayExitAfterUserInput)
        r.events.activate(tool)
        r.events.terminate(tool)
        #expect(r.modes.mayExitAfterUserInput)
        r.modes.stop()
    }

    @Test func entryPollDetectsToolThenSleepsThirty() async {
        let host = FakeHost()
        let env = FakeEnvironment()
        env.apps = [tool]
        env.windows = [toolWindow]
        let clock = ManualClock(auto: false)
        let modes = CompatibilityModes(host: host, environment: env,
                                       captureUI: FakeCaptureUI { .init(state: .init(isCaptureUIOnScreen: true), layout: "x") },
                                       events: FakeEvents(), clock: clock)
        modes.start()
        await eventually { modes.isSystemCaptureActive }
        #expect(host.calls.contains("pickerWatch"))
        await eventually { clock.sleeps.contains(30) }
        modes.stop()
    }

    @Test func toggleOnLeavesAndForwardsGlobal() async {
        let r = await rig()
        #expect(r.host.calls.contains("global:false"), "startup pass")
        r.events.activate(tool)
        r.host.calls.removeAll()
        r.modes.applyShowInScreenRecordings(true)
        #expect(!r.modes.isSystemCaptureActive)
        #expect(r.host.calls.first == "global:true")
        #expect(r.modes.forceExitedDate == nil, "the toggle does not block re-entry")
        r.modes.stop()
    }

    @Test func videoPausesAndResumes() async {
        let r = await rig()
        r.host.showOnboardingVideo = true
        r.host.hasIntroVideoPlayer = true
        r.host.isIntroVideoPlayingOrWaiting = true
        r.host.isOnboarded = false // videoReturn path still restores
        r.host.calls.removeAll()
        r.events.activate(tool)
        #expect(r.host.calls.contains("pauseVideo"))
        #expect(r.modes.shouldPreserveIntroVideoDuringOverlayTeardown)
        r.host.calls.removeAll()
        r.modes.voiceShortcutPressed()
        #expect(r.host.calls.contains("showOverlay"))
        #expect(r.host.calls.contains("playVideo"))
        #expect(!r.modes.shouldPreserveIntroVideoDuringOverlayTeardown)
        r.modes.stop()
    }

    @Test func noRestoreTearsVideoDown() async {
        let r = await rig()
        r.host.showOnboardingVideo = true
        r.host.hasIntroVideoPlayer = true
        r.events.activate(tool)
        r.host.isHelpiiCursorEnabled = false
        r.host.calls.removeAll()
        r.modes.voiceShortcutPressed()
        #expect(!r.host.calls.contains("showOverlay"))
        #expect(r.host.calls.contains("teardownVideo"))
        #expect(!r.host.isOverlayVisible)
        r.modes.stop()
    }

    @Test func modesInteract() async {
        let r = await rig()
        r.events.activate(tool)
        r.events.activate(store)
        #expect(r.modes.isSecureCommerceActive && r.modes.isSystemCaptureActive)
        r.host.calls.removeAll()
        r.modes.voiceShortcutPressed()
        #expect(!r.host.calls.contains("startInput"), "commerce keeps shortcuts off")
        #expect(!r.host.calls.contains("restoreHandoff"))
        #expect(r.modes.isAnyActive)
        r.modes.stop()
    }
}
