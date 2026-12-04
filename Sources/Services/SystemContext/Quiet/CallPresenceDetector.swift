import Foundation

/// The machine reads behind call presence. Live version: `LiveCallPresenceProbes`.
public protocol CallPresenceProbing: Sendable {
    func isCameraRunningSomewhere() -> Bool
    func isInputDeviceRunningSomewhere() -> Bool
    /// Nil when the window list could not be read.
    func onScreenWindows() -> [WindowListEntry]?
    /// The processes using a microphone now. Nil when the system can't say, and then any running input counts as a call.
    func microphoneHolders() -> [MicrophoneHolder]?
}

extension CallPresenceProbing {
    public func microphoneHolders() -> [MicrophoneHolder]? { nil }
}

/// A process with microphone input running (`kAudioProcessPropertyIsRunningInput`).
public struct MicrophoneHolder: Equatable, Sendable {
    public var bundleIdentifier: String?
    public var pid: Int32

    public init(bundleIdentifier: String?, pid: Int32) {
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
    }

    public var label: String { bundleIdentifier.map { $0 } ?? "pid \(pid)" }
}

/// The app's own processes count the same.
public enum RecordingApps {
    public static let bundleIdentifiers: Set<String> = [
        "com.apple.garageband10", "com.apple.logic10", "com.apple.mainstage3", "com.apple.VoiceMemos", "com.apple.QuickTimePlayerX",
        "com.ableton.live", "com.rogueamoeba.audiohijack", "com.rogueamoeba.Piezo", "com.izotope.RX10", "com.bitwig.BitwigStudio",
        "com.image-line.flstudio", "com.steinberg.cubase", "com.avid.ProTools",
    ]
    public static let changelogAdditions: Set<String> = ["com.obsproject.obs-studio", "org.audacityteam.audacity"]
    public static let ownPrefixes = ["com.devfamz."]

    public static func isRecordingOrOwn(_ holder: MicrophoneHolder) -> Bool {
        guard let bundle = holder.bundleIdentifier else { return false }
        return bundleIdentifiers.contains(bundle) || changelogAdditions.contains(bundle) || ownPrefixes.contains { bundle.hasPrefix($0) }
    }
}

public enum MeetingWindowRule {
    public static let faceTimeBundleIdentifiers: Set<String> = ["com.apple.FaceTime"]
    /// The third pattern holds an en dash.
    public static let titlePatterns = ["zoom meeting", "zoom webinar", "meet \u{2013} ", "- google meet"]

    public static func matches(_ window: WindowListEntry, faceTimePIDs: Set<Int32>) -> Bool {
        guard window.isVisibleByAlpha, (window.layer ?? 0) == 0 else { return false }
        if let pid = window.ownerPID, faceTimePIDs.contains(pid) { return true }
        let title = (window.name ?? "").lowercased()
        guard !title.isEmpty else { return false }
        return titlePatterns.contains { title.contains($0) }
    }
}

public struct CallPresenceDetector: Sendable {
    private let probes: CallPresenceProbing
    private let log: ContextLog
    public init(probes: CallPresenceProbing, log: @escaping ContextLog = SystemContextLog.none) {
        self.probes = probes
        self.log = log
    }

    public static func holdersLine(_ holders: [MicrophoneHolder]) -> String {
        let names = holders.map(\.label).joined(separator: ", ")
        return holders.allSatisfy(RecordingApps.isRecordingOrOwn) && !holders.isEmpty
            ? "Microphone in use only by recorders or HeyHelpii: \(names)"
            : "Microphone held by: \(names)"
    }

    /// When the holders can't be read, or none is named, any running input still counts, as before.
    public func detect(ignoreMicrophone: Bool, faceTimePIDs: Set<Int32>) -> CallPresenceReason? {
        if probes.isCameraRunningSomewhere() { return .cameraInUse }
        if !ignoreMicrophone, probes.isInputDeviceRunningSomewhere() {
            let holders = probes.microphoneHolders() ?? []
            if !holders.isEmpty { log("CallPresence", Self.holdersLine(holders)) }
            if holders.isEmpty || holders.contains(where: { !RecordingApps.isRecordingOrOwn($0) }) { return .microphoneInUseByAnotherApp }
        }
        if let windows = probes.onScreenWindows(),
           windows.contains(where: { MeetingWindowRule.matches($0, faceTimePIDs: faceTimePIDs) }) {
            return .meetingWindowOnScreen
        }
        return nil
    }
}

/// App state that decides whether the microphone check is skipped.
public struct OwnMicrophoneUse: Equatable, Sendable {
    public var isVoiceStateIdle: Bool
    public var isAlwaysOnVoiceModeEnabled: Bool
    public var isDictationSessionActive: Bool
    public init(isVoiceStateIdle: Bool, isAlwaysOnVoiceModeEnabled: Bool, isDictationSessionActive: Bool) {
        self.isVoiceStateIdle = isVoiceStateIdle
        self.isAlwaysOnVoiceModeEnabled = isAlwaysOnVoiceModeEnabled
        self.isDictationSessionActive = isDictationSessionActive
    }
    public var ignoresMicrophone: Bool { !isVoiceStateIdle || isAlwaysOnVoiceModeEnabled || isDictationSessionActive }
}
