import CoreGraphics
import Foundation

/// The tap and its run loop, behind a seam so the blocker's lifecycle is testable without one.
public protocol InputHoldTapDriving: AnyObject, Sendable {
    /// Starts the tap on its own thread and returns whether it became ready within `readinessTimeout`.
    func start(generation: Int, readinessTimeout: TimeInterval, decide: @escaping @Sendable (InputHoldEvent) -> InputHoldDecision) -> Bool
    /// Disables the tap and stops its thread.
    func stop()
}

/// Blocks clicks, keys, scrolling and dragging during a scripted drive, leaving Escape as the exit and the pointer free
/// to move. Used only by scripted onboarding steps; the brain drive never holds input.
public final class UserInputBlocker: @unchecked Sendable {
    public static let onboardingMaximumSeconds: TimeInterval = 45
    public static let readinessTimeout: TimeInterval = 1.0

    private let driver: any InputHoldTapDriving
    private let currentModifierFlags: @Sendable () -> UInt64
    private let scheduleOnMain: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> DispatchWorkItem
    private let log: @Sendable (String) -> Void

    private let lock = NSLock()
    private var onEscape: (@Sendable () -> Void)?
    private var safetyTimer: DispatchWorkItem?
    private var lastModifierFlags: UInt64 = 0
    private var isHolding = false
    public private(set) var generation = 0

    public init(
        driver: any InputHoldTapDriving,
        currentModifierFlags: @escaping @Sendable () -> UInt64,
        scheduleOnMain: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> DispatchWorkItem = { delay, work in
            let item = DispatchWorkItem(block: work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        },
        log: @escaping @Sendable (String) -> Void = { print($0) }
    ) {
        self.driver = driver
        self.currentModifierFlags = currentModifierFlags
        self.scheduleOnMain = scheduleOnMain
        self.log = log
    }

    public var isActive: Bool {
        lock.withLock { isHolding }
    }

    /// Stops any prior hold, then holds input for at most `maxSeconds`. If no tap comes up the mouse stays free and the
    /// script continues. Calling `stop` from the main queue when `onEscape` fires is the caller's choice: the hold has
    /// already ended by then.
    public func start(maxSeconds: TimeInterval, onEscape: (@Sendable () -> Void)?) {
        stop()
        let snapshot = currentModifierFlags() & InputHoldPolicy.modifierMask
        let currentGeneration: Int = lock.withLock {
            generation += 1
            self.onEscape = onEscape
            lastModifierFlags = snapshot
            isHolding = true
            return generation
        }
        let ready = driver.start(generation: currentGeneration, readinessTimeout: Self.readinessTimeout) { [weak self] event in
            self?.decide(event) ?? .pass
        }
        if !ready {
            log("[input-hold] no event tap: the mouse stays free")
        }
        let timer = scheduleOnMain(maxSeconds) { [weak self] in
            guard let self, self.lock.withLock({ self.generation == currentGeneration }) else { return }
            self.stop()
        }
        lock.withLock { safetyTimer = timer }
    }

    public func stop() {
        let (timer, wasHolding): (DispatchWorkItem?, Bool) = lock.withLock {
            let timer = safetyTimer
            safetyTimer = nil
            onEscape = nil
            let wasHolding = isHolding
            isHolding = false
            return (timer, wasHolding)
        }
        timer?.cancel()
        if wasHolding { driver.stop() }
    }

    func decide(_ event: InputHoldEvent) -> InputHoldDecision {
        let (flags, escape) = lock.withLock { (lastModifierFlags, onEscape) }
        let decision = InputHoldPolicy.decide(event, lastModifierFlags: flags, hasEscapeHandler: escape != nil)
        if decision == .swallowAndEscape, let escape {
            stop()
            DispatchQueue.main.async(execute: escape)
        }
        return decision
    }
}

/// The real tap: a session-level, head-inserted, active tap on its own thread, generation-checked in 0.5 s run-loop
/// slices. Requires Accessibility at runtime. Never started by tests.
public final class CGEventInputHoldTap: InputHoldTapDriving, @unchecked Sendable {
    private final class CallbackBox {
        let decide: @Sendable (InputHoldEvent) -> InputHoldDecision
        var tap: CFMachPort?
        init(decide: @escaping @Sendable (InputHoldEvent) -> InputHoldDecision) { self.decide = decide }
    }

    private let lock = NSLock()
    private var activeGeneration = 0
    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?

    public init() {}

    public func start(generation: Int, readinessTimeout: TimeInterval, decide: @escaping @Sendable (InputHoldEvent) -> InputHoldDecision) -> Bool {
        lock.withLock { activeGeneration = generation }
        let ready = DispatchSemaphore(value: 0)
        let box = CallbackBox(decide: decide)
        let flag = ReadyFlag()
        let thread = Thread { [weak self] in
            self?.run(generation: generation, box: box, ready: ready, flag: flag)
        }
        thread.name = "Helpii drive input hold"
        thread.start()
        _ = ready.wait(timeout: .now() + readinessTimeout)
        guard flag.value else {
            lock.withLock { if activeGeneration == generation { activeGeneration += 1 } }
            return false
        }
        return true
    }

    public func stop() {
        let (runLoop, tap): (CFRunLoop?, CFMachPort?) = lock.withLock {
            activeGeneration += 1
            let result = (self.runLoop, self.tap)
            self.runLoop = nil
            self.tap = nil
            return result
        }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoop { CFRunLoopStop(runLoop) }
    }

    private final class ReadyFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = false
        var value: Bool {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    private func run(generation: Int, box: CallbackBox, ready: DispatchSemaphore, flag: ReadyFlag) {
        let retained = Unmanaged.passRetained(box)
        defer { retained.release() }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let box = Unmanaged<CallbackBox>.fromOpaque(context).takeUnretainedValue()
            let input = InputHoldEvent(
                type: type.rawValue,
                keyCode: UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
                isOurs: InputProvenance.isOurs(event),
                modifierFlags: event.flags.rawValue)
            switch box.decide(input) {
            case .pass:
                return Unmanaged.passUnretained(event)
            case .reenableTapAndPass:
                if let tap = box.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            case .swallow, .swallowAndEscape:
                return nil
            }
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: InputHoldEventType.mask, callback: callback, userInfo: retained.toOpaque())
        else {
            ready.signal()
            return
        }
        box.tap = tap
        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            ready.signal()
            return
        }
        let current = CFRunLoopGetCurrent()
        let stillWanted: Bool = lock.withLock {
            guard activeGeneration == generation else { return false }
            self.runLoop = current
            self.tap = tap
            return true
        }
        guard stillWanted else {
            CFMachPortInvalidate(tap)
            ready.signal()
            return
        }
        CFRunLoopAddSource(current, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        flag.value = true
        ready.signal()
        while lock.withLock({ activeGeneration == generation }) {
            _ = CFRunLoopRunInMode(.defaultMode, 0.5, false)
        }
        CFRunLoopRemoveSource(current, source, .commonModes)
        CFMachPortInvalidate(tap)
    }
}
