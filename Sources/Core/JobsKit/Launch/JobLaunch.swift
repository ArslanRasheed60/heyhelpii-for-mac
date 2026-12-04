import Foundation

/// Launch status labels. The label stays for reference.
public enum JobLaunchStage: String, CaseIterable, Sendable {
    case launching, connectingTools, loadingPreferences, checkingAccess, openingConversation

    public var label: String {
        switch self {
        case .launching: "Launching Agent Mode..."
        case .connectingTools: "Connecting agent and tools…"
        case .loadingPreferences: "Loading your preferences…"
        case .checkingAccess: "Checking task access…"
        case .openingConversation: "Opening conversation and tools…"
        }
    }

    public var slowLabel: String? {
        switch self {
        case .connectingTools: "Still connecting tools — no action needed"
        case .checkingAccess: "Still checking task access — no action needed"
        case .launching, .loadingPreferences, .openingConversation: nil
        }
    }

    public static let ownKeySequence: [JobLaunchStage] = [.launching, .connectingTools, .loadingPreferences, .openingConversation]

    public static let slowThreshold: TimeInterval = 8

    public func displayLabel(elapsed: TimeInterval) -> String {
        if elapsed >= Self.slowThreshold, let slowLabel { return slowLabel }
        return label
    }
}

public enum PreLaunchCancelWindow {
    public static let seconds = 5
    public static let tick: TimeInterval = 1

    public static func label(remaining: Int) -> String {
        "Click ✕ to cancel · \(remaining)"
    }

    public enum Decision: Equatable, Sendable {
        case offer
        case skipFollowUp
        case skipIntentional
    }

    /// Follow-ups (a target thread) and launches that did not ask for the window skip it.
    public static func decide(hasTargetThread: Bool, shouldOffer: Bool) -> Decision {
        if hasTargetThread { return .skipFollowUp }
        return shouldOffer ? .offer : .skipIntentional
    }

    /// Calls `onTick` with 5...1, sleeping one second after each. Throws `CancellationError` when the
    /// surrounding task is cancelled, which is how ✕ works. `sleep` is injected so tests take no time.
    public static func run(
        sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
        onTick: @Sendable (Int) async -> Void
    ) async throws {
        for remaining in stride(from: seconds, through: 1, by: -1) {
            try Task.checkCancellation()
            await onTick(remaining)
            try await sleep(tick)
        }
        try Task.checkCancellation()
    }
}
