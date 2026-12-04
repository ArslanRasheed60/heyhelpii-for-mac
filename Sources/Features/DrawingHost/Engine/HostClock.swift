import DrawingPacing
import Foundation
import QuartzCore

/// One-shot wake-ups for the clock. The live form is a strict main-queue dispatch timer with 500 µs leeway.
public protocol ClockWakeScheduling: AnyObject {
    @MainActor func wake(after delay: Double, _ fire: @escaping @MainActor () -> Void) -> any ClockWakeToken
}

public protocol ClockWakeToken: AnyObject {
    func cancel()
}

public final class DispatchClockWakeScheduler: ClockWakeScheduling {
    private final class Token: ClockWakeToken {
        let source: DispatchSourceTimer
        init(source: DispatchSourceTimer) { self.source = source }
        func cancel() { source.cancel() }
    }

    public init() {}

    @MainActor public func wake(after delay: Double, _ fire: @escaping @MainActor () -> Void) -> any ClockWakeToken {
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        source.schedule(deadline: .now() + max(0, delay), repeating: .never, leeway: .microseconds(500))
        source.setEventHandler { MainActor.assumeIsolated { fire() } }
        source.resume()
        return Token(source: source)
    }
}

/// `ScreenDrawingClock` as the live canvas uses it: `now` is `CACurrentMediaTime`, never paused. Virtual clocks belong
/// to lessons (`LessonsKit`). Barge-in pauses nothing.
public final class HostClock: DrawingClock, @unchecked Sendable {
    static let drainLookahead = 0.0005

    private struct Event {
        var token: Int
        var time: Double
        var action: @MainActor () -> Void
    }

    private let time: @Sendable () -> Double
    private let scheduler: any ClockWakeScheduling
    private var events: [Event] = []
    private var nextToken = 1
    private var wakeToken: (any ClockWakeToken)?

    public init(time: @escaping @Sendable () -> Double = { CACurrentMediaTime() }, scheduler: any ClockWakeScheduling = DispatchClockWakeScheduler()) {
        self.time = time
        self.scheduler = scheduler
    }

    public func now() -> Double { time() }
    public let isPaused = false
    public var pendingEventCount: Int { events.count }

    @MainActor @discardableResult
    public func schedule(at when: Double, _ action: @escaping @MainActor () -> Void) -> Int {
        let token = nextToken
        nextToken += 1
        events.append(Event(token: token, time: when, action: action))
        rearm()
        return token
    }

    @MainActor public func cancel(_ token: Int) {
        events.removeAll { $0.token == token }
        rearm()
    }

    @MainActor private func rearm() {
        wakeToken?.cancel()
        wakeToken = nil
        guard let next = events.map(\.time).min() else { return }
        wakeToken = scheduler.wake(after: max(0, next - now())) { [weak self] in self?.drain() }
    }

    @MainActor private func drain() {
        while true {
            let limit = now() + Self.drainLookahead
            let due = events.indices.filter { events[$0].time <= limit }.min { events[$0].time < events[$1].time }
            guard let due else { break }
            let event = events.remove(at: due)
            event.action()
        }
        rearm()
    }
}
