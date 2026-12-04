import Foundation

public struct PermissionStatus: Equatable, Sendable {
    public var accessibility: Bool
    public var screenRecording: Bool
    public var microphone: Bool
    public var screenContent: Bool
    public init(accessibility: Bool = false, screenRecording: Bool = false, microphone: Bool = false, screenContent: Bool = false) {
        self.accessibility = accessibility
        self.screenRecording = screenRecording
        self.microphone = microphone
        self.screenContent = screenContent
    }
    public var allGranted: Bool { accessibility && screenRecording && microphone && screenContent }
}

/// Status reads only. Nothing here ever raises a system prompt; requests belong to the permission flow.
public protocol PermissionReading {
    func currentStatus() -> PermissionStatus
}

public struct PermissionSnapshotStore {
    public static let hasSnapshotKey = "persistedPermissionSnapshot.hasSnapshot.prod"
    public static let screenContentKey = "hasScreenContentPermission"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }
    private func key(_ name: String) -> String { "persistedPermissionSnapshot.\(name).prod" }

    public func load() -> PermissionStatus? {
        guard defaults.bool(forKey: Self.hasSnapshotKey) else { return nil }
        return PermissionStatus(accessibility: defaults.bool(forKey: key("accessibility")),
                                screenRecording: defaults.bool(forKey: key("screenRecording")),
                                microphone: defaults.bool(forKey: key("microphone")),
                                screenContent: defaults.bool(forKey: key("screenContent")))
    }

    public func save(_ status: PermissionStatus) {
        defaults.set(true, forKey: Self.hasSnapshotKey)
        defaults.set(status.accessibility, forKey: key("accessibility"))
        defaults.set(status.screenRecording, forKey: key("screenRecording"))
        defaults.set(status.microphone, forKey: key("microphone"))
        defaults.set(status.screenContent, forKey: key("screenContent"))
    }

    public var hasScreenContentPermission: Bool {
        get { defaults.bool(forKey: Self.screenContentKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.screenContentKey) }
    }
}

public struct PermissionPollGate: Equatable, Sendable {
    public var hasCompletedInitialRefresh: Bool
    public var allPermissionsGranted: Bool
    public var isOnboarded: Bool
    public var isRequestingScreenContent: Bool
    public var hasPendingSystemPromptHandoff: Bool
    /// `permissionGuideAssistant` state equals 4. What state 4 means is unknown; only the comparison is exact.
    public var isGuideAssistantStateFour: Bool
    public init(hasCompletedInitialRefresh: Bool, allPermissionsGranted: Bool, isOnboarded: Bool,
                isRequestingScreenContent: Bool, hasPendingSystemPromptHandoff: Bool, isGuideAssistantStateFour: Bool) {
        self.hasCompletedInitialRefresh = hasCompletedInitialRefresh
        self.allPermissionsGranted = allPermissionsGranted
        self.isOnboarded = isOnboarded
        self.isRequestingScreenContent = isRequestingScreenContent
        self.hasPendingSystemPromptHandoff = hasPendingSystemPromptHandoff
        self.isGuideAssistantStateFour = isGuideAssistantStateFour
    }
    public var requiresEveryTick: Bool {
        !hasCompletedInitialRefresh || !allPermissionsGranted || !isOnboarded || isRequestingScreenContent
            || hasPendingSystemPromptHandoff || !isGuideAssistantStateFour
    }
}

public protocol PermissionPollHost: AnyObject {
    var pollGate: PermissionPollGate { get }
    var isSecureCommerceActive: Bool { get }
    /// Follows permissions on every refresh, not on edges: start monitor and tap, or stop both.
    func setInputMonitors(running: Bool)
    func permissionsChanged(from previous: PermissionStatus, to current: PermissionStatus)
}

/// Call `tick()` from the app's 1.5 s timer (`pollSeconds`).
@MainActor
public final class PermissionPollController {
    public static let pollSeconds = 1.5
    public static let settledThrottleSeconds = 30.0
    public static let promptHandoffRevealSeconds = 1.5

    public private(set) var status = PermissionStatus()
    public private(set) var lastSettledPermissionPollAt: Date?
    private var hasRefreshed = false
    private let reader: PermissionReading
    private let store: PermissionSnapshotStore
    private weak var host: PermissionPollHost?
    private let clock: SystemClock

    public init(reader: PermissionReading, store: PermissionSnapshotStore, host: PermissionPollHost, clock: SystemClock) {
        self.reader = reader
        self.store = store
        self.host = host
        self.clock = clock
    }

    /// Returns whether this tick polled.
    @discardableResult
    public func tick() -> Bool {
        guard let host else { return false }
        if !host.pollGate.requiresEveryTick {
            let now = clock.now()
            if let last = lastSettledPermissionPollAt, now.timeIntervalSince(last) < Self.settledThrottleSeconds { return false }
            lastSettledPermissionPollAt = now
        }
        refresh()
        return true
    }

    /// First refresh seeds "previous" from the snapshot; with none, live values so no transition fires.
    public func refresh() {
        guard let host else { return }
        let live = reader.currentStatus()
        let previous = hasRefreshed ? status : (store.load() ?? live)
        hasRefreshed = true
        status = live
        store.save(live)
        if previous != live { host.permissionsChanged(from: previous, to: live) }
        host.setInputMonitors(running: live.accessibility && !host.isSecureCommerceActive)
    }
}
