import Foundation

/// How a job's request for a step on the Mac resolved.
public enum MacStepAnswer: Sendable, Equatable {
    case drove(String)
    case declined
    case noAnswer
    case notYet
    case beingDriven
    case couldNotStart

    /// The status recorded for analytics.
    public var analyticsStatus: String {
        switch self {
        case .drove: "done"
        case .declined: "declined"
        case .noAnswer: "no_answer"
        case .notYet: "waiting"
        case .beingDriven: "in_progress"
        case .couldNotStart: "could_not_start"
        }
    }
}

/// The open `mac_step` calls per job. A call waits up to its open window, polling every 2 s; several calls for one job
/// share one wait.
@MainActor
public final class MacStepWaiters {
    public nonisolated static let openCallSeconds: TimeInterval = 240
    public nonisolated static let pollSeconds: TimeInterval = 2

    private struct Waiting {
        var step: String
        var askedAt: Date
        var continuations: [CheckedContinuation<MacStepAnswer, Never>]
    }

    private let clock: any TakeoverClock
    private var waiting: [UUID: Waiting] = [:]
    public private(set) var driving: Set<UUID> = []
    /// Steps whose open call ended before an answer: the request stays on the card.
    public private(set) var unanswered: [UUID: String] = [:]

    public init(clock: any TakeoverClock) {
        self.clock = clock
    }

    public func waitingStep(for jobID: UUID) -> String? {
        waiting[jobID]?.step
    }

    public func wait(
        for jobID: UUID, step: String, openCallSeconds: TimeInterval = MacStepWaiters.openCallSeconds,
        stillRunning: @escaping @MainActor () -> Bool
    ) async -> MacStepAnswer {
        await withCheckedContinuation { continuation in
            if waiting[jobID] != nil {
                waiting[jobID]?.continuations.append(continuation)
                return
            }
            waiting[jobID] = Waiting(step: step, askedAt: clock.now, continuations: [continuation])
            let deadline = clock.now.addingTimeInterval(openCallSeconds)
            Task { [weak self] in
                await self?.watch(jobID: jobID, deadline: deadline, stillRunning: stillRunning)
            }
        }
    }

    private func watch(jobID: UUID, deadline: Date, stillRunning: @MainActor () -> Bool) async {
        while waiting[jobID] != nil {
            if !stillRunning() {
                resolve(jobID, with: .noAnswer)
                return
            }
            if clock.now > deadline {
                if let step = waiting[jobID]?.step, !driving.contains(jobID) {
                    unanswered[jobID] = step
                }
                resolve(jobID, with: driving.contains(jobID) ? .beingDriven : .notYet)
                return
            }
            try? await clock.sleep(seconds: Self.pollSeconds)
        }
    }

    /// Finishes every open call for the job. An answer that ends the request also clears `driving` and `unanswered`.
    public func resolve(_ jobID: UUID, with answer: MacStepAnswer) {
        switch answer {
        case .notYet, .beingDriven:
            break
        case .drove, .declined, .noAnswer, .couldNotStart:
            driving.remove(jobID)
            unanswered.removeValue(forKey: jobID)
        }
        let continuations = waiting.removeValue(forKey: jobID)?.continuations ?? []
        for continuation in continuations {
            continuation.resume(returning: answer)
        }
    }

    public func markDriving(_ jobID: UUID) {
        driving.insert(jobID)
        unanswered.removeValue(forKey: jobID)
    }
}
