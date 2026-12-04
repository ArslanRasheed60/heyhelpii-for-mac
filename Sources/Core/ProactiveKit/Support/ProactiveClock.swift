import Foundation

/// Injected time so every timer path can be tested without waiting.
public protocol ProactiveClock: Sendable {
    var now: Date { get }
    func sleep(seconds: TimeInterval) async throws
}

public struct SystemProactiveClock: ProactiveClock {
    public init() {}

    public var now: Date { Date() }

    public func sleep(seconds: TimeInterval) async throws {
        guard seconds > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}

/// Injected randomness for face and phrase choice.
public protocol ProactiveRandomSource: Sendable {
    /// A value in `0..<upperBound`. `upperBound` is always positive.
    func index(below upperBound: Int) -> Int
}

public struct SystemProactiveRandomSource: ProactiveRandomSource {
    public init() {}

    public func index(below upperBound: Int) -> Int { Int.random(in: 0..<upperBound) }
}

/// Local diagnostic and product events. Nothing here leaves the Mac.
public protocol ProactiveEventSink: AnyObject {
    func record(_ name: String, properties: [String: String])
}

public final class SilentProactiveEventSink: ProactiveEventSink {
    public init() {}

    public func record(_ name: String, properties: [String: String]) {}
}
