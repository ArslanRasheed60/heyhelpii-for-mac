import CoreGraphics
import Foundation

/// `NSScreenNumber` read from a screen's device description.
public typealias NotchDisplayIdentifier = UInt32

/// The live events, declared in tag order.
public enum NotchLiveEvent: Hashable, Sendable {
    case activityCustomStatus(label: String)
    case dictation(label: String, isRecording: Bool)
    case agentMultiActivity(longestLabel: String, count: Int)
    case handoffSent(targetDisplayName: String)
    case handoffQueued(count: Int)
    case dictionaryWordLearned(word: String)
    case dictationCopiedToClipboard(title: String)
    case voiceReplyMutedCopiedToClipboard(title: String)
    case microphoneTrouble(title: String, subtitle: String, showsSettingsAction: Bool)
    case documentFolderAccessDenied(subtitle: String, showsDontShowAgain: Bool)
    case meetingCountdown(title: String, startsAt: Date, hasJoinAction: Bool)
    case helpiiUpdate(railKey: String, kind: HelpiiNotchUpdateKind)
    case helpiiDriveConsent(id: UUID)
    case onboardingTutorialResume(showsContinueButton: Bool)
    case skillPinned(count: Int)
    case restingMark(isCursorDocked: Bool)
    case agentPeek(listContentHeight: CGFloat)
    case activityListening
    case activityThinking
    case activitySpeaking
    case agentTask
    case sidecarLearningSuggestion
    case spotifyVoiceTip
    case helpiiDriving
    case onboardingTutorialInvite
    case morningSuggestions
    case introHatchPeek
    case introSkillPing
    case dockedIdle

    public var tag: Int {
        switch self {
        case .activityCustomStatus: 0
        case .dictation: 1
        case .agentMultiActivity: 2
        case .handoffSent: 3
        case .handoffQueued: 4
        case .dictionaryWordLearned: 5
        case .dictationCopiedToClipboard: 6
        case .voiceReplyMutedCopiedToClipboard: 7
        case .microphoneTrouble: 8
        case .documentFolderAccessDenied: 9
        case .meetingCountdown: 0xb
        case .helpiiUpdate: 0xc
        case .helpiiDriveConsent: 0xd
        case .onboardingTutorialResume: 0xe
        case .skillPinned: 0x10
        case .restingMark: 0x11
        case .agentPeek: 0x12
        case .activityListening: 0x13
        case .activityThinking: 0x14
        case .activitySpeaking: 0x15
        case .agentTask: 0x16
        case .sidecarLearningSuggestion: 0x18
        case .spotifyVoiceTip: 0x19
        case .helpiiDriving: 0x1a
        case .onboardingTutorialInvite: 0x1b
        case .morningSuggestions: 0x1c
        case .introHatchPeek: 0x1d
        case .introSkillPing: 0x1e
        case .dockedIdle: 0x1f
        }
    }

    /// `agentPeek` payload is always 0 and never used for sizing.
    public static let agentPeekDefault = NotchLiveEvent.agentPeek(listContentHeight: 0)

    /// Mapping from the root switch to the strip phase. Only these events host `NotchActivitySurface`.
    public var activityPhase: NotchActivityPhase? {
        switch self {
        case .activityCustomStatus(let label): .custom(label: label)
        case .dictation(let label, let isRecording): .dictation(label: label, isRecording: isRecording)
        case .agentMultiActivity(_, let count): .agentMulti(count: count)
        case .activityListening: .listening
        case .activityThinking: .thinking
        case .activitySpeaking: .speaking
        case .dockedIdle, .introHatchPeek: .docked
        default: nil
        }
    }
}

/// Single-payload enum whose witness tags are 0 live event, 1 idle, 2 pinned, 3 input, 4 response.
public enum NotchPresentation: Hashable, Sendable {
    case liveEvent(NotchLiveEvent)
    case idle
    case onboardingPinned
    case textInput
    case textResponse

    public var tag: Int {
        switch self {
        case .liveEvent: 0
        case .idle: 1
        case .onboardingPinned: 2
        case .textInput: 3
        case .textResponse: 4
        }
    }

    public var isAgentPeek: Bool {
        if case .liveEvent(.agentPeek) = self { return true }
        return false
    }

    public var liveEvent: NotchLiveEvent? {
        if case .liveEvent(let event) = self { return event }
        return nil
    }

    /// Suggestion cards wait while one of these is open.
    public var isExpanded: Bool {
        switch self {
        case .onboardingPinned, .textInput, .textResponse: true
        case .liveEvent(.agentPeek): true
        default: false
        }
    }

    /// Surfaces hidden on a display that hosts a fullscreen app.
    public var isAmbient: Bool {
        switch self {
        case .idle: true
        case .liveEvent(let event):
            switch event {
            case .agentMultiActivity, .skillPinned, .restingMark, .agentTask, .dockedIdle: true
            default: false
            }
        default: false
        }
    }

    /// `X` in the hover tick: text surfaces do not migrate between displays.
    public var isTextSurface: Bool {
        self == .textInput || self == .textResponse
    }

    public static let agentPeek = NotchPresentation.liveEvent(.agentPeekDefault)
}

/// The Swift enum needs no such encoding.
public enum NotchActivityPhase: Hashable, Sendable {
    case custom(label: String)
    case agentMulti(count: Int)
    case dictation(label: String, isRecording: Bool)
    case listening
    case thinking
    case speaking
    case docked
}

/// `HelpiiNotchUpdate.Kind`: 0 `needs_you`, 1 `failed`, 2 `done`.
public enum HelpiiNotchUpdateKind: String, Hashable, Sendable, CaseIterable {
    case needsYou = "needs_you"
    case failed
    case done
}

public enum NotchVoiceState: UInt8, Hashable, Sendable, CaseIterable {
    case idle = 0
    case listening = 1
    case processing = 2
    case responding = 3
}

/// `OnboardingTutorialStep` raw values.
public enum OnboardingTutorialStep: UInt8, Hashable, Sendable, CaseIterable {
    case micCheck = 0
    case speakerCheck
    case voiceHello
    case helpiiInterview
    case drawDemo
    case drawToAsk
    case helpiiDrive
    case textMode
    case emailDraft
    case dictation
    case finale
}

/// `OnboardingTutorialPhase`: 0 to 10 running, 0x0b inactive, 0x0c invite presented.
public enum OnboardingTutorialPhase: Hashable, Sendable {
    case running(OnboardingTutorialStep)
    case inactive
    case invitePresented

    public var runningStep: OnboardingTutorialStep? {
        if case .running(let step) = self { return step }
        return nil
    }
}
