import Foundation
import QuartzCore

/// A pending timer or delayed action.
public protocol CursorScheduledTask: AnyObject {
    func cancel()
}

/// The injected clock and timers. `now` is in the `CACurrentMediaTime` domain, the same one Core Animation animations
/// begin in. All callbacks run on the thread the machines are confined to, the main thread in the app.
public protocol CursorScheduling: AnyObject {
    var now: TimeInterval { get }

    @discardableResult
    func after(_ delay: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void) -> any CursorScheduledTask

    @discardableResult
    func every(
        _ interval: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void
    ) -> any CursorScheduledTask
}

extension CursorScheduling {
    @discardableResult
    public func after(_ delay: TimeInterval, _ action: @escaping () -> Void) -> any CursorScheduledTask {
        after(delay, tolerance: 0, action)
    }

    @discardableResult
    public func every(_ interval: TimeInterval, _ action: @escaping () -> Void) -> any CursorScheduledTask {
        every(interval, tolerance: 0, action)
    }
}

/// Injected randomness for the pointing bubble.
public protocol CursorRandomSource: AnyObject {
    func nextUniform(in range: ClosedRange<Double>) -> Double
    func nextIndex(below count: Int) -> Int
}

public final class SystemCursorRandom: CursorRandomSource {
    public init() {}

    public func nextUniform(in range: ClosedRange<Double>) -> Double { Double.random(in: range) }

    public func nextIndex(below count: Int) -> Int { Int.random(in: 0..<count) }
}

/// The clock is `CACurrentMediaTime`.
public final class RunLoopCursorScheduler: CursorScheduling {
    private let runLoop: RunLoop

    public init(runLoop: RunLoop = .main) {
        self.runLoop = runLoop
    }

    public var now: TimeInterval { CACurrentMediaTime() }

    public func after(
        _ delay: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void
    ) -> any CursorScheduledTask {
        add(interval: max(0, delay), repeats: false, tolerance: tolerance, action)
    }

    public func every(
        _ interval: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void
    ) -> any CursorScheduledTask {
        add(interval: interval, repeats: true, tolerance: tolerance, action)
    }

    private func add(
        interval: TimeInterval, repeats: Bool, tolerance: TimeInterval, _ action: @escaping () -> Void
    ) -> TimerTask {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in action() }
        timer.tolerance = tolerance
        runLoop.add(timer, forMode: .common)
        return TimerTask(timer: timer)
    }

    private final class TimerTask: CursorScheduledTask {
        private let timer: Timer

        init(timer: Timer) {
            self.timer = timer
        }

        func cancel() { timer.invalidate() }
    }
}

/// A virtual clock for deterministic tests, here and in the packages built on this one. Time moves only through
/// `advance`, which runs everything due in order and sets `now` to each task's fire time first.
public final class ManualCursorScheduler: CursorScheduling {
    public private(set) var now: TimeInterval
    private var tasks: [ManualTask] = []
    private var nextSequence = 0

    public init(now: TimeInterval = 1000) {
        self.now = now
    }

    public func after(
        _ delay: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void
    ) -> any CursorScheduledTask {
        add(fireTime: now + max(0, delay), interval: nil, tolerance: tolerance, action)
    }

    public func every(
        _ interval: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void
    ) -> any CursorScheduledTask {
        add(fireTime: now + interval, interval: interval, tolerance: tolerance, action)
    }

    private func add(
        fireTime: TimeInterval, interval: TimeInterval?, tolerance: TimeInterval, _ action: @escaping () -> Void
    ) -> ManualTask {
        let task = ManualTask(
            fireTime: fireTime, interval: interval, tolerance: tolerance, sequence: nextSequence, action: action)
        nextSequence += 1
        tasks.append(task)
        return task
    }

    public func advance(by seconds: TimeInterval) { advance(to: now + seconds) }

    public func advance(to target: TimeInterval) {
        while let task = nextDue(by: target) {
            now = max(now, task.fireTime)
            if let interval = task.interval {
                task.fireTime += interval
            } else {
                task.isCancelled = true
            }
            task.action()
            tasks.removeAll(where: \.isCancelled)
        }
        now = max(now, target)
    }

    private func nextDue(by target: TimeInterval) -> ManualTask? {
        tasks.filter { !$0.isCancelled && $0.fireTime <= target }
            .min { ($0.fireTime, $0.sequence) < ($1.fireTime, $1.sequence) }
    }

    /// Tasks waiting to fire, repeating ones included.
    public var pendingTaskCount: Int { tasks.filter { !$0.isCancelled }.count }

    /// The tolerance of each pending task, in the order they were scheduled.
    public var pendingTolerances: [TimeInterval] { tasks.filter { !$0.isCancelled }.map(\.tolerance) }

    /// Seconds from now until each pending task fires, soonest first.
    public var pendingDelays: [TimeInterval] { tasks.filter { !$0.isCancelled }.map { $0.fireTime - now }.sorted() }

    private final class ManualTask: CursorScheduledTask {
        var fireTime: TimeInterval
        let interval: TimeInterval?
        let tolerance: TimeInterval
        let sequence: Int
        let action: () -> Void
        var isCancelled = false

        init(
            fireTime: TimeInterval, interval: TimeInterval?, tolerance: TimeInterval, sequence: Int,
            action: @escaping () -> Void
        ) {
            self.fireTime = fireTime
            self.interval = interval
            self.tolerance = tolerance
            self.sequence = sequence
            self.action = action
        }

        func cancel() { isCancelled = true }
    }
}
