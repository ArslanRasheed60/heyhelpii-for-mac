import Foundation

public enum CallPresenceReason: String, Equatable, Sendable, CaseIterable {
    case cameraInUse = "camera_in_use"
    case microphoneInUseByAnotherApp = "microphone_in_use_by_another_app"
    case meetingWindowOnScreen = "meeting_window_on_screen"
}

public enum FocusModeReason: Equatable, Sendable, CustomStringConvertible {
    case manuallyEnabled(String)
    case scheduled(String)
    case shownInMenuBar(String)

    public static let doNotDisturbIdentifier = "com.apple.donotdisturb.mode.default"

    public var modeIdentifier: String {
        switch self {
        case .manuallyEnabled(let id), .scheduled(let id), .shownInMenuBar(let id): return id
        }
    }

    public var description: String {
        switch self {
        case .manuallyEnabled(let id): return "manual " + id
        case .scheduled(let id): return "scheduled " + id
        case .shownInMenuBar(let id): return "menu bar " + id
        }
    }

    /// Identifier equality whatever the case tag. Work, Personal and Sleep are not DND.
    public var isDoNotDisturb: Bool { modeIdentifier == Self.doNotDisturbIdentifier }
}

public enum QuietContextReason: Equatable, Sendable {
    case onCall(CallPresenceReason)
    case doNotDisturb

    public var logValue: String {
        switch self {
        case .onCall(let reason): return "call_" + reason.rawValue
        case .doNotDisturb: return "do_not_disturb"
        }
    }
}

/// Gates only. Quiet never stops work, never mutes running speech and keeps no backlog.
public enum QuietRules {
    /// A non-DND Focus yields nil.
    public static func reason(call: CallPresenceReason?, focus: FocusModeReason?) -> QuietContextReason? {
        if let call { return .onCall(call) }
        if let focus, focus.isDoNotDisturb { return .doNotDisturb }
        return nil
    }

    /// Spoken job-finished cue.
    public static func suppressesJobFinishedCue(reason: QuietContextReason?, isScheduledRoutineRun: Bool) -> Bool {
        switch reason {
        case .none: return false
        case .doNotDisturb: return isScheduledRoutineRun
        case .onCall: return true
        }
    }

    /// Job finish text bubble: the same rule plus the text announcements key.
    public static func suppressesJobFinishBubble(reason: QuietContextReason?, isScheduledRoutineRun: Bool,
                                                 textAnnouncementsEnabled: Bool) -> Bool {
        !textAnnouncementsEnabled || suppressesJobFinishedCue(reason: reason, isScheduledRoutineRun: isScheduledRoutineRun)
    }

    /// Skill ready bubble and routine bubble.
    public static func suppressesAnnouncementBubble(reason: QuietContextReason?, textAnnouncementsEnabled: Bool) -> Bool {
        !textAnnouncementsEnabled || reason != nil
    }

    /// Skill ready chime (kind 4 at 0.7): any quiet reason.
    public static func suppressesSkillReadyChime(reason: QuietContextReason?) -> Bool { reason != nil }

    public static let routineBubbleSeconds = 8.0
    public static let skillReadyChimeVolume = 0.7
}

/// Both keys default to true when absent.
public struct AnnouncementPreferences {
    public static let voiceKey = "HelpiiAgentVoiceAnnouncementsEnabled"
    public static let textKey = "HelpiiAgentCursorTextAnnouncementsEnabled"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }
    public var voiceEnabled: Bool { defaults.object(forKey: Self.voiceKey) as? Bool ?? true }
    public var textEnabled: Bool { defaults.object(forKey: Self.textKey) as? Bool ?? true }
}
