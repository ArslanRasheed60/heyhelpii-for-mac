import Foundation

public enum ManualUpdateCheckState: Int, Equatable, Sendable { case idle = 0, checking, upToDate, foundUpdate, failed }

public struct IdleUpdateInstallConditions: Equatable, Sendable {
    public var secondsSinceHeyHelpiiWasLastBusy: Double
    public var isOnboardingInProgress = false
    public var activeAgentTaskCount = 0
    public var isVoiceTurnActive = false
    public var isRealtimeVoiceSessionOpen = false
    public var isRecordingOrDictating = false
    public var isNotchOpen = false
    public var isNotchAnswerInProgress = false
    public var isShowingSomethingOnScreen = false
    public var isDrivingTheMac = false
    public var isOnACall = false
    public var isFrontmostAppFullscreen = false
    public init(secondsSinceHeyHelpiiWasLastBusy: Double) {
        self.secondsSinceHeyHelpiiWasLastBusy = secondsSinceHeyHelpiiWasLastBusy
    }
}

public enum IdleUpdateInstallWaitReason: String, Equatable, Sendable {
    case onboardingInProgress = "onboarding_in_progress"
    case agentRunning = "agent_running"
    case voiceTurnActive = "voice_turn_active"
    case voiceSessionOpen = "voice_session_open"
    case recordingOrDictating = "recording_or_dictating"
    case notchOpen = "notch_open"
    case notchAnswerInProgress = "notch_answer_in_progress"
    case showingSomethingOnScreen = "showing_something_on_screen"
    case drivingTheMac = "driving_the_mac"
    case onACall = "on_a_call"
    case fullscreenApp = "fullscreen_app"
    case recentlyBusy = "recently_busy"

    /// Orders 1–9 reset the busy clock during evaluation; call and fullscreen do not.
    public var resetsBusyClock: Bool {
        switch self {
        case .onACall, .fullscreenApp, .recentlyBusy: return false
        default: return true
        }
    }
}

public enum IdleUpdateInstallDecision: Equatable, Sendable {
    case wait(IdleUpdateInstallWaitReason)
    case install

    public var logText: String {
        switch self {
        case .install: return "install"
        case .wait(let reason): return "wait (\(reason.rawValue))"
        }
    }
}

public enum IdleUpdatePolicy {
    public static let quietDefaultsKey = "debugIdleUpdateInstallQuietSeconds"
    public static let defaultQuietSeconds = 300.0
    public static let minimumQuietSeconds = 10.0
    public static let confirmDelaySeconds = 5.0

    /// ≤ 0 (or absent) gives 300; otherwise at least 10.
    public static func quietSeconds(debugValue: Double) -> Double {
        debugValue <= 0 ? defaultQuietSeconds : max(debugValue, minimumQuietSeconds)
    }

    public static func pollInterval(quiet: Double) -> Double { min(defaultQuietSeconds, quiet) }

    /// First match wins, table order.
    public static func decide(_ c: IdleUpdateInstallConditions, quiet: Double) -> IdleUpdateInstallDecision {
        if c.isOnboardingInProgress { return .wait(.onboardingInProgress) }
        if c.activeAgentTaskCount >= 1 { return .wait(.agentRunning) }
        if c.isVoiceTurnActive { return .wait(.voiceTurnActive) }
        if c.isRecordingOrDictating { return .wait(.recordingOrDictating) }
        if c.isRealtimeVoiceSessionOpen { return .wait(.voiceSessionOpen) }
        if c.isDrivingTheMac { return .wait(.drivingTheMac) }
        if c.isNotchAnswerInProgress { return .wait(.notchAnswerInProgress) }
        if c.isNotchOpen { return .wait(.notchOpen) }
        if c.isShowingSomethingOnScreen { return .wait(.showingSomethingOnScreen) }
        if c.isOnACall { return .wait(.onACall) }
        if c.isFrontmostAppFullscreen { return .wait(.fullscreenApp) }
        if quiet > c.secondsSinceHeyHelpiiWasLastBusy { return .wait(.recentlyBusy) }
        return .install
    }
}

/// Written when an update is ready and again at install; read on the next launch.
public struct PendingUpdateKeys {
    public static let fromKey = "pendingUpdateInstall.fromVersion"
    public static let toKey = "pendingUpdateInstall.toVersion"
    public static let timestampKey = "pendingUpdateInstall.timestamp"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }

    public func write(from: String, to: String, now: Date) {
        defaults.set(from, forKey: Self.fromKey)
        defaults.set(to, forKey: Self.toKey)
        defaults.set(now.timeIntervalSince1970, forKey: Self.timestampKey)
    }

    public struct Completed: Equatable, Sendable {
        public var from: String
        public var toRecorded: String
        public var current: String
    }

    /// Removes the keys. Non-nil only if a recorded install changed the version; a failed or skipped install leaves no message.
    public func consumeOnLaunch(currentVersion: String) -> Completed? {
        guard let from = defaults.string(forKey: Self.fromKey) else { return nil }
        let to = defaults.string(forKey: Self.toKey) ?? "unknown"
        defaults.removeObject(forKey: Self.fromKey)
        defaults.removeObject(forKey: Self.toKey)
        defaults.removeObject(forKey: Self.timestampKey)
        return from == currentVersion ? nil : Completed(from: from, toRecorded: to, current: currentVersion)
    }
}

public struct UpdateRowModel: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    /// Nil hides the button (no feed).
    public var buttonTitle: String?
    public var buttonInstalls = false
    public var buttonDisabled = false

    /// `<version text>`: the settings footer with `HeyHelpii ` replaced by `version `.
    public static func versionText(settingsFooter: String) -> String {
        settingsFooter.replacingOccurrences(of: "HeyHelpii ", with: "version ")
    }

    /// Without a feed the app must not claim to be up to date.
    public static func make(ready: Bool, updateKnown: Bool, availableVersion: String?, state: ManualUpdateCheckState,
                            versionText: String, hasFeed: Bool) -> UpdateRowModel {
        guard hasFeed else {
            return .init(title: "App updates", subtitle: "You're on \(versionText).", buttonTitle: nil)
        }
        if ready, let v = availableVersion {
            return .init(title: "Update ready to install", subtitle: "Version \(v) is ready. HeyHelpii restarts to install it.",
                         buttonTitle: "Install & Relaunch", buttonInstalls: true)
        }
        if updateKnown, let v = availableVersion {
            return .init(title: "Update available", subtitle: "Version \(v) is available to download.", buttonTitle: "Update app")
        }
        switch state {
        case .checking:
            return .init(title: "App updates", subtitle: "Checking for updates…", buttonTitle: "Checking…", buttonDisabled: true)
        case .upToDate:
            return .init(title: "App updates", subtitle: "You're up to date. \(versionText)", buttonTitle: "Check for updates")
        case .failed:
            return .init(title: "App updates", subtitle: "The update check didn't work. Try again shortly.", buttonTitle: "Check for updates")
        default:
            return .init(title: "App updates", subtitle: "You're on \(versionText).", buttonTitle: "Check for updates")
        }
    }
}

public enum UpdateCopy {
    public static let installMenuItem = "Install Update & Relaunch"
    public static let checkMenuItem = "Check for Updates…"
    public static let pillTitle = "Update app"
    public static let pillTintHex = "#F5A04B"
    public static let failedLine = "the update check didn't work. try again shortly."
    public static func upToDateLine(version: String?) -> String {
        version.map { "you're up to date, version \($0) is the newest." } ?? "you're up to date."
    }
    public static func helpMenuTitle(ready: Bool) -> String { ready ? installMenuItem : checkMenuItem }
}
