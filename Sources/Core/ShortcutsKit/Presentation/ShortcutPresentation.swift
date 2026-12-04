import Foundation

public struct KeyCapChipLayout: Hashable, Sendable {
    public struct Chip: Hashable, Sendable {
        public let symbol: String
        public let name: String?
    }

    public let chips: [Chip]
    public let usesWideVariant: Bool
    /// `.help` and accessibility label.
    public let accessibilityLabel: String

    public init(shortcut: VoiceHoldShortcut, rendersDoubleTapAsPair: Bool = true) {
        let pair = rendersDoubleTapAsPair && shortcut.triggerKind == .doubleTapModifier
        let modifiers = HelpiiHotkeyModifier.ordered(in: shortcut.modifierMask)
        let chipCount = modifiers.count * (pair ? 2 : 1) + (shortcut.keyCode == nil ? 0 : 1)
        let wide = chipCount < 4

        let modifierChips = modifiers.map { modifier -> Chip in
            let name = modifier.displayName.lowercased()
            return Chip(symbol: modifier.symbol, name: wide && name != modifier.symbol.lowercased() ? name : nil)
        }
        var chips = pair ? modifierChips + modifierChips : modifierChips
        if let keyCode = shortcut.keyCode {
            chips.append(Chip(symbol: HotkeyKeyNames.name(forKeyCode: keyCode), name: nil))
        }
        self.chips = chips
        usesWideVariant = wide
        accessibilityLabel = pair ? "\(shortcut.displayString), pressed twice" : shortcut.displayString
    }
}

public struct ShortcutSettingsCopy: Hashable, Sendable {
    public struct Group: Hashable, Sendable {
        public let title: String?
        public let slots: [HelpiiShortcutSlot]
    }

    public var productName: String

    public init(productName: String = "HeyHelpii") {
        self.productName = productName
    }

    public var groups: [Group] {
        [
            Group(title: "Talk to \(productName)", slots: [.voiceHold, .textTrigger]),
            Group(title: "Dictation", slots: [.dictationHold, .handsFreeDictation]),
        ]
    }

    public func subtitle(for slot: HelpiiShortcutSlot) -> String {
        switch slot {
        case .voiceHold: "Hold to talk to \(productName). Release to send."
        case .textTrigger: "Press to write to \(productName) rather than speak."
        case .dictationHold: "Hold and talk. Let go to type your words at the cursor."
        case .handsFreeDictation: "Dictate hands-free. One press starts, the next one stops."
        }
    }

    public let resetToDefaults = "Reset to defaults"
    public let change = "Change"
    public let save = "Save"
    public let cancel = "Cancel"
    public let pressYourKeys = "Press your keys…"

    public func conflict(with slot: HelpiiShortcutSlot) -> String {
        "Already used by \(slot.title). Pick a different combo."
    }
}

/// A row button.
public enum ShortcutRowAction: Hashable, Sendable {
    case change, save, cancel

    public var usesPrimaryAppearance: Bool { self == .save }

    public func title(_ copy: ShortcutSettingsCopy) -> String {
        switch self {
        case .change: copy.change
        case .save: copy.save
        case .cancel: copy.cancel
        }
    }
}

/// What one settings row shows.
public struct ShortcutRowPresentation: Hashable, Sendable {
    public let slot: HelpiiShortcutSlot
    public let isRecording: Bool
    /// The stored shortcut when idle, the captured or previewed one while recording.
    public let shownShortcut: VoiceHoldShortcut?
    public let showsPressYourKeys: Bool
    public let showsSave: Bool
    public let conflictMessage: String?
    public let hint: String?

    public init(
        slot: HelpiiShortcutSlot,
        configuration: HotkeyConfigurationState,
        recorder: HotkeyRecorderMachine,
        conflictingSlot: HelpiiShortcutSlot?,
        copy: ShortcutSettingsCopy = ShortcutSettingsCopy()
    ) {
        self.slot = slot
        isRecording = recorder.isRecording(slot)
        let captured = recorder.capturedShortcut(for: slot)
        shownShortcut = isRecording ? captured : configuration[slot]
        showsPressYourKeys = isRecording && captured == nil
        showsSave = isRecording && captured != nil
        conflictMessage = conflictingSlot.map(copy.conflict(with:))
        hint = isRecording ? recorder.holdCaptureHint : nil
    }
}

/// The row's three actions. Holds the row's conflict state.
@MainActor
public final class ShortcutRowController: ObservableObject {
    @Published public private(set) var conflictingSlot: HelpiiShortcutSlot?

    public let slot: HelpiiShortcutSlot
    private let configuration: HelpiiHotkeyConfiguration
    private let recorder: HelpiiHotkeyRecorder

    public init(slot: HelpiiShortcutSlot, configuration: HelpiiHotkeyConfiguration, recorder: HelpiiHotkeyRecorder) {
        self.slot = slot
        self.configuration = configuration
        self.recorder = recorder
    }

    public func change() {
        conflictingSlot = nil
        recorder.start(slot)
    }

    public func cancel() {
        recorder.cancel()
        conflictingSlot = nil
    }

    public func save() {
        guard let captured = recorder.machine.capturedShortcut(for: slot) else { return }
        if configuration.save(captured, to: slot) {
            conflictingSlot = nil
            recorder.cancel()
        } else {
            conflictingSlot = configuration.firstConflictingSlot(for: captured, in: slot)
        }
    }

    public func presentation(copy: ShortcutSettingsCopy = ShortcutSettingsCopy()) -> ShortcutRowPresentation {
        ShortcutRowPresentation(
            slot: slot,
            configuration: configuration.state,
            recorder: recorder.machine,
            conflictingSlot: conflictingSlot,
            copy: copy
        )
    }
}

/// Page level actions of the Shortcuts settings page.
public enum ShortcutSettingsActions {
    /// `Reset to defaults` row: cancels any recording, then resets.
    @MainActor
    public static func resetToDefaults(configuration: HelpiiHotkeyConfiguration, recorder: HelpiiHotkeyRecorder) {
        recorder.cancel()
        configuration.resetToDefaults()
    }

    /// The page's `onDisappear` cancels recording.
    @MainActor
    public static func pageDisappeared(recorder: HelpiiHotkeyRecorder) {
        recorder.cancel()
    }
}
