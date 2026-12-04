import Foundation

/// Where the session reads time. The host maps this to its own media clock; tests drive `ManualDrawingClock`.
public protocol DrawingClock: Sendable {
    /// Seconds, on any origin.
    func now() -> Double
}

/// A clock that only moves when told to.
public final class ManualDrawingClock: DrawingClock, @unchecked Sendable {
    private let lock = NSLock()
    private var time: Double

    public init(_ start: Double = 0) {
        time = start
    }

    public func now() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return time
    }

    public func set(_ newTime: Double) {
        lock.lock()
        defer { lock.unlock() }
        time = newTime
    }
}
