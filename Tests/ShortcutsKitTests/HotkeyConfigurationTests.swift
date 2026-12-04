import Combine
import Foundation
import Testing
@testable import ShortcutsKit

struct ShortcutTypeTests {
    @Test func slotOrderNamesAndKeysMatchTheContract() {
        #expect(HelpiiShortcutSlot.allCases.map(\.rawValue) == [0, 1, 2, 3])
        #expect(HelpiiShortcutSlot.allCases.map(\.title) == ["Push to talk", "Text mode", "Dictate", "Hands-free dictation"])
        #expect(HelpiiShortcutSlot.allCases.map(\.defaultsKey) == [
            "helpii.hotkeys.voiceHold.v1",
            "helpii.hotkeys.textTrigger.v1",
            "helpii.hotkeys.dictationHold.v1",
            "helpii.hotkeys.handsFreeDictation.v1",
        ])
        #expect(HelpiiShortcutSlot.allCases.map(\.settingName) == ["voice_shortcut", "text_shortcut", "dictation_shortcut", "hands_free_shortcut"])
    }

    @Test func modifierTableMatchesTheContract() {
        #expect(HelpiiHotkeyModifier.allCases.map(\.rawValue) == ["control", "option", "command", "shift", "function"])
        #expect(HelpiiHotkeyModifier.allCases.map(\.flag.rawValue) == [0x40000, 0x80000, 0x100000, 0x20000, 0x800000])
        #expect(HelpiiHotkeyModifier.allCases.map(\.displayName) == ["Control", "Option", "Command", "Shift", "Fn"])
        #expect(HelpiiHotkeyModifier.allCases.map(\.symbol) == ["⌃", "⌥", "⌘", "⇧", "fn"])
    }

    @Test func defaultsTableIsExact() {
        #expect(HotkeyDefaults.voiceHold == shortcut([.control, .option]))
        #expect(HotkeyDefaults.voiceHold.modifierMaskRawValue == 0xC0000)
        #expect(HotkeyDefaults.textTrigger == shortcut(.control, .doubleTapModifier))
        #expect(HotkeyDefaults.textTrigger.modifierMaskRawValue == 0x40000)
        #expect(HotkeyDefaults.dictationHold == shortcut([.function, .control]))
        #expect(HotkeyDefaults.dictationHold.modifierMaskRawValue == 0x840000)
        #expect(HotkeyDefaults.handsFreeDictation == shortcut([.function, .control], .doubleTapModifier))
        #expect(HotkeyDefaults.dictationFallbackCandidates == [shortcut([.function, .shift]), shortcut(.function)])
        #expect(HelpiiShortcutSlot.allCases.allSatisfy { $0.defaultShortcut.keyCode == nil })
    }

    @Test func flagMasksAreExact() {
        #expect(ModifierMask.deviceIndependentWithoutCapsLock.rawValue == 0xffff0000 - 0x10000)
        #expect(ModifierMask.managed.rawValue == 0x40000 | 0x80000 | 0x100000 | 0x20000 | 0x800000)
    }

    @Test func displayStringsJoinNamesInModifierOrder() {
        #expect(HotkeyDefaults.voiceHold.displayString == "Control + Option")
        #expect(HotkeyDefaults.textTrigger.displayString == "Control")
        #expect(HotkeyDefaults.dictationHold.displayString == "Control + Fn")
        #expect(shortcut([.shift, .command, .option]).displayString == "Option + Command + Shift")
        #expect(shortcut(.command, keyCode: 0x31).displayString == "Command + Space")
    }

    @Test func keyNamesMatchTheTable() {
        let expected: [UInt16: String] = [
            0x31: "Space", 0x24: "Return", 0x30: "Tab", 0x35: "Escape", 0x33: "Delete", 0x75: "Forward Delete",
            0x7b: "←", 0x7c: "→", 0x7d: "↓", 0x7e: "↑",
            0x7a: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6",
            0x62: "F7", 0x64: "F8", 0x65: "F9", 0x6d: "F10", 0x67: "F11", 0x6f: "F12",
            0x00: "A", 0x06: "Z", 0x1d: "0", 0x19: "9", 200: "Key #200",
        ]
        for (code, name) in expected {
            #expect(HotkeyKeyNames.name(forKeyCode: code) == name)
        }
    }
}

struct VoiceHoldShortcutCodingTests {
    private func decode(_ json: String) throws -> VoiceHoldShortcut {
        try JSONDecoder().decode(VoiceHoldShortcut.self, from: Data(json.utf8))
    }

    @Test func missingTriggerKindMeansHoldAndKeyCodeIsOptional() throws {
        #expect(try decode(#"{"modifierMaskRawValue":786432}"#) == shortcut([.control, .option]))
    }

    @Test func allThreeKeysDecode() throws {
        #expect(try decode(#"{"modifierMaskRawValue":262144,"keyCode":49,"triggerKind":"doubleTapModifier"}"#)
            == shortcut(.control, .doubleTapModifier, keyCode: 49))
        #expect(try decode(#"{"modifierMaskRawValue":262144,"triggerKind":"holdCombo"}"#) == shortcut(.control))
    }

    @Test func unknownTriggerKindOrMissingMaskFailsToDecode() {
        #expect(throws: (any Error).self) { try decode(#"{"modifierMaskRawValue":262144,"triggerKind":"other"}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"keyCode":49}"#) }
    }

    @Test func encodedJSONUsesStableKeysAndOmitsNilKeyCode() throws {
        let data = try JSONEncoder().encode(shortcut(.control, .doubleTapModifier))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["modifierMaskRawValue", "triggerKind"])
        #expect(object["modifierMaskRawValue"] as? Int == 0x40000)
        #expect(object["triggerKind"] as? String == "doubleTapModifier")

        let keyed = try JSONEncoder().encode(shortcut(.command, keyCode: 49))
        let keyedObject = try #require(try JSONSerialization.jsonObject(with: keyed) as? [String: Any])
        #expect(keyedObject["keyCode"] as? Int == 49)
        #expect(keyedObject["triggerKind"] as? String == "holdCombo")
    }
}

struct HotkeyLoadTests {
    @Test func emptyStoreGivesDefaultsAndWritesOnlyHandsFree() {
        let result = HotkeyConfigurationState.load(stored: [:])
        #expect(result.state == .defaults)
        #expect(result.slotsToPersist == [.handsFreeDictation])
    }

    @Test func everyStoredShortcutLosesItsKeyCodeAndIsWrittenBack() {
        let result = HotkeyConfigurationState.load(stored: [
            .voiceHold: shortcut([.command, .option], keyCode: 49),
            .textTrigger: shortcut(.command, .doubleTapModifier, keyCode: 49),
            .dictationHold: shortcut([.shift, .option], keyCode: 49),
            .handsFreeDictation: shortcut([.shift, .command], .doubleTapModifier, keyCode: 49),
        ])
        #expect(result.state[.voiceHold] == shortcut([.command, .option]))
        #expect(result.state[.textTrigger] == shortcut(.command, .doubleTapModifier))
        #expect(result.state[.dictationHold] == shortcut([.shift, .option]))
        #expect(result.state[.handsFreeDictation] == shortcut([.shift, .command], .doubleTapModifier))
        #expect(result.slotsToPersist == [.voiceHold, .textTrigger, .dictationHold, .handsFreeDictation])
    }

    @Test func aShortcutWithoutAManagedModifierFallsBackToTheSlotDefault() {
        let junk = shortcut(ModifierMask(rawValue: 0x1000000))
        let result = HotkeyConfigurationState.load(stored: [.voiceHold: junk, .textTrigger: junk])
        #expect(result.state[.voiceHold] == HotkeyDefaults.voiceHold)
        #expect(result.state[.textTrigger] == HotkeyDefaults.textTrigger)
        #expect(result.slotsToPersist == [.voiceHold, .textTrigger, .handsFreeDictation])
    }

    @Test func aValidStoredValueIsNotWrittenBack() {
        let result = HotkeyConfigurationState.load(stored: [
            .voiceHold: HotkeyDefaults.voiceHold,
            .textTrigger: shortcut(.command, .doubleTapModifier),
            .dictationHold: HotkeyDefaults.dictationHold,
            .handsFreeDictation: HotkeyDefaults.handsFreeDictation,
        ])
        #expect(result.slotsToPersist.isEmpty)
    }

    @Test func storedDictationIsKeptWithItsTriggerForcedToHold() {
        let result = HotkeyConfigurationState.load(stored: [.dictationHold: shortcut([.shift, .option], .doubleTapModifier)])
        #expect(result.state[.dictationHold] == shortcut([.shift, .option]))
        #expect(result.slotsToPersist.contains(.dictationHold))
    }

    @Test func aValidStoredDictationIsKeptEvenWhenItCollides() {
        let result = HotkeyConfigurationState.load(stored: [.voiceHold: shortcut([.shift, .option]), .dictationHold: shortcut([.shift, .option])])
        #expect(result.state[.dictationHold] == shortcut([.shift, .option]))
    }

    @Test func missingDictationTakesTheFirstFreeCandidate() {
        let voiceOnDefault = HotkeyConfigurationState.load(stored: [.voiceHold: HotkeyDefaults.dictationHold])
        #expect(voiceOnDefault.state[.dictationHold] == shortcut([.function, .shift]))

        let bothTaken = HotkeyConfigurationState.load(stored: [
            .voiceHold: HotkeyDefaults.dictationHold,
            .textTrigger: shortcut([.function, .shift], .doubleTapModifier),
        ])
        #expect(bothTaken.state[.dictationHold] == shortcut(.function))
    }

    @Test func whenEveryCandidateCollidesDictationUsesItsDefault() {
        let state = HotkeyConfigurationState.sanitizedDictationHold(nil, takenMasks: [0x840000, 0x820000, 0x800000])
        #expect(state == HotkeyDefaults.dictationHold)
    }

    @Test func missingOrInvalidHandsFreeBecomesADoubleTapOfTheCurrentDictationMask() {
        let result = HotkeyConfigurationState.load(stored: [.dictationHold: shortcut([.shift, .option])])
        #expect(result.state[.handsFreeDictation] == shortcut([.shift, .option], .doubleTapModifier))

        let invalid = HotkeyConfigurationState.load(stored: [
            .dictationHold: shortcut([.shift, .option]),
            .handsFreeDictation: shortcut(ModifierMask(rawValue: 0x1000000), .holdCombo),
        ])
        #expect(invalid.state[.handsFreeDictation] == shortcut([.shift, .option], .doubleTapModifier))
        #expect(invalid.slotsToPersist.contains(.handsFreeDictation))
    }

    @Test func aValidStoredHandsFreeKeepsItsKind() {
        let result = HotkeyConfigurationState.load(stored: [.handsFreeDictation: shortcut([.command, .shift], .holdCombo)])
        #expect(result.state[.handsFreeDictation] == shortcut([.command, .shift], .holdCombo))
    }
}

struct HotkeyConflictTests {
    private let state = HotkeyConfigurationState.defaults

    @Test func theSameSlotNeverConflicts() {
        #expect(!state.conflicts(candidate: state.voiceHold, thisSlot: .voiceHold, otherSlot: .voiceHold))
    }

    @Test func equalMasksConflictWhateverTheTriggerKind() {
        #expect(state.conflicts(candidate: shortcut([.control, .option], .doubleTapModifier), thisSlot: .textTrigger, otherSlot: .voiceHold))
        #expect(state.conflicts(candidate: shortcut(.control), thisSlot: .dictationHold, otherSlot: .textTrigger))
        #expect(!state.conflicts(candidate: shortcut(.command), thisSlot: .textTrigger, otherSlot: .voiceHold))
    }

    @Test func handsFreeMayBeADoubleTapOfTheDictationMask() {
        let doubleTap = shortcut([.function, .control], .doubleTapModifier)
        #expect(!state.conflicts(candidate: doubleTap, thisSlot: .handsFreeDictation, otherSlot: .dictationHold))
        #expect(state.conflicts(candidate: shortcut([.function, .control]), thisSlot: .handsFreeDictation, otherSlot: .dictationHold))
    }

    @Test func dictationMayShareTheMaskOfADoubleTapHandsFree() {
        #expect(!state.conflicts(candidate: shortcut([.function, .control]), thisSlot: .dictationHold, otherSlot: .handsFreeDictation))

        var holdHandsFree = state
        holdHandsFree.handsFreeDictation = shortcut([.function, .control], .holdCombo)
        #expect(holdHandsFree.conflicts(candidate: shortcut([.function, .control]), thisSlot: .dictationHold, otherSlot: .handsFreeDictation))
    }

    @Test func theExceptionsDoNotCoverOtherPairs() {
        #expect(state.conflicts(candidate: shortcut([.function, .control], .doubleTapModifier), thisSlot: .voiceHold, otherSlot: .dictationHold))
        #expect(state.conflicts(candidate: shortcut([.function, .control], .doubleTapModifier), thisSlot: .textTrigger, otherSlot: .handsFreeDictation))
    }

    @Test func firstConflictFollowsSlotOrder() {
        var both = state
        both.textTrigger = shortcut([.control, .option], .doubleTapModifier)
        #expect(both.firstConflictingSlot(for: shortcut([.control, .option]), in: .dictationHold) == .voiceHold)
        #expect(state.firstConflictingSlot(for: shortcut(.command), in: .voiceHold) == nil)
        #expect(!state.hasConflict(for: shortcut(.command), in: .voiceHold))
        #expect(state.hasConflict(for: shortcut(.control), in: .voiceHold))
    }
}

@MainActor
struct HelpiiHotkeyConfigurationTests {
    private func make(store: InMemoryHotkeyStore = InMemoryHotkeyStore()) -> (HelpiiHotkeyConfiguration, InMemoryHotkeyStore, EventLog) {
        let configuration = HelpiiHotkeyConfiguration(store: store)
        let log = EventLog()
        configuration.onSettingEvent = { log.events.append($0) }
        return (configuration, store, log)
    }

    private final class EventLog {
        var events: [HotkeySettingEvent] = []
    }

    @Test func initSanitizesAndWritesHandsFree() {
        let (configuration, store, _) = make()
        #expect(configuration.state == .defaults)
        #expect(store.writes == ["helpii.hotkeys.handsFreeDictation.v1"])
    }

    @Test func undecodableDataReadsAsAbsent() {
        let store = InMemoryHotkeyStore(dataValues: ["helpii.hotkeys.voiceHold.v1": Data("{nope".utf8)])
        let configuration = HelpiiHotkeyConfiguration(store: store)
        #expect(configuration.voiceHoldShortcut == HotkeyDefaults.voiceHold)
        // It stays absent as far as sanitizing goes, so it is not rewritten.
        #expect(!store.writes.contains("helpii.hotkeys.voiceHold.v1"))
    }

    @Test func savePersistsJSONAndReportsTheSavedEvent() throws {
        let (configuration, store, log) = make()
        #expect(configuration.save(shortcut([.command, .option], keyCode: 49), to: .voiceHold))
        #expect(configuration.voiceHoldShortcut == shortcut([.command, .option]))

        let data = try #require(store.data(forKey: "helpii.hotkeys.voiceHold.v1"))
        #expect(try JSONDecoder().decode(VoiceHoldShortcut.self, from: data) == shortcut([.command, .option]))
        #expect(log.events == [HotkeySettingEvent(setting: "voice_shortcut", action: "saved", surface: "shortcuts")])
    }

    @Test func eachSlotReportsItsOwnSettingName() {
        let (configuration, _, log) = make()
        #expect(configuration.save(shortcut(.command, .doubleTapModifier), to: .textTrigger))
        #expect(configuration.save(shortcut([.shift, .option]), to: .dictationHold))
        #expect(configuration.save(shortcut([.shift, .command], .holdCombo), to: .handsFreeDictation))
        #expect(log.events.map(\.setting) == ["text_shortcut", "dictation_shortcut", "hands_free_shortcut"])
    }

    @Test func aConflictReturnsFalseAndChangesNothing() {
        let (configuration, store, log) = make()
        let writesBefore = store.writes
        #expect(!configuration.save(shortcut(.control), to: .voiceHold))
        #expect(configuration.state == .defaults)
        #expect(store.writes == writesBefore)
        #expect(log.events.isEmpty)
    }

    @Test func savingTheCurrentValueReturnsTrueWithoutWritingOrReporting() {
        let (configuration, store, log) = make()
        let writesBefore = store.writes
        #expect(configuration.save(HotkeyDefaults.voiceHold, to: .voiceHold))
        #expect(store.writes == writesBefore)
        #expect(log.events.isEmpty)
    }

    @Test func dictationSaveForcesHold() {
        let (configuration, _, _) = make()
        #expect(configuration.save(shortcut([.shift, .option], .doubleTapModifier), to: .dictationHold))
        #expect(configuration.dictationHoldShortcut == shortcut([.shift, .option]))
    }

    @Test func dictationSaveOfADoubleTapOfVoiceStillConflicts() {
        let (configuration, _, _) = make()
        #expect(!configuration.save(shortcut([.control, .option], .doubleTapModifier), to: .dictationHold))
    }

    @Test func noModifierNormalizesToTheDefaultExceptForHandsFreeWhichRefuses() {
        let (configuration, _, _) = make()
        let junk = shortcut(ModifierMask(rawValue: 0x1000000))
        #expect(configuration.save(shortcut(.command), to: .voiceHold))
        #expect(configuration.save(junk, to: .voiceHold))
        #expect(configuration.voiceHoldShortcut == HotkeyDefaults.voiceHold)
        #expect(!configuration.save(junk, to: .handsFreeDictation))
    }

    @Test func handsFreeCanShareDictationsMaskOnlyAsADoubleTap() {
        let (configuration, _, _) = make()
        #expect(!configuration.save(shortcut([.function, .control], .holdCombo), to: .handsFreeDictation))
        #expect(configuration.save(shortcut([.function, .control], .doubleTapModifier), to: .handsFreeDictation))
    }

    @Test func resetRestoresInContractOrderAndPersistsOnlyChangedSlots() throws {
        let store = InMemoryHotkeyStore()
        HotkeyPersistence.write(shortcut([.command, .option]), slot: .voiceHold, to: store)
        HotkeyPersistence.write(shortcut([.shift, .option]), slot: .dictationHold, to: store)
        HotkeyPersistence.write(shortcut([.shift, .command], .holdCombo), slot: .handsFreeDictation, to: store)
        let (configuration, _, log) = make(store: store)
        let writesBefore = store.writes.count

        configuration.resetToDefaults()

        #expect(configuration.state == .defaults)
        #expect(Array(store.writes.dropFirst(writesBefore)) == [
            "helpii.hotkeys.handsFreeDictation.v1",
            "helpii.hotkeys.voiceHold.v1",
            "helpii.hotkeys.dictationHold.v1",
        ])
        #expect(log.events == [HotkeySettingEvent(setting: "shortcuts", action: "reset_defaults", surface: "shortcuts")])
    }

    @Test func aReloadSeesWhatWasSaved() {
        let store = InMemoryHotkeyStore()
        let first = HelpiiHotkeyConfiguration(store: store)
        #expect(first.save(shortcut(.command, .doubleTapModifier), to: .textTrigger))
        let second = HelpiiHotkeyConfiguration(store: store)
        #expect(second.textTriggerShortcut == shortcut(.command, .doubleTapModifier))
    }

    @Test func bindingsFollowEverySaveAndResetAndSkipRepeats() {
        let (configuration, _, _) = make()
        var received: [ShortcutBindings] = []
        let subscription = configuration.bindingsPublisher.sink { received.append($0) }
        defer { subscription.cancel() }

        // The dedicated check: at defaults the monitor has no hands-free shortcut.
        #expect(received.map(\.handsFree) == [nil])
        #expect(configuration.save(shortcut([.command, .shift], .doubleTapModifier), to: .handsFreeDictation))
        #expect(received.last?.handsFree == shortcut([.command, .shift], .doubleTapModifier))
        #expect(received.last?.isDedicatedHandsFreeShortcutConfigured == true)

        let count = received.count
        #expect(configuration.save(shortcut([.command, .shift], .doubleTapModifier), to: .handsFreeDictation))
        #expect(received.count == count)

        configuration.resetToDefaults()
        #expect(received.last == ShortcutBindings(configuration: .defaults))
    }

    /// Overrides the storage calls so the adoption runs without creating a preferences file.
    private final class InMemoryDefaults: UserDefaults {
        var storage: [String: Any] = [:]
        override func object(forKey key: String) -> Any? { storage[key] }
        override func set(_ value: Any?, forKey key: String) { storage[key] = value }
        override func removeObject(forKey key: String) { storage[key] = nil }
        override func data(forKey key: String) -> Data? { storage[key] as? Data }
        override func integer(forKey key: String) -> Int { storage[key] as? Int ?? 0 }
    }

    @Test func userDefaultsAdoptsTheStore() throws {
        let defaults = try #require(InMemoryDefaults(suiteName: nil))

        let configuration = HelpiiHotkeyConfiguration(store: defaults)
        #expect(configuration.save(shortcut([.command, .option]), to: .voiceHold))
        #expect(defaults.storage["helpii.hotkeys.voiceHold.v1"] is Data)
        #expect(configuration.save(shortcut(.command, .doubleTapModifier), to: .textTrigger))
        #expect(HelpiiHotkeyConfiguration(store: defaults).textTriggerShortcut == shortcut(.command, .doubleTapModifier))
    }
}
