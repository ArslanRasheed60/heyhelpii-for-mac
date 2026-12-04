import Foundation

/// Using the fallback for 10 minutes" and a static date is set to now + 600 s; until then every press listens through
/// the fallback without trying the hosted service.
public final class ListenerAccountFallback: @unchecked Sendable {
    public static let words = ["credit", "billing", "quota", "exhausted", "prepayment", "payment"]
    public static let seconds: TimeInterval = 600
    public static let shared = ListenerAccountFallback()

    private let lock = NSLock()
    private var until: Date?

    public init() {}

    public static func isAccountRefusal(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return words.contains { lowered.contains($0) }
    }

    /// Whether the hosted ears are skipped right now.
    public func isSkipping(now: Date = Date()) -> Bool {
        lock.withLock { until.map { now < $0 } ?? false }
    }

    /// A failed press's message: an account refusal starts the 10 minutes. True when it did.
    @discardableResult
    public func noteFailure(message: String?, now: Date = Date()) -> Bool {
        guard let message, Self.isAccountRefusal(message) else { return false }
        lock.withLock { until = now.addingTimeInterval(Self.seconds) }
        return true
    }

    public func reset() {
        lock.withLock { until = nil }
    }

    public static func logLine(service: String) -> String { "\(service) rejected this account; switching to the backup listener for 10 minutes" }
}
