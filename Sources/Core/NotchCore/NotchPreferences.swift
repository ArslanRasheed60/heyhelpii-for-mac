import Foundation

/// `NotchPreferencesKey` raw names, kept exactly. NotchCore reads the first three.
public enum NotchPreferencesKey: String, CaseIterable, Sendable {
    case streamMode = "HelpiiStreamMode"
    case showAgentLabelsInActivityStrip = "HelpiiShowAgentLabelsInActivityStrip"
    case skillPinnedNotchStateEnabled = "HelpiiSkillPinnedNotchStateEnabled"
    case proactiveCapsLockDebugTriggerEnabled = "HelpiiProactiveCapsLockDebugTriggerEnabled"
    case morningSuggestionsDebugCadence = "helpii.morningSuggestions.debugCadence.v1"
    case proactiveAgentSuggestionsEnabled = "HelpiiProactiveAgentSuggestionsEnabled"
    case libraryModeEnabled = "HelpiiLibraryModeEnabled"
    case dictationLanguage = "HelpiiDictationLanguage"
    case dictationAutoDetect = "HelpiiDictationAutoDetect"
    case dictationCustomWords = "HelpiiDictationCustomWords"
    case agentAutoApproveExtraUsage = "HelpiiAgentAutoApproveExtraUsage"
    case agentVoiceAnnouncementsEnabled = "HelpiiAgentVoiceAnnouncementsEnabled"
    case agentCursorTextAnnouncementsEnabled = "HelpiiAgentCursorTextAnnouncementsEnabled"
    case upcomingMeetingsEnabled = "HelpiiUpcomingMeetingsEnabled"
    case onboardingLanguageStepEnabled = "HelpiiOnboardingLanguageStepEnabled"
    case morningPaperEnabled = "HelpiiMorningPaperEnabled"
}

/// The hidden flags the notch logic reads.
public struct NotchPreferences: Equatable, Sendable {
    public var streamMode = false
    public var showAgentLabels = false
    public var skillPinnedStateEnabled = false

    public init(
        streamMode: Bool = false,
        showAgentLabels: Bool = false,
        skillPinnedStateEnabled: Bool = false
    ) {
        self.streamMode = streamMode
        self.showAgentLabels = showAgentLabels
        self.skillPinnedStateEnabled = skillPinnedStateEnabled
    }

    /// `lookup` is `UserDefaults.bool(forKey:)` or a test double.
    public init(lookup: (String) -> Bool) {
        streamMode = lookup(NotchPreferencesKey.streamMode.rawValue)
        showAgentLabels = lookup(NotchPreferencesKey.showAgentLabelsInActivityStrip.rawValue)
        skillPinnedStateEnabled = lookup(NotchPreferencesKey.skillPinnedNotchStateEnabled.rawValue)
    }
}

/// Notification names, kept exactly. The app posts and observes them; this package only names them.
public enum NotchNotificationName {
    public static let showPanel = "helpiiShowPanel"
    public static let dismissPanel = "helpiiDismissPanel"
    public static let openSettings = "helpiiOpenSettings"
    public static let bringNotchToFront = "helpiiBringNotchToFront"
    public static let streamModeChanged = "helpiiNotchStreamModeChanged"
    public static let topArcFrontCardSizeChanged = "helpiiTopArcFrontCardSizeChanged"
    public static let systemWindowPickerYieldDidChange = "helpiiSystemWindowPickerYieldDidChange"
    public static let fullscreenHostDisplayChanged = "helpiiFullscreenHostDisplayChanged"
    public static let visibleSurfacesDidChange = "helpiiNotchVisibleSurfacesDidChange"
}
