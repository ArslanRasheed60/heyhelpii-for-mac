import Foundation

public enum OutputSilenceKind: Sendable, Equatable {
    case muted
    case zeroVolume
    case notSilent
}

/// The default output device, as far as silence is concerned. `CoreAudioOutputVolume` is the real one.
public protocol OutputVolumeDevice: AnyObject {
    /// `nil` when there is no default output device.
    var hasDefaultOutput: Bool { get }
    /// `nil` when the device has no mute property.
    func readMuted() -> Bool?
    /// `nil` when the device has no volume property.
    func readVolume() -> Float?
    func writeMuted(_ muted: Bool)
    func writeVolume(_ volume: Float)
    func sendSystemMuteKeyToggle()
}

public enum SilentSpeakerPolicy {
    public static let zeroVolumeThreshold: Float = 0.0005
    public static let noticeSeconds = 10.0
    public static let restoredVolume: Float = 0.5  // "Set volume to 50%"
    public static let restoreAnalyticsReason = "restore audible output"
    /// How long the check may block before it counts as not silent.
    public static let checkTimeoutSeconds = 0.25

    /// Muted wins over zero. No device, or a volume that cannot be read, is not silent.
    public static func silence(of device: any OutputVolumeDevice) -> OutputSilenceKind {
        guard device.hasDefaultOutput else { return .notSilent }
        if device.readMuted() == true { return .muted }
        guard let volume = device.readVolume() else { return .notSilent }
        return volume <= zeroVolumeThreshold ? .zeroVolume : .notSilent
    }

    /// Asked once per response at first audio. Skipped for a text turn, and when the host's unknown predicate holds.
    public static func shouldSuppress(isTextTurn: Bool, predicateHolds: Bool, silence: OutputSilenceKind) -> Bool {
        guard !isTextTurn, !predicateHolds else { return false }
        return silence != .notSilent
    }

    /// Property write, then a volume-rewrite nudge, then the system mute key as a last resort. Returns the step that
    /// took.
    @discardableResult
    public static func unmute(_ device: any OutputVolumeDevice, telemetry: VoiceTelemetry = .silent) -> UnmuteStep {
        device.writeMuted(false)
        if device.readMuted() != true {
            telemetry.log("[SystemVolume] unmute worked via the property write")
            return .propertyWrite
        }
        if let volume = device.readVolume() {
            device.writeVolume(volume)
            if device.readMuted() != true {
                telemetry.log("[SystemVolume] unmute worked via a volume rewrite")
                return .volumeRewrite
            }
        }
        telemetry.log("[SystemVolume] unmute: property writes did not stick — sending the system mute key toggle")
        device.sendSystemMuteKeyToggle()
        return .muteKey
    }

    public enum UnmuteStep: Sendable, Equatable {
        case propertyWrite, volumeRewrite, muteKey
    }

    /// Makes a silent output audible, for the notice's action.
    public static func restoreAudibleOutput(_ device: any OutputVolumeDevice, telemetry: VoiceTelemetry = .silent) {
        switch silence(of: device) {
        case .muted: unmute(device, telemetry: telemetry)
        case .zeroVolume: device.writeVolume(restoredVolume)
        case .notSilent: break
        }
    }
}

/// `NotchMutedSpeakerVoiceReplySurface`'s copy. At finish: the reply goes to the clipboard and this shows for 10 s.
public struct SilentSpeakerNotice: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case unmute, setVolumeToHalf
    }

    public var title: String
    public var subtitle: String
    public var actionTitle: String?
    public var action: Action?
    public var seconds: Double
    /// What the app copies to the clipboard before showing this.
    public var clipboardText: String

    public static func make(kind: OutputSilenceKind, replyText: String) -> SilentSpeakerNotice {
        var notice = SilentSpeakerNotice(
            title: VoiceCopy.silentOtherTitle, subtitle: VoiceCopy.silentSubtitle, actionTitle: nil, action: nil,
            seconds: SilentSpeakerPolicy.noticeSeconds, clipboardText: replyText)
        switch kind {
        case .muted:
            notice.title = VoiceCopy.silentMutedTitle
            notice.actionTitle = VoiceCopy.silentMutedAction
            notice.action = .unmute
        case .zeroVolume:
            notice.title = VoiceCopy.silentZeroTitle
            notice.actionTitle = VoiceCopy.silentZeroAction
            notice.action = .setVolumeToHalf
        case .notSilent:
            break
        }
        return notice
    }
}
