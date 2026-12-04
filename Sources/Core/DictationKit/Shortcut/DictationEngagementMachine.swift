import Foundation

public enum DictationShortcutTransition: Sendable, Equatable {
    case none
    case pressed
    case released
}

/// Pure press and release timing for the dictation shortcut. The controller performs the effects; the two work items
/// live with the controller, and this type tracks whether each is pending so every threshold can be tested without a
/// run loop.
public struct DictationEngagementMachine: Sendable, Equatable {
    public enum Engagement: Int, Sendable, Equatable {
        case idle = 0
        case holding = 1
        case handsFreeLocked = 2
    }

    public enum StartReason: Sendable, Equatable {
        case hold
        case handsFreeToggle
    }

    public enum Effect: Sendable, Equatable {
        /// Run the start gate. Report a session that became active with `sessionStarted(_:now:)`.
        case attemptStart(StartReason)
        case finishSession
        case showHandsFreeLabel(playLockChime: Bool)
        case cancelBounceRelease
        case cancelQuickTapFinish
        case scheduleBounceRelease(after: TimeInterval)
        case scheduleQuickTapFinish(after: TimeInterval)
        case log(String)
    }

    public static let bounceThreshold: TimeInterval = 0.08
    /// Hold versus quick tap, and the quick-tap finish delay.
    public static let quickTapWindow: TimeInterval = 0.4
    /// The hold value used when no press start is recorded.
    public static let missingStartHold: TimeInterval = 1.4

    public static let bounceLogMessage = "ignored a key bounce; the hold continues"

    public private(set) var engagement: Engagement = .idle
    public private(set) var holdPressStartTime: Date?
    public private(set) var isBounceReleasePending = false
    public private(set) var isQuickTapFinishPending = false
    public private(set) var shouldIgnoreNextRelease = false
    /// `activeSessionUsedHandsFree`. Survives `resetPressState()`, because delivery reports it after the reset.
    public private(set) var usedHandsFree = false

    public init() {}

    public mutating func press(now: Date) -> [Effect] {
        if isBounceReleasePending {
            isBounceReleasePending = false
            return [.cancelBounceRelease, .log(Self.bounceLogMessage)]
        }
        if isQuickTapFinishPending {
            isQuickTapFinishPending = false
            lockHandsFree()
            return [.cancelQuickTapFinish, .showHandsFreeLabel(playLockChime: true)]
        }
        switch engagement {
        case .handsFreeLocked:
            engagement = .idle
            shouldIgnoreNextRelease = true
            return [.finishSession]
        case .idle:
            return [.attemptStart(.hold)]
        case .holding:
            return []
        }
    }

    public mutating func release(now: Date, isDedicatedHandsFree: Bool, isOnboardingTutorialActive: Bool) -> [Effect] {
        if shouldIgnoreNextRelease {
            shouldIgnoreNextRelease = false
            return []
        }
        guard engagement == .holding else { return [] }

        let hold = holdPressStartTime.map { now.timeIntervalSince($0) } ?? Self.missingStartHold
        if hold < Self.bounceThreshold, !isBounceReleasePending {
            isBounceReleasePending = true
            return [.scheduleBounceRelease(after: Self.bounceThreshold)]
        }

        holdPressStartTime = nil
        if hold >= Self.quickTapWindow || isDedicatedHandsFree || isOnboardingTutorialActive {
            engagement = .idle
            return [.finishSession]
        }
        isQuickTapFinishPending = true
        return [.scheduleQuickTapFinish(after: Self.quickTapWindow)]
    }

    public mutating func bounceReleaseFired(now: Date, isDedicatedHandsFree: Bool, isOnboardingTutorialActive: Bool) -> [Effect] {
        isBounceReleasePending = false
        return release(now: now, isDedicatedHandsFree: isDedicatedHandsFree, isOnboardingTutorialActive: isOnboardingTutorialActive)
    }

    /// The microphone keeps recording during the 0.4 s window, so this is what ends a quick tap.
    public mutating func quickTapFinishFired() -> [Effect] {
        isQuickTapFinishPending = false
        engagement = .idle
        return [.finishSession]
    }

    public mutating func handsFreeToggle() -> [Effect] {
        switch engagement {
        case .idle:
            return [.attemptStart(.handsFreeToggle)]
        case .holding:
            let hadQuickTap = isQuickTapFinishPending
            isQuickTapFinishPending = false
            lockHandsFree()
            var effects: [Effect] = hadQuickTap ? [.cancelQuickTapFinish] : []
            effects.append(.showHandsFreeLabel(playLockChime: true))
            return effects
        case .handsFreeLocked:
            engagement = .idle
            return [.finishSession]
        }
    }

    /// The start gate made a session active. Sessions already running do not count; the gate does nothing for them.
    public mutating func sessionStarted(_ reason: StartReason, now: Date) -> [Effect] {
        switch reason {
        case .hold:
            engagement = .holding
            holdPressStartTime = now
            return []
        case .handsFreeToggle:
            engagement = .handsFreeLocked
            usedHandsFree = true
            return [.showHandsFreeLabel(playLockChime: false)]
        }
    }

    /// Session start clears `activeSessionUsedHandsFree`, the first step of starting a session.
    public mutating func sessionWillStart() {
        usedHandsFree = false
    }

    /// Which every reset and cancel path runs.
    public mutating func resetPressState() {
        isQuickTapFinishPending = false
        isBounceReleasePending = false
        holdPressStartTime = nil
        shouldIgnoreNextRelease = false
        engagement = .idle
    }

    private mutating func lockHandsFree() {
        holdPressStartTime = nil
        engagement = .handsFreeLocked
        usedHandsFree = true
    }
}

/// The two facts the dedicated check reads from a stored shortcut. ShortcutsKit owns the full type.
public struct DictationShortcutDescriptor: Sendable, Equatable {
    public var modifierMask: UInt
    public var isDoubleTap: Bool

    public init(modifierMask: UInt, isDoubleTap: Bool) {
        self.modifierMask = modifierMask
        self.isDoubleTap = isDoubleTap
    }
}

public enum DictationHandsFreeRouting {
    /// False means the monitor gets no hands-free shortcut, and hands-free comes only from press and release timing.
    /// The defaults are not dedicated: both slots are fn + control and hands-free is a double tap.
    public static func isDedicated(handsFree: DictationShortcutDescriptor, dictation: DictationShortcutDescriptor) -> Bool {
        !(handsFree.isDoubleTap && handsFree.modifierMask == dictation.modifierMask)
    }
}
