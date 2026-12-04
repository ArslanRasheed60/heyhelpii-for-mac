import AppKit
import CoreGraphics
import Foundation

/// What fires a stale reason at the canvas.
@MainActor public protocol StaleWatching: AnyObject {
    func stop()
}

/// A global input event the watch cares about. `sourceUserData` is CGEvent field 0x2a.
public struct StaleInputEvent: Sendable {
    public enum Kind: Sendable { case click, scroll(dx: Double, dy: Double, isPrecise: Bool) }
    public var kind: Kind
    public var location: CGPoint
    public var sourceUserData: Int64

    public init(kind: Kind, location: CGPoint, sourceUserData: Int64 = 0) {
        self.kind = kind
        self.location = location
        self.sourceUserData = sourceUserData
    }
}

/// The system behind the watch, injected so its rules run in tests with no monitors or window lists.
@MainActor public protocol StaleWatchSystem: AnyObject {
    var frontmostPID: Int32? { get }
    var ownBundleID: String? { get }
    var isTakeOverActive: Bool { get }
    /// When the screenshot shortcut last went down.
    var lastScreenshotShortcut: Double? { get }
    var now: Double { get }
    var firstScreenHeight: CGFloat { get }
    /// Installs workspace observers and the global monitor. Returns a token to remove them.
    func install(
        appActivated: @escaping @MainActor (_ pid: Int32, _ bundleID: String?, _ name: String?) -> Void,
        spaceChanged: @escaping @MainActor () -> Void,
        input: @escaping @MainActor (StaleInputEvent) -> Void
    ) -> AnyObject
    func schedulePoll(every interval: Double, _ tick: @escaping @MainActor () -> Void) -> any StaleTimer
    /// `CGWindowListCopyWindowInfo`, front to back, off the main thread.
    func windowList() async -> [WatchedWindowInfo]
    func isCaptureUIUp(at location: CGPoint) async -> Bool
}

public protocol StaleTimer: AnyObject { func invalidate() }
extension Timer: StaleTimer {}

/// `ScreenDrawingStaleWatch`. It compares no pixels. One-shot: after firing, the canvas builds a new one.
@MainActor public final class DrawingStaleWatch: StaleWatching {
    private let displayFrame: CGRect
    private let displayQuartzFrame: CGRect
    private let system: any StaleWatchSystem
    private let onStale: @MainActor (StaleReason) -> Void
    private let log: (String) -> Void
    private var observers: AnyObject?
    private var pollTimer: (any StaleTimer)?
    private var scrolledDistance = 0.0
    private let pidAtStart: Int32?
    private var watchedWindow: WatchedWindowInfo?
    private var isPollInFlight = false
    public private(set) var hasFired = false
    private var resolveTask: Task<Void, Never>?

    public init(displayFrame: CGRect, system: any StaleWatchSystem, log: @escaping (String) -> Void = { _ in }, onStale: @escaping @MainActor (StaleReason) -> Void) {
        self.displayFrame = displayFrame
        displayQuartzFrame = StaleWindowRules.quartzFrame(displayFrame, firstScreenHeight: system.firstScreenHeight)
        self.system = system
        self.log = log
        self.onStale = onStale
        pidAtStart = system.frontmostPID
        observers = system.install(
            appActivated: { [weak self] pid, bundle, name in self?.appActivated(pid: pid, bundleID: bundle, name: name) },
            spaceChanged: { [weak self] in self?.fire(.spaceChange) },
            input: { [weak self] event in self?.input(event) })
        pollTimer = system.schedulePoll(every: StaleWindowRules.pollInterval) { [weak self] in self?.poll() }
        resolveTask = Task { [weak self] in await self?.resolveWatchedWindow() }
    }

    public func stop() {
        observers = nil
        pollTimer?.invalidate()
        pollTimer = nil
        resolveTask?.cancel()
        resolveTask = nil
    }

    func resolveWatchedWindow() async {
        guard let pidAtStart else { return }
        let windows = await system.windowList()
        watchedWindow = StaleWindowRules.topWindow(in: windows, pid: pidAtStart, display: displayQuartzFrame)
    }

    private func fire(_ reason: StaleReason) {
        guard !system.isTakeOverActive, !hasFired else { return }
        hasFired = true
        stop()
        onStale(reason)
    }

    func appActivated(pid: Int32, bundleID: String?, name: String?) {
        if let bundleID, bundleID == system.ownBundleID { return }
        if StaleWindowRules.isScreenshotUI(bundleID: bundleID, name: name) { return }
        if pid == pidAtStart { return }
        log("another app came to the front: \(bundleID ?? name ?? "unknown")")
        fire(.appSwitch)
    }

    func input(_ event: StaleInputEvent) {
        guard event.sourceUserData != StaleWindowRules.ownEventTag, displayFrame.contains(event.location) else { return }
        switch event.kind {
        case .scroll(let dx, let dy, let isPrecise):
            scrolledDistance += StaleWindowRules.scrollDelta(dx: dx, dy: dy, isPrecise: isPrecise)
            if scrolledDistance >= StaleWindowRules.scrollDistance { fire(.scroll) }
        case .click:
            if let last = system.lastScreenshotShortcut, system.now - last < StaleWindowRules.screenshotShortcutGrace { return }
            Task { [weak self, system, log] in
                if await system.isCaptureUIUp(at: event.location) {
                    log("click ignored while the screenshot UI is open")
                } else {
                    self?.fire(.click)
                }
            }
        }
    }

    func poll() {
        guard !hasFired, !isPollInFlight, let pidAtStart, let watchedWindow else { return }
        isPollInFlight = true
        Task { [weak self, system, displayQuartzFrame] in
            let windows = await system.windowList()
            let reason = StaleWindowRules.pollResult(windows: windows, watched: watchedWindow, pid: pidAtStart, display: displayQuartzFrame)
            guard let self else { return }
            self.isPollInFlight = false
            if let reason { self.fire(reason) }
        }
    }
}

/// The real system: NSWorkspace, a global NSEvent monitor, a repeating Timer and CGWindowList.
@MainActor public final class LiveStaleWatchSystem: StaleWatchSystem {
    private final class Tokens {
        var observers: [NSObjectProtocol] = []
        var monitor: Any?
        deinit {
            for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }

    public var isTakeOverActiveProvider: () -> Bool
    public var lastScreenshotShortcut: Double?

    public init(isTakeOverActive: @escaping () -> Bool = { false }) { isTakeOverActiveProvider = isTakeOverActive }

    public var frontmostPID: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    public var ownBundleID: String? { Bundle.main.bundleIdentifier }
    public var isTakeOverActive: Bool { isTakeOverActiveProvider() }
    public var now: Double { ProcessInfo.processInfo.systemUptime }
    public var firstScreenHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    public func install(
        appActivated: @escaping @MainActor (Int32, String?, String?) -> Void,
        spaceChanged: @escaping @MainActor () -> Void,
        input: @escaping @MainActor (StaleInputEvent) -> Void
    ) -> AnyObject {
        let tokens = Tokens()
        let center = NSWorkspace.shared.notificationCenter
        tokens.observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let (pid, bundle, name) = (app.processIdentifier, app.bundleIdentifier, app.localizedName)
            MainActor.assumeIsolated { appActivated(pid, bundle, name) }
        })
        tokens.observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { spaceChanged() }
        })
        // Global monitors do not see this app's own windows' events.
        tokens.monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { event in
            let tag = event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0
            let location = NSEvent.mouseLocation
            let kind: StaleInputEvent.Kind = event.type == .scrollWheel
                ? .scroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas)
                : .click
            let mapped = StaleInputEvent(kind: kind, location: location, sourceUserData: tag)
            DispatchQueue.main.async { MainActor.assumeIsolated { input(mapped) } }
        }
        return tokens
    }

    public func schedulePoll(every interval: Double, _ tick: @escaping @MainActor () -> Void) -> any StaleTimer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    public func windowList() async -> [WatchedWindowInfo] {
        await Task.detached(priority: .utility) { Self.readWindows().map(\.info) }.value
    }

    public func isCaptureUIUp(at location: CGPoint) async -> Bool {
        let height = firstScreenHeight
        let screenFrame = NSScreen.screens.first { $0.frame.contains(location) }?.frame ?? .zero
        return await Task.detached(priority: .userInitiated) {
            let quartz = StaleWindowRules.quartzFrame(screenFrame, firstScreenHeight: height)
            let area = quartz.width * quartz.height
            return Self.readWindows().contains { entry in
                guard entry.owner == "screencapture", area > 0 else { return false }
                let overlap = entry.info.bounds.intersection(quartz)
                return !overlap.isNull && overlap.width * overlap.height / area >= StaleWindowRules.captureUICoverage
            }
        }.value
    }

    nonisolated private static func readWindows() -> [(info: WatchedWindowInfo, owner: String?)] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard let number = entry[kCGWindowNumber as String] as? Int, let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                let layer = entry[kCGWindowLayer as String] as? Int, let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (WatchedWindowInfo(number: number, ownerPID: pid, layer: layer, bounds: rect), entry[kCGWindowOwnerName as String] as? String)
        }
    }
}
