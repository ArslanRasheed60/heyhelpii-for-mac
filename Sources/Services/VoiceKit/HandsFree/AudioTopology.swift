import CoreAudio
import Foundation
import IOKit

/// `HelpiiAudioTopologySnapshot`, plus the device ids the duplex verdict fingerprint needs.
public struct AudioTopologySnapshot: Sendable, Equatable {
    public var defaultOutputDeviceName: String
    public var defaultOutputTransportCategory: String
    public var defaultInputTransportCategory: String
    public var outputIsHeadphones: Bool
    public var isLaptopLidClosed: Bool
    public var defaultInputUID: String?
    public var defaultOutputUID: String?

    public init(
        defaultOutputDeviceName: String = AudioTopologyRules.unknown,
        defaultOutputTransportCategory: String = AudioTopologyRules.unknown,
        defaultInputTransportCategory: String = AudioTopologyRules.unknown,
        outputIsHeadphones: Bool = false,
        isLaptopLidClosed: Bool = false,
        defaultInputUID: String? = nil,
        defaultOutputUID: String? = nil
    ) {
        self.defaultOutputDeviceName = defaultOutputDeviceName
        self.defaultOutputTransportCategory = defaultOutputTransportCategory
        self.defaultInputTransportCategory = defaultInputTransportCategory
        self.outputIsHeadphones = outputIsHeadphones
        self.isLaptopLidClosed = isLaptopLidClosed
        self.defaultInputUID = defaultInputUID
        self.defaultOutputUID = defaultOutputUID
    }

    /// Only built-in output counts as trusted echo cancellation.
    public var outputIsBuiltIn: Bool { defaultOutputTransportCategory == AudioTopologyRules.builtIn }

    public var duplexFingerprint: String {
        DuplexTopologyVerdicts.fingerprint(defaultInput: defaultInputUID, defaultOutput: defaultOutputUID)
    }
}

public enum AudioTopologyRules {
    public static let unknown = "unknown"
    public static let builtIn = "built_in"
    public static let bluetooth = "bluetooth"
    public static let usb = "usb"
    /// CoreAudio's data source code for the built-in headphone jack, `hdpn`.
    public static let headphoneDataSource: UInt32 = 0x6864_706E

    /// Transport code to category. `usb`, `hdmi`, `pci` and `avb` are short literals the export shows only by address;
    /// their spelling follows the code they answer to.
    public static func transportCategory(_ code: UInt32) -> String {
        switch code {
        case 0x626C_746E: return builtIn
        case 0x626C_7565, 0x626C_6561: return bluetooth
        case 0x7573_6220: return usb
        case 0x6864_6D69: return "hdmi"
        case 0x6470_7274: return "displayport"
        case 0x6169_7270: return "airplay"
        case 0x7669_7274: return "virtual"
        case 0x6772_7570: return "aggregate"
        case 0x7468_756E: return "thunderbolt"
        case 0x7063_6920: return "pci"
        case 0x3133_3934: return "firewire"
        case 0x6561_7662: return "avb"
        case 0x6363_7764, 0x6363_776C: return "continuity_capture"
        default: return unknown
        }
    }

    /// Bluetooth and USB output are headphones when an input-capable device has the same name, so a headset passes and
    /// a plain speaker does not. Built-in output is headphones on the `hdpn` data source. Anything else is not.
    public static func outputIsHeadphones(
        transportCategory: String, outputName: String, inputDeviceNames: Set<String>, builtInDataSource: UInt32?
    ) -> Bool {
        switch transportCategory {
        case bluetooth, usb:
            return outputName != unknown && !outputName.isEmpty && inputDeviceNames.contains(outputName)
        case builtIn:
            return builtInDataSource == headphoneDataSource
        default:
            return false
        }
    }
}

extension HandsFreeGate {
    public static func decideStart(experimentEnabled: Bool, topology: AudioTopologySnapshot) -> StartDecision {
        decideStart(experimentEnabled: experimentEnabled, outputIsHeadphones: topology.outputIsHeadphones)
    }
}

/// Reads and watches the machine's audio routing. Only device properties are read: no capture and no output. Compiled,
/// not run by tests, because its answers depend on this machine.
public final class CoreAudioTopologyMonitor: @unchecked Sendable {
    /// Its millisecond value was not resolved.
    public static let debounceMilliseconds = 250

    private let queue = DispatchQueue(label: "com.devfamz.helpii.audio-topology", qos: .utility)
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var pending: DispatchWorkItem?
    private var last: AudioTopologySnapshot?
    private var onChange: (@Sendable (AudioTopologySnapshot) -> Void)?

    public init() {}

    deinit { removeListeners() }

    public static func readSnapshot() -> AudioTopologySnapshot {
        let output = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        let input = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        let outputName = output.flatMap { string(kAudioObjectPropertyName, on: $0) } ?? AudioTopologyRules.unknown
        let outputTransport = output.map(transport) ?? AudioTopologyRules.unknown
        let inputNames = Set(allDevices().filter(hasInputStreams).compactMap { string(kAudioObjectPropertyName, on: $0) })
        let dataSource = output.flatMap {
            uint32(kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput, on: $0)
        }
        return AudioTopologySnapshot(
            defaultOutputDeviceName: outputName,
            defaultOutputTransportCategory: outputTransport,
            defaultInputTransportCategory: input.map(transport) ?? AudioTopologyRules.unknown,
            outputIsHeadphones: AudioTopologyRules.outputIsHeadphones(
                transportCategory: outputTransport, outputName: outputName, inputDeviceNames: inputNames,
                builtInDataSource: dataSource),
            isLaptopLidClosed: readLidClosed(),
            defaultInputUID: input.flatMap { string(kAudioDevicePropertyDeviceUID, on: $0) },
            defaultOutputUID: output.flatMap { string(kAudioDevicePropertyDeviceUID, on: $0) })
    }

    /// Calls back on the monitor's queue when a read differs from the last one.
    public func start(onChange: @escaping @Sendable (AudioTopologySnapshot) -> Void) {
        queue.async { [self] in
            self.onChange = onChange
            last = Self.readSnapshot()
            installListeners()
        }
    }

    public func stop() {
        queue.sync {
            pending?.cancel()
            pending = nil
            onChange = nil
            removeListeners()
        }
    }

    private func installListeners() {
        removeListeners()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleRead() }
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [
            kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyDevices,
        ] {
            add(selector, scope: kAudioObjectPropertyScopeGlobal, on: system, block)
        }
        // The headphone jack changes the data source, not the default device.
        if let output = Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) {
            add(kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput, on: output, block)
        }
    }

    private func add(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope, on object: AudioObjectID,
        _ block: @escaping AudioObjectPropertyListenerBlock
    ) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectAddPropertyListenerBlock(object, &address, queue, block) == noErr {
            listeners.append((object, address, block))
        }
    }

    private func removeListeners() {
        for (object, address, block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
        }
        listeners = []
    }

    private func scheduleRead() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // The default output may have moved, and its data source listener with it.
            installListeners()
            let snapshot = Self.readSnapshot()
            guard snapshot != last else { return }
            last = snapshot
            onChange?(snapshot)
        }
        pending = work
        queue.asyncAfter(deadline: .now() + .milliseconds(Self.debounceMilliseconds), execute: work)
    }

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        let device = uint32(selector, scope: kAudioObjectPropertyScopeGlobal, on: AudioObjectID(kAudioObjectSystemObject))
        return device == 0 ? nil : device
    }

    private static func transport(_ device: AudioObjectID) -> String {
        AudioTopologyRules.transportCategory(
            uint32(kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal, on: device) ?? 0)
    }

    private static func uint32(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope, on object: AudioObjectID
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func string(_ selector: AudioObjectPropertySelector, on object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func allDevices() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices
    }

    /// The stream configuration on the input scope.
    private static func hasInputStreams(_ device: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, storage) == noErr else { return false }
        let buffers = UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    /// How it reads the lid was not located. Nothing in this package decides on it.
    private static func readLidClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(
            service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (value as? Bool) ?? false
    }
}
