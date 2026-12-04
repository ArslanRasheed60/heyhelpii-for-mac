import AppKit
import NotchCore

/// A pointer event source at the scheduler's 20 Hz, including button changes.
@MainActor
public protocol NotchPointerEventSource: AnyObject {
    func start(minimumInterval: TimeInterval, handler: @escaping () -> Void)
    func stop()
}

/// `HelpiiPointerEventSource`'s role, through NSEvent monitors. Global mouse monitors need no permission prompt.
@MainActor
public final class NotchNSEventPointerSource: NotchPointerEventSource {
    private var monitors: [Any] = []
    private var last = Date.distantPast
    public init() {}

    public func start(minimumInterval: TimeInterval, handler: @escaping () -> Void) {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        let filtered: () -> Void = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date()
                guard now.timeIntervalSince(self.last) >= minimumInterval else { return }
                self.last = now
                handler()
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in filtered() }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in filtered(); return event }) { monitors.append(local) }
    }

    public func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}

/// Owns the real timers `NotchHoverTickScheduler` asks for. `tick` runs the host's shell tick and returns the next plan.
@MainActor
public final class NotchHoverTickDriver {
    public private(set) var housekeepingTimer: Timer?
    public private(set) var deadlineTimer: Timer?
    private var trailingTimer: Timer?
    private let pointer: any NotchPointerEventSource
    private let tick: () -> NotchHoverTickScheduler.Plan
    private let deadlineFired: () -> Void

    public init(
        pointer: (any NotchPointerEventSource)? = nil,
        tick: @escaping () -> NotchHoverTickScheduler.Plan,
        deadlineFired: @escaping () -> Void
    ) {
        self.pointer = pointer ?? NotchNSEventPointerSource()
        self.tick = tick
        self.deadlineFired = deadlineFired
    }

    public func start() {
        pointer.start(minimumInterval: NotchHoverTickScheduler.pointerMinimumInterval) { [weak self] in
            self?.runTick()
            self?.pushTrailingTick()
        }
        runTick()
    }

    public func stop() {
        pointer.stop()
        [housekeepingTimer, deadlineTimer, trailingTimer].forEach { $0?.invalidate() }
        housekeepingTimer = nil
        deadlineTimer = nil
        trailingTimer = nil
    }

    public func runTick() { apply(tick()) }

    /// One tick after motion stops: push, or create, the one-shot.
    private func pushTrailingTick() {
        let date = Date().addingTimeInterval(NotchHoverTickScheduler.trailingTickDelay)
        if let trailingTimer, trailingTimer.isValid {
            trailingTimer.fireDate = date
            return
        }
        trailingTimer = schedule(interval: NotchHoverTickScheduler.trailingTickDelay, repeats: false) { [weak self] in self?.runTick() }
    }

    func apply(_ plan: NotchHoverTickScheduler.Plan) {
        if let interval = plan.newHousekeepingInterval {
            housekeepingTimer?.invalidate()
            housekeepingTimer = schedule(interval: interval, repeats: true) { [weak self] in self?.runTick() }
            housekeepingTimer?.tolerance = plan.housekeepingTolerance ?? interval * NotchHoverTickScheduler.housekeepingToleranceFactor
        }
        switch plan.deadlineChange {
        case .keep:
            break
        case .cancel:
            deadlineTimer?.invalidate()
            deadlineTimer = nil
        case .schedule(let delay):
            deadlineTimer?.invalidate()
            deadlineTimer = schedule(interval: delay, repeats: false) { [weak self] in
                self?.deadlineTimer = nil
                self?.deadlineFired()
                self?.runTick()
            }
        }
    }

    private func schedule(interval: TimeInterval, repeats: Bool, _ body: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in MainActor.assumeIsolated { body() } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
