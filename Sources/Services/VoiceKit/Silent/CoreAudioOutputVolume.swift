import AppKit
import CoreAudio
import Foundation

/// Real checks on the default output device. Master element first, then channels 1 and 2. Compiled and not run by
/// tests: it reads the machine's output state, and the unmute path changes it.
public final class CoreAudioOutputVolume: OutputVolumeDevice, @unchecked Sendable {
    public init() {}

    private func defaultDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    public var hasDefaultOutput: Bool { defaultDevice() != nil }

    private func readUInt32(_ selector: AudioObjectPropertySelector, element: UInt32, device: AudioDeviceID) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func readFloat32(_ selector: AudioObjectPropertySelector, element: UInt32, device: AudioDeviceID) -> Float32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func settableAddress(
        _ selector: AudioObjectPropertySelector, element: UInt32, device: AudioDeviceID
    ) -> AudioObjectPropertyAddress? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return nil }
        return address
    }

    /// All channels muted counts as muted when there is no master.
    public func readMuted() -> Bool? {
        guard let device = defaultDevice() else { return nil }
        if let master = readUInt32(kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain, device: device) {
            return master != 0
        }
        let channels = [UInt32(1), 2].compactMap {
            readUInt32(kAudioDevicePropertyMute, element: $0, device: device)
        }
        return channels.isEmpty ? nil : channels.allSatisfy { $0 != 0 }
    }

    /// The master volume, otherwise the louder of channels 1 and 2.
    public func readVolume() -> Float? {
        guard let device = defaultDevice() else { return nil }
        if let master = readFloat32(
            kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain, device: device)
        {
            return master
        }
        return [UInt32(1), 2].compactMap {
            readFloat32(kAudioDevicePropertyVolumeScalar, element: $0, device: device)
        }.max()
    }

    public func writeMuted(_ muted: Bool) {
        guard let device = defaultDevice() else { return }
        for element in [kAudioObjectPropertyElementMain, 1, 2] as [UInt32] {
            guard var address = settableAddress(kAudioDevicePropertyMute, element: element, device: device) else { continue }
            var value = UInt32(muted ? 1 : 0)
            _ = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        }
    }

    public func writeVolume(_ volume: Float) {
        guard let device = defaultDevice() else { return }
        for element in [kAudioObjectPropertyElementMain, 1, 2] as [UInt32] {
            guard var address = settableAddress(kAudioDevicePropertyVolumeScalar, element: element, device: device)
            else { continue }
            var value = Float32(volume)
            _ = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        }
    }

    /// The system-defined mute key, down then up. Needs the app's accessibility grant to reach the system.
    public func sendSystemMuteKeyToggle() {
        let muteKey = 7  // NX_KEYTYPE_MUTE
        for (flags, state) in [(0xA00, 0xA), (0xB00, 0xB)] {
            let data1 = (muteKey << 16) | (state << 8)
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// On timeout the output counts as not silent.
    public func silenceWithTimeout(seconds: TimeInterval = SilentSpeakerPolicy.checkTimeoutSeconds) -> OutputSilenceKind {
        let semaphore = DispatchSemaphore(value: 0)
        let box = SilenceBox()
        DispatchQueue.global(qos: .userInitiated).async {
            box.value = SilentSpeakerPolicy.silence(of: self)
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + seconds) == .success else { return .notSilent }
        return box.value
    }
}

private final class SilenceBox: @unchecked Sendable {
    var value = OutputSilenceKind.notSilent
}
