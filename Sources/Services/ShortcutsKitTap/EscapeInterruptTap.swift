import AppKit
import OSLog
import ShortcutsKit

private let logger = Logger(subsystem: "com.devfamz.helpii", category: "shortcuts")

/// The consuming keyDown session tap on its own thread. Routing and the 0.04 s decision are in the pure core; this file
/// only moves values to and from `CGEvent`.
///
/// `install()` creates a real, active tap. Tests never call it, and nothing here asks for a permission.
@MainActor
public final class EscapeInterruptTap {
    public nonisolated static let defaultThreadName = "com.devfamz.helpii.escape-interrupt-tap"

    private let policy: InterruptKeyPolicy
    private let threadName: String
    private weak var handler: InterruptKeyDecisionHandling?

    private var eventTap: CFMachPort?
    private var context: InterruptTapContext?
    private var threadHandle: InterruptTapThreadHandle?

    public init(
        handler: InterruptKeyDecisionHandling,
        policy: InterruptKeyPolicy = InterruptKeyPolicy(),
        threadName: String = EscapeInterruptTap.defaultThreadName
    ) {
        self.handler = handler
        self.policy = policy
        self.threadName = threadName
    }

    public var isInstalled: Bool { eventTap != nil }

    public func installIfAbsent() {
        if !isInstalled { install() }
    }

    public func install() {
        remove()
        guard let handler else { return }
        let context = InterruptTapContext(handler: handler, policy: policy)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: ShortcutTapMasks.interruptTapMask,
            callback: interruptTapCallback,
            userInfo: Unmanaged.passUnretained(context).toOpaque()
        ) else {
            logger.error("Escape interrupt: no CGEvent tap (is Accessibility allowed?)")
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            logger.error("Escape interrupt: no run loop source")
            CFMachPortInvalidate(tap)
            return
        }
        context.setTap(tap)
        self.context = context
        eventTap = tap

        let handle = InterruptTapThreadHandle()
        let resources = InterruptTapResources(tap: tap, source: source, context: context)
        let thread = Thread {
            handle.setRunLoop(CFRunLoopGetCurrent())
            CFRunLoopAddSource(CFRunLoopGetCurrent(), resources.source, .commonModes)
            CGEvent.tapEnable(tap: resources.tap, enable: true)
            while !Thread.current.isCancelled {
                let result = CFRunLoopRunInMode(.defaultMode, ShortcutTiming.interruptTapRunLoopSlice, false)
                if result == .finished || result == .stopped { break }
            }
        }
        thread.name = threadName
        handle.setThread(thread)
        threadHandle = handle
        thread.start()
        logger.info("Escape interrupt: tap running on its own thread")
    }

    public func remove() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
        eventTap = nil
        context?.setTap(nil)
        context = nil
        threadHandle?.stop()
        threadHandle = nil
    }
}

/// Lives as long as the tap. The callback reaches it on the tap thread, so everything it touches is locked or immutable.
private final class InterruptTapContext: @unchecked Sendable {
    private let lock = NSLock()
    private var tap: CFMachPort?
    private let policy: InterruptKeyPolicy
    private let decision: TimedMainDecision
    // Written once at init, read only on the main thread.
    private weak var handler: InterruptKeyDecisionHandling?

    @MainActor
    init(handler: InterruptKeyDecisionHandling, policy: InterruptKeyPolicy) {
        self.handler = handler
        self.policy = policy
        decision = TimedMainDecision(schedule: { work in DispatchQueue.main.async(execute: work) })
    }

    func setTap(_ tap: CFMachPort?) {
        lock.lock()
        defer { lock.unlock() }
        self.tap = tap
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if TapDisabledEventType.contains(type.rawValue) {
            lock.lock()
            let tap = self.tap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard type == .keyDown else { return pass }

        let route = policy.route(InterruptKeyEvent(
            keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            flags: event.flags.rawValue,
            autorepeat: event.getIntegerValueField(.keyboardEventAutorepeat),
            sourceUserData: event.getIntegerValueField(.eventSourceUserData)
        ))
        switch route {
        case .passThrough:
            return pass
        case .screenshotShortcut:
            DispatchQueue.main.async { [self] in
                MainActor.assumeIsolated { handler?.noteScreenshotShortcut() }
            }
            return pass
        case let .arrow(direction):
            let swallowed = decision.decide { [self] in
                MainActor.assumeIsolated { handler?.decideArrow(direction: direction) ?? false }
            }
            return swallowed ? nil : pass
        case .escape:
            let swallowed = decision.decide { [self] in
                MainActor.assumeIsolated { handler?.decideEscape() ?? false }
            }
            return swallowed ? nil : pass
        }
    }
}

/// What the tap thread keeps alive until it exits, so a callback already in flight during `remove()` stays valid.
private struct InterruptTapResources: @unchecked Sendable {
    let tap: CFMachPort
    let source: CFRunLoopSource
    let context: InterruptTapContext
}

/// Cross-thread access to the tap thread and its run loop.
private final class InterruptTapThreadHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var runLoop: CFRunLoop?
    private weak var thread: Thread?

    func setRunLoop(_ runLoop: CFRunLoop) {
        lock.lock()
        defer { lock.unlock() }
        self.runLoop = runLoop
    }

    func setThread(_ thread: Thread) {
        lock.lock()
        defer { lock.unlock() }
        self.thread = thread
    }

    func stop() {
        lock.lock()
        let thread = self.thread
        let runLoop = self.runLoop
        lock.unlock()
        thread?.cancel()
        if let runLoop { CFRunLoopStop(runLoop) }
    }
}

private let interruptTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let context = Unmanaged<InterruptTapContext>.fromOpaque(userInfo).takeUnretainedValue()
    return context.handle(type: type, event: event)
}

/// Keeps both taps in line with permissions on every refresh, not on edges: revoking accessibility, or entering secure
/// commerce mode, tears both down within one poll.
@MainActor
public final class ShortcutTapController {
    private let monitor: GlobalShortcutMonitor
    private let interruptTap: EscapeInterruptTap

    public init(monitor: GlobalShortcutMonitor, interruptTap: EscapeInterruptTap) {
        self.monitor = monitor
        self.interruptTap = interruptTap
    }

    public func refresh(accessibilityGranted: Bool, secureCommerceModeActive: Bool) {
        if ShortcutTapLifecycle.shouldRunTaps(accessibilityGranted: accessibilityGranted, secureCommerceModeActive: secureCommerceModeActive) {
            monitor.start()
            interruptTap.installIfAbsent()
        } else {
            stop()
        }
    }

    /// Also the `CM.stop` teardown.
    public func stop() {
        monitor.stop()
        interruptTap.remove()
    }
}
