import Combine
import Foundation

/// A one-shot timer a host can cancel. `MainQueueShortcutTimers` is the real one; tests inject a manual one.
public protocol ShortcutTimerHandle: AnyObject {
    func cancel()
}

@MainActor
public protocol ShortcutTimerScheduling: AnyObject {
    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ShortcutTimerHandle
}

@MainActor
public final class MainQueueShortcutTimers: ShortcutTimerScheduling {
    private final class Handle: ShortcutTimerHandle {
        let item: DispatchWorkItem
        init(item: DispatchWorkItem) { self.item = item }
        func cancel() { item.cancel() }
    }

    public nonisolated init() {}

    public func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ShortcutTimerHandle {
        let item = DispatchWorkItem { MainActor.assumeIsolated { action() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return Handle(item: item)
    }
}

/// Observable host of `HotkeyRecorderMachine`: publishes its state and turns its deadlines into timers.
@MainActor
public final class HelpiiHotkeyRecorder: ObservableObject {
    @Published public private(set) var machine = HotkeyRecorderMachine()

    private let clock: () -> TimeInterval
    private let timers: ShortcutTimerScheduling
    private var pendingTimer: (any ShortcutTimerHandle)?

    public init(
        clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
        timers: ShortcutTimerScheduling = MainQueueShortcutTimers()
    ) {
        self.clock = clock
        self.timers = timers
    }

    public var isRecording: Bool { machine.isRecording }

    public func start(_ slot: HelpiiShortcutSlot) {
        update { $0.start(slot, now: clock()) }
    }

    public func cancel() {
        update { $0.cancel() }
    }

    /// Mutates the machine in one step and keeps the timer in line with its next deadline. The global monitor
    /// routes events through this only while recording, so idle events do not publish.
    @discardableResult
    public func update<Result>(_ body: (inout HotkeyRecorderMachine) -> Result) -> Result {
        let result = body(&machine)
        rescheduleTimer()
        return result
    }

    private func rescheduleTimer() {
        pendingTimer?.cancel()
        pendingTimer = nil
        guard let deadline = machine.nextDeadline else { return }
        pendingTimer = timers.schedule(after: max(0, deadline - clock())) { [weak self] in
            self?.timerFired()
        }
    }

    private func timerFired() {
        let now = clock()
        update { $0.advance(to: now) }
    }
}
