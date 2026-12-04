import Foundation

/// Until it passes a Gemini voice speaks with its OpenAI stand-in. A line that fails after sound started is only cut
/// off and sets nothing.
public final class GeminiVoiceFallback: @unchecked Sendable {
    public static let seconds: TimeInterval = 600
    public static let shared = GeminiVoiceFallback()

    public static let lineFailedLog = "the OpenAI voice takes over from the next session"
    public static let unavailableLog = "Gemini voice failed recently — the OpenAI voice is used this session"

    private let lock = NSLock()
    private var until: Date?

    public init() {}

    public func isActive(now: Date = Date()) -> Bool {
        lock.withLock { until.map { now < $0 } ?? false }
    }

    public func noteLineFailedBeforeSound(now: Date = Date()) {
        lock.withLock { until = now.addingTimeInterval(Self.seconds) }
    }

    public func reset() {
        lock.withLock { until = nil }
    }

    public static func lineFailedLine(_ reason: String) -> String { "Gemini line failed (\(reason)) — \(lineFailedLog)" }
}
