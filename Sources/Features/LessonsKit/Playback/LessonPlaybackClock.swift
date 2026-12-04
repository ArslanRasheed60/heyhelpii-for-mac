import Foundation
import QuartzCore

public protocol LessonCancellable: AnyObject {
    func cancel()
}

/// One-shot wake-ups for the clock and repeating ticks for progress, so tests can drive both by hand.
@MainActor
public protocol LessonTimers: AnyObject {
    func after(_ delay: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> any LessonCancellable
    func every(_ interval: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> any LessonCancellable
}

/// The drawing engine reads its time here and schedules on it, so a rebuild can run a whole program while paused and
/// a seek can step every due event in order. Layers that follow the clock have their Core Animation time pinned to it,
/// so ink already painted is held at the right frame whenever the clock is paused or moved.
@MainActor
public final class LessonPlaybackClock {
    /// Events within this of `now` count as due when draining.
    public static let drainSlack = 0.0005

    private struct Event {
        var token: Int
        var time: TimeInterval
        var action: @MainActor () -> Void
    }

    public private(set) var isPaused = true
    private var origin: TimeInterval = 0
    private var heldTime: TimeInterval = 0
    private var events: [Event] = []
    private var nextToken = 1
    private var wakeTimer: (any LessonCancellable)?
    private var followingLayers: [CALayer] = []

    private let hostNow: LessonNow
    private let timers: any LessonTimers

    public init(now: @escaping LessonNow = LessonTime.host, timers: any LessonTimers) {
        hostNow = now
        self.timers = timers
    }

    /// Held time while paused, host time less origin while running.
    public var time: TimeInterval {
        isPaused ? heldTime : hostNow() - origin
    }

    /// Adds a layer whose timing follows the clock.
    public func follow(_ layer: CALayer) {
        followingLayers.append(layer)
        sync(layer)
    }

    public func play() {
        guard isPaused else { return }
        origin = hostNow() - heldTime
        isPaused = false
        syncFollowers()
        rearm()
    }

    public func pause() {
        guard !isPaused else { return }
        heldTime = time
        isPaused = true
        rearm()
        syncFollowers()
    }

    /// Drops every event and goes back to a paused zero.
    public func reset() {
        events = []
        heldTime = 0
        isPaused = true
        rearm()
        syncFollowers()
    }

    /// An event due now still waits for the next drain or seek; scheduling itself never runs it.
    @discardableResult
    public func schedule(at time: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Int {
        let token = nextToken
        nextToken += 1
        events.append(Event(token: token, time: time, action: action))
        rearm()
        return token
    }

    public func cancel(_ token: Int) {
        events.removeAll { $0.token == token }
        rearm()
    }

    /// Pauses, runs every event due by `target` in time order with the held time walking forward, lands exactly on
    /// `target`, then resumes if it was running.
    public func seek(to target: TimeInterval) {
        let wasPaused = isPaused
        heldTime = time
        isPaused = true
        while let event = takeEarliest(notAfter: target) {
            heldTime = max(heldTime, event.time)
            event.action()
        }
        heldTime = target
        if !wasPaused {
            origin = hostNow() - target
            isPaused = false
        }
        syncFollowers()
        rearm()
    }

    private func takeEarliest(notAfter limit: TimeInterval) -> Event? {
        let due = events.enumerated().filter { $0.element.time <= limit }
        guard let earliest = due.min(by: { $0.element.time < $1.element.time }) else { return nil }
        events.remove(at: earliest.offset)
        return earliest.element
    }

    /// Strict timer on the main queue, with no repeat, for the next event.
    private func rearm() {
        wakeTimer?.cancel()
        wakeTimer = nil
        guard !isPaused, let next = events.map(\.time).min() else { return }
        wakeTimer = timers.after(max(0, next - time)) { [weak self] in
            self?.drain()
        }
    }

    private func drain() {
        while !isPaused, let event = takeEarliest(notAfter: time + Self.drainSlack) {
            event.action()
        }
        rearm()
    }

    private func syncFollowers() {
        for layer in followingLayers {
            sync(layer)
        }
    }

    private func sync(_ layer: CALayer) {
        CATransaction.withoutActions {
            if isPaused {
                layer.speed = 0
                layer.beginTime = 0
                layer.timeOffset = heldTime
            } else {
                layer.speed = 1
                layer.timeOffset = 0
                layer.beginTime = origin
            }
        }
    }
}

/// Dispatch and `Timer` behind `LessonTimers`.
@MainActor
public final class SystemLessonTimers: LessonTimers {
    public nonisolated init() {}

    private final class SourceToken: LessonCancellable {
        let source: DispatchSourceTimer

        init(source: DispatchSourceTimer) {
            self.source = source
        }

        func cancel() {
            source.cancel()
        }
    }

    private final class TimerToken: LessonCancellable {
        let timer: Timer

        init(timer: Timer) {
            self.timer = timer
        }

        func cancel() {
            timer.invalidate()
        }
    }

    /// Leeway 500 µs, strict, as.
    public func after(_ delay: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> any LessonCancellable {
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        source.schedule(deadline: .now() + max(0, delay), leeway: .microseconds(500))
        source.setEventHandler {
            MainActor.assumeIsolated { fire() }
        }
        source.resume()
        return SourceToken(source: source)
    }

    public func every(_ interval: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> any LessonCancellable {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { fire() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return TimerToken(timer: timer)
    }
}
