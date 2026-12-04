import Foundation

/// Key-value persistence behind every settings page.
public protocol SettingsKeyValueStore: AnyObject {
    func bool(forKey key: String) -> Bool?
    func string(forKey key: String) -> String?
    func double(forKey key: String) -> Double?
    func stringArray(forKey key: String) -> [String]?
    func date(forKey key: String) -> Date?
    func set(_ value: Bool, forKey key: String)
    func set(_ value: String, forKey key: String)
    func set(_ value: Double, forKey key: String)
    func set(_ value: [String], forKey key: String)
    func set(_ value: Date, forKey key: String)
    func remove(forKey key: String)
}

public final class UserDefaultsSettingsStore: SettingsKeyValueStore {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func bool(forKey key: String) -> Bool? { defaults.object(forKey: key) as? Bool }
    public func string(forKey key: String) -> String? { defaults.string(forKey: key) }
    public func double(forKey key: String) -> Double? { defaults.object(forKey: key) as? Double }
    public func stringArray(forKey key: String) -> [String]? { defaults.stringArray(forKey: key) }
    public func date(forKey key: String) -> Date? { defaults.object(forKey: key) as? Date }
    public func set(_ value: Bool, forKey key: String) { defaults.set(value, forKey: key) }
    public func set(_ value: String, forKey key: String) { defaults.set(value, forKey: key) }
    public func set(_ value: Double, forKey key: String) { defaults.set(value, forKey: key) }
    public func set(_ value: [String], forKey key: String) { defaults.set(value, forKey: key) }
    public func set(_ value: Date, forKey key: String) { defaults.set(value, forKey: key) }
    public func remove(forKey key: String) { defaults.removeObject(forKey: key) }
}

public final class InMemorySettingsStore: SettingsKeyValueStore {
    public private(set) var values: [String: Any] = [:]

    public init(_ values: [String: Any] = [:]) {
        self.values = values
    }

    public func bool(forKey key: String) -> Bool? { values[key] as? Bool }
    public func string(forKey key: String) -> String? { values[key] as? String }
    public func double(forKey key: String) -> Double? { values[key] as? Double }
    public func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    public func date(forKey key: String) -> Date? { values[key] as? Date }
    public func set(_ value: Bool, forKey key: String) { values[key] = value }
    public func set(_ value: String, forKey key: String) { values[key] = value }
    public func set(_ value: Double, forKey key: String) { values[key] = value }
    public func set(_ value: [String], forKey key: String) { values[key] = value }
    public func set(_ value: Date, forKey key: String) { values[key] = value }
    public func remove(forKey key: String) { values[key] = nil }
}

public enum SettingsKey {
    public static let dockIcon = "isHelpiiDockIconEnabled"
    public static let showInScreenRecordings = "screenShareDemoModeEnabled"
    public static let showInScreenRecordingsDefault = false
    public static let tutorialCompletedAt = "helpii.onboarding.tutorialCompletedAt.v1"
    public static let voiceCaptions = "HelpiiScreenDrawingVoiceCaptions"
    public static let voiceLanguageCodes = "selectedVoiceLanguageCodes"
    public static let voiceID = "selectedRealtimeVoiceID"
    public static let speechSpeed = "selectedRealtimeSpeechSpeed"
    public static let microphoneDeviceID = "selectedMicrophoneCaptureDeviceID"
    public static let dictationLanguage = "HelpiiDictationLanguage"
    public static let dictationAutoDetect = "HelpiiDictationAutoDetect"
    public static let dictationCustomWords = "HelpiiDictationCustomWords"
    public static let cursorColorHex = "overlayCursorColorHex"
    public static let agentFolder = "userSelectedAgentWorkingDirectoryPath"
    public static let proactiveSuggestions = "HelpiiProactiveAgentSuggestionsEnabled"
    public static let agentVoiceAnnouncements = "HelpiiAgentVoiceAnnouncementsEnabled"
    public static let agentCursorTextAnnouncements = "HelpiiAgentCursorTextAnnouncementsEnabled"
    public static let observedAutomationTargets = "AgentPermissionInspector.observedGrantedAutomationTargets"
    public static let skillsInNotch = "HelpiiSkillPinnedNotchStateEnabled"
    public static let upcomingMeetings = "HelpiiUpcomingMeetingsEnabled"
    public static let onboardingLanguageStep = "HelpiiOnboardingLanguageStepEnabled"
    public static let oneBrainModel = "HelpiiOneBrainModelKey"
    public static let oneBrainKeepsScreens = "HelpiiOneBrainKeepsScreensInHistory"
    public static let streamMode = "HelpiiStreamMode"
    public static let drawingSounds = "HelpiiScreenDrawingSounds"
    public static let drawingPenSounds = "HelpiiScreenDrawingPenSounds"
    public static let transparentPanes = "HelpiiTransparentPanesEnabled"
    public static let agentLabelsInActivityStrip = "HelpiiShowAgentLabelsInActivityStrip"
    public static let shakeToDetach = "isShakeToDetachEnabled"
    public static let morningPaper = "HelpiiMorningPaperEnabled"
    /// Off, a job asks before each further segment with the card's "Needs more agent messages".
    public static let autoApproveExtraUsage = "HelpiiAgentAutoApproveExtraUsage"
    public static let autoApproveExtraUsageDefault = true
    /// Off, a drive starts as soon as they ask, with no card.
    public static let asksBeforeDriving = "HeyHelpiiAsksBeforeDriving"
    public static let asksBeforeDrivingDefault = true
    /// On, a shell command or an outside tool action waits for a yes on an approval card.
    public static let asksBeforeCommands = "HeyHelpiiAsksBeforeCommands"
    public static let asksBeforeCommandsDefault = true
    /// Set only by `defaults write`.
    public static let localDeveloperSection = "HeyHelpiiDeveloperSectionEnabled"
}

/// Defaults-only overrides with no settings row.
public struct HiddenPreferences {
    private let store: SettingsKeyValueStore

    public init(store: SettingsKeyValueStore) {
        self.store = store
    }

    public var isStreamModeEnabled: Bool { store.bool(forKey: SettingsKey.streamMode) ?? false }
    public var areDrawingSoundsEnabled: Bool { store.bool(forKey: SettingsKey.drawingSounds) ?? true }
    /// False whenever drawing sounds are off.
    public var areDrawingPenSoundsEnabled: Bool {
        areDrawingSoundsEnabled && (store.bool(forKey: SettingsKey.drawingPenSounds) ?? false)
    }
    public var areTransparentPanesEnabled: Bool { store.bool(forKey: SettingsKey.transparentPanes) ?? true }
    public var showsAgentLabelsInActivityStrip: Bool { store.bool(forKey: SettingsKey.agentLabelsInActivityStrip) ?? false }
    public var isShakeToDetachEnabled: Bool { store.bool(forKey: SettingsKey.shakeToDetach) ?? false }
    public var isMorningPaperEnabled: Bool { store.bool(forKey: SettingsKey.morningPaper) ?? false }
}
