import Dispatch
import Foundation
import QuartzCore

/// Monotonic seconds.
public protocol VoiceClock: Sendable {
    func now() -> TimeInterval
}

public struct SystemVoiceClock: VoiceClock {
    public init() {}
    public func now() -> TimeInterval { CACurrentMediaTime() }
}

/// A clock that only moves when told to.
public final class ManualVoiceClock: VoiceClock, @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval

    public init(_ start: TimeInterval = 0) {
        time = start
    }

    public func now() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return time
    }

    public func set(_ newTime: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        time = newTime
    }

    public func advance(_ seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        time += seconds
    }
}

public protocol VoiceCancellable: AnyObject {
    func cancel()
}

/// How main-actor voice code waits. Tests drive `ManualVoiceScheduler`.
@MainActor
public protocol VoiceScheduler: AnyObject {
    @discardableResult
    func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any VoiceCancellable
    func nextTask(_ work: @escaping @MainActor () -> Void)
}

@MainActor
public final class MainActorVoiceScheduler: VoiceScheduler {
    private final class Item: VoiceCancellable {
        var work: DispatchWorkItem?
        func cancel() { work?.cancel() }
    }

    public init() {}

    @discardableResult
    public func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any VoiceCancellable {
        let item = Item()
        let dispatch = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        item.work = dispatch
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds), execute: dispatch)
        return item
    }

    public func nextTask(_ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in work() }
    }
}

/// Virtual time for tests and previews. Nothing runs until `advance` or `runNextTasks` is called.
@MainActor
public final class ManualVoiceScheduler: VoiceScheduler {
    private final class Item: VoiceCancellable {
        let due: TimeInterval
        let sequence: Int
        var work: (@MainActor () -> Void)?
        init(due: TimeInterval, sequence: Int, work: @escaping @MainActor () -> Void) {
            self.due = due
            self.sequence = sequence
            self.work = work
        }
        func cancel() { work = nil }
    }

    public let clock: ManualVoiceClock
    private var items: [Item] = []
    private var next: [@MainActor () -> Void] = []
    private var sequence = 0

    public init(clock: ManualVoiceClock = ManualVoiceClock()) {
        self.clock = clock
    }

    @discardableResult
    public func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any VoiceCancellable {
        sequence += 1
        let item = Item(due: clock.now() + max(0, seconds), sequence: sequence, work: work)
        items.append(item)
        return item
    }

    public func nextTask(_ work: @escaping @MainActor () -> Void) {
        next.append(work)
    }

    public var pendingNextTaskCount: Int { next.count }
    public var pendingTimerCount: Int { items.filter { $0.work != nil }.count }

    public func runNextTasks() {
        while !next.isEmpty {
            let batch = next
            next = []
            batch.forEach { $0() }
        }
    }

    /// Moves the clock, running everything that falls due, in time order.
    public func advance(_ seconds: TimeInterval) {
        let target = clock.now() + seconds
        while true {
            runNextTasks()
            let due = items.filter { $0.work != nil && $0.due <= target }
                .min { ($0.due, $0.sequence) < ($1.due, $1.sequence) }
            guard let due else { break }
            clock.set(max(clock.now(), due.due))
            let work = due.work
            due.work = nil
            work?()
        }
        items.removeAll { $0.work == nil }
        clock.set(target)
        runNextTasks()
    }
}

/// Suspends an async voice sequence. Injected so the press tail (150 ms, 30 ms) runs instantly in tests.
public protocol VoiceSleeper: Sendable {
    func sleep(seconds: TimeInterval) async
}

public struct TaskVoiceSleeper: VoiceSleeper {
    public init() {}
    public func sleep(seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}

/// How audio-thread callbacks reach the main actor. FIFO in production; tests pass one that runs inline.
public typealias VoiceMainHop = @Sendable (@escaping @MainActor () -> Void) -> Void

public let voiceMainQueueHop: VoiceMainHop = { work in
    DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
}
