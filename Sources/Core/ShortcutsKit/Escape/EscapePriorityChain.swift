import Foundation

/// Everything the Escape chain reads.
public struct EscapeSurfaceState: Equatable, Sendable {
    /// `HelpiiTakeOverController.Phase`: offered, driving, idle.
    public enum TakeOver: Equatable, Sendable {
        case inactive, offered, driving
    }

    /// 1. `NotchSystemOverlayCoordinator` interaction active: before `pendingUntil`, or engaged with overlay windows present.
    public var isSystemOverlayInteractionActive = false
    /// 2. `HelpiiTakeOverController` state.
    public var takeOver: TakeOver = .inactive
    public var isOnboardingInterviewSendOffInProgress = false
    /// 5. `HelpiiLessonPlayer` playing.
    public var isLessonPlaying = false
    /// 6. Proactive adjustment listening.
    public var isProactiveAdjustmentListening = false
    /// 7. `pushToTalkPressStartTime` set.
    public var isPushToTalkHeld = false
    /// 8. Agent follow-up voice capture.
    public var isAgentFollowUpVoiceCaptureActive = false
    /// 9. A dictation session is active.
    public var isDictationActive = false
    /// 10. Notch document tab shown.
    public var isNotchDocumentTabShown = false
    /// 11. `expandedReplyEntryID` set, notch tab 1, notch expanded.
    public var isExpandedReplyShown = false
    public var isOnboardingTurnInFlight = false
    /// 12, 13, 15 and the full interrupt: `CompanionVoiceState` is processing (2) or responding (3).
    public var isVoiceActive = false
    public var isNotchChatSessionOpen = false
    /// 13, 15. A notch text response is in progress.
    public var isNotchTextResponseInProgress = false
    /// 14, 15. Onboarding video showing.
    public var isOnboardingVideoShowing = false
    /// 14, 15. Notch text input showing.
    public var isNotchTextInputShowing = false
    /// 14, 15. Response card shown.
    public var isResponseCardShowing = false
    /// 14, 15. `isAlwaysOnVoiceModeEnabled`.
    public var isAlwaysOnVoiceModeActive = false
    /// 14, 15. Realtime follow-up capture active.
    public var isRealtimeFollowUpActive = false
    /// 14, 15. Live drawing visible.
    public var isLiveDrawingVisible = false
    /// Gate on the `page-clear` sound.
    public var areDrawingSoundsEnabled = true
    public var hasGuidedTargetOrAnnotation = false

    public init() {}

    var isResponseOrCardActive: Bool { isNotchTextResponseInProgress || isResponseCardShowing }
    var isAlwaysOnOrFollowUpActive: Bool { isAlwaysOnVoiceModeActive || isRealtimeFollowUpActive }
    var isVoiceOrLiveDrawingActive: Bool { isVoiceActive || isLiveDrawingVisible }
    public var fullInterruptHasWork: Bool { isVoiceOrLiveDrawingActive || hasGuidedTargetOrAnnotation }
}

/// What the app shell must do, in order.
public enum EscapeEffect: Hashable, Sendable {
    case declineTakeOverOffer(reason: String)
    case takeBackFromTakeOver(reason: String)
    case abortOnboardingReveal
    case stopLesson
    case cancelProactiveAdjustment
    case cancelPushToTalk
    case cancelAgentFollowUpVoiceCapture
    case cancelDictation
    case closeNotchDocument
    case collapseExpandedReply
    case cancelNotchTextResponse
    case clearLiveReply
    case closeNotchChatSession(reason: String)
    case playChime(kind: Int, volume: Double)
    case skipOnboardingVideo
    case noteOnboardingVideoEscapePress(pressType: String)
    case closeNotchTextInput
    case dismissResponseCard
    case cancelCurrentResponseTask
    case stopAlwaysOnOrFollowUp
    case playPageClear(volume: Double)
    case fullInterrupt

    /// Resolve each one against a fresh `EscapeSurfaceState`; they expand into the plain cases above and never reach
    /// the app shell.
    case closeNotchTextInputIfShowing
    case stopNotchTextAndCards
    case playPageClearIfDrawingVisible
    case fullInterruptIfActive

    public func resolved(against surfaces: EscapeSurfaceState) -> [EscapeEffect] {
        switch self {
        case .closeNotchTextInputIfShowing:
            return surfaces.isNotchTextInputShowing ? [.closeNotchTextInput] : []
        case .stopNotchTextAndCards:
            guard surfaces.isResponseOrCardActive else { return [] }
            var effects: [EscapeEffect] = []
            if surfaces.isNotchTextResponseInProgress { effects.append(.cancelNotchTextResponse) }
            if surfaces.isResponseCardShowing { effects.append(.dismissResponseCard) }
            effects.append(.cancelCurrentResponseTask)
            return effects
        case .playPageClearIfDrawingVisible:
            return surfaces.isLiveDrawingVisible && surfaces.areDrawingSoundsEnabled
                ? [.playPageClear(volume: EscapePriorityChain.pageClearVolume)]
                : []
        case .fullInterruptIfActive:
            return surfaces.fullInterruptHasWork ? [.fullInterrupt] : []
        default:
            return [self]
        }
    }
}

public struct EscapeDecision: Hashable, Sendable {
    /// The row of the priority table that matched, 1 to 16.
    public let step: Int
    /// True means Escape does not reach the frontmost app.
    public let consumed: Bool
    public let effects: [EscapeEffect]

    public init(step: Int, consumed: Bool, effects: [EscapeEffect] = []) {
        self.step = step
        self.consumed = consumed
        self.effects = effects
    }
}

/// Double press memory of the chain (`onboardingRevealEscapeArmedAt`, `onboardingSkipEscapeArmedAt`).
public struct EscapeArmState: Hashable, Sendable {
    public fileprivate(set) var onboardingRevealEscapeArmedAt: TimeInterval?
    public fileprivate(set) var onboardingSkipEscapeArmedAt: TimeInterval?

    public init() {}

    public var isOnboardingSkipEscapeArmed: Bool { onboardingSkipEscapeArmedAt != nil }

    /// The disarm task clears the arm only if the date has not changed.
    public mutating func disarmSkip(ifArmedAt date: TimeInterval) {
        if onboardingSkipEscapeArmedAt == date { onboardingSkipEscapeArmedAt = nil }
    }
}

/// The 16-step priority chain as a pure ordered decision. The first match wins.
public enum EscapePriorityChain {
    /// `page-clear` volume on Escape.
    public static let pageClearVolume = 0.55
    /// Generic chime kind 3 at 0.7 when Escape closes the chat.
    public static let chatCloseChime = EscapeEffect.playChime(kind: 3, volume: 0.7)

    public static func decide(_ s: EscapeSurfaceState, arms: inout EscapeArmState, now: TimeInterval) -> EscapeDecision {
        if s.isSystemOverlayInteractionActive { return EscapeDecision(step: 1, consumed: false) }

        // Reads the phase tag: 0 offered, 1 driving. The companion-core table has the two labels swapped.
        switch s.takeOver {
        case .offered: return EscapeDecision(step: 2, consumed: true, effects: [.declineTakeOverOffer(reason: "no_escape")])
        case .driving: return EscapeDecision(step: 2, consumed: true, effects: [.takeBackFromTakeOver(reason: "escape")])
        case .inactive: break
        }

        if s.isOnboardingInterviewSendOffInProgress {
            if let armed = arms.onboardingRevealEscapeArmedAt, now - armed <= ShortcutTiming.escapeDoublePressWindow {
                arms.onboardingRevealEscapeArmedAt = nil
                return EscapeDecision(step: 4, consumed: true, effects: [.abortOnboardingReveal])
            }
            arms.onboardingRevealEscapeArmedAt = now
            return EscapeDecision(step: 4, consumed: true)
        }

        if s.isLessonPlaying { return EscapeDecision(step: 5, consumed: true, effects: [.stopLesson]) }
        if s.isProactiveAdjustmentListening { return EscapeDecision(step: 6, consumed: true, effects: [.cancelProactiveAdjustment]) }
        if s.isPushToTalkHeld { return EscapeDecision(step: 7, consumed: true, effects: [.cancelPushToTalk]) }

        if s.isAgentFollowUpVoiceCaptureActive {
            arms.onboardingSkipEscapeArmedAt = nil
            return EscapeDecision(step: 8, consumed: true, effects: [.cancelAgentFollowUpVoiceCapture])
        }
        if s.isDictationActive {
            arms.onboardingSkipEscapeArmedAt = nil
            return EscapeDecision(step: 9, consumed: true, effects: [.cancelDictation])
        }

        if s.isNotchDocumentTabShown { return EscapeDecision(step: 10, consumed: true, effects: [.closeNotchDocument]) }
        if s.isExpandedReplyShown { return EscapeDecision(step: 11, consumed: true, effects: [.collapseExpandedReply]) }

        if s.isOnboardingTurnInFlight, s.isVoiceActive {
            arms.onboardingSkipEscapeArmedAt = nil
            return EscapeDecision(step: 12, consumed: false)
        }

        if s.isNotchChatSessionOpen {
            arms.onboardingSkipEscapeArmedAt = nil
            let effects: [EscapeEffect] = s.isNotchTextResponseInProgress || s.isVoiceActive
                ? [.cancelNotchTextResponse, .fullInterruptIfActive, .clearLiveReply]
                : [.closeNotchChatSession(reason: "escape"), chatCloseChime]
            return EscapeDecision(step: 13, consumed: true, effects: effects)
        }

        let anythingElseActive = s.isNotchTextInputShowing || s.isResponseOrCardActive
            || s.isAlwaysOnOrFollowUpActive || s.isVoiceOrLiveDrawingActive

        if s.isOnboardingVideoShowing, !anythingElseActive {
            if let armed = arms.onboardingSkipEscapeArmedAt, now - armed <= ShortcutTiming.escapeDoublePressWindow {
                arms.onboardingSkipEscapeArmedAt = nil
                return EscapeDecision(step: 14, consumed: true, effects: [
                    .noteOnboardingVideoEscapePress(pressType: "confirmed_skip"),
                    .skipOnboardingVideo,
                ])
            }
            arms.onboardingSkipEscapeArmedAt = now
            return EscapeDecision(step: 14, consumed: true, effects: [
                .noteOnboardingVideoEscapePress(pressType: "armed_skip"),
            ])
        }

        arms.onboardingSkipEscapeArmedAt = nil
        guard s.isOnboardingVideoShowing || anythingElseActive else {
            return EscapeDecision(step: 16, consumed: false)
        }

        var effects: [EscapeEffect] = []
        if s.isOnboardingVideoShowing { effects.append(.skipOnboardingVideo) }
        effects.append(.closeNotchTextInputIfShowing)
        effects.append(.stopNotchTextAndCards)
        if s.isAlwaysOnOrFollowUpActive { effects.append(.stopAlwaysOnOrFollowUp) }
        effects.append(.playPageClearIfDrawingVisible)
        effects.append(.fullInterruptIfActive)
        return EscapeDecision(step: 15, consumed: true, effects: effects)
    }
}

/// The two press-time fields Escape touches.
public struct PushToTalkHoldTracker: Hashable, Sendable {
    public enum ReleaseOutcome: Hashable, Sendable {
        /// Escape cancelled this press: its release is swallowed once.
        case suppressedAfterEscape
        case noPress
        /// Held under 0.5 s: nothing is sent.
        case tooShort(held: TimeInterval)
        case send(held: TimeInterval)
    }

    public private(set) var pressStartTime: TimeInterval?
    public private(set) var suppressReleaseAfterEscape = false

    public init() {}

    public var isHeld: Bool { pressStartTime != nil }

    public mutating func press(now: TimeInterval) {
        suppressReleaseAfterEscape = false
        pressStartTime = now
    }

    public mutating func cancelForEscape() {
        suppressReleaseAfterEscape = true
        pressStartTime = nil
    }

    public mutating func release(now: TimeInterval) -> ReleaseOutcome {
        if suppressReleaseAfterEscape {
            suppressReleaseAfterEscape = false
            return .suppressedAfterEscape
        }
        guard let start = pressStartTime else { return .noPress }
        pressStartTime = nil
        let held = now - start
        return held < ShortcutTiming.pushToTalkMinimumHold ? .tooShort(held: held) : .send(held: held)
    }
}
