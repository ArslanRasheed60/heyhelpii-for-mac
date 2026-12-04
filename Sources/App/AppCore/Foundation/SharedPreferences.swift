import HelpiiModel
import CursorMotionKit
import Foundation
import SettingsKit
import VoiceKit

/// Own-event tag on `CGEventField.eventSourceUserData`. One value for every package that posts or filters synthetic
/// input. ShortcutsKit, TakeoverKit, DictationKit and DrawingHost each declare it; the spine's tests fail if they ever
/// differ.
public enum OwnEventTag {
    public static let value: Int64 = 0x4F48_4344
}

/// The defaults keys more than one feature reads. Names stay with the package that owns them; this only gathers those shared
/// across features, so a feature does not import another feature's package to spell a key. Keys used by one feature are not here.
public enum SharedPreferenceKey {
    public static let cursorColorHex = SettingsKey.cursorColorHex  // Surfaces, Work
    public static let cursorEnabled = CursorDefaultsKeys.cursorEnabled  // Surfaces, Work
    public static let cursorDocked = CursorDefaultsKeys.docked  // Surfaces, Work
    public static let dockIcon = SettingsKey.dockIcon  // Work, shell
    /// The composer's Read aloud switch, `NotchPreferencesKey.libraryModeEnabled`. Absent is off. Companion reads it for each typed turn.
    public static let readAloud = "HelpiiLibraryModeEnabled"
    public static let showInScreenRecordings = SettingsKey.showInScreenRecordings  // Work, Companion, Surfaces
    public static let showInScreenRecordingsDefault = SettingsKey.showInScreenRecordingsDefault
    public static let asksBeforeDriving = SettingsKey.asksBeforeDriving  // Companion.
    public static let autoApproveExtraUsage = SettingsKey.autoApproveExtraUsage  // Work.
    public static let autoApproveExtraUsageDefault = SettingsKey.autoApproveExtraUsageDefault
    public static let asksBeforeDrivingDefault = SettingsKey.asksBeforeDrivingDefault
    public static let asksBeforeCommands = SettingsKey.asksBeforeCommands  // Shell: the approval queue.
    public static let asksBeforeCommandsDefault = SettingsKey.asksBeforeCommandsDefault
    public static let voiceCaptions = VoiceDefaultsKey.voiceCaptions  // Companion, Work
    public static let selectedVoice = VoiceDefaultsKey.selectedVoice  // Companion, Work
    public static let selectedSpeechSpeed = VoiceDefaultsKey.selectedSpeechSpeed  // Companion, Work
    public static let selectedMicrophone = VoiceDefaultsKey.selectedMicrophone  // Companion, Work
    public static let firstVoiceTurnCompleted = VoiceDefaultsKey.firstVoiceTurnCompleted  // Companion, Surfaces
    public static let dictationLanguage = SettingsKey.dictationLanguage  // Companion, Work
    public static let dictationCustomWords = SettingsKey.dictationCustomWords  // Companion, Work
    public static let agentFolder = SettingsKey.agentFolder  // Work, Companion
    public static let agentVoiceAnnouncements = SettingsKey.agentVoiceAnnouncements  // Work, Companion
    public static let agentCursorTextAnnouncements = SettingsKey.agentCursorTextAnnouncements  // Work, Surfaces
    public static let drawingSounds = SettingsKey.drawingSounds  // Companion, Surfaces, Work
    public static let streamMode = SettingsKey.streamMode  // Companion, Work
    public static let screenToAnthropic = ScreenDisclosure.screenSharingEnabledDefaultsKey  // Companion, Work
    public static let agentHarnessModel = ModelDefaultsKeys.agentHarnessModel  // Companion, Work
    public static let oneBrainModel = ModelDefaultsKeys.oneBrainModel  // Companion, Work
    /// Host's `isSetupDone`. EdgeDeckKit names it; Companion and Surfaces gate on it.
    public static let onboardingCompleted = "helpii.onboarding.completed.v2"
}
