import AVFoundation
import AppKit
import CoreAudio
import Foundation

extension AVAudioPlayer: ChimeAudioPlayer {}

public struct AVFoundationChimeBackend: ChimeAudioBackend {
    private let bundle: Bundle

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    public func audioData(forResource name: String, withExtension fileExtension: String) -> Data? {
        bundle.url(forResource: name, withExtension: fileExtension).flatMap { try? Data(contentsOf: $0) }
    }

    public func makePlayer(data: Data) -> (any ChimeAudioPlayer)? {
        try? AVAudioPlayer(data: data)
    }

    public func outputIsBluetooth() -> Bool {
        DefaultOutputDevice.transportType().map(DefaultOutputDevice.isBluetooth(transportType:)) ?? false
    }
}

/// The default output device's transport.
enum DefaultOutputDevice {
    static func isBluetooth(transportType: UInt32) -> Bool {
        transportType == kAudioDeviceTransportTypeBluetooth || transportType == kAudioDeviceTransportTypeBluetoothLE
    }

    static func transportType() -> UInt32? {
        var device = AudioObjectID(kAudioObjectUnknown)
        guard read(kAudioHardwarePropertyDefaultOutputDevice, from: AudioObjectID(kAudioObjectSystemObject), into: &device),
              device != kAudioObjectUnknown
        else { return nil }
        var transport: UInt32 = 0
        return read(kAudioDevicePropertyTransportType, from: device, into: &transport) ? transport : nil
    }

    private static func read(_ selector: AudioObjectPropertySelector, from object: AudioObjectID, into value: inout UInt32) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
    }
}

/// Resets a chime player on sleep and on wake. Keep it alive for as long as the player should follow them.
public final class ChimeSleepWakeObserver {
    private let center: NotificationCenter
    private var tokens: [any NSObjectProtocol] = []

    public init(player: ChimePlayer, center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.center = center
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak player] _ in
                player?.reset()
            })
        }
    }

    deinit {
        tokens.forEach(center.removeObserver)
    }
}
