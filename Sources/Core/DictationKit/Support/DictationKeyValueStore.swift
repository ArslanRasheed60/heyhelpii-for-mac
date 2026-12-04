import Foundation

/// The small part of `UserDefaults` dictation uses.
public protocol DictationKeyValueStore: AnyObject {
    func string(forKey key: String) -> String?
    func bool(forKey key: String) -> Bool
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: DictationKeyValueStore {}

/// Stored key names. Never rename them: saved settings live under these.
public enum DictationDefaultsKey {
    public static let language = "HelpiiDictationLanguage"
    public static let autoDetect = "HelpiiDictationAutoDetect"
    public static let customWords = "HelpiiDictationCustomWords"
    public static let claudeSeeded = "helpii.dictation.claudeSeeded.v1"
    public static let accountNameSeeded = "helpii.dictation.accountNameSeeded.v1"
    public static let lastCompletedAt = "helpii.dictation.lastCompletedAt.v1"
    public static let announcementSeen = "helpii.dictationAnnouncement.seen.v1"
    public static let announcementTrackingInitialized = "helpii.dictationAnnouncement.trackingInitialized.v1"
    public static let announcementExistingUser = "helpii.dictationAnnouncement.existingUser.v1"
    public static let onboardingCompleted = "helpii.onboarding.completed.v2"
}
