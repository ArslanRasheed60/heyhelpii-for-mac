import Foundation

/// A capture device as the pure selection logic sees it.
public struct MicrophoneDevice: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// The four-character Core Audio transport: `blue`, `blea`, `bltn`, `usb `.
    public var transport: String

    public init(id: String, name: String, transport: String) {
        self.id = id
        self.name = name
        self.transport = transport
    }

    public var isBluetooth: Bool { transport == "blue" || transport == "blea" }
    public var isBuiltIn: Bool { transport == "bltn" }

    /// `CADefaultDeviceAggregate-` devices are hidden.
    public var isHiddenAggregate: Bool { id.hasPrefix("CADefaultDeviceAggregate-") }
}

/// The row a microphone list shows.
public struct MicrophoneDeviceOption: Sendable, Equatable, Identifiable {
    public var id: String
    public var displayName: String
    public var subtitle: String?
    public var isSystemDefault: Bool
    public var isAvailable: Bool

    public init(id: String, displayName: String, subtitle: String?, isSystemDefault: Bool, isAvailable: Bool) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.isSystemDefault = isSystemDefault
        self.isAvailable = isAvailable
    }
}

public enum MicrophoneSelection {
    public static let systemDefaultSentinel = "__helpii_microphone_system_default__"
    public static let automaticSentinel = "__helpii_microphone_automatic__"
    public static let didChangeNotification = Notification.Name("helpiiMicrophoneSelectionDidChange")
    public static let droppedFailoverPinLog = "mic selection changed in Settings — dropping built-in failover pin"

    public static func isSentinel(_ id: String?) -> Bool {
        guard let id, !id.isEmpty else { return true }
        return id == systemDefaultSentinel || id == automaticSentinel
    }

    /// Sentinel: the default device, else the first listed. A named id: that device, else the default, else the first.
    public static func resolve(
        selectedID: String?, devices: [MicrophoneDevice], defaultDeviceID: String?
    ) -> MicrophoneDevice? {
        let visible = devices.filter { !$0.isHiddenAggregate }
        let fallback = visible.first { $0.id == defaultDeviceID } ?? visible.first
        guard !isSentinel(selectedID) else { return fallback }
        return visible.first { $0.id == selectedID } ?? fallback
    }

    /// The system row, every visible device, and a remembered device that has gone missing.
    public static func options(
        selectedID: String?, devices: [MicrophoneDevice]
    ) -> [MicrophoneDeviceOption] {
        var rows = [
            MicrophoneDeviceOption(
                id: systemDefaultSentinel, displayName: VoiceCopy.systemDefaultMicrophone, subtitle: nil,
                isSystemDefault: true, isAvailable: true)
        ]
        let visible = devices.filter { !$0.isHiddenAggregate }
        rows += visible.map {
            MicrophoneDeviceOption(
                id: $0.id, displayName: $0.name, subtitle: nil, isSystemDefault: false, isAvailable: true)
        }
        if let selectedID, !isSentinel(selectedID), !visible.contains(where: { $0.id == selectedID }) {
            rows.append(
                MicrophoneDeviceOption(
                    id: selectedID, displayName: VoiceCopy.unavailableMicrophone,
                    subtitle: VoiceCopy.disconnectedMicrophone, isSystemDefault: false, isAvailable: false))
        }
        return rows
    }
}

/// Built-in failover after the rebuild ladder runs out or a second dead-air press.
public struct MicrophoneFailoverState: Sendable, Equatable {
    public enum Decision: Sendable, Equatable {
        /// Pin this device with `captureDeviceOverrideID`. Analytics `mic_capture_failover_to_built_in`.
        case pinBuiltIn(deviceID: String, notice: MicrophoneTroubleNotice)
        /// Analytics `mic_capture_irrecoverable`, reported once.
        case irrecoverable(notice: MicrophoneTroubleNotice)
        /// Already reported.
        case alreadyReported
    }

    public private(set) var pinnedDeviceID: String?
    public private(set) var hasReportedIrrecoverable = false

    public init() {}

    public mutating func decide(failingDevice: MicrophoneDevice?, devices: [MicrophoneDevice]) -> Decision {
        if let builtIn = devices.first(where: { $0.isBuiltIn && !$0.isHiddenAggregate }),
            builtIn.id != failingDevice?.id
        {
            pinnedDeviceID = builtIn.id
            return .pinBuiltIn(
                deviceID: builtIn.id, notice: .switchedToBuiltIn(failingDevice: failingDevice?.name))
        }
        guard !hasReportedIrrecoverable else { return .alreadyReported }
        hasReportedIrrecoverable = true
        return .irrecoverable(notice: .notSendingAudio(device: failingDevice?.name))
    }

    /// The user picked another microphone in Settings.
    public mutating func selectionChanged() {
        pinnedDeviceID = nil
        hasReportedIrrecoverable = false
    }
}

/// `HelpiiMicrophoneTestController`'s status logic. Its capture is the meter mode of `MicrophoneCapture`.
public struct MicrophoneTestModel: Sendable, Equatable {
    public static let heardLevel = 0.045
    public static let giveUpSeconds = 2.2

    public enum Permission: Sendable, Equatable { case granted, undetermined, denied }

    public private(set) var status = VoiceCopy.micTestIdle
    public private(set) var isRunning = false
    public private(set) var level = 0.0
    private var startedAt: TimeInterval?
    private var didHear = false

    public init() {}

    public mutating func tap(permission: Permission, now: TimeInterval) {
        if isRunning {
            stop()
            return
        }
        switch permission {
        case .undetermined: status = VoiceCopy.micTestWaitingForPermission
        case .denied: status = VoiceCopy.micTestPermissionOff
        case .granted:
            isRunning = true
            startedAt = now
            didHear = false
            status = VoiceCopy.micTestListening
        }
    }

    public mutating func failedToStart() {
        isRunning = false
        startedAt = nil
        status = VoiceCopy.micTestFailedToStart
    }

    public mutating func chunk(level newLevel: Double) {
        guard isRunning else { return }
        level = VoiceAudioMath.decayedLevel(newLevel, previous: level)
        if newLevel >= Self.heardLevel {
            didHear = true
            status = VoiceCopy.micTestReceiving
        }
    }

    public mutating func tick(now: TimeInterval) {
        guard isRunning, !didHear, let startedAt, now - startedAt >= Self.giveUpSeconds else { return }
        status = VoiceCopy.micTestCannotHear
    }

    public mutating func stop() {
        isRunning = false
        startedAt = nil
        level = 0
        status = VoiceCopy.micTestIdle
    }
}
