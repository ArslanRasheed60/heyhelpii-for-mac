import Foundation
import Testing
@testable import ShortcutsKit

struct RecorderModeTests {
    @Test func modesMatchTheContractAndSlotsPickTheirCapture() {
        #expect(HotkeyRecordingMode.idle.rawValue == 0)
        #expect(HotkeyRecordingMode(slot: .voiceHold).rawValue == 1)
        #expect(HotkeyRecordingMode(slot: .textTrigger).rawValue == 2)
        #expect(HotkeyRecordingMode(slot: .dictationHold).rawValue == 3)
        #expect(HotkeyRecordingMode(slot: .handsFreeDictation).rawValue == 4)
    }

    @Test func anIdleRecorderConsumesNothing() {
        var machine = HotkeyRecorderMachine()
        let consumed1 = machine.handleFlagsChanged(.control, now: 0)
        #expect(!consumed1)
        let consumed2 = machine.handleKeyDown(now: 0)
        #expect(!consumed2)
        #expect(!machine.handleKeyUp())
        #expect(machine.capturedVoiceHoldShortcut == nil)
    }

    @Test func startSetsTheModeResetsStateAndArmsSevenSeconds() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 10)
        machine.handleFlagsChanged(.control, now: 11)
        machine.start(.textTrigger, now: 20)
        #expect(machine.mode == .textTrigger)
        #expect(machine.capturedVoiceHoldShortcut == nil)
        #expect(machine.timeoutDeadline == 27)
    }

    @Test func cancelReturnsToIdleAndClearsEverything() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleFlagsChanged(.control, now: 1)
        machine.handleKeyDown(now: 1)
        machine.cancel()
        #expect(machine == HotkeyRecorderMachine())
    }
}

struct RecorderTimeoutTests {
    @Test func timeoutCancelsWhenNothingWasCaptured() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.advance(to: 6.99)
        #expect(machine.isRecording)
        machine.advance(to: 7)
        #expect(!machine.isRecording)
    }

    @Test func aModifierChangeRearmsTheTimeout() {
        var machine = HotkeyRecorderMachine()
        machine.start(.dictationHold, now: 0)
        machine.handleFlagsChanged(.control, now: 5)
        #expect(machine.timeoutDeadline == 12)
    }

    @Test func aLivePreviewCountsAsCapturedSoTheTimeoutDoesNotCancel() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleFlagsChanged(.control, now: 1)
        machine.advance(to: 8)
        #expect(machine.isRecording)
        #expect(machine.capturedVoiceHoldShortcut == shortcut(.control))
        #expect(machine.timeoutDeadline == nil)
    }

    @Test func aPreviewClearedBackToNothingLetsTheTimeoutCancel() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleFlagsChanged(.control, now: 1)
        machine.handleKeyDown(now: 1.5)
        machine.handleFlagsChanged([], now: 2)
        #expect(machine.capturedVoiceHoldShortcut == nil)
        machine.advance(to: 8.5)
        #expect(!machine.isRecording)
    }
}

struct RecorderHoldCaptureTests {
    @Test func theMaskIsTheUnionDuringThePressAndLocksOnFullRelease() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        let consumed3 = machine.handleFlagsChanged(.control, now: 0.1)
        #expect(consumed3)
        #expect(machine.capturedVoiceHoldShortcut == shortcut(.control))
        let consumed4 = machine.handleFlagsChanged([.control, .option], now: 0.2)
        #expect(consumed4)
        #expect(machine.capturedVoiceHoldShortcut == shortcut([.control, .option]))
        // Letting go one at a time keeps the widest set.
        machine.handleFlagsChanged(.option, now: 0.3)
        machine.handleFlagsChanged([], now: 0.4)
        #expect(machine.capturedVoiceHoldShortcut == shortcut([.control, .option]))
        #expect(machine.isCaptureLocked)
        #expect(machine.timeoutDeadline == nil)
        #expect(machine.isRecording)
    }

    @Test func onceLockedFurtherEventsAreConsumedAndIgnored() {
        var machine = HotkeyRecorderMachine()
        machine.start(.dictationHold, now: 0)
        machine.handleFlagsChanged(.function, now: 0.1)
        machine.handleFlagsChanged([], now: 0.2)
        let consumed5 = machine.handleFlagsChanged(.command, now: 0.3)
        #expect(consumed5)
        let consumed6 = machine.handleKeyDown(now: 0.3)
        #expect(consumed6)
        #expect(machine.capturedVoiceHoldShortcut == shortcut(.function))
        #expect(machine.holdCaptureHint == nil)
    }

    @Test func aReleaseWithNothingPressedDoesNotLock() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleFlagsChanged([], now: 1)
        #expect(!machine.isCaptureLocked)
        #expect(machine.capturedVoiceHoldShortcut == nil)
    }

    @Test func aKeyDuringThePressAddsTheHintAndDiscardsThePress() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleFlagsChanged(.control, now: 1)
        let consumed7 = machine.handleKeyDown(now: 2)
        #expect(consumed7)
        #expect(machine.holdCaptureHint == "Shortcuts take only ⌃ ⌥ ⌘ ⇧ and fn, no letters. Press and hold your keys, then release.")
        #expect(machine.timeoutDeadline == 9)
        machine.handleFlagsChanged([], now: 3)
        #expect(!machine.isCaptureLocked)
        #expect(machine.capturedVoiceHoldShortcut == nil)
        // The next clean press still works, and locking clears the hint.
        machine.handleFlagsChanged(.command, now: 4)
        machine.handleFlagsChanged([], now: 5)
        #expect(machine.capturedVoiceHoldShortcut == shortcut(.command))
        #expect(machine.holdCaptureHint == nil)
    }

    @Test func aKeyWithNoModifiersOnlySetsTheHint() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleKeyDown(now: 1)
        #expect(machine.holdCaptureHint != nil)
        machine.handleFlagsChanged(.command, now: 2)
        machine.handleFlagsChanged([], now: 3)
        #expect(machine.capturedVoiceHoldShortcut == shortcut(.command))
    }

    @Test func keyUpAndMouseAreConsumedWithNoEffect() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleFlagsChanged(.control, now: 1)
        let before = machine
        #expect(machine.handleKeyUp())
        machine.handleMouseDown()
        #expect(machine == before)
    }

    @Test func onlyTheFiveModifiersCount() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleFlagsChanged([.capsLock], now: 1)
        #expect(machine.capturedVoiceHoldShortcut == nil)
        machine.handleFlagsChanged([.capsLock, .shift], now: 2)
        #expect(machine.capturedVoiceHoldShortcut == shortcut(.shift))
    }
}

struct RecorderTapCaptureTests {
    private func recording(_ slot: HelpiiShortcutSlot = .textTrigger) -> HotkeyRecorderMachine {
        var machine = HotkeyRecorderMachine()
        machine.start(slot, now: 0)
        return machine
    }

    @Test func oneQuickTapSettlesAfterHalfASecondIntoAPressToFireCombo() {
        var machine = recording()
        machine.handleFlagsChanged(.control, now: 1)
        #expect(machine.capturedTextTriggerShortcut == shortcut(.control))
        machine.handleFlagsChanged([], now: 1.1)
        // The preview after the first tap is shown as a double tap.
        #expect(machine.capturedTextTriggerShortcut == shortcut(.control, .doubleTapModifier))
        #expect(!machine.isCaptureLocked)

        machine.advance(to: 1.59)
        #expect(!machine.isCaptureLocked)
        machine.advance(to: 1.6)
        #expect(machine.isCaptureLocked)
        #expect(machine.capturedTextTriggerShortcut == shortcut(.control))
        #expect(machine.timeoutDeadline == nil)
    }

    @Test func twoQuickTapsGiveADoubleTap() {
        var machine = recording(.handsFreeDictation)
        machine.handleFlagsChanged([.function, .control], now: 1)
        machine.handleFlagsChanged([], now: 1.1)
        machine.handleFlagsChanged([.function, .control], now: 1.3)
        machine.handleFlagsChanged([], now: 1.4)
        #expect(machine.isCaptureLocked)
        #expect(machine.capturedTextTriggerShortcut == shortcut([.function, .control], .doubleTapModifier))
        #expect(machine.nextDeadline == nil)
    }

    @Test func oneLongPressGivesAHoldCombo() {
        var machine = recording()
        machine.handleFlagsChanged(.command, now: 1)
        machine.handleFlagsChanged([], now: 1.41)
        #expect(machine.isCaptureLocked)
        #expect(machine.capturedTextTriggerShortcut == shortcut(.command))
    }

    @Test func aHoldOfExactlyTheLimitIsStillATap() {
        var machine = recording()
        machine.handleFlagsChanged(.command, now: 0.5)
        machine.handleFlagsChanged([], now: 0.9)
        #expect(!machine.isCaptureLocked)
        #expect(machine.capturedTextTriggerShortcut == shortcut(.command, .doubleTapModifier))
    }

    @Test func theDoubleTapGapIsMeasuredFromFirstReleaseToSecondPress() {
        var inside = recording()
        inside.handleFlagsChanged(.control, now: 1)
        inside.handleFlagsChanged([], now: 1.125)
        inside.handleFlagsChanged(.control, now: 1.625)
        inside.handleFlagsChanged([], now: 1.75)
        #expect(inside.capturedTextTriggerShortcut == shortcut(.control, .doubleTapModifier))
        #expect(inside.isCaptureLocked)

        // The press arrives after the settle time without releasing before it: the settle sees a press and passes.
        var outside = recording()
        outside.handleFlagsChanged(.control, now: 1)
        outside.handleFlagsChanged([], now: 1.1)
        outside.handleFlagsChanged(.control, now: 1.61)
        outside.advance(to: 1.62)
        outside.handleFlagsChanged([], now: 1.7)
        #expect(!outside.isCaptureLocked)
        #expect(outside.capturedTextTriggerShortcut == shortcut(.control, .doubleTapModifier))
    }

    @Test func theSettleWaitsWhileASecondPressIsInProgress() {
        var machine = recording()
        machine.handleFlagsChanged(.control, now: 1)
        machine.handleFlagsChanged([], now: 1.1)
        machine.handleFlagsChanged(.control, now: 1.5)
        machine.advance(to: 1.6)
        #expect(!machine.isCaptureLocked)
        // It is still a double tap when the second press ends quickly.
        machine.handleFlagsChanged([], now: 1.65)
        #expect(machine.isCaptureLocked)
        #expect(machine.capturedTextTriggerShortcut == shortcut(.control, .doubleTapModifier))
    }

    @Test func goingBeyondThePendingMaskClearsItAndCancelsTheSettle() {
        var machine = recording()
        machine.handleFlagsChanged(.control, now: 1)
        machine.handleFlagsChanged([], now: 1.1)
        machine.handleFlagsChanged([.control, .option], now: 1.2)
        machine.advance(to: 1.7)
        #expect(!machine.isCaptureLocked)
        machine.handleFlagsChanged([], now: 1.3)
        // A first tap of the wider mask, not a double tap of Control.
        #expect(!machine.isCaptureLocked)
        #expect(machine.capturedTextTriggerShortcut == shortcut([.control, .option], .doubleTapModifier))
    }

    @Test func aSecondPressWithinThePendingMaskDoesNotClearIt() {
        var machine = recording()
        machine.handleFlagsChanged([.control, .option], now: 1)
        machine.handleFlagsChanged([], now: 1.1)
        machine.handleFlagsChanged(.control, now: 1.2)
        machine.handleFlagsChanged([], now: 1.3)
        // The masks differ, so it restarts as a new pending tap of Control and settles there.
        #expect(!machine.isCaptureLocked)
        machine.advance(to: 1.8)
        #expect(machine.capturedTextTriggerShortcut == shortcut(.control))
        #expect(machine.isCaptureLocked)
    }

    @Test func aKeyDownClearsThePendingTapSoItNeverSettles() {
        var machine = recording()
        machine.handleFlagsChanged(.control, now: 1)
        machine.handleFlagsChanged([], now: 1.1)
        let consumed8 = machine.handleKeyDown(now: 1.2)
        #expect(consumed8)
        machine.advance(to: 1.6)
        #expect(!machine.isCaptureLocked)
        #expect(machine.holdCaptureHint == nil)
        // The next tap is a first tap again.
        machine.handleFlagsChanged(.control, now: 1.7)
        machine.handleFlagsChanged([], now: 1.8)
        #expect(!machine.isCaptureLocked)
    }

    @Test func aReleaseWithNoPressDoesNothing() {
        var machine = recording()
        let before = machine
        machine.handleFlagsChanged([], now: 1)
        #expect(machine == before)
    }

    @Test func aPressRearmsTheTimeoutAndSoDoesAFirstTapRelease() {
        var machine = recording()
        machine.handleFlagsChanged(.control, now: 1)
        #expect(machine.timeoutDeadline == 8)
        machine.handleFlagsChanged([], now: 1.2)
        #expect(machine.timeoutDeadline == 8.2)
    }

    @Test func capturedFollowsTheSlotsCapture() {
        var machine = recording(.handsFreeDictation)
        machine.handleFlagsChanged(.command, now: 1)
        #expect(machine.capturedShortcut(for: .handsFreeDictation) == shortcut(.command))
        #expect(machine.capturedShortcut(for: .textTrigger) == shortcut(.command))
        #expect(machine.capturedShortcut(for: .voiceHold) == nil)
        #expect(machine.isRecording(.handsFreeDictation))
        #expect(!machine.isRecording(.textTrigger))
    }
}

@MainActor
struct HelpiiHotkeyRecorderHostTests {
    private func make() -> (HelpiiHotkeyRecorder, TestClock, ManualTimers) {
        let clock = TestClock(0)
        let timers = ManualTimers()
        return (HelpiiHotkeyRecorder(clock: { clock.now }, timers: timers), clock, timers)
    }

    @Test func startSchedulesTheTimeoutAndFiringItCancels() throws {
        let (recorder, clock, timers) = make()
        recorder.start(.voiceHold)
        #expect(timers.live.map(\.delay) == [7.0])
        clock.now = 7
        timers.fireLive()
        #expect(!recorder.isRecording)
        #expect(timers.live.isEmpty)
    }

    @Test func eachMachineUpdateReplacesTheTimer() {
        let (recorder, clock, timers) = make()
        recorder.start(.voiceHold)
        clock.now = 2
        recorder.update { $0.handleFlagsChanged(.control, now: clock.now) }
        #expect(timers.live.map(\.delay) == [7.0])
        #expect(timers.handles.count == 2)
    }

    @Test func theLoneTapSettleIsTheNextTimerAndFiringItLocks() {
        let (recorder, clock, timers) = make()
        recorder.start(.textTrigger)
        clock.now = 1
        recorder.update { $0.handleFlagsChanged(.control, now: clock.now) }
        clock.now = 1.1
        recorder.update { $0.handleFlagsChanged([], now: clock.now) }
        #expect(timers.live.count == 1)
        #expect(abs((timers.live.first?.delay ?? 0) - 0.5) < 1e-9)

        clock.now = 1.6
        timers.fireLive()
        #expect(recorder.machine.isCaptureLocked)
        #expect(recorder.machine.capturedTextTriggerShortcut == shortcut(.control))
        #expect(timers.live.isEmpty)
    }

    @Test func cancelStopsTheTimer() {
        let (recorder, _, timers) = make()
        recorder.start(.voiceHold)
        recorder.cancel()
        #expect(timers.live.isEmpty)
        #expect(!recorder.isRecording)
    }
}
