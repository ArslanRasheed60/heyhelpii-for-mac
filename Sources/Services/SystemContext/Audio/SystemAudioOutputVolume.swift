import Foundation

/// Per-element default output device access. Device id 0 means no device. Live: `LiveAudioOutputHardware`.
public protocol AudioOutputHardware: AnyObject {
    func defaultOutputDevice() -> UInt32
    func hasMute(device: UInt32, element: UInt32) -> Bool
    func readMute(device: UInt32, element: UInt32) -> Bool?
    /// False when the property is absent or not settable, or the write failed.
    func writeMute(device: UInt32, element: UInt32, muted: Bool) -> Bool
    func readVolume(device: UInt32, element: UInt32) -> Float?
    func isVolumeSettable(device: UInt32, element: UInt32) -> Bool
    func writeVolume(device: UInt32, element: UInt32, value: Float) -> Bool
    func postMuteKey(_ event: MuteKeyEvent)
}

/// `NSEvent.otherEvent(.systemDefined …)` arguments with `NX_KEYTYPE_MUTE`.
public struct MuteKeyEvent: Equatable, Sendable {
    public static let keyType = 7
    public static let subtype = 8
    public var isDown: Bool
    public init(isDown: Bool) { self.isDown = isDown }
    public var modifierFlags: UInt { isDown ? 0xa00 : 0xb00 }
    public var data1: Int { (Self.keyType << 16) | ((isDown ? 0xa : 0xb) << 8) }
    public var data2: Int { -1 }
}

public enum OutputSilenceKind: Int, Equatable, Sendable { case muted = 0, zeroVolume = 1 }

public final class SystemAudioOutputVolume {
    public static let zeroThreshold: Float = 0.0005
    public static let silenceCheckTimeout = 0.15
    public static let restoreVolume: Float = 0.5

    private let hardware: AudioOutputHardware
    private let log: ContextLog
    public init(hardware: AudioOutputHardware, log: @escaping ContextLog = SystemContextLog.none) {
        self.hardware = hardware
        self.log = log
    }

    public func isMuted(device: UInt32) -> Bool? {
        if hardware.hasMute(device: device, element: 0) { return hardware.readMute(device: device, element: 0) }
        let channels = [1, 2].compactMap { hardware.readMute(device: device, element: $0) }
        return channels.isEmpty ? nil : channels.allSatisfy { $0 }
    }

    public func volume(device: UInt32) -> Float? {
        if let master = hardware.readVolume(device: device, element: 0) { return master }
        return [1, 2].compactMap { hardware.readVolume(device: device, element: $0) }.max()
    }

    public func silenceKind() -> OutputSilenceKind? {
        let device = hardware.defaultOutputDevice()
        guard device != 0 else { return nil }
        if isMuted(device: device) == true { return .muted }
        guard let value = volume(device: device), value <= Self.zeroThreshold else { return nil }
        return .zeroVolume
    }

    /// Bounded 0.15 s read; on timeout logs and answers nil.
    public func boundedSilenceKind(timeout: Double = silenceCheckTimeout) -> OutputSilenceKind? {
        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            box.value = silenceKind()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            log("SystemVolume", "output silence check: audio daemon didn't answer within \(Int(timeout * 1000))ms, using the fallback")
            return nil
        }
        return box.value
    }

    private final class ResultBox: @unchecked Sendable { var value: OutputSilenceKind? }

    public func unmute(device: UInt32) {
        for element: UInt32 in [0, 1, 2] { _ = hardware.writeMute(device: device, element: element, muted: false) }
        if isMuted(device: device) != true {
            log("SystemVolume", "🔈 [SystemVolume] unmute: property write took")
            return
        }
        if let value = volume(device: device) {
            _ = writeVolume(device: device, value: value)
            if isMuted(device: device) != true {
                log("SystemVolume", "🔈 [SystemVolume] unmute: volume-rewrite nudge took")
                return
            }
        }
        log("SystemVolume", "🔈 [SystemVolume] unmute: property writes did not stick — sending the system mute key toggle")
        hardware.postMuteKey(MuteKeyEvent(isDown: true))
        hardware.postMuteKey(MuteKeyEvent(isDown: false))
    }

    /// Element 0 success returns at once; otherwise any success counts. Unsettable elements are skipped.
    @discardableResult
    public func writeVolume(device: UInt32, value: Float) -> Bool {
        var wrote = false
        for element: UInt32 in [0, 1, 2] where hardware.isVolumeSettable(device: device, element: element) {
            if hardware.writeVolume(device: device, element: element, value: value) {
                if element == 0 { return true }
                wrote = true
            }
        }
        return wrote
    }

    /// Muted speaker surface's restore action.
    @discardableResult
    public func restoreAudible(minVolume: Float = restoreVolume) -> Bool {
        let device = hardware.defaultOutputDevice()
        guard device != 0 else { return false }
        var changed = false
        if isMuted(device: device) == true {
            unmute(device: device)
            changed = true
        }
        let current = volume(device: device)
        if current == nil || current! <= Self.zeroThreshold {
            if writeVolume(device: device, value: min(max(minVolume, 0), 1)) { changed = true }
        }
        log("SystemVolume", "🔈 [SystemVolume] restore done — nowMuted=\(isMuted(device: device).map(String.init) ?? "nil") volume=\(volume(device: device).map { String($0) } ?? "nil")")
        return changed
    }
}
