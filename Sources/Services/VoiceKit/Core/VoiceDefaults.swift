import Foundation

public enum VoiceDefaultsKey {
    public static let selectedVoice = "selectedRealtimeVoiceID"
    public static let selectedSpeechSpeed = "selectedRealtimeSpeechSpeed"
    public static let selectedLanguageCodes = "selectedVoiceLanguageCodes"
    public static let selectedMicrophone = "selectedMicrophoneCaptureDeviceID"
    public static let voiceCaptions = "HelpiiScreenDrawingVoiceCaptions"
    public static let debugSubtitles = "HelpiiScreenDrawingSubtitles"
    public static let lastSessionOpenedAt = "helpii.realtime.lastSessionOpenedAt.v1"
    public static let lastEarsUsedAt = "helpii.oneBrain.lastEarsUsedAt.v1"
    public static let firstVoiceTurnCompleted = "helpii.firstVoiceTurnCompleted.v1"
    public static let duplexVerdicts = "RealtimeDuplexAECTopologyVerdicts"

    /// Off unless a developer sets it.
    public static let handsFreeExperiment = "heyhelpii.voice.handsFreeExperiment"
}

/// A narrow read and write surface over the keys above, so a test can use a private suite.
public struct VoicePreferences: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The scripts remembered from past presses.
    public var heardScripts: HeardScripts { HeardScripts(defaults: defaults) }

    /// Dictation's language when it is not detected automatically (`HelpiiDictationAutoDetect` off), which the
    /// stray-word filter also allows.
    public var fixedDictationLanguages: [String] {
        guard !defaults.bool(forKey: "HelpiiDictationAutoDetect"), let language = defaults.string(forKey: "HelpiiDictationLanguage"), !language.isEmpty else { return [] }
        return [language]
    }

    /// Absent means off.
    public var voiceCaptionsEnabled: Bool {
        get { defaults.bool(forKey: VoiceDefaultsKey.voiceCaptions) }
        nonmutating set { defaults.set(newValue, forKey: VoiceDefaultsKey.voiceCaptions) }
    }

    public var debugSubtitlesEnabled: Bool {
        defaults.bool(forKey: VoiceDefaultsKey.debugSubtitles)
    }

    public var handsFreeExperimentEnabled: Bool {
        get { defaults.bool(forKey: VoiceDefaultsKey.handsFreeExperiment) }
        nonmutating set { defaults.set(newValue, forKey: VoiceDefaultsKey.handsFreeExperiment) }
    }

    public var selectedVoiceID: String? {
        get { defaults.string(forKey: VoiceDefaultsKey.selectedVoice) }
        nonmutating set { defaults.set(newValue, forKey: VoiceDefaultsKey.selectedVoice) }
    }

    /// Optional: absent matches the `1x` chip.
    public var selectedSpeechSpeed: Double? {
        get { defaults.object(forKey: VoiceDefaultsKey.selectedSpeechSpeed) as? Double }
        nonmutating set { defaults.set(newValue, forKey: VoiceDefaultsKey.selectedSpeechSpeed) }
    }

    public var effectiveSpeechSpeed: Double {
        selectedSpeechSpeed ?? VoiceSpeechSpeed.defaultMultiplier
    }

    /// Empty means automatic.
    public var selectedLanguageCodes: [String] {
        get { defaults.stringArray(forKey: VoiceDefaultsKey.selectedLanguageCodes) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: VoiceDefaultsKey.selectedLanguageCodes) }
    }

    public var selectedMicrophoneID: String? {
        get { defaults.string(forKey: VoiceDefaultsKey.selectedMicrophone) }
        nonmutating set { defaults.set(newValue, forKey: VoiceDefaultsKey.selectedMicrophone) }
    }

    public var hasCompletedFirstVoiceTurn: Bool {
        get { defaults.bool(forKey: VoiceDefaultsKey.firstVoiceTurnCompleted) }
        nonmutating set { defaults.set(newValue, forKey: VoiceDefaultsKey.firstVoiceTurnCompleted) }
    }

    /// The cached duplex verdicts.
    public var duplexVerdicts: DuplexTopologyVerdicts {
        get {
            guard let data = defaults.data(forKey: VoiceDefaultsKey.duplexVerdicts),
                let verdicts = try? JSONDecoder().decode(DuplexTopologyVerdicts.self, from: data)
            else { return DuplexTopologyVerdicts() }
            return verdicts
        }
        nonmutating set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: VoiceDefaultsKey.duplexVerdicts)
        }
    }

    public func noteSessionOpened(at date: Date) {
        defaults.set(date, forKey: VoiceDefaultsKey.lastSessionOpenedAt)
    }

    /// The last time a person used voice.
    public var lastSessionOpenedAt: Date? {
        defaults.object(forKey: VoiceDefaultsKey.lastSessionOpenedAt) as? Date
    }

    public func noteEarsUsed(at date: Date) {
        defaults.set(date.timeIntervalSince1970, forKey: VoiceDefaultsKey.lastEarsUsedAt)
    }

    /// Launch prewarm happens only if a session opened within seven days.
    public func shouldPrewarmAtLaunch(now: Date) -> Bool {
        guard let last = lastSessionOpenedAt else { return false }
        return now.timeIntervalSince(last) < VoiceSessionPolicy.launchPrewarmRecency
    }
}

/// Session timing that survives without a socket.
public enum VoiceSessionPolicy {
    public static let launchPrewarmRecency: TimeInterval = 604_800
    public static let idleTeardownSeconds: TimeInterval = 300
    public static let mouthIdleTeardownSeconds: TimeInterval = 1_200

    /// Brain lane iff not always-on.
    public static func usesBrainLane(isAlwaysOnVoiceModeEnabled: Bool) -> Bool {
        !isAlwaysOnVoiceModeEnabled
    }

    /// Idle teardown fires only while no agent is busy and always-on is off.
    public static func shouldTearDownIdle(
        idleSeconds: TimeInterval, isMouthSession: Bool, agentIsBusy: Bool, isAlwaysOnEnabled: Bool
    ) -> Bool {
        guard !agentIsBusy, !isAlwaysOnEnabled else { return false }
        return idleSeconds >= (isMouthSession ? mouthIdleTeardownSeconds : idleTeardownSeconds)
    }
}
