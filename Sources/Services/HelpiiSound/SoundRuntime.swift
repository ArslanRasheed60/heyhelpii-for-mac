import Dispatch
import Foundation
import QuartzCore
import os

/// Monotonic seconds. The production clock is `CACurrentMediaTime`, which shares its timebase with render timestamps.
public protocol SoundClock: Sendable {
    var now: TimeInterval { get }
}

public struct HostSoundClock: SoundClock {
    public init() {}
    public var now: TimeInterval { CACurrentMediaTime() }
}

public protocol SoundRepeatingTask: AnyObject, Sendable {
    func cancel()
}

/// A serial executor. All mutable player state is confined to one of these, so tests can run a player on virtual time.
public protocol SoundTaskQueue: Sendable {
    func async(_ work: @escaping @Sendable () -> Void)
    func asyncAfter(_ delay: TimeInterval, _ work: @escaping @Sendable () -> Void)
    func repeating(first: TimeInterval, every: TimeInterval, _ handler: @escaping @Sendable () -> Void) -> any SoundRepeatingTask
}

public final class DispatchSoundTaskQueue: SoundTaskQueue {
    private let queue: DispatchQueue

    public init(label: String, qos: DispatchQoS = .userInitiated) {
        queue = DispatchQueue(label: label, qos: qos)
    }

    public func async(_ work: @escaping @Sendable () -> Void) {
        queue.async(execute: work)
    }

    public func asyncAfter(_ delay: TimeInterval, _ work: @escaping @Sendable () -> Void) {
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public func repeating(first: TimeInterval, every: TimeInterval, _ handler: @escaping @Sendable () -> Void) -> any SoundRepeatingTask {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + first, repeating: every)
        timer.setEventHandler(handler: handler)
        timer.resume()
        return DispatchRepeatingTask(timer: timer)
    }
}

private final class DispatchRepeatingTask: SoundRepeatingTask, @unchecked Sendable {
    private let timer: any DispatchSourceTimer

    init(timer: any DispatchSourceTimer) {
        self.timer = timer
    }

    func cancel() {
        timer.cancel()
    }
}

public typealias SoundLog = @Sendable (String) -> Void

public enum SoundLogging {
    private static let logger = Logger(subsystem: "com.devfamz.helpii", category: "sound")

    public static let system: SoundLog = { message in
        logger.log("\(message, privacy: .public)")
    }
}
