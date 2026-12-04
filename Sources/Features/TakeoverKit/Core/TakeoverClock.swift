import Foundation

/// Injected time.
@MainActor
public protocol TakeoverClock: AnyObject {
    var now: Date { get }
    func sleep(seconds: TimeInterval) async throws
}

@MainActor
public final class SystemTakeoverClock: TakeoverClock {
    public init() {}

    public var now: Date { Date() }

    public func sleep(seconds: TimeInterval) async throws {
        guard seconds > 0 else {
            try Task.checkCancellation()
            return
        }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
