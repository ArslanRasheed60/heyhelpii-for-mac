import Foundation

public enum HotkeyRecordingMode: Int, Hashable, Sendable {
    case idle = 0, voiceHold = 1, textTrigger = 2, dictationHold = 3, handsFreeDictation = 4

    public init(slot: HelpiiShortcutSlot) {
        switch slot {
        case .voiceHold: self = .voiceHold
        case .textTrigger: self = .textTrigger
        case .dictationHold: self = .dictationHold
        case .handsFreeDictation: self = .handsFreeDictation
        }
    }

    /// Voice and dictation use hold capture; text and hands-free use tap capture.
    var usesHoldCapture: Bool { self == .voiceHold || self == .dictationHold }
}

/// The shortcut recorder as a pure machine. Timers are deadlines; a host calls `advance(to:)` when `nextDeadline`
/// passes, so tests drive every threshold with plain numbers.
public struct HotkeyRecorderMachine: Equatable, Sendable {
    public static let holdCaptureHintText = "Shortcuts take only ⌃ ⌥ ⌘ ⇧ and fn, no letters. Press and hold your keys, then release."

    public private(set) var mode: HotkeyRecordingMode = .idle
    public private(set) var capturedVoiceHoldShortcut: VoiceHoldShortcut?
    public private(set) var capturedTextTriggerShortcut: VoiceHoldShortcut?
    public private(set) var holdCaptureHint: String?

    private var voiceHoldMaxModifiersDuringPress: ModifierMask = []
    private var voiceHoldPressIncludedOtherKey = false
    private var isVoiceHoldCaptureLocked = false

    private var textTriggerMaxModifiersDuringPress: ModifierMask = []
    private var textTriggerCurrentPressStartTime: TimeInterval?
    private var textTriggerPendingFirstTapModifierMask: ModifierMask?
    private var textTriggerPendingFirstTapReleaseTime: TimeInterval?
    private var isTextTriggerCaptureLocked = false

    public private(set) var timeoutDeadline: TimeInterval?
    private var loneTapSettle: LoneTapSettle?

    private struct LoneTapSettle: Equatable, Sendable {
        let deadline: TimeInterval
        let mask: ModifierMask
    }

    public init() {}

    public var isRecording: Bool { mode != .idle }
    public var isCaptureLocked: Bool { isVoiceHoldCaptureLocked || isTextTriggerCaptureLocked }

    /// The value a settings row shows for `slot`.
    public func capturedShortcut(for slot: HelpiiShortcutSlot) -> VoiceHoldShortcut? {
        HotkeyRecordingMode(slot: slot).usesHoldCapture ? capturedVoiceHoldShortcut : capturedTextTriggerShortcut
    }

    public func isRecording(_ slot: HelpiiShortcutSlot) -> Bool { mode == HotkeyRecordingMode(slot: slot) }

    public var nextDeadline: TimeInterval? {
        [timeoutDeadline, loneTapSettle?.deadline].compactMap { $0 }.min()
    }

    // MARK: Start and cancel

    public mutating func start(_ slot: HelpiiShortcutSlot, now: TimeInterval) {
        resetCaptureState()
        mode = HotkeyRecordingMode(slot: slot)
        armTimeout(now: now)
    }

    public mutating func cancel() {
        timeoutDeadline = nil
        resetCaptureState()
        mode = .idle
    }

    private mutating func resetCaptureState() {
        capturedVoiceHoldShortcut = nil
        voiceHoldMaxModifiersDuringPress = []
        voiceHoldPressIncludedOtherKey = false
        isVoiceHoldCaptureLocked = false
        holdCaptureHint = nil
        capturedTextTriggerShortcut = nil
        textTriggerMaxModifiersDuringPress = []
        textTriggerCurrentPressStartTime = nil
        textTriggerPendingFirstTapModifierMask = nil
        textTriggerPendingFirstTapReleaseTime = nil
        loneTapSettle = nil
        isTextTriggerCaptureLocked = false
    }

    private mutating func armTimeout(now: TimeInterval) {
        timeoutDeadline = now + ShortcutTiming.recorderTimeout
    }

    // MARK: Event routing. The return value means consumed.

    @discardableResult
    public mutating func handleFlagsChanged(_ flags: ModifierMask, now: TimeInterval) -> Bool {
        guard isRecording else { return false }
        guard !isCaptureLocked else { return true }
        if mode.usesHoldCapture {
            holdCaptureFlagsChanged(flags, now: now)
        } else {
            tapCaptureFlagsChanged(flags, now: now)
        }
        return true
    }

    @discardableResult
    public mutating func handleKeyDown(now: TimeInterval) -> Bool {
        guard isRecording else { return false }
        guard !isCaptureLocked else { return true }
        if mode.usesHoldCapture {
            if !voiceHoldMaxModifiersDuringPress.isEmpty { voiceHoldPressIncludedOtherKey = true }
            holdCaptureHint = Self.holdCaptureHintText
            armTimeout(now: now)
        } else {
            textTriggerPendingFirstTapModifierMask = nil
            textTriggerPendingFirstTapReleaseTime = nil
        }
        return true
    }

    /// keyUp is consumed with no other effect.
    @discardableResult
    public func handleKeyUp() -> Bool { isRecording }

    /// Mouse events are a no-op for the recorder.
    public func handleMouseDown() {}

    // MARK: Hold capture

    private mutating func holdCaptureFlagsChanged(_ flags: ModifierMask, now: TimeInterval) {
        let managed = flags.managedOnly
        guard managed.isEmpty else {
            voiceHoldMaxModifiersDuringPress.formUnion(managed)
            armTimeout(now: now)
            previewHoldCapture()
            return
        }
        if voiceHoldPressIncludedOtherKey {
            voiceHoldMaxModifiersDuringPress = []
            voiceHoldPressIncludedOtherKey = false
            previewHoldCapture()
        } else if let candidate = holdCandidate {
            timeoutDeadline = nil
            capturedVoiceHoldShortcut = candidate
            isVoiceHoldCaptureLocked = true
            holdCaptureHint = nil
        } else {
            voiceHoldMaxModifiersDuringPress = []
            previewHoldCapture()
        }
    }

    private var holdCandidate: VoiceHoldShortcut? {
        voiceHoldMaxModifiersDuringPress.isEmpty ? nil : VoiceHoldShortcut(modifierMask: voiceHoldMaxModifiersDuringPress)
    }

    private mutating func previewHoldCapture() { capturedVoiceHoldShortcut = holdCandidate }

    // MARK: Tap capture

    private mutating func tapCaptureFlagsChanged(_ flags: ModifierMask, now: TimeInterval) {
        let managed = flags.managedOnly
        guard !managed.isEmpty else {
            tapCaptureRelease(now: now)
            return
        }
        if textTriggerCurrentPressStartTime == nil { textTriggerCurrentPressStartTime = now }
        textTriggerMaxModifiersDuringPress.formUnion(managed)
        if let pending = textTriggerPendingFirstTapModifierMask, !pending.isSuperset(of: textTriggerMaxModifiersDuringPress) {
            textTriggerPendingFirstTapModifierMask = nil
            textTriggerPendingFirstTapReleaseTime = nil
            loneTapSettle = nil
        }
        armTimeout(now: now)
        capturedTextTriggerShortcut = VoiceHoldShortcut(modifierMask: textTriggerMaxModifiersDuringPress)
    }

    private mutating func tapCaptureRelease(now: TimeInterval) {
        let maxMask = textTriggerMaxModifiersDuringPress
        guard !maxMask.isEmpty else {
            textTriggerCurrentPressStartTime = nil
            return
        }
        defer {
            textTriggerMaxModifiersDuringPress = []
            textTriggerCurrentPressStartTime = nil
        }
        let start = textTriggerCurrentPressStartTime
        let duration = start.map { now - $0 } ?? 0
        if duration > ShortcutTiming.recorderTapMaximumHold {
            lockTapCapture(VoiceHoldShortcut(modifierMask: maxMask))
            return
        }
        if let pending = textTriggerPendingFirstTapModifierMask,
           let firstRelease = textTriggerPendingFirstTapReleaseTime,
           pending == maxMask,
           (start ?? now) - firstRelease <= ShortcutTiming.recorderTapMaximumGap {
            lockTapCapture(VoiceHoldShortcut(modifierMask: maxMask, triggerKind: .doubleTapModifier))
            return
        }
        textTriggerPendingFirstTapModifierMask = maxMask
        textTriggerPendingFirstTapReleaseTime = now
        capturedTextTriggerShortcut = VoiceHoldShortcut(modifierMask: maxMask, triggerKind: .doubleTapModifier)
        armTimeout(now: now)
        loneTapSettle = LoneTapSettle(deadline: now + ShortcutTiming.recorderLoneTapSettle, mask: maxMask)
    }

    private mutating func lockTapCapture(_ shortcut: VoiceHoldShortcut) {
        timeoutDeadline = nil
        loneTapSettle = nil
        textTriggerPendingFirstTapModifierMask = nil
        textTriggerPendingFirstTapReleaseTime = nil
        capturedTextTriggerShortcut = shortcut
        isTextTriggerCaptureLocked = true
    }

    // MARK: Timers

    /// Fires every deadline at or before `now`, earliest first.
    public mutating func advance(to now: TimeInterval) {
        while let deadline = nextDeadline, deadline <= now {
            if let settle = loneTapSettle, settle.deadline == deadline {
                loneTapSettle = nil
                loneTapSettleFired(mask: settle.mask)
            } else {
                timeoutDeadline = nil
                timeoutFired()
            }
        }
    }

    private mutating func timeoutFired() {  // A live preview counts as captured.
        if capturedVoiceHoldShortcut == nil, capturedTextTriggerShortcut == nil { cancel() }
    }

    private mutating func loneTapSettleFired(mask: ModifierMask) {
        guard textTriggerPendingFirstTapModifierMask == mask,
              !isTextTriggerCaptureLocked,
              textTriggerCurrentPressStartTime == nil
        else { return }
        lockTapCapture(VoiceHoldShortcut(modifierMask: mask))
    }
}
