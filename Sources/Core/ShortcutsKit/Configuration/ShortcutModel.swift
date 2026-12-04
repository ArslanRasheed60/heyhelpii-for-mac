public enum HelpiiShortcutSlot: Int, CaseIterable, Hashable, Sendable {
    case voiceHold = 0, textTrigger = 1, dictationHold = 2, handsFreeDictation = 3

    public var title: String {
        switch self {
        case .voiceHold: "Push to talk"
        case .textTrigger: "Text mode"
        case .dictationHold: "Dictate"
        case .handsFreeDictation: "Hands-free dictation"
        }
    }

    /// Stored key names. Never rename them: saved shortcuts live under these.
    public var defaultsKey: String {
        switch self {
        case .voiceHold: "helpii.hotkeys.voiceHold.v1"
        case .textTrigger: "helpii.hotkeys.textTrigger.v1"
        case .dictationHold: "helpii.hotkeys.dictationHold.v1"
        case .handsFreeDictation: "helpii.hotkeys.handsFreeDictation.v1"
        }
    }

    public var defaultShortcut: VoiceHoldShortcut {
        switch self {
        case .voiceHold: HotkeyDefaults.voiceHold
        case .textTrigger: HotkeyDefaults.textTrigger
        case .dictationHold: HotkeyDefaults.dictationHold
        case .handsFreeDictation: HotkeyDefaults.handsFreeDictation
        }
    }

    /// The `setting` value of the saved event.
    public var settingName: String {
        switch self {
        case .voiceHold: "voice_shortcut"
        case .textTrigger: "text_shortcut"
        case .dictationHold: "dictation_shortcut"
        case .handsFreeDictation: "hands_free_shortcut"
        }
    }
}

public enum HelpiiShortcutTriggerKind: String, Codable, Hashable, Sendable {
    case holdCombo
    case doubleTapModifier
}

/// Stored form of a shortcut.
public struct VoiceHoldShortcut: Codable, Hashable, Sendable {
    public var modifierMaskRawValue: UInt
    public var keyCode: UInt16?
    public var triggerKind: HelpiiShortcutTriggerKind

    public init(
        modifierMask: ModifierMask,
        keyCode: UInt16? = nil,
        triggerKind: HelpiiShortcutTriggerKind = .holdCombo
    ) {
        self.modifierMaskRawValue = modifierMask.rawValue
        self.keyCode = keyCode
        self.triggerKind = triggerKind
    }

    private enum CodingKeys: String, CodingKey {
        case modifierMaskRawValue, keyCode, triggerKind
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modifierMaskRawValue = try container.decode(UInt.self, forKey: .modifierMaskRawValue)
        keyCode = try container.decodeIfPresent(UInt16.self, forKey: .keyCode)
        // A missing kind means hold. An unknown kind throws, so the slot falls back to its default.
        triggerKind = try container.decodeIfPresent(HelpiiShortcutTriggerKind.self, forKey: .triggerKind) ?? .holdCombo
    }

    public var modifierMask: ModifierMask { ModifierMask(rawValue: modifierMaskRawValue) }

    /// At least one of the five modifiers.
    public var containsManagedModifier: Bool { !modifierMask.managedOnly.isEmpty }

    /// Stored shortcuts are always modifier-only.
    public var modifierOnly: VoiceHoldShortcut {
        VoiceHoldShortcut(modifierMask: modifierMask, keyCode: nil, triggerKind: triggerKind)
    }

    /// This shortcut is a double tap of `base`'s modifiers, whatever `base`'s own kind.
    public func isDoubleTapVariant(of base: VoiceHoldShortcut) -> Bool {
        triggerKind == .doubleTapModifier && modifierMaskRawValue == base.modifierMaskRawValue
    }

    public var displayString: String {
        var parts = HelpiiHotkeyModifier.ordered(in: modifierMask).map(\.displayName)
        if let keyCode { parts.append(HotkeyKeyNames.name(forKeyCode: keyCode)) }
        return parts.joined(separator: " + ")
    }
}

/// The cursor's "how to talk" hint. Exact strings: `hold <voice> to talk, or <type part>.`, where
/// the voice keys are the push-to-talk shortcut's display string, lowercased, and the type part is `double-tap <first
/// modifier> to type instead` for a double-tap text shortcut (the first of control, option, command, shift, fn in it;
/// its whole display string when it has none) or `press <keys> to type instead` otherwise.
public enum ShortcutHint {
    public static func idleHintText(voice: VoiceHoldShortcut, text: VoiceHoldShortcut) -> String {
        let typePart: String
        if text.triggerKind == .doubleTapModifier {
            let key = HelpiiHotkeyModifier.ordered(in: text.modifierMask).first?.displayName ?? text.displayString
            typePart = "double-tap \(key.lowercased()) to type instead"
        } else {
            typePart = "press \(text.displayString.lowercased()) to type instead"
        }
        return "hold \(voice.displayString.lowercased()) to talk, or \(typePart)."
    }
}

/// The default shortcut for each slot.
public enum HotkeyDefaults {
    public static let voiceHold = VoiceHoldShortcut(modifierMask: [.control, .option])
    public static let textTrigger = VoiceHoldShortcut(modifierMask: .control, triggerKind: .doubleTapModifier)
    public static let dictationHold = VoiceHoldShortcut(modifierMask: [.function, .control])
    public static let handsFreeDictation = VoiceHoldShortcut(modifierMask: [.function, .control], triggerKind: .doubleTapModifier)
    public static let dictationFallbackCandidates = [
        VoiceHoldShortcut(modifierMask: [.function, .shift]),
        VoiceHoldShortcut(modifierMask: .function),
    ]
}

/// Virtual key names. Loading strips key codes, so this only shows for values built in memory.
public enum HotkeyKeyNames {
    private static let names: [UInt16: String] = [
        0x31: "Space", 0x24: "Return", 0x30: "Tab", 0x35: "Escape", 0x33: "Delete", 0x75: "Forward Delete",
        0x7b: "←", 0x7c: "→", 0x7d: "↓", 0x7e: "↑",
        0x7a: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6",
        0x62: "F7", 0x64: "F8", 0x65: "F9", 0x6d: "F10", 0x67: "F11", 0x6f: "F12",
        0x00: "A", 0x0b: "B", 0x08: "C", 0x02: "D", 0x0e: "E", 0x03: "F", 0x05: "G", 0x04: "H", 0x22: "I",
        0x26: "J", 0x28: "K", 0x25: "L", 0x2e: "M", 0x2d: "N", 0x1f: "O", 0x23: "P", 0x0c: "Q", 0x0f: "R",
        0x01: "S", 0x11: "T", 0x20: "U", 0x09: "V", 0x0d: "W", 0x07: "X", 0x10: "Y", 0x06: "Z",
        0x1d: "0", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1a: "7", 0x1c: "8", 0x19: "9",
    ]

    public static func name(forKeyCode keyCode: UInt16) -> String {
        names[keyCode] ?? "Key #\(keyCode)"
    }
}
