import Foundation

public extension Notification.Name {
    static let helpiiSystemWindowPickerYieldDidChange = Notification.Name("helpiiSystemWindowPickerYieldDidChange")
}

@MainActor
public final class SystemWindowPickerYield {
    public enum Reason: Int, Hashable, Sendable { case windowPicker = 0, missionControl = 1 }

    /// The notch reads `isWindowPicker`; Mission Control alone does nothing there.
    public enum Consumer: Sendable { case notchPanels, overlayWindows, edgeShelf, launchFlights, takeoverOverlay }

    public private(set) var reasons: Set<Reason> = []
    private let center: NotificationCenter
    private let log: ContextLog

    public init(center: NotificationCenter = .default, log: @escaping ContextLog = SystemContextLog.none) {
        self.center = center
        self.log = log
    }

    public var isAny: Bool { !reasons.isEmpty }
    public var isWindowPicker: Bool { reasons.contains(.windowPicker) }

    public func shouldStepAside(_ consumer: Consumer) -> Bool {
        consumer == .notchPanels ? isWindowPicker : isAny
    }

    /// Posts only when the set changed.
    public func set(_ active: Bool, reason: Reason) {
        let changed = active ? reasons.insert(reason).inserted : reasons.remove(reason) != nil
        guard changed else { return }
        log("Yield", active ? "📸 Stepping HeyHelpii's transparent windows aside (\(reason))"
                            : "📸 \(reason) closed, remaining reasons: \(reasons)")
        center.post(name: .helpiiSystemWindowPickerYieldDidChange, object: nil)
    }
}

public struct WindowPickerWatchSummary: Equatable, Sendable {
    public var sawCaptureUI: Bool
    public var steppedAside: Bool
    /// First 400 characters.
    public var captureUILayout: String
}

@MainActor
public final class WindowPickerMonitor {
    public static let tickSeconds = 0.1
    public static let neverSeenSeconds = 3.0
    public static let lastSeenSeconds = 0.3
    public static let capSeconds = 600.0
    public static let layoutPrefix = 400

    private let reader: CaptureUIReading
    private let yield: SystemWindowPickerYield
    private let clock: SystemClock
    private let onFinished: @MainActor (WindowPickerWatchSummary) -> Void
    private var watchStartedAt = Date.distantPast
    public private(set) var watchTask: Task<Void, Never>?

    public init(reader: CaptureUIReading, yield: SystemWindowPickerYield, clock: SystemClock,
                onFinished: @escaping @MainActor (WindowPickerWatchSummary) -> Void = { _ in }) {
        self.reader = reader
        self.yield = yield
        self.clock = clock
        self.onFinished = onFinished
    }

    /// A start during a running watch extends its windows.
    public func start() {
        watchStartedAt = clock.now()
        guard watchTask == nil else { return }
        watchTask = Task { @MainActor [weak self] in await self?.run() }
    }

    private func run() async {
        var lastSeen: Date?
        var steppedAside = false
        var lastLayout = ""
        while true {
            let reading = await reader.read()
            let now = clock.now()
            if reading.state.isCaptureUIOnScreen { lastSeen = now }
            if !reading.layout.isEmpty, !steppedAside || reading.state.isWindowSelectionActive { lastLayout = reading.layout }
            if reading.state.isWindowSelectionActive {
                steppedAside = true
                yield.set(true, reason: .windowPicker)
            }
            let sinceStart = now.timeIntervalSince(watchStartedAt)
            let finished: Bool
            if let lastSeen {
                finished = now.timeIntervalSince(lastSeen) >= Self.lastSeenSeconds || sinceStart >= Self.capSeconds
            } else {
                finished = sinceStart >= Self.neverSeenSeconds || sinceStart >= Self.capSeconds
            }
            if finished { break }
            try? await clock.sleep(seconds: Self.tickSeconds)
        }
        watchTask = nil
        yield.set(false, reason: .windowPicker)
        onFinished(.init(sawCaptureUI: lastSeen != nil, steppedAside: steppedAside,
                         captureUILayout: String(lastLayout.prefix(Self.layoutPrefix))))
    }
}
