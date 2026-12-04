import CoreGraphics
import Foundation

/// `title` is drawn small and `subtitle` large.
public struct MicrophoneTroubleNotice: Hashable, Sendable {
    public var title: String
    public var subtitle: String
    public var showsMicrophoneSettingsAction: Bool

    public init(title: String, subtitle: String, showsMicrophoneSettingsAction: Bool) {
        self.title = title
        self.subtitle = subtitle
        self.showsMicrophoneSettingsAction = showsMicrophoneSettingsAction
    }
}

public struct NotchDocumentAccessNotice: Hashable, Sendable {
    public var subtitle: String
    public var showsDontShowAgain: Bool

    public init(subtitle: String, showsDontShowAgain: Bool) {
        self.subtitle = subtitle
        self.showsDontShowAgain = showsDontShowAgain
    }
}

/// `UpcomingMeetingPrimaryActionKind`; the button's title is.
public enum NotchMeetingActionKind: String, Hashable, Sendable {
    case join, open, directions

    public var title: String {
        switch self {
        case .join: "Join"
        case .open: "Open"
        case .directions: "Get directions"
        }
    }
}

public struct NotchMeetingCountdown: Hashable, Sendable {
    public var title: String
    public var startsAt: Date
    /// True when the meeting has a join URL.
    public var hasJoinAction: Bool

    public init(title: String, startsAt: Date, hasJoinAction: Bool) {
        self.title = title
        self.startsAt = startsAt
        self.hasJoinAction = hasJoinAction
    }
}

/// `HelpiiNotchUpdates.current`, the fields the resolver copies.
public struct HelpiiNotchUpdateSummary: Hashable, Sendable {
    public var railKey: String
    public var kind: HelpiiNotchUpdateKind

    public init(railKey: String, kind: HelpiiNotchUpdateKind) {
        self.railKey = railKey
        self.kind = kind
    }
}

/// The host refreshes it, then calls `recompute`.
public struct NotchCompanionSnapshot: Equatable, Sendable {
    // Onboarding gates.
    /// Whether the person is signed in. The host decides what this means.
    public var isAuthenticated = false
    public var hasCompletedOnboarding = false
    public var permissionsGranted = false
    public var hasAcknowledgedPermissionIntro = false
    public var hasDismissedPreSignInIntro = false
    public var tutorialPhase: OnboardingTutorialPhase = .inactive
    /// `companion.onboardingTutorialComposerCountdownArmedAt`: when the tour's typing step armed its 3 second
    /// auto-close; the composer's close button starts its ring from it. Nil once typed in, closed or fired.
    public var tutorialComposerCountdownArmedAt: Date?
    public var isOnboardingIntroActive = false
    public var isOnboardingIntroSequenceActive = false
    public var isOnboardingTourFlagSet = false
    public var isOnboardingTourSecondFlagSet = false
    public var isOnboardingRevealHoldingHome = false
    public var isOnboardingInterviewSendOffInProgress = false
    public var hasModalWindow = false
    /// Tutorial window visible on screen.
    public var isTutorialPanelVisible = false

    /// It takes the reply's place so the held agent peek and its card can show.
    public var isApprovalWaiting = false

    // Text reply path.
    public var notchTextResponseInProgress = false
    /// The chat's last message is under 90 s old and no reply has come after it. Leaving the Chat tab then keeps the
    /// session open.
    public var isChatHistoryBusy = false
    public var notchTextResponseStreamingText = ""
    public var notchTextResponseHasFinishedStreaming = false
    public var notchActivityCustomStatusLabel: String?
    /// The main window is showing chat.
    public var mainWindowShowsChat = false

    // Drive.
    public var driveConsentID: UUID?
    public var isDriving = false

    // Cards and notices.
    public var mutedVoiceReplyNoticeTitle: String?
    public var microphoneNotice: MicrophoneTroubleNotice?
    public var clipboardNoticeTitle: String?
    public var helpiiUpdate: HelpiiNotchUpdateSummary?
    public var meetingCountdown: NotchMeetingCountdown?
    public var documentNotice: NotchDocumentAccessNotice?
    public var learnedDictationWord: String?
    public var isSpotifyVoiceTipActive = false
    public var hasSidecarLearningSuggestion = false

    /// `_activeMorningSuggestionsNotice != nil`, the source the dismiss rearm tests.
    public var hasMorningSuggestionsNotice = false
    public var isMorningNoticeNarrating = false
    public var hasActiveMorningNotice = false
    /// Decisions may ungate it.
    public var isMorningInviteEligible = false

    /// Voice overlay `isShowing` hides the voice pill in row 7.
    public var isVoiceOverlayShowing = false

    // Resting strips.
    /// How many skills are active.
    public var activeSkillCount = 0
    public var skillPinnedStateEnabled = false
    public var isRestingMarkAllowed = false
    public var isHelpiiCursorDocked = false
    public var isHelpiiCursorFlying = false

    public init() {}

    public var isTutorialActive: Bool { tutorialPhase != .inactive }

    public var isTutorialStepLocked: Bool {
        switch tutorialPhase {
        case .inactive: false
        // Folds this to "no step", which passes both step tests.
        case .invitePresented: true
        case .running(let step): step != .finale && step != .helpiiInterview
        }
    }

    public var shouldShowPreSignInIntro: Bool {
        !hasDismissedPreSignInIntro && (!isAuthenticated || !hasCompletedOnboarding)
    }

    public var tutorialBlocksHover: Bool {
        isOnboardingIntroActive
            || isOnboardingIntroSequenceActive
            || isOnboardingTourFlagSet
            || isOnboardingTourSecondFlagSet
            || isOnboardingRevealHoldingHome
            || isOnboardingInterviewSendOffInProgress
            || isTutorialActive
    }

    /// The fully onboarded user. Typed replies from here on go to chat.
    public var routesRepliesToChatWhenOnboarded: Bool {
        isAuthenticated && hasCompletedOnboarding && !isTutorialActive && !isOnboardingIntroActive
    }

    /// Without its `preSign` term being separately needed.
    public var isReadyForPeek: Bool {
        isAuthenticated && hasCompletedOnboarding && permissionsGranted && !shouldShowPreSignInIntro
    }

    public var isCursorRestingInDock: Bool { isHelpiiCursorDocked && !isHelpiiCursorFlying }
}
