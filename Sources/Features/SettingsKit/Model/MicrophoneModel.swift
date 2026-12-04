import Foundation

public struct MicrophoneDeviceOption: Identifiable, Equatable, Sendable {
    public var id: String
    public var displayName: String
    public var subtitle: String?
    public var isSystemDefault: Bool
    public var isAvailable: Bool

    public init(id: String, displayName: String, subtitle: String? = nil, isSystemDefault: Bool = false, isAvailable: Bool = true) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.isSystemDefault = isSystemDefault
        self.isAvailable = isAvailable
    }
}

/// `HelpiiMicrophoneTestController` status copy.
public enum MicrophoneTestStatus: String, CaseIterable, Sendable {
    case idle = "Tap to test selected input"
    case waitingForPermission = "Waiting for mic access"
    case permissionOff = "Mic access is turned off"
    case listening = "Listening..."
    case receiving = "Receiving audio"
    case failedToStart = "The mic test didn't start"
    case noAudio = "HeyHelpii can't hear you. Try different microphone."
}

extension MicrophoneTestStatus {
    /// The controller's `statusColor` for each status: secondary, warning on permission off, failure and no audio,
    /// accent on receiving. Values are `MicrophoneTestStatusColor`'s (SystemContext).
    public var statusColorHex: String {
        switch self {
        case .idle, .waitingForPermission, .listening: "#9093A0"
        case .receiving: "#2563eb"
        case .permissionOff, .failedToStart, .noAudio: "#FFB224"
        }
    }
}

/// 16 bars, lit when `level * 16 > i`; green below 10, amber to 12, red from 13.
public enum MicrophoneLevelBars {
    public static let barCount = 16
    public static let amberStart = 10
    public static let redStart = 13
    public static let barWidth = 6.0
    public static let barHeight = 16.0
    public static let barCornerRadius = 2.0
    public static let spacing = 3.0

    public enum Paint: Equatable, Sendable { case unlit, green, amber, red }

    public static func paint(index: Int, level: Double) -> Paint {
        guard level * Double(barCount) > Double(index) else { return .unlit }
        if index < amberStart { return .green }
        return index < redStart ? .amber : .red
    }
}

public enum MicrophoneSentinel {
    public static let systemDefault = "__helpii_microphone_system_default__"
    public static let automatic = "__helpii_microphone_automatic__"
    public static let systemRowTitle = "System Default"
    public static let hiddenDevicePrefix = "CADefaultDeviceAggregate-"
}

@MainActor
public protocol MicrophoneSettingsServices: AnyObject {
    func deviceOptions() -> [MicrophoneDeviceOption]
    /// `helpiiMicrophoneSelectionDidChange` belongs here: the app posts it.
    func selectionDidChange(to id: String)
    /// Reports status and a 0...1 level until `stopTest`.
    func startTest(deviceID: String, update: @escaping @MainActor (MicrophoneTestStatus, Double) -> Void)
    func stopTest()
}

@MainActor
public final class MicrophoneSettingsModel: ObservableObject {
    @Published public private(set) var devices: [MicrophoneDeviceOption] = []
    @Published public private(set) var selectedDeviceID: String
    @Published public private(set) var isTesting = false
    @Published public private(set) var testStatus = MicrophoneTestStatus.idle
    @Published public private(set) var level = 0.0

    private let store: SettingsKeyValueStore
    private let services: MicrophoneSettingsServices

    public init(store: SettingsKeyValueStore, services: MicrophoneSettingsServices) {
        self.store = store
        self.services = services
        selectedDeviceID = store.string(forKey: SettingsKey.microphoneDeviceID) ?? ""
    }

    /// Also called by the app on device connect and disconnect.
    public func refreshDevices() {
        devices = services.deviceOptions().filter { !$0.id.hasPrefix(MicrophoneSentinel.hiddenDevicePrefix) }
    }

    /// The default is `""`.
    public func isSelected(_ device: MicrophoneDeviceOption) -> Bool {
        selectedDeviceID.isEmpty ? device.isSystemDefault : device.id == selectedDeviceID
    }

    public func select(_ device: MicrophoneDeviceOption) {
        guard device.id != selectedDeviceID else { return }
        selectedDeviceID = device.id
        store.set(device.id, forKey: SettingsKey.microphoneDeviceID)
        services.selectionDidChange(to: device.id)
    }

    public func toggleTest() {
        if isTesting {
            stopTest()
        } else {
            isTesting = true
            services.startTest(deviceID: selectedDeviceID) { [weak self] status, level in
                guard let self, self.isTesting else { return }
                self.testStatus = status
                self.level = level
            }
        }
    }

    public func stopTest() {
        guard isTesting else { return }
        isTesting = false
        services.stopTest()
        testStatus = .idle
        level = 0
    }
}
