import CoreGraphics
import Foundation

/// The 10 Hz decision that hides the companion along with the system cursor.
public struct SystemCursorVisibilityLogic: Sendable, Equatable {
    public struct Tick: Sendable, Equatable {
        /// Run the fullscreen probe off the main thread, then report through `fullscreenProbeFinished`.
        public var startsFullscreenProbe = false
        /// The new visibility, when it changed on this tick.
        public var visibilityChange: Bool?
    }

    public private(set) var isBuddyVisibleForSystemCursor = true
    public private(set) var lastObservedMouseLocation: CGPoint
    public private(set) var mouseLastMovedAt: Double
    public private(set) var cachedFrontmostWindowIsFullscreen = false
    public private(set) var nextFullscreenStateProbeAt = 0.0
    public private(set) var isFullscreenProbeInFlight = false
    public private(set) var wasFrontmostWindowFullscreenOnPreviousTick = false

    public init(now: Double, mouse: CGPoint) {
        lastObservedMouseLocation = mouse
        mouseLastMovedAt = now
    }

    public mutating func tick(now: Double, mouse: CGPoint, systemCursorVisible: Bool?) -> Tick {
        var result = Tick()
        if now >= nextFullscreenStateProbeAt, !isFullscreenProbeInFlight {
            isFullscreenProbeInFlight = true
            nextFullscreenStateProbeAt = now + CursorConstants.fullscreenProbeInterval
            result.startsFullscreenProbe = true
        }
        let fullscreen = cachedFrontmostWindowIsFullscreen
        if fullscreen != wasFrontmostWindowFullscreenOnPreviousTick {
            wasFrontmostWindowFullscreenOnPreviousTick = fullscreen
            mouseLastMovedAt = now
        }
        if mouse != lastObservedMouseLocation {
            lastObservedMouseLocation = mouse
            mouseLastMovedAt = now
        }
        let hideForFullscreen = fullscreen && now - mouseLastMovedAt >= CursorConstants.fullscreenIdleHide
        let visible = (systemCursorVisible ?? true) && !hideForFullscreen
        if visible != isBuddyVisibleForSystemCursor {
            isBuddyVisibleForSystemCursor = visible
            result.visibilityChange = visible
        }
        return result
    }

    public mutating func fullscreenProbeFinished(isFullscreen: Bool) {
        cachedFrontmostWindowIsFullscreen = isFullscreen
        isFullscreenProbeInFlight = false
    }

    /// The target opacity for a visibility value, and whether it needs the 0.22 s `easeInOut`: either stored opacity
    /// differs from the target by more than 0.001.
    public static func opacityChange(
        visible: Bool, presentationOpacity: Double, viewOpacity: Double
    ) -> CursorValueAnimation? {
        let target = visible ? 1.0 : 0.0
        let threshold = CursorConstants.visibilityFadeThreshold
        guard abs(target - presentationOpacity) > threshold || abs(target - viewOpacity) > threshold else { return nil }
        return CursorValueAnimation(
            target: target, duration: CursorConstants.visibilityFadeDuration, curve: .easeInEaseOut)
    }
}

/// What the Accessibility fullscreen probe read, so its decision is pure. The host gathers this off the main thread.
public struct FullscreenProbeSnapshot: Sendable, Equatable {
    public struct FrontmostApplication: Sendable, Equatable {
        public var isThisProcess: Bool
        public var bundleIdentifier: String?

        public init(isThisProcess: Bool, bundleIdentifier: String?) {
            self.isThisProcess = isThisProcess
            self.bundleIdentifier = bundleIdentifier
        }
    }

    public struct Window: Sendable, Equatable {
        /// `AXFullScreen`, `nil` when the attribute could not be read.
        public var isFullScreen: Bool?
        public var position: CGPoint?
        public var size: CGSize?
        public var hasCloseButton: Bool
        public var hasMinimizeButton: Bool

        public init(
            isFullScreen: Bool?, position: CGPoint?, size: CGSize?, hasCloseButton: Bool, hasMinimizeButton: Bool
        ) {
            self.isFullScreen = isFullScreen
            self.position = position
            self.size = size
            self.hasCloseButton = hasCloseButton
            self.hasMinimizeButton = hasMinimizeButton
        }
    }

    public var isProcessTrusted: Bool
    public var frontmostApplication: FrontmostApplication?
    /// The first of `AXFocusedWindow`, `AXMainWindow`.
    public var window: Window?
    /// `CGDisplayBounds` of every screen.
    public var displayBounds: [CGRect]

    public init(
        isProcessTrusted: Bool, frontmostApplication: FrontmostApplication?, window: Window?,
        displayBounds: [CGRect]
    ) {
        self.isProcessTrusted = isProcessTrusted
        self.frontmostApplication = frontmostApplication
        self.window = window
        self.displayBounds = displayBounds
    }

    public var isFrontmostWindowFullscreen: Bool {
        guard isProcessTrusted, let frontmostApplication, !frontmostApplication.isThisProcess else { return false }
        guard let window else { return false }
        if window.isFullScreen == true { return true }
        if frontmostApplication.bundleIdentifier == "com.apple.finder" { return false }
        guard let position = window.position, let size = window.size else { return false }
        guard !window.hasCloseButton, !window.hasMinimizeButton else { return false }
        return displayBounds.contains { Self.frame(CGRect(origin: position, size: size), fills: $0) }
    }

    /// A screen as `WindowPositionManager` walks them: `NSScreen.screens` order, its `NSScreenNumber` and
    /// `CGDisplayBounds` (global, top-left origin, like AX frames).
    public struct HostDisplay: Sendable, Equatable {
        public var identifier: UInt32
        public var bounds: CGRect

        public init(identifier: UInt32, bounds: CGRect) {
            self.identifier = identifier
            self.bounds = bounds
        }
    }

    /// Trusted only, never HeyHelpii itself. `AXFullScreen` true → the first screen whose bounds hold the window's
    /// centre. Otherwise, unless the app is Finder (its desktop window fills the screen), a window with neither a close
    /// nor a minimize button whose frame matches a screen within 2 pt on x, y, width and height. A full-screen window
    /// whose centre sits on no screen falls through to that frame match.
    public func fullscreenHostDisplay(among displays: [HostDisplay]) -> UInt32? {
        guard isProcessTrusted, let frontmostApplication, !frontmostApplication.isThisProcess, let window else { return nil }
        let frame: CGRect? = window.position.flatMap { position in window.size.map { CGRect(origin: position, size: $0) } }
        if window.isFullScreen == true, let frame {
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            if let host = displays.first(where: { $0.bounds.contains(centre) }) { return host.identifier }
        }
        guard frontmostApplication.bundleIdentifier != "com.apple.finder" else { return nil }
        guard let frame, !window.hasCloseButton, !window.hasMinimizeButton else { return nil }
        return displays.first { Self.frame(frame, fills: $0.bounds) }?.identifier
    }

    /// Each of min x, min y, width and height within `fullscreenFrameTolerance` (2 pt).
    static func frame(_ frame: CGRect, fills bounds: CGRect) -> Bool {
        let tolerance = CursorConstants.fullscreenFrameTolerance
        return abs(frame.minX - bounds.minX) <= tolerance && abs(frame.minY - bounds.minY) <= tolerance
            && abs(frame.width - bounds.width) <= tolerance && abs(frame.height - bounds.height) <= tolerance
    }
}

/// Reads `CGCursorIsVisible` through `dlsym`, resolved once.
public enum SystemCursorSymbol {
    private typealias Function = @convention(c) () -> Int32

    private static let function: Function? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(defaultHandle, "CGCursorIsVisible") else { return nil }
        return unsafeBitCast(symbol, to: Function.self)
    }()

    public static func isVisible() -> Bool? { function.map { $0() != 0 } }
}

/// What the visibility monitor reads from the system.
public protocol SystemCursorEnvironment: AnyObject {
    var mouseLocation: CGPoint { get }
    /// Runs the fullscreen probe off the main thread and reports the answer back on it.
    func probeFrontmostWindowFullscreen(completion: @escaping (Bool) -> Void)
    /// Hosts normally return `SystemCursorSymbol.isVisible()`.
    func systemCursorIsVisible() -> Bool?
}

/// The shared monitor: a 0.1 s timer while anyone subscribes.
public final class SystemCursorVisibilityMonitor {
    public final class Subscription {
        fileprivate var cancelAction: (() -> Void)?

        public func cancel() {
            cancelAction?()
            cancelAction = nil
        }
    }

    private let environment: any SystemCursorEnvironment
    private let scheduler: any CursorScheduling
    private var logic: SystemCursorVisibilityLogic?
    private var timer: (any CursorScheduledTask)?
    private var handlers: [UUID: (Bool) -> Void] = [:]

    public init(environment: any SystemCursorEnvironment, scheduler: any CursorScheduling) {
        self.environment = environment
        self.scheduler = scheduler
    }

    public var isBuddyVisibleForSystemCursor: Bool { logic?.isBuddyVisibleForSystemCursor ?? true }

    public var isRunning: Bool { timer != nil }

    public func subscribe(_ handler: @escaping (Bool) -> Void) -> Subscription {
        if handlers.isEmpty {
            logic = SystemCursorVisibilityLogic(now: scheduler.now, mouse: environment.mouseLocation)
            timer = scheduler.every(
                CursorConstants.visibilityTickInterval, tolerance: CursorConstants.visibilityTickTolerance
            ) { [weak self] in
                self?.tick()
            }
        }
        let id = UUID()
        handlers[id] = handler
        let subscription = Subscription()
        subscription.cancelAction = { [weak self] in self?.remove(id) }
        return subscription
    }

    private func remove(_ id: UUID) {
        handlers[id] = nil
        guard handlers.isEmpty else { return }
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        guard var current = logic else { return }
        let result = current.tick(
            now: scheduler.now, mouse: environment.mouseLocation,
            systemCursorVisible: environment.systemCursorIsVisible())
        logic = current
        if result.startsFullscreenProbe {
            environment.probeFrontmostWindowFullscreen { [weak self] isFullscreen in
                self?.logic?.fullscreenProbeFinished(isFullscreen: isFullscreen)
            }
        }
        if let change = result.visibilityChange {
            handlers.values.forEach { $0(change) }
        }
    }
}
