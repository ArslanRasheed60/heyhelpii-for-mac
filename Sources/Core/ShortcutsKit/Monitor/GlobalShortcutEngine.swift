import Foundation

/// What the monitor watches. The hands-free slot is nil unless a dedicated shortcut is configured.
public struct ShortcutBindings: Hashable, Sendable {
    public var voice: VoiceHoldShortcut
    public var text: VoiceHoldShortcut
    public var dictation: VoiceHoldShortcut
    public var handsFree: VoiceHoldShortcut?

    public init(voice: VoiceHoldShortcut, text: VoiceHoldShortcut, dictation: VoiceHoldShortcut, handsFree: VoiceHoldShortcut?) {
        self.voice = voice
        self.text = text
        self.dictation = dictation
        self.handsFree = handsFree
    }

    /// A hands-free double tap on dictation's own mask is driven by press and release timing in the dictation
    /// controller, not by the monitor. So at defaults the monitor has no hands-free shortcut.
    public init(configuration: HotkeyConfigurationState) {
        voice = configuration.voiceHold
        text = configuration.textTrigger
        dictation = configuration.dictationHold
        handsFree = configuration.handsFreeDictation.isDoubleTapVariant(of: configuration.dictationHold)
            ? nil
            : configuration.handsFreeDictation
    }

    public var isDedicatedHandsFreeShortcutConfigured: Bool { handsFree != nil }
}

/// `GlobalPushToTalkShortcutMonitor`'s handler as a pure value. A host feeds it tap and local monitor events with the
/// time and activity counters, and publishes the outputs in order.
public struct GlobalShortcutEngine: Equatable, Sendable {
    public var bindings: ShortcutBindings

    public private(set) var isShortcutCurrentlyPressed = false
    public private(set) var isDictationShortcutCurrentlyPressed = false
    public private(set) var isHandsFreeDictationShortcutCurrentlyPressed = false
    public private(set) var isTextTriggerComboCurrentlyPressed = false
    /// Read by the idle time helper.
    public private(set) var lastObservedKeyboardActivityTime: TimeInterval?

    private var shiftOptionChordPressStartTime: TimeInterval?
    private var previousFlags: ModifierMask = []
    private var controlTaps = ControlTapCounter()
    private var textTriggerDoubleTapDetector = ModifierDoubleTapDetector()
    private var handsFreeDictationDoubleTapDetector = ModifierDoubleTapDetector()

    public init(bindings: ShortcutBindings) {
        self.bindings = bindings
    }

    /// Clears all press and tap state. No release is published.
    public mutating func reset() {
        isShortcutCurrentlyPressed = false
        isDictationShortcutCurrentlyPressed = false
        isHandsFreeDictationShortcutCurrentlyPressed = false
        isTextTriggerComboCurrentlyPressed = false
        shiftOptionChordPressStartTime = nil
        previousFlags = []
        controlTaps.reset()
        resetDetectors()
    }

    private mutating func resetDetectors() {
        textTriggerDoubleTapDetector.reset()
        handsFreeDictationDoubleTapDetector.reset()
    }

    public mutating func handle(
        _ event: ShortcutInputEvent,
        now: TimeInterval,
        activity: ModifierTapActivitySnapshot = ModifierTapActivitySnapshot()
    ) -> [ShortcutOutput] {
        var idle = HotkeyRecorderMachine()
        return handle(event, now: now, activity: activity, recorder: &idle)
    }

    public mutating func handle(
        _ event: ShortcutInputEvent,
        now: TimeInterval,
        activity: ModifierTapActivitySnapshot = ModifierTapActivitySnapshot(),
        recorder: inout HotkeyRecorderMachine
    ) -> [ShortcutOutput] {
        // Step 1. The local path also stamps keyDown; keys only ever arrive through it.
        if event.kind == .flagsChanged || event.kind == .keyDown { lastObservedKeyboardActivityTime = now }

        // Step 2: while recording, shortcuts are suspended.
        if recorder.isRecording {
            routeToRecorder(event, now: now, recorder: &recorder)
            reset()
            return []
        }

        // Step 3
        if event.kind.isMouseDown { return handleMouseDown(event) }

        // Step 4
        let independent = event.flags.independentFlags
        var outputs: [ShortcutOutput] = []

        handleVoice(event, into: &outputs)
        handleDictation(event, into: &outputs)
        handleHandsFree(event, independent: independent, now: now, activity: activity, into: &outputs)
        handleText(event, independent: independent, now: now, activity: activity, into: &outputs)

        // Step 9
        if event.kind == .flagsChanged {
            handleShiftOptionTap(independent, now: now, into: &outputs)
            previousFlags = independent
        }
        return outputs
    }

    private func routeToRecorder(_ event: ShortcutInputEvent, now: TimeInterval, recorder: inout HotkeyRecorderMachine) {
        switch event.kind {
        case .flagsChanged: recorder.handleFlagsChanged(event.flags.independentFlags, now: now)
        case .keyDown: recorder.handleKeyDown(now: now)
        case .keyUp: recorder.handleKeyUp()
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: recorder.handleMouseDown()
        }
    }

    private mutating func handleMouseDown(_ event: ShortcutInputEvent) -> [ShortcutOutput] {
        guard let location = event.location else { return [] }
        var outputs: [ShortcutOutput] = [.mouseDown(location)]
        if event.kind == .leftMouseDown {
            outputs.append(.leftMouseDown(location))
            if event.flags.independentFlags == .option { outputs.append(.optionClick(location)) }
        }
        shiftOptionChordPressStartTime = nil
        controlTaps.reset()
        resetDetectors()
        return outputs
    }

    // Step 5
    private mutating func handleVoice(_ event: ShortcutInputEvent, into outputs: inout [ShortcutOutput]) {
        let transition = bindings.voice.transition(for: event, isPressed: isShortcutCurrentlyPressed)
        guard transition != .none else { return }
        isShortcutCurrentlyPressed = transition == .pressed
        outputs.append(.voice(transition))
    }

    // Step 6
    private mutating func handleDictation(_ event: ShortcutInputEvent, into outputs: inout [ShortcutOutput]) {
        let mask = bindings.dictation.modifierMask
        if mask == bindings.voice.modifierMask || mask == bindings.text.modifierMask {
            if isDictationShortcutCurrentlyPressed {
                isDictationShortcutCurrentlyPressed = false
                outputs.append(.dictation(.released))
            }
            return
        }
        let transition = bindings.dictation.transition(for: event, isPressed: isDictationShortcutCurrentlyPressed)
        guard transition != .none else { return }
        isDictationShortcutCurrentlyPressed = transition == .pressed
        outputs.append(.dictation(transition))
    }

    // Step 7
    private mutating func handleHandsFree(
        _ event: ShortcutInputEvent,
        independent: ModifierMask,
        now: TimeInterval,
        activity: ModifierTapActivitySnapshot,
        into outputs: inout [ShortcutOutput]
    ) {
        guard let handsFree = bindings.handsFree,
              handsFree.modifierMask != bindings.voice.modifierMask,
              handsFree.modifierMask != bindings.text.modifierMask,
              handsFree.modifierMask != bindings.dictation.modifierMask
        else {
            isHandsFreeDictationShortcutCurrentlyPressed = false
            handsFreeDictationDoubleTapDetector.reset()
            return
        }
        if handsFree.triggerKind == .doubleTapModifier {
            isHandsFreeDictationShortcutCurrentlyPressed = false
            if event.kind == .flagsChanged {
                let fired = handsFreeDictationDoubleTapDetector.process(
                    current: independent, previous: previousFlags, target: handsFree.modifierMask, now: now, activity: activity
                )
                if fired { outputs.append(.handsFreeDictationToggle) }
            } else if event.kind.isKey {
                handsFreeDictationDoubleTapDetector.reset()
            }
        } else {
            handsFreeDictationDoubleTapDetector.reset()
            let transition = handsFree.transition(for: event, isPressed: isHandsFreeDictationShortcutCurrentlyPressed)
            if transition == .pressed {
                isHandsFreeDictationShortcutCurrentlyPressed = true
                outputs.append(.handsFreeDictationToggle)
            } else if transition == .released {
                isHandsFreeDictationShortcutCurrentlyPressed = false
            }
        }
    }

    // Step 8. The Control counter runs for every text configuration, so a triple tap always registers.
    private mutating func handleText(
        _ event: ShortcutInputEvent,
        independent: ModifierMask,
        now: TimeInterval,
        activity: ModifierTapActivitySnapshot,
        into outputs: inout [ShortcutOutput]
    ) {
        let text = bindings.text
        if text.triggerKind == .doubleTapModifier {
            isTextTriggerComboCurrentlyPressed = false
            if event.kind == .flagsChanged {
                runControlTapCounter(independent, now: now, activity: activity, into: &outputs)
                if text.modifierMask != .control {
                    let fired = textTriggerDoubleTapDetector.process(
                        current: independent, previous: previousFlags, target: text.modifierMask, now: now, activity: activity
                    )
                    if fired { outputs.append(.textTriggerPressed) }
                }
            } else if event.kind.isKey {
                textTriggerDoubleTapDetector.reset()
                controlTaps.reset()
            }
        } else {
            if event.kind == .flagsChanged {
                runControlTapCounter(independent, now: now, activity: activity, into: &outputs)
            } else if event.kind.isKey {
                controlTaps.reset()
            }
            let transition = text.transition(for: event, isPressed: isTextTriggerComboCurrentlyPressed)
            if transition == .pressed {
                isTextTriggerComboCurrentlyPressed = true
                outputs.append(.textTriggerPressed)
            } else if transition == .released {
                isTextTriggerComboCurrentlyPressed = false
            }
        }
    }

    private mutating func runControlTapCounter(
        _ independent: ModifierMask,
        now: TimeInterval,
        activity: ModifierTapActivitySnapshot,
        into outputs: inout [ShortcutOutput]
    ) {
        switch controlTaps.process(flags: independent, previous: previousFlags, now: now, activity: activity) {
        case .none:
            break
        case .secondTap:
            if bindings.text.triggerKind == .doubleTapModifier, bindings.text.modifierMask == .control {
                outputs.append(.textTriggerPressed)
            }
        case .thirdTap:
            outputs.append(.alwaysOnVoiceModeToggle)
        }
    }

    private mutating func handleShiftOptionTap(_ current: ModifierMask, now: TimeInterval, into outputs: inout [ShortcutOutput]) {
        if current == [.shift, .option] {
            if shiftOptionChordPressStartTime == nil { shiftOptionChordPressStartTime = now }
        } else if current.isEmpty, let start = shiftOptionChordPressStartTime {
            shiftOptionChordPressStartTime = nil
            if now - start <= ShortcutTiming.shiftOptionTapMaximum { outputs.append(.shiftOptionTap) }
        } else if !current.isEmpty, current != .shift, current != .option {
            shiftOptionChordPressStartTime = nil
        }
    }
}
