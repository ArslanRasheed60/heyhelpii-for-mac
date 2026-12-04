/// The four stored shortcuts and every rule over them: sanitize, conflict, save and reset.
public struct HotkeyConfigurationState: Hashable, Sendable {
    public var voiceHold: VoiceHoldShortcut
    public var textTrigger: VoiceHoldShortcut
    public var dictationHold: VoiceHoldShortcut
    public var handsFreeDictation: VoiceHoldShortcut

    public init(
        voiceHold: VoiceHoldShortcut,
        textTrigger: VoiceHoldShortcut,
        dictationHold: VoiceHoldShortcut,
        handsFreeDictation: VoiceHoldShortcut
    ) {
        self.voiceHold = voiceHold
        self.textTrigger = textTrigger
        self.dictationHold = dictationHold
        self.handsFreeDictation = handsFreeDictation
    }

    public static let defaults = HotkeyConfigurationState(
        voiceHold: HotkeyDefaults.voiceHold,
        textTrigger: HotkeyDefaults.textTrigger,
        dictationHold: HotkeyDefaults.dictationHold,
        handsFreeDictation: HotkeyDefaults.handsFreeDictation
    )

    public subscript(slot: HelpiiShortcutSlot) -> VoiceHoldShortcut {
        get {
            switch slot {
            case .voiceHold: voiceHold
            case .textTrigger: textTrigger
            case .dictationHold: dictationHold
            case .handsFreeDictation: handsFreeDictation
            }
        }
        set {
            switch slot {
            case .voiceHold: voiceHold = newValue
            case .textTrigger: textTrigger = newValue
            case .dictationHold: dictationHold = newValue
            case .handsFreeDictation: handsFreeDictation = newValue
            }
        }
    }
}

// MARK: - Load and sanitize

public extension HotkeyConfigurationState {
    struct LoadResult: Hashable, Sendable {
        public let state: HotkeyConfigurationState
        public let slotsToPersist: [HelpiiShortcutSlot]
    }

    /// Key code stripped; a missing or modifierless value becomes the slot default.
    static func sanitizedVoiceHold(_ stored: VoiceHoldShortcut?) -> VoiceHoldShortcut {
        sanitized(stored, default: HotkeyDefaults.voiceHold)
    }

    static func sanitizedTextTrigger(_ stored: VoiceHoldShortcut?) -> VoiceHoldShortcut {
        sanitized(stored, default: HotkeyDefaults.textTrigger)
    }

    private static func sanitized(_ stored: VoiceHoldShortcut?, default fallback: VoiceHoldShortcut) -> VoiceHoldShortcut {
        guard let candidate = stored?.modifierOnly, candidate.containsManagedModifier else { return fallback }
        return candidate
    }

    /// A valid value keeps its mask and is forced to hold. Otherwise the first of default, Fn + Shift, Fn whose mask is
    /// free. When all collide, the default.
    static func sanitizedDictationHold(_ stored: VoiceHoldShortcut?, takenMasks: Set<UInt>) -> VoiceHoldShortcut {
        if let candidate = stored?.modifierOnly, candidate.containsManagedModifier {
            return VoiceHoldShortcut(modifierMask: candidate.modifierMask, keyCode: nil, triggerKind: .holdCombo)
        }
        let candidates = [HotkeyDefaults.dictationHold] + HotkeyDefaults.dictationFallbackCandidates
        return candidates.first { !takenMasks.contains($0.modifierMaskRawValue) } ?? HotkeyDefaults.dictationHold
    }

    /// A valid value is kept with its kind. Otherwise a double tap of the dictation mask.
    static func sanitizedHandsFreeDictation(_ stored: VoiceHoldShortcut?, dictationMask: ModifierMask) -> VoiceHoldShortcut {
        if let candidate = stored?.modifierOnly, candidate.containsManagedModifier { return candidate }
        return VoiceHoldShortcut(modifierMask: dictationMask, keyCode: nil, triggerKind: .doubleTapModifier)
    }

    static func load(stored: [HelpiiShortcutSlot: VoiceHoldShortcut]) -> LoadResult {
        let voice = sanitizedVoiceHold(stored[.voiceHold])
        let text = sanitizedTextTrigger(stored[.textTrigger])
        let dictation = sanitizedDictationHold(
            stored[.dictationHold],
            takenMasks: [voice.modifierMaskRawValue, text.modifierMaskRawValue]
        )
        let handsFree = sanitizedHandsFreeDictation(stored[.handsFreeDictation], dictationMask: dictation.modifierMask)
        let state = HotkeyConfigurationState(voiceHold: voice, textTrigger: text, dictationHold: dictation, handsFreeDictation: handsFree)

        var slotsToPersist = HelpiiShortcutSlot.allCases.filter { slot in
            guard let value = stored[slot] else { return false }
            return value != state[slot]
        }
        // Hands-free is also written when nothing was stored.
        if stored[.handsFreeDictation] == nil { slotsToPersist.append(.handsFreeDictation) }
        return LoadResult(state: state, slotsToPersist: slotsToPersist)
    }
}

// MARK: - Conflict

public extension HotkeyConfigurationState {
    /// Masks equal means conflict, trigger kind ignored. The two exceptions let a double tap share dictation's mask.
    func conflicts(candidate: VoiceHoldShortcut, thisSlot: HelpiiShortcutSlot, otherSlot: HelpiiShortcutSlot) -> Bool {
        guard thisSlot != otherSlot else { return false }
        let other = self[otherSlot]
        guard other.modifierMaskRawValue == candidate.modifierMaskRawValue else { return false }
        if thisSlot == .handsFreeDictation, otherSlot == .dictationHold, candidate.isDoubleTapVariant(of: other) { return false }
        if thisSlot == .dictationHold, otherSlot == .handsFreeDictation, other.isDoubleTapVariant(of: candidate) { return false }
        return true
    }

    func firstConflictingSlot(for candidate: VoiceHoldShortcut, in thisSlot: HelpiiShortcutSlot) -> HelpiiShortcutSlot? {
        HelpiiShortcutSlot.allCases.first { conflicts(candidate: candidate.modifierOnly, thisSlot: thisSlot, otherSlot: $0) }
    }

    func hasConflict(for candidate: VoiceHoldShortcut, in thisSlot: HelpiiShortcutSlot) -> Bool {
        firstConflictingSlot(for: candidate, in: thisSlot) != nil
    }
}

// MARK: - Save and reset

public enum HotkeySaveOutcome: Hashable, Sendable {
    /// A conflict, or hands-free with no modifier. Nothing changed.
    case rejected
    /// Accepted, identical to the stored value: nothing is written and no event fires.
    case unchanged
    case changed(VoiceHoldShortcut)

    public var accepted: Bool { self != .rejected }
}

public extension HotkeyConfigurationState {
    /// Normalization per slot. A nil result is a refusal.
    private func normalized(_ candidate: VoiceHoldShortcut, for slot: HelpiiShortcutSlot) -> VoiceHoldShortcut? {
        switch slot {
        case .voiceHold: return Self.sanitizedVoiceHold(candidate)
        case .textTrigger: return Self.sanitizedTextTrigger(candidate)
        case .dictationHold: return Self.sanitizedDictationHold(candidate, takenMasks: [])
        case .handsFreeDictation:
            let stripped = candidate.modifierOnly
            return stripped.containsManagedModifier ? stripped : nil
        }
    }

    mutating func save(_ candidate: VoiceHoldShortcut, to slot: HelpiiShortcutSlot) -> HotkeySaveOutcome {
        guard let value = normalized(candidate, for: slot), !hasConflict(for: value, in: slot) else { return .rejected }
        guard value != self[slot] else { return .unchanged }
        self[slot] = value
        return .changed(value)
    }

    /// Hands-free, voice, text, dictation, in that order. Returns the slots that changed.
    mutating func resetToDefaults() -> [HelpiiShortcutSlot] {
        let order: [HelpiiShortcutSlot] = [.handsFreeDictation, .voiceHold, .textTrigger, .dictationHold]
        return order.filter { slot in
            guard self[slot] != slot.defaultShortcut else { return false }
            self[slot] = slot.defaultShortcut
            return true
        }
    }
}

public struct HotkeySettingEvent: Hashable, Sendable {
    public let setting: String
    public let action: String
    public let surface: String

    public static func saved(_ slot: HelpiiShortcutSlot) -> HotkeySettingEvent {
        HotkeySettingEvent(setting: slot.settingName, action: "saved", surface: "shortcuts")
    }

    public static let resetDefaults = HotkeySettingEvent(setting: "shortcuts", action: "reset_defaults", surface: "shortcuts")
}
