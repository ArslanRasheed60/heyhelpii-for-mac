import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

private final class FakeDefaults: CursorDefaults {
    var bools: [String: Bool] = [:]
    var strings: [String: String] = [:]

    func hasValue(forKey key: String) -> Bool { bools[key] != nil || strings[key] != nil }
    func bool(forKey key: String) -> Bool { bools[key] ?? false }
    func string(forKey key: String) -> String? { strings[key] }
    func set(_ value: Bool, forKey key: String) { bools[key] = value }
}

private final class CompanionHarness {
    let scheduler = ManualCursorScheduler()
    let defaults: FakeDefaults
    var mouse = CGPoint(x: 400, y: 500)
    var outputs: [CompanionCursorOutput] = []
    var changes = 0
    var undockDisplay: CursorDisplay? = CursorDisplay(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900), notchSize: CGSize(width: 180, height: 32))
    private(set) var model: CompanionCursorModel!

    init(defaults: FakeDefaults = FakeDefaults(), initial: CompanionCursorState = CompanionCursorState()) {
        self.defaults = defaults
        let environment = CompanionCursorModel.Environment(
            scheduler: scheduler, mouseLocation: { [unowned self] in self.mouse },
            displayForUndock: { [unowned self] _ in self.undockDisplay }, defaults: defaults)
        model = CompanionCursorModel(environment: environment, initial: initial)
        model.output = { [unowned self] in self.outputs.append($0) }
        model.onStateChange = { [unowned self] _ in self.changes += 1 }
    }

    var state: CompanionCursorState { model.state }
}

@Suite("Persisted flags")
struct CursorFlagTests {
    @Test func keys() {
        #expect(CursorDefaultsKeys.docked == "helpii.cursor.docked.v2")
        #expect(CursorDefaultsKeys.shakeToDetach == "isShakeToDetachEnabled")
        #expect(CursorDefaultsKeys.cursorEnabled == "isHelpiiCursorEnabled")
        #expect(CursorDefaultsKeys.cursorColor == "overlayCursorColorHex")
    }

    /// Shake "default false when unset", docked false, enabled true by pattern, colour blue.
    @Test func defaultsWhenUnset() {
        let harness = CompanionHarness()
        #expect(!harness.state.isHelpiiCursorDocked)
        #expect(!harness.state.isShakeToDetachEnabled)
        #expect(harness.state.isHelpiiCursorEnabled)
        #expect(harness.state.cursorColor == .blue)
    }

    @Test func readsStoredValues() {
        let defaults = FakeDefaults()
        defaults.bools[CursorDefaultsKeys.shakeToDetach] = true
        defaults.bools[CursorDefaultsKeys.cursorEnabled] = false
        defaults.strings[CursorDefaultsKeys.cursorColor] = "#26C281"
        let harness = CompanionHarness(defaults: defaults)
        #expect(harness.state.isShakeToDetachEnabled)
        #expect(!harness.state.isHelpiiCursorEnabled)
        #expect(harness.state.cursorColor == .green)
    }

    @Test func palette() {
        #expect(OverlayCursorColorChoice.matching(hex: "#FF4C4C") == .red)
        #expect(OverlayCursorColorChoice.matching(hex: "#3380FF") == .blue)
        #expect(OverlayCursorColorChoice.matching(hex: "#D4A017") == .yellow)
        #expect(OverlayCursorColorChoice.matching(hex: "#26C281") == .green)
        #expect(OverlayCursorColorChoice.matching(hex: "#000000") == .blue)
        #expect(OverlayCursorColorChoice.matching(hex: nil) == .blue)
        #expect(OverlayCursorColorChoice.red.sRGB == (1.0, 0.2980, 0.2980))
        #expect(OverlayCursorColorChoice.blue.rawValue == 1)
    }

    @Test func addedColorsRoundTripAndKeepRawValues() {
        let added: [(OverlayCursorColorChoice, String, Int)] = [
            (.purple, "#8E5CF7", 4), (.pink, "#FF5CA8", 5), (.orange, "#FF8A2B", 6),
            (.teal, "#14B8C4", 7), (.indigo, "#5856D6", 8), (.graphite, "#6E6E73", 9),
        ]
        #expect(OverlayCursorColorChoice.allCases.count == 10)
        #expect(OverlayCursorColorChoice.allCases.prefix(4).map(\.rawValue) == [0, 1, 2, 3])
        for (choice, hex, raw) in added {
            #expect(choice.hex == hex)
            #expect(choice.rawValue == raw)
            #expect(OverlayCursorColorChoice.matching(hex: hex) == choice)
        }
        for choice in OverlayCursorColorChoice.allCases {
            let value = Int(choice.hex.dropFirst(), radix: 16)!
            let rgb = choice.sRGB
            #expect(abs(rgb.red - Double((value >> 16) & 0xFF) / 255) < 0.001)
            #expect(abs(rgb.green - Double((value >> 8) & 0xFF) / 255) < 0.001)
            #expect(abs(rgb.blue - Double(value & 0xFF) / 255) < 0.001)
        }
    }

    /// "enabling or disabling writes the key, and disabling while detached reattaches".
    @Test func shakeFlagSetter() {
        let harness = CompanionHarness()
        harness.model.setShakeToDetachEnabled(true)
        #expect(harness.state.isShakeToDetachEnabled)
        #expect(harness.defaults.bools[CursorDefaultsKeys.shakeToDetach] == true)

        harness.model.detach(globalRect: .zero)
        #expect(harness.state.isCursorDetached)
        harness.model.setShakeToDetachEnabled(false)
        #expect(!harness.state.isShakeToDetachEnabled)
        #expect(harness.defaults.bools[CursorDefaultsKeys.shakeToDetach] == false)
        #expect(!harness.state.isCursorDetached)
    }

    /// `UserDefaults` itself conforms, with a suite so nothing touches real preferences.
    @Test func userDefaultsConforms() throws {
        let name = "CursorMotionKitTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!defaults.hasValue(forKey: "x"))
        defaults.set(false, forKey: "x")
        #expect(defaults.hasValue(forKey: "x"))
    }
}

@Suite("Dock and goodbye")
struct DockTests {
    /// "`isHelpiiCursorSayingGoodbye = true`, `helpiiCursorGoodbyeOpacity = 1`, ... shows bubble `okay see you <3` (with 1.1 and
    /// 0.6 s timing arguments)".
    @Test func dockSaysGoodbyeFirst() {
        let harness = CompanionHarness()
        harness.model.dock()
        #expect(harness.state.isHelpiiCursorSayingGoodbye)
        #expect(harness.state.helpiiCursorGoodbyeOpacity == 1)
        #expect(!harness.state.isHelpiiCursorDocked)
        #expect(harness.outputs == [.showGoodbyeBubble(text: "okay see you <3", hold: 1.1, fade: 0.6)])
    }

    /// "fades goodbye opacity with `easeOut(0.6)`, then `docked = true`, goodbye false, opacity 1".
    @Test func goodbyeSequence() {
        let harness = CompanionHarness()
        harness.model.dock()
        harness.outputs.removeAll()
        harness.model.goodbyeFadeBegan()
        #expect(harness.state.helpiiCursorGoodbyeOpacity == 0)
        #expect(harness.outputs == [.animateGoodbyeOpacity(CursorValueAnimation(target: 0, duration: 0.6, curve: .easeOut))])
        #expect(!harness.state.isHelpiiCursorDocked)

        harness.model.goodbyeBubbleFinished()
        #expect(harness.state.isHelpiiCursorDocked)
        #expect(!harness.state.isHelpiiCursorSayingGoodbye)
        #expect(harness.state.helpiiCursorGoodbyeOpacity == 1)
        #expect(harness.defaults.bools[CursorDefaultsKeys.docked] == true)
    }

    /// "unless already saying goodbye".
    @Test func dockTwiceSaysItOnce() {
        let harness = CompanionHarness()
        harness.model.dock()
        harness.model.dock()
        #expect(harness.outputs.count == 1)
    }

    /// "only if not docked and not flying".
    @Test func dockGuards() {
        var flying = CompanionCursorState()
        flying.isHelpiiCursorFlying = true
        let whileFlying = CompanionHarness(initial: flying)
        whileFlying.model.dock()
        #expect(whileFlying.outputs.isEmpty)
        #expect(!whileFlying.state.isHelpiiCursorDocked)

        let defaults = FakeDefaults()
        defaults.bools[CursorDefaultsKeys.docked] = true
        let docked = CompanionHarness(defaults: defaults)
        docked.model.dock()
        #expect(docked.outputs.isEmpty)
    }

    /// "If the cursor is disabled or a compatibility mode is active: docked at once."
    @Test func dockedAtOnce() {
        let defaults = FakeDefaults()
        defaults.bools[CursorDefaultsKeys.cursorEnabled] = false
        let disabled = CompanionHarness(defaults: defaults)
        disabled.model.dock()
        #expect(disabled.state.isHelpiiCursorDocked)
        #expect(!disabled.state.isHelpiiCursorSayingGoodbye)
        #expect(disabled.outputs.isEmpty)

        var compatibility = CompanionCursorState()
        compatibility.isSystemCaptureCompatibilityModeActive = true
        let capture = CompanionHarness(initial: compatibility)
        capture.model.dock()
        #expect(capture.state.isHelpiiCursorDocked)
    }

    @Test func finishWithoutGoodbyeDoesNothing() {
        let harness = CompanionHarness()
        harness.model.goodbyeBubbleFinished()
        #expect(!harness.state.isHelpiiCursorDocked)
    }

    /// Global start `(frame.midX + w/2, frame.maxY − h/2)`.
    @Test func undockStart() {
        let display = CursorDisplay(
            frame: CGRect(x: 100, y: 50, width: 1000, height: 800), notchSize: CGSize(width: 180, height: 32))
        let start = CompanionCursorModel.undockForcedStart(mouse: .zero, display: display)
        #expect(start == CGPoint(x: 690, y: 834))
        #expect(CompanionCursorModel.undockForcedStart(mouse: CGPoint(x: 4, y: 5), display: nil) == CGPoint(x: 4, y: 5))
    }

    /// "`undockForcedStart` is computed, `undockTarget = mouse`, `docked = false`, `flying = true`."
    @Test func undock() {
        let defaults = FakeDefaults()
        defaults.bools[CursorDefaultsKeys.docked] = true
        let harness = CompanionHarness(defaults: defaults)
        harness.changes = 0
        harness.model.undock()
        #expect(harness.state.helpiiCursorUndockForcedStart == CGPoint(x: 810, y: 884))
        #expect(harness.state.helpiiCursorUndockFlightTargetScreenPosition == CGPoint(x: 400, y: 500))
        #expect(!harness.state.isHelpiiCursorDocked)
        #expect(harness.state.isHelpiiCursorFlying)
        #expect(defaults.bools[CursorDefaultsKeys.docked] == false)
        #expect(harness.changes == 1)

        harness.model.undockFlightFinished()
        #expect(!harness.state.isHelpiiCursorFlying)
        #expect(harness.state.helpiiCursorUndockForcedStart == nil)
        #expect(harness.state.helpiiCursorUndockFlightTargetScreenPosition == nil)
    }

    /// "Otherwise just `docked = false`."
    @Test func undockWithoutFlight() {
        let defaults = FakeDefaults()
        defaults.bools[CursorDefaultsKeys.docked] = true
        var compatibility = CompanionCursorState()
        compatibility.isSecureCommerceCompatibilityModeActive = true
        let harness = CompanionHarness(defaults: defaults, initial: compatibility)
        harness.model.undock()
        #expect(!harness.state.isHelpiiCursorDocked)
        #expect(!harness.state.isHelpiiCursorFlying)
        #expect(harness.state.helpiiCursorUndockFlightTargetScreenPosition == nil)
    }

    @Test func undockGuards() {
        let notDocked = CompanionHarness()
        notDocked.model.undock()
        #expect(!notDocked.state.isHelpiiCursorFlying)
    }

    @Test func toggle() {
        let harness = CompanionHarness()
        harness.model.toggleDocked()
        #expect(harness.state.isHelpiiCursorSayingGoodbye)
        harness.model.goodbyeBubbleFinished()
        harness.model.toggleDocked()
        #expect(harness.state.isHelpiiCursorFlying)
    }
}

@Suite("Detach and reattach")
struct DetachTests {
    private let rect = CGRect(x: 100, y: 200, width: 44, height: 44)

    /// "voice idle and not already detached; show overlay if enabled and hidden; cancel transient hide;
    /// `isCursorDetached = true`, `isDetachedCursorHovered = false`; show click panel; start reattach task".
    @Test func detach() {
        let harness = CompanionHarness()
        harness.model.detachedHoverChanged(true)
        harness.model.detach(globalRect: rect)
        #expect(harness.state.isCursorDetached)
        #expect(!harness.state.isDetachedCursorHovered)
        #expect(harness.outputs == [
            .showOverlayForDetach, .cancelTransientHide,
            .showDetachedClickPanel(frame: CGRect(x: 92, y: 192, width: 60, height: 60)),
            .analytics("cursor_detached"),
        ])
        #expect(harness.model.isOverlayVisible)
    }

    @Test func overlayAlreadyVisibleIsNotShownAgain() {
        let harness = CompanionHarness()
        harness.model.isOverlayVisible = true
        harness.model.detach(globalRect: rect)
        #expect(!harness.outputs.contains(.showOverlayForDetach))
    }

    @Test func disabledCursorDoesNotShowTheOverlay() {
        let defaults = FakeDefaults()
        defaults.bools[CursorDefaultsKeys.cursorEnabled] = false
        let harness = CompanionHarness(defaults: defaults)
        harness.model.detach(globalRect: rect)
        #expect(!harness.outputs.contains(.showOverlayForDetach))
        #expect(harness.state.isCursorDetached)
    }

    @Test func guards() {
        var busy = CompanionCursorState()
        busy.voiceState = .processing
        let harness = CompanionHarness(initial: busy)
        harness.model.detach(globalRect: rect)
        #expect(!harness.state.isCursorDetached)
        #expect(harness.outputs.isEmpty)

        let twice = CompanionHarness()
        twice.model.detach(globalRect: rect)
        twice.outputs.removeAll()
        twice.model.detach(globalRect: rect)
        #expect(twice.outputs.isEmpty)
    }

    /// "sleep 3.0 s, then if detached and voice idle, reattach".
    @Test func autoReattach() {
        let harness = CompanionHarness()
        harness.model.detach(globalRect: rect)
        harness.outputs.removeAll()
        harness.scheduler.advance(by: 2.99)
        #expect(harness.state.isCursorDetached)
        harness.scheduler.advance(by: 0.01)
        #expect(!harness.state.isCursorDetached)
        #expect(harness.outputs == [
            .analytics("cursor_detached_auto_reattach"), .hideDetachedClickPanel, .didReattach,
        ])
    }

    @Test func noAutoReattachWhileVoiceIsBusy() {
        let harness = CompanionHarness()
        harness.model.detach(globalRect: rect)
        harness.model.mutate { $0.voiceState = .responding }
        harness.scheduler.advance(by: 5)
        #expect(harness.state.isCursorDetached)
    }

    /// "Reattach: `isCursorDetached = false`, hovered false, cancel task, hide panel."
    @Test func reattach() {
        let harness = CompanionHarness()
        harness.model.detach(globalRect: rect)
        harness.model.detachedHoverChanged(true)
        harness.outputs.removeAll()
        harness.model.reattach()
        #expect(!harness.state.isCursorDetached)
        #expect(!harness.state.isDetachedCursorHovered)
        #expect(harness.outputs == [.hideDetachedClickPanel, .didReattach])
        #expect(harness.scheduler.pendingTaskCount == 0)

        harness.outputs.removeAll()
        harness.model.reattach()
        #expect(harness.outputs.isEmpty)
    }

    /// "starts or stops voice with `lastRecordingStartSource = 1`": idle starts and cancels the reattach.
    @Test func clickWhileIdleStartsRecording() {
        let harness = CompanionHarness()
        harness.model.detach(globalRect: rect)
        harness.outputs.removeAll()
        harness.model.detachedCursorClicked()
        #expect(harness.state.lastRecordingStartSource == .detachedClick)
        #expect(harness.outputs == [.analytics("cursor_detached_click_start"), .startRecordingFromDetachedClick])
        harness.scheduler.advance(by: 5)
        #expect(harness.state.isCursorDetached)
    }

    @Test func clickWhileListeningStopsAndReattaches() {
        let harness = CompanionHarness()
        harness.model.detach(globalRect: rect)
        harness.model.mutate { $0.voiceState = .listening }
        harness.outputs.removeAll()
        harness.model.detachedCursorClicked()
        #expect(harness.outputs == [
            .analytics("cursor_detached_click_stop"), .stopRecording, .hideDetachedClickPanel, .didReattach,
        ])
        #expect(!harness.state.isCursorDetached)
    }

    @Test(arguments: [CompanionVoiceState.processing, .responding])
    func clickWhileBusyReattaches(voice: CompanionVoiceState) {
        let harness = CompanionHarness()
        harness.model.detach(globalRect: rect)
        harness.model.mutate { $0.voiceState = voice }
        harness.outputs.removeAll()
        harness.model.detachedCursorClicked()
        #expect(harness.outputs == [.hideDetachedClickPanel, .didReattach])
    }

    /// The whole loop: shake on the machine, detach on the model, the snapshot back on the machine.
    @Test func endToEnd() {
        var companion = CompanionCursorState()
        companion.isShakeToDetachEnabled = true
        let overlay = Harness(companion: companion)
        let manager = CompanionHarness(initial: companion)
        manager.model.setShakeToDetachEnabled(true)
        manager.model.onStateChange = { overlay.machine.update(companion: $0) }
        overlay.machine.output = { output in
            if case .requestDetach(let rect) = output { manager.model.detach(globalRect: rect) }
        }
        for index in 0..<8 {
            overlay.scheduler.advance(by: 0.02)
            overlay.movePointer(local: CGPoint(x: index % 2 == 0 ? 140 : 100, y: 200))
        }
        #expect(manager.state.isCursorDetached)
        #expect(overlay.companion.isCursorDetached)
        #expect(overlay.performance.isDetachedLookShown)
        #expect(overlay.state.detachedCursorFloatOffset == 4)

        let model = overlay.performance.bodyMotion.model
        overlay.movePointer(local: CGPoint(x: 700, y: 700))
        #expect(overlay.performance.bodyMotion.model == model)
    }
}

@Suite("Overlay windows")
struct OverlayWindowTests {
    private func lifecycle() -> (OverlayWindowLifecycle, ManualCursorScheduler, () -> [OverlayWindowLifecycle.Command]) {
        let scheduler = ManualCursorScheduler()
        let lifecycle = OverlayWindowLifecycle(scheduler: scheduler)
        var commands: [OverlayWindowLifecycle.Command] = []
        lifecycle.output = { commands.append($0) }
        return (lifecycle, scheduler, { commands })
    }

    @Test func configuration() {
        #expect(OverlayWindowConfiguration.level == 1000)
        #expect(OverlayWindowConfiguration.styleMaskRawValue == 0x80)
        #expect(OverlayWindowConfiguration.backingStoreRawValue == 2)
        #expect(OverlayWindowConfiguration.collectionBehaviorRawValue == 0x109)
        #expect(OverlayWindowConfiguration.ignoresMouseEvents)
        #expect(!OverlayWindowConfiguration.isOpaque)
        #expect(!OverlayWindowConfiguration.hasShadow)
        #expect(!OverlayWindowConfiguration.hidesOnDeactivate)
        #expect(!OverlayWindowConfiguration.isReleasedWhenClosed)
        #expect(!OverlayWindowConfiguration.canBecomeKey)
        #expect(!OverlayWindowConfiguration.canBecomeMain)
        #expect(OverlayWindowConfiguration.isFloatingPanel)
    }

    /// "same style mask, 60×60 content rect, `level` 1000, `ignoresMouseEvents = false`". "centred on the supplied rect's
    /// centre".
    @Test func clickPanel() {
        #expect(DetachedCursorClickPanelConfiguration.level == 1000)
        #expect(!DetachedCursorClickPanelConfiguration.ignoresMouseEvents)
        #expect(DetachedCursorClickPanelConfiguration.trackingAreaOptionsRawValue == 0x281)
        #expect(
            DetachedCursorClickPanelConfiguration.frame(around: CGRect(x: 100, y: 200, width: 44, height: 44))
                == CGRect(x: 92, y: 192, width: 60, height: 60))
    }

    /// "`isFirst = !hasShownOverlayBefore`, set `hasShownOverlayBefore = true`, then `createWindows`."
    @Test func firstShow() {
        let (lifecycle, _, commands) = lifecycle()
        lifecycle.show()
        lifecycle.show()
        #expect(commands() == [
            .createWindows(isFirstAppearance: true, orderFront: true),
            .createWindows(isFirstAppearance: false, orderFront: true),
        ])
    }

    /// "if `isSecureCommerceCompatibilityModeActive || isSystemCaptureCompatibilityModeActive` it tears down instead."
    @Test func compatibilitySuppresses() {
        let (lifecycle, _, commands) = lifecycle()
        lifecycle.isCompatibilityModeActive = true
        lifecycle.show()
        lifecycle.refresh()
        #expect(commands() == [.hideWindows, .hideWindows])
        #expect(!lifecycle.hasShownOverlayBefore)
    }

    @Test func refreshIsNeverFirst() {
        let (lifecycle, _, commands) = lifecycle()
        lifecycle.refresh()
        #expect(commands() == [.createWindows(isFirstAppearance: false, orderFront: true)])
    }

    /// Detaching marks the overlay as shown first, so no first appearance runs.
    @Test func showForDetachIsNotFirst() {
        let (lifecycle, _, commands) = lifecycle()
        lifecycle.showForDetach()
        #expect(commands() == [.createWindows(isFirstAppearance: false, orderFront: true)])
    }

    /// "sets `isRebuildingOverlayForDisplayChange = true`, recreates with `isFirstAppearance = false`, then after 1.5 s
    /// clears the flag."
    @Test func displayChange() {
        let (lifecycle, scheduler, commands) = lifecycle()
        lifecycle.displayParametersChanged()
        #expect(lifecycle.isRebuildingOverlayForDisplayChange)
        #expect(commands() == [.log("display_rebuild"), .createWindows(isFirstAppearance: false, orderFront: true)])
        scheduler.advance(by: 1.49)
        #expect(lifecycle.isRebuildingOverlayForDisplayChange)
        scheduler.advance(by: 0.01)
        #expect(!lifecycle.isRebuildingOverlayForDisplayChange)
    }

    /// "cancels the pending reset".
    @Test func anotherDisplayChangeExtendsTheFlag() {
        let (lifecycle, scheduler, _) = lifecycle()
        lifecycle.displayParametersChanged()
        scheduler.advance(by: 1)
        lifecycle.displayParametersChanged()
        scheduler.advance(by: 1)
        #expect(lifecycle.isRebuildingOverlayForDisplayChange)
        scheduler.advance(by: 0.5)
        #expect(!lifecycle.isRebuildingOverlayForDisplayChange)
    }

    /// "In compatibility mode it logs `overlay_hide:display_rebuild_suppressed` and hides."
    @Test func displayChangeInCompatibilityMode() {
        let (lifecycle, _, commands) = lifecycle()
        lifecycle.isCompatibilityModeActive = true
        lifecycle.displayParametersChanged()
        #expect(commands() == [.log("overlay_hide:display_rebuild_suppressed"), .hideWindows])
        #expect(!lifecycle.isRebuildingOverlayForDisplayChange)
    }

    /// "`orderOut` while the yield set is non-empty, otherwise `orderFrontRegardless`." New windows wait too.
    @Test func windowPickerYield() {
        let (lifecycle, _, commands) = lifecycle()
        lifecycle.setYieldingToWindowPicker(true)
        lifecycle.show()
        lifecycle.setYieldingToWindowPicker(false)
        #expect(commands() == [
            .orderOutWindows, .createWindows(isFirstAppearance: true, orderFront: false), .orderFrontWindows,
        ])
    }

    @Test func fadeOutClearsPositions() {
        let (lifecycle, _, commands) = lifecycle()
        lifecycle.setRenderedPosition(.zero, forScreen: CGRect(x: 0, y: 0, width: 10, height: 10))
        lifecycle.fadeOut(duration: 0.4)
        #expect(commands() == [.fadeOutWindows(duration: 0.4)])
        #expect(lifecycle.renderedPosition(mouse: .zero) == nil)
    }

    /// "Read returns the entry for the screen containing the mouse, otherwise any first value."
    @Test func renderedPositions() {
        let (lifecycle, _, _) = lifecycle()
        let left = CGRect(x: 0, y: 0, width: 100, height: 100)
        let right = CGRect(x: 100, y: 0, width: 100, height: 100)
        lifecycle.setRenderedPosition(CGPoint(x: 1, y: 1), forScreen: left)
        lifecycle.setRenderedPosition(CGPoint(x: 2, y: 2), forScreen: right)
        #expect(lifecycle.renderedPosition(mouse: CGPoint(x: 50, y: 50)) == CGPoint(x: 1, y: 1))
        #expect(lifecycle.renderedPosition(mouse: CGPoint(x: 150, y: 50)) == CGPoint(x: 2, y: 2))
        #expect(lifecycle.renderedPosition(mouse: CGPoint(x: 500, y: 500)) != nil)
        lifecycle.setRenderedPosition(nil, forScreen: right)
        #expect(lifecycle.renderedPosition(mouse: CGPoint(x: 150, y: 50)) == CGPoint(x: 1, y: 1))
        lifecycle.hide()
        #expect(lifecycle.renderedPosition(mouse: CGPoint(x: 50, y: 50)) == nil)
    }
}
