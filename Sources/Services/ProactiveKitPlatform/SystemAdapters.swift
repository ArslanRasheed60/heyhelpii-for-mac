import AppKit
import CoreGraphics
import IOKit.ps
import IOKit.pwr_mgt
import Network
import ProactiveKit

/// Minimum of the HID event ages and the push-to-talk monitor's keyboard time. Reads ages only; needs no permission.
@MainActor
public final class SystemIdleTimeProvider: ProactiveIdleTimeProviding {
    /// Mouse moved, down and dragged in each button, and scroll: 5, 1, 3, 25, 6, 7, 27, 22.
    static let eventTypes: [CGEventType] = [
        .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
    ]

    /// The push-to-talk monitor's `lastObservedKeyboardActivityTime` as seconds ago, when it has one.
    public var keyboardActivityAge: () -> TimeInterval? = { nil }

    public init() {}

    public func secondsSinceLastInput() -> TimeInterval {
        let hid = Self.eventTypes.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
        return Self.minimumAge(hidAges: hid, keyboardAge: keyboardActivityAge())
    }

    static func minimumAge(hidAges: [TimeInterval], keyboardAge: TimeInterval?) -> TimeInterval {
        (hidAges + (keyboardAge.map { [$0] } ?? [])).min() ?? .greatestFiniteMagnitude
    }
}

/// `NSWorkspace` sleep and wake notifications, delivered on the main actor. Starting it asks for nothing.
@MainActor
public final class WorkspaceLifecycleObserver {
    public var onWillSleep: () -> Void = {}
    public var onDidWake: () -> Void = {}
    public var onScreensDidWake: () -> Void = {}

    private var tokens: [NSObjectProtocol] = []

    public init() {}

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        for token in tokens { center.removeObserver(token) }
    }

    public func start() {
        guard tokens.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        tokens = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onWillSleep() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onDidWake() }
            },
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onScreensDidWake() }
            },
        ]
    }

    public func stop() {
        let center = NSWorkspace.shared.notificationCenter
        for token in tokens { center.removeObserver(token) }
        tokens = []
    }
}

/// `isOnline` stays nil until the first path update, so an unknown network never blocks.
@MainActor
public final class RoutineNetworkObserver: RoutineNetworkStatusProviding {
    public private(set) var isOnline: Bool?

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.heyhelpii.routine-network", qos: .utility)

    public init() {}

    deinit {
        monitor.cancel()
    }

    public func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.isOnline = online
            }
        }
        monitor.start(queue: queue)
    }
}

@MainActor
public final class MainDisplayStateProvider: RoutineDisplayStateProviding {
    public init() {}

    public var isMainDisplayAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
}

/// Holds `PreventUserIdleSystemSleep` while wanted and on AC power.
@MainActor
public final class RoutineKeepAwakeAssertion: RoutineKeepAwakeControlling {
    private var assertionID: IOPMAssertionID?

    public init() {}

    deinit {
        if let assertionID { IOPMAssertionRelease(assertionID) }
    }

    public var isOnACPower: Bool {
        let snapshot = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(snapshot).takeUnretainedValue() as String == kIOPSACPowerValue
    }

    public func setKeepAwake(_ active: Bool) {
        if active {
            guard assertionID == nil else { return }
            var id: IOPMAssertionID = 0
            let status = IOPMAssertionCreateWithName(
                ProactiveConstants.keepAwakeAssertionType as CFString,
                ProactiveConstants.keepAwakeAssertionLevel,
                ProactiveConstants.keepAwakeAssertionName as CFString,
                &id
            )
            if status == kIOReturnSuccess { assertionID = id }
        } else if let id = assertionID {
            IOPMAssertionRelease(id)
            assertionID = nil
        }
    }
}
