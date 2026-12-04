import Combine
import Foundation

/// Observable owner of the persisted shortcuts. All rules live in `HotkeyConfigurationState`.
@MainActor
public final class HelpiiHotkeyConfiguration: ObservableObject {
    @Published public private(set) var state: HotkeyConfigurationState

    /// Nothing is sent anywhere.
    public var onSettingEvent: ((HotkeySettingEvent) -> Void)?

    private let store: HotkeyStore

    public init(store: HotkeyStore = UserDefaults.standard) {
        self.store = store
        let result = HotkeyConfigurationState.load(stored: HotkeyPersistence.readAll(from: store))
        state = result.state
        for slot in result.slotsToPersist {
            HotkeyPersistence.write(result.state[slot], slot: slot, to: store)
        }
    }

    public var voiceHoldShortcut: VoiceHoldShortcut { state.voiceHold }
    public var textTriggerShortcut: VoiceHoldShortcut { state.textTrigger }
    public var dictationHoldShortcut: VoiceHoldShortcut { state.dictationHold }
    public var handsFreeDictationShortcut: VoiceHoldShortcut { state.handsFreeDictation }

    /// What the global monitor should watch.
    public var bindings: ShortcutBindings { ShortcutBindings(configuration: state) }

    public var bindingsPublisher: AnyPublisher<ShortcutBindings, Never> {
        $state.map(ShortcutBindings.init(configuration:)).removeDuplicates().eraseToAnyPublisher()
    }

    /// Returns false on a conflict, or for hands-free with no modifier, and changes nothing.
    @discardableResult
    public func save(_ shortcut: VoiceHoldShortcut, to slot: HelpiiShortcutSlot) -> Bool {
        var next = state
        let outcome = next.save(shortcut, to: slot)
        if case let .changed(value) = outcome {
            state = next
            HotkeyPersistence.write(value, slot: slot, to: store)
            onSettingEvent?(.saved(slot))
        }
        return outcome.accepted
    }

    public func firstConflictingSlot(for shortcut: VoiceHoldShortcut, in slot: HelpiiShortcutSlot) -> HelpiiShortcutSlot? {
        state.firstConflictingSlot(for: shortcut, in: slot)
    }

    public func resetToDefaults() {
        onSettingEvent?(.resetDefaults)
        var next = state
        let changed = next.resetToDefaults()
        state = next
        for slot in changed {
            HotkeyPersistence.write(next[slot], slot: slot, to: store)
        }
    }
}
