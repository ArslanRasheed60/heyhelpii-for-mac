import Foundation

/// With a 60% roll and when the text is not a question or a stop, after 1–3 s the job "agrees" with a thumbs-up, kept
/// by the steer's index in the turn's prompts, and the tapback chime plays once for it. Any newer steer cancels a
/// pending one first; the turn's opening prompt (index 0) never gets one; it lands only if the steer is still the
/// newest and the turn still runs. The model is told nothing, and nothing is drawn.
@MainActor
public final class SteerTapbackTracker {
    public enum Tapback: String, Sendable, Equatable {
        case thumbsUp = "thumbs_up"
    }

    private struct Turn {
        var prompts: [String]
        var pending: Task<Void, Never>?
        var acknowledged: [Int: Tapback] = [:]
    }

    private var turns: [String: Turn] = [:]
    private let roll: () -> Double
    private let delay: () -> TimeInterval
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let isRunning: (String) -> Bool
    /// A tapback just landed: the thread and the steer's index. The caller plays the chime.
    public var onAcknowledged: ((String, Int) -> Void)?

    public init(
        roll: @escaping () -> Double = { Double.random(in: 0..<1) },
        delay: @escaping () -> TimeInterval = { Double.random(in: SteerTapback.delayRange) },
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
        isRunning: @escaping (String) -> Bool
    ) {
        self.roll = roll
        self.delay = delay
        self.sleep = sleep
        self.isRunning = isRunning
    }

    /// A new turn: its prompt is index 0, and anything pending or acknowledged from the last turn is dropped.
    public func beginTurn(threadKey: String, prompt: String) {
        turns[threadKey]?.pending?.cancel()
        turns[threadKey] = Turn(prompts: [prompt])
    }

    /// The turn ended: nothing pending can land any more.
    public func endTurn(threadKey: String) {
        turns[threadKey]?.pending?.cancel()
        turns[threadKey]?.pending = nil
    }

    /// The thumbs-ups of the thread's current turn, by steer index.
    public func acknowledged(threadKey: String) -> [Int: Tapback] { turns[threadKey]?.acknowledged ?? [:] }

    /// The steers of the current turn that got a thumbs-up, as trimmed text (what the Home window matches its sent
    /// bubbles on).
    public func acknowledgedSteers(threadKey: String) -> [String] {
        guard let turn = turns[threadKey] else { return [] }
        return turn.acknowledged.keys.sorted().compactMap { $0 < turn.prompts.count ? turn.prompts[$0] : nil }
    }

    /// A steer was taken by the running turn.
    public func steered(threadKey: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var turn = turns[threadKey] else { return }
        turn.prompts.append(trimmed)
        let index = turn.prompts.count - 1
        turn.pending?.cancel()
        turn.pending = nil
        if index > 0, SteerTapback.shouldTapback(trimmed, roll: roll()) {
            let wait = delay()
            turn.pending = Task { [weak self, sleep] in
                await sleep(wait)
                guard !Task.isCancelled else { return }
                self?.fire(threadKey: threadKey, index: index)
            }
        }
        turns[threadKey] = turn
    }

    private func fire(threadKey: String, index: Int) {
        guard var turn = turns[threadKey], index == turn.prompts.count - 1, isRunning(threadKey) else { return }
        turn.pending = nil
        guard index > 0, index < turn.prompts.count, turn.acknowledged[index] == nil else {
            turns[threadKey] = turn
            return
        }
        turn.acknowledged[index] = .thumbsUp
        turns[threadKey] = turn
        onAcknowledged?(threadKey, index)
    }
}
