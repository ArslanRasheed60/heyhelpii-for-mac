import Foundation

public enum OnboardingTutorialStep: Int, CaseIterable, Sendable, Hashable, Comparable {
    case micCheck, speakerCheck, voiceHello, helpiiInterview, drawDemo, drawToAsk, helpiiDrive, textMode, emailDraft
    case dictation, finale

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var analyticsName: String {
        switch self {
        case .micCheck: return "mic_check"
        case .speakerCheck: return "speaker_check"
        case .voiceHello: return "voice_hello"
        case .helpiiInterview: return "helpii_interview"
        case .drawDemo: return "draw_demo"
        case .drawToAsk: return "draw_to_ask"
        case .helpiiDrive: return "helpii_drive"
        case .textMode: return "text_mode"
        case .emailDraft: return "email_draft"
        case .dictation: return "dictation"
        case .finale: return "finale"
        }
    }

    /// `emailDraft` is always hidden; the two draw steps hide on the new-agents demo run.
    public func isHidden(demoRun: Bool) -> Bool {
        switch self {
        case .emailDraft: return true
        case .drawDemo, .drawToAsk: return demoRun
        default: return false
        }
    }

    /// Finale's gate returns true before this table is consulted.
    public var allowsPushToTalk: Bool {
        switch self {
        case .voiceHello, .helpiiInterview, .drawDemo, .drawToAsk, .helpiiDrive, .emailDraft: return true
        default: return false
        }
    }

    public var completesOnTurn: Bool { self == .voiceHello || self == .drawToAsk }

    public var hasScriptedRelease: Bool { self == .helpiiDrive || self == .emailDraft }

    public var autoAdvances: Bool {
        switch self {
        case .speakerCheck, .drawToAsk, .dictation, .finale: return true
        default: return false
        }
    }

    public var autoAdvanceDelay: Double {
        switch self {
        case .textMode, .emailDraft, .dictation: return 3.6
        default: return 1.6
        }
    }

    public var completionLine: String? {
        switch self {
        case .micCheck: return "loud and clear ٩(◕‿◕)۶"
        case .speakerCheck: return "much better. now you'll actually hear me ヽ(^o^)ノ"
        case .voiceHello: return "nice to meet you (◠‿◠)"
        case .helpiiInterview: return "thanks for the chat (◕‿◕)"
        case .drawDemo, .finale: return nil
        case .drawToAsk: return "exactly. marked and understood (¬‿¬)"
        case .helpiiDrive: return "and i can do that in any app. just ask me to do it for you (•̀ᴗ•́)و"
        case .textMode: return "found it. that box is always a double-tap away ( ˘▽˘)"
        case .emailDraft: return "drafted from your screen (◠‿◠)"
        case .dictation: return "that works in every text field on your Mac ᕕ( ᐛ )ᕗ"
        }
    }
}

public enum OnboardingTutorialPhase: Hashable, Sendable {
    case inactive
    case invitePresented
    case running(OnboardingTutorialStep)

    public var runningStep: OnboardingTutorialStep? {
        if case .running(let step) = self { return step }
        return nil
    }

    public var isActive: Bool { self != .inactive }
}

public enum TutorialEndReason: String, Sendable, Hashable {
    case finished, skipped
    case popupSuppressed = "popup_suppressed"
}

/// Fixed lines for the cursor bubble.
public enum TourLines {
    public static let composerRefusal = "oops, tour first. you can send it as soon as we're done!"
    public static let shortcutRefusal = "one sec! the shortcut is all yours once i wrap up."
    public static let interviewExitThanks = "Thanks for telling me. I'll set things up while you wrap up the tour."

    public static func finish(shortcut: String) -> String {
        "that's it! i'm all yours now. hold \(shortcut.lowercased()) and im here. pick up a new skill, get notes on a design, start a research agent, anything!"
    }

    public static func skip(shortcut: String) -> String {
        "skipping? bold move. good luck out there. whenever you need me, press \(shortcut.lowercased())"
    }

    public static func revealEnd(keys: String) -> String { "(^_^) hold \(keys) and ask me something." }
}

public enum TourTiming {
    public static let completionBubble = 2.5
    public static let endBubble = 5.0
    public static let refusalRateLimit = 6.0
    public static let pttReleaseMinimumHold = 0.5
    public static let micMonitorStartDelay = 0.8
    public static let composerAutoDismiss = 3.0
    public static let composerAdvanceDelay = 2.0
    public static let textTurnPoll = 0.2
    public static let textTurnSettle = 0.5
    public static let drawTurnPoll = 0.25
    public static let drawTurnSettle = 0.6
    public static let showMeFade = 1.25
    public static let speakerStepThreshold: Float = 0.02
    public static let speakerFixThreshold: Float = 0.05
    public static let speakerPoll = 0.5
    public static let speakerButtonVolume: Float = 0.5
    public static let dictationFocusDelay = 0.5
}
