import Foundation

/// Framework-free description of an animation; the view layer maps it to SwiftUI or Core Animation.
public enum NotchAnimationCurve: Hashable, Sendable {
    case spring(response: Double, dampingFraction: Double)
    case timing(x1: Double, y1: Double, x2: Double, y2: Double, duration: Double)
    case easeOut(duration: Double)
    case linear(duration: Double)

    /// Core Animation parameters: mass 1, stiffness `(2π/response)²`, damping `4π·fraction/response`.
    public var springParameters: (mass: Double, stiffness: Double, damping: Double)? {
        guard case let .spring(response, fraction) = self else { return nil }
        let omega = 2 * Double.pi / response
        return (1, omega * omega, 4 * Double.pi * fraction / response)
    }
}

/// `NotchAnimation` statics and the root curve.
public enum NotchAnimation {
    public static let expand = NotchAnimationCurve.spring(response: 0.42, dampingFraction: 0.82)
    public static let collapse = NotchAnimationCurve.spring(response: 0.45, dampingFraction: 1.0)
    public static let surface = NotchAnimationCurve.spring(response: 0.34, dampingFraction: 0.86)
    public static let textInput = NotchAnimationCurve.spring(response: 0.2, dampingFraction: 0.9)

    public static func emphasized(duration: Double) -> NotchAnimationCurve {
        .timing(x1: 0.23, y1: 1, x2: 0.32, y2: 1, duration: duration)
    }
    public static func accelerated(duration: Double) -> NotchAnimationCurve {
        .timing(x1: 0.55, y1: 0, x2: 0.65, y2: 0.6, duration: duration)
    }
    public static func smooth(duration: Double) -> NotchAnimationCurve {
        .timing(x1: 0.32, y1: 0.72, x2: 0, y2: 1, duration: duration)
    }

    /// Applied with value `(presentation, width, height)`. Nil means no animation.
    public static func curve(
        for presentation: NotchPresentation,
        reduceMotion: Bool,
        isChatBeingResized: Bool
    ) -> NotchAnimationCurve? {
        if reduceMotion || isChatBeingResized { return nil }
        switch presentation {
        case .liveEvent(.activityListening): return nil
        case .idle: return collapse
        case .textInput: return textInput
        default: return expand
        }
    }
}

/// Which view the root shows for a presentation, and how it enters.
public enum NotchSurfaceTransition: Hashable, Sendable {
    case none
    case opacity
    case fadeScale(scale: Double, curve: NotchAnimationCurve)
}

public enum NotchSurfaceKind: Hashable, Sendable {
    case clear
    case onboarding
    case textInput
    case textResponse
    case activity(NotchActivityPhase)
    case agent
    case handoff
    case skillPinned
    case restingMark
    case sidecarLearningSuggestion
    case dictionaryLearned
    case dictationClipboard
    case mutedSpeakerVoiceReply
    case microphoneTrouble
    case documentAccess
    case helpiiUpdate
    case helpiiDrive
    case meetingCountdown
    case morningSuggestions
    case tutorialInvite
    case agentPeek
}

public enum NotchSurfaceRouter {
    public static func surface(
        for presentation: NotchPresentation,
        isOnboardingIntroSequenceActive: Bool
    ) -> NotchSurfaceKind {
        switch presentation {
        case .idle: .clear
        case .onboardingPinned: isOnboardingIntroSequenceActive ? .clear : .onboarding
        case .textInput: .textInput
        case .textResponse: .textResponse
        case .liveEvent(let event): surface(for: event)
        }
    }

    public static func surface(for event: NotchLiveEvent) -> NotchSurfaceKind {
        switch event {
        case .activityListening: .activity(.listening)
        case .activityThinking: .activity(.thinking)
        case .activitySpeaking: .activity(.speaking)
        case .dockedIdle, .introHatchPeek: .activity(.docked)
        case .activityCustomStatus(let label): .activity(.custom(label: label))
        case .dictation(let label, let isRecording): .activity(.dictation(label: label, isRecording: isRecording))
        case .agentMultiActivity(_, let count): .activity(.agentMulti(count: count))
        case .agentTask: .agent
        case .handoffSent, .handoffQueued: .handoff
        case .skillPinned: .skillPinned
        case .restingMark: .restingMark
        case .sidecarLearningSuggestion, .spotifyVoiceTip: .sidecarLearningSuggestion
        case .dictionaryWordLearned: .dictionaryLearned
        case .dictationCopiedToClipboard: .dictationClipboard
        case .voiceReplyMutedCopiedToClipboard: .mutedSpeakerVoiceReply
        case .microphoneTrouble: .microphoneTrouble
        case .documentFolderAccessDenied: .documentAccess
        case .helpiiUpdate: .helpiiUpdate
        case .helpiiDriveConsent, .helpiiDriving: .helpiiDrive
        case .meetingCountdown: .meetingCountdown
        case .morningSuggestions: .morningSuggestions
        case .onboardingTutorialInvite, .onboardingTutorialResume: .tutorialInvite
        case .agentPeek: .agentPeek
        case .introSkillPing: .clear // the ping draws in the root stack
        }
    }

    /// `T_A`, `T_B`; every transition is plain opacity under Reduce Motion.
    public static func transition(for presentation: NotchPresentation, reduceMotion: Bool) -> NotchSurfaceTransition {
        switch presentation {
        case .idle:
            return .none
        case .textInput:
            return reduceMotion ? .opacity : .fadeScale(scale: 0.92, curve: NotchAnimation.textInput)
        case .liveEvent, .onboardingPinned, .textResponse:
            return reduceMotion ? .opacity : .fadeScale(scale: 0.92, curve: NotchAnimation.surface)
        }
    }
}
