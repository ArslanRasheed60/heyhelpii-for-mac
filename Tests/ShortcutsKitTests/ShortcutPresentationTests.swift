import Foundation
import Testing
@testable import ShortcutsKit

struct KeyCapChipLayoutTests {
    private typealias Chip = KeyCapChipLayout.Chip

    @Test func underFourChipsUsesTheWideVariantWithLowercasedNames() {
        let layout = KeyCapChipLayout(shortcut: HotkeyDefaults.voiceHold)
        #expect(layout.usesWideVariant)
        #expect(layout.chips == [Chip(symbol: "⌃", name: "control"), Chip(symbol: "⌥", name: "option")])
        #expect(layout.accessibilityLabel == "Control + Option")
    }

    @Test func aDoubleTapRendersThePairAndSaysPressedTwice() {
        let layout = KeyCapChipLayout(shortcut: HotkeyDefaults.textTrigger)
        #expect(layout.chips == [Chip(symbol: "⌃", name: "control"), Chip(symbol: "⌃", name: "control")])
        #expect(layout.usesWideVariant)
        #expect(layout.accessibilityLabel == "Control, pressed twice")
    }

    @Test func fourOrMoreChipsDropNames() {
        let layout = KeyCapChipLayout(shortcut: HotkeyDefaults.handsFreeDictation)
        #expect(!layout.usesWideVariant)
        #expect(layout.chips == [
            Chip(symbol: "⌃", name: nil), Chip(symbol: "fn", name: nil),
            Chip(symbol: "⌃", name: nil), Chip(symbol: "fn", name: nil),
        ])
        #expect(layout.accessibilityLabel == "Control + Fn, pressed twice")
    }

    @Test func fnHasNoSecondLabelBecauseItsSymbolAlreadySaysIt() {
        let layout = KeyCapChipLayout(shortcut: shortcut(.function))
        #expect(layout.usesWideVariant)
        #expect(layout.chips == [Chip(symbol: "fn", name: nil)])
    }

    @Test func aKeyCodeAddsAChipAndCountsTowardTheLimit() {
        let three = KeyCapChipLayout(shortcut: shortcut([.command, .shift], keyCode: 49))
        #expect(three.usesWideVariant)
        #expect(three.chips.last == Chip(symbol: "Space", name: nil))

        let four = KeyCapChipLayout(shortcut: shortcut([.command, .shift, .option], keyCode: 49))
        #expect(!four.usesWideVariant)
        #expect(four.chips.count == 4)
    }

    @Test func pairRenderingCanBeTurnedOff() {
        let layout = KeyCapChipLayout(shortcut: HotkeyDefaults.textTrigger, rendersDoubleTapAsPair: false)
        #expect(layout.chips.count == 1)
        #expect(layout.accessibilityLabel == "Control")
    }
}

struct ShortcutSettingsCopyTests {
    private let copy = ShortcutSettingsCopy()

    @Test func groupsAndRowsMatchTheContract() {
        #expect(copy.groups.map(\.title) == ["Talk to HeyHelpii", "Dictation"])
        #expect(copy.groups.map(\.slots) == [[.voiceHold, .textTrigger], [.dictationHold, .handsFreeDictation]])
        #expect(copy.subtitle(for: .voiceHold) == "Hold to talk to HeyHelpii. Release to send.")
        #expect(copy.subtitle(for: .textTrigger) == "Press to write to HeyHelpii rather than speak.")
        #expect(copy.subtitle(for: .dictationHold) == "Hold and talk. Let go to type your words at the cursor.")
        #expect(copy.subtitle(for: .handsFreeDictation) == "Dictate hands-free. One press starts, the next one stops.")
        #expect(copy.resetToDefaults == "Reset to defaults")
        #expect(copy.change == "Change")
        #expect(copy.save == "Save")
        #expect(copy.cancel == "Cancel")
        #expect(copy.pressYourKeys == "Press your keys…")
        #expect(copy.conflict(with: .textTrigger) == "Already used by Text mode. Pick a different combo.")
    }

    @Test func productNameOnlyChangesTheBrandedStrings() {
        let renamed = ShortcutSettingsCopy(productName: "Helpii")
        #expect(renamed.groups[0].title == "Talk to Helpii")
        #expect(renamed.subtitle(for: .voiceHold) == "Hold to talk to Helpii. Release to send.")
        #expect(renamed.subtitle(for: .dictationHold) == copy.subtitle(for: .dictationHold))
    }

    @Test func buttonTitlesAndAppearance() {
        #expect(ShortcutRowAction.change.title(copy) == "Change")
        #expect(ShortcutRowAction.save.title(copy) == "Save")
        #expect(ShortcutRowAction.cancel.title(copy) == "Cancel")
        #expect(ShortcutRowAction.save.usesPrimaryAppearance)
        #expect(!ShortcutRowAction.change.usesPrimaryAppearance)
        #expect(!ShortcutRowAction.cancel.usesPrimaryAppearance)
    }
}

struct ShortcutRowPresentationTests {
    private let configuration = HotkeyConfigurationState.defaults

    @Test func idleShowsTheStoredShortcut() {
        let row = ShortcutRowPresentation(slot: .textTrigger, configuration: configuration, recorder: HotkeyRecorderMachine(), conflictingSlot: nil)
        #expect(!row.isRecording)
        #expect(row.shownShortcut == HotkeyDefaults.textTrigger)
        #expect(!row.showsPressYourKeys)
        #expect(!row.showsSave)
        #expect(row.conflictMessage == nil)
        #expect(row.hint == nil)
    }

    @Test func recordingWithNothingCapturedPrompts() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        let row = ShortcutRowPresentation(slot: .voiceHold, configuration: configuration, recorder: machine, conflictingSlot: nil)
        #expect(row.isRecording)
        #expect(row.shownShortcut == nil)
        #expect(row.showsPressYourKeys)
        #expect(!row.showsSave)
    }

    @Test func recordingWithACaptureOffersSave() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleFlagsChanged(.command, now: 1)
        let row = ShortcutRowPresentation(slot: .voiceHold, configuration: configuration, recorder: machine, conflictingSlot: nil)
        #expect(row.shownShortcut == shortcut(.command))
        #expect(!row.showsPressYourKeys)
        #expect(row.showsSave)
    }

    @Test func aRecordingElsewhereDoesNotChangeThisRow() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleKeyDown(now: 1)
        let row = ShortcutRowPresentation(slot: .textTrigger, configuration: configuration, recorder: machine, conflictingSlot: nil)
        #expect(!row.isRecording)
        #expect(row.shownShortcut == HotkeyDefaults.textTrigger)
        #expect(row.hint == nil)
    }

    @Test func theHintAndConflictAppear() {
        var machine = HotkeyRecorderMachine()
        machine.start(.voiceHold, now: 0)
        machine.handleKeyDown(now: 1)
        let row = ShortcutRowPresentation(slot: .voiceHold, configuration: configuration, recorder: machine, conflictingSlot: .textTrigger)
        #expect(row.hint == HotkeyRecorderMachine.holdCaptureHintText)
        #expect(row.conflictMessage == "Already used by Text mode. Pick a different combo.")
    }
}

@MainActor
struct ShortcutRowControllerTests {
    private func make(_ slot: HelpiiShortcutSlot) -> (ShortcutRowController, HelpiiHotkeyConfiguration, HelpiiHotkeyRecorder, TestClock) {
        let clock = TestClock(0)
        let configuration = HelpiiHotkeyConfiguration(store: InMemoryHotkeyStore())
        let recorder = HelpiiHotkeyRecorder(clock: { clock.now }, timers: ManualTimers())
        return (ShortcutRowController(slot: slot, configuration: configuration, recorder: recorder), configuration, recorder, clock)
    }

    private func capture(_ recorder: HelpiiHotkeyRecorder, _ mask: ModifierMask, clock: TestClock) {
        clock.now += 0.1
        recorder.update { $0.handleFlagsChanged(mask, now: clock.now) }
        clock.now += 0.1
        recorder.update { $0.handleFlagsChanged([], now: clock.now) }
    }

    @Test func changeStartsThisSlotsRecording() {
        let (controller, _, recorder, _) = make(.handsFreeDictation)
        controller.change()
        #expect(recorder.machine.mode == .handsFreeDictation)
    }

    @Test func aSuccessfulSaveStoresAndEndsRecording() {
        let (controller, configuration, recorder, clock) = make(.voiceHold)
        controller.change()
        capture(recorder, [.command, .option], clock: clock)
        controller.save()
        #expect(configuration.voiceHoldShortcut == shortcut([.command, .option]))
        #expect(!recorder.isRecording)
        #expect(controller.conflictingSlot == nil)
    }

    @Test func aConflictKeepsRecordingAndNamesTheOtherSlot() {
        let (controller, configuration, recorder, clock) = make(.voiceHold)
        controller.change()
        capture(recorder, .control, clock: clock)
        controller.save()
        #expect(configuration.voiceHoldShortcut == HotkeyDefaults.voiceHold)
        #expect(controller.conflictingSlot == .textTrigger)
        #expect(recorder.isRecording)
        #expect(controller.presentation().conflictMessage == "Already used by Text mode. Pick a different combo.")
    }

    @Test func cancelAndChangeBothClearTheConflict() {
        let (controller, _, recorder, clock) = make(.voiceHold)
        controller.change()
        capture(recorder, .control, clock: clock)
        controller.save()
        controller.cancel()
        #expect(controller.conflictingSlot == nil)
        #expect(!recorder.isRecording)

        controller.change()
        capture(recorder, .control, clock: clock)
        controller.save()
        #expect(controller.conflictingSlot == .textTrigger)
        controller.change()
        #expect(controller.conflictingSlot == nil)
    }

    @Test func saveWithNothingCapturedDoesNothing() {
        let (controller, configuration, _, _) = make(.voiceHold)
        controller.save()
        #expect(configuration.state == .defaults)
    }

    @Test func aTapSlotSavesTheDoubleTapItCaptured() {
        let (controller, configuration, recorder, clock) = make(.textTrigger)
        controller.change()
        capture(recorder, .command, clock: clock)
        capture(recorder, .command, clock: clock)
        controller.save()
        #expect(configuration.textTriggerShortcut == shortcut(.command, .doubleTapModifier))
    }

    @Test func pageActionsCancelRecording() {
        let (controller, configuration, recorder, clock) = make(.voiceHold)
        controller.change()
        capture(recorder, [.command, .option], clock: clock)
        controller.save()
        controller.change()

        ShortcutSettingsActions.resetToDefaults(configuration: configuration, recorder: recorder)
        #expect(!recorder.isRecording)
        #expect(configuration.state == .defaults)

        controller.change()
        ShortcutSettingsActions.pageDisappeared(recorder: recorder)
        #expect(!recorder.isRecording)
    }
}

@Suite struct IdleHintTextTests {
    @Test func theDefaultsReadNaturally() {
        #expect(ShortcutHint.idleHintText(voice: HotkeyDefaults.voiceHold, text: HotkeyDefaults.textTrigger)
            == "hold control + option to talk, or double-tap control to type instead.")
    }

    @Test func aHeldTextShortcutIsPressed() {
        let text = VoiceHoldShortcut(modifierMask: [.command, .shift])
        let hint = ShortcutHint.idleHintText(voice: HotkeyDefaults.voiceHold, text: text)
        #expect(hint.hasSuffix("or press \(text.displayString.lowercased()) to type instead."))
    }
}
