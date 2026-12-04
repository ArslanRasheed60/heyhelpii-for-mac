import Foundation

/// `DrawnOnboardingFinalePrefetch`: the finale's drawing turn starts when the phase becomes `finale`, and its program
/// is held by `commitGate` until Show me adopts it. Only the bookkeeping lives here; the held turn itself belongs to
/// the host's model lane.
public struct DrawnTourFinalePrefetch: Sendable, Equatable {
    public struct GateInputs: Sendable, Equatable {
        public var runningStep: OnboardingTutorialStep?
        public var sendOffInProgress: Bool
        public var debugInterviewOnlyRun: Bool
        /// The person is signed in.
        public var signedIn: Bool
        public var transcriptHasUserLine: Bool
        public var planBuilt: Bool
        public var planInFlight: Bool
        public var activeVoiceTurn: Bool

        public init(
            runningStep: OnboardingTutorialStep?, sendOffInProgress: Bool, debugInterviewOnlyRun: Bool, signedIn: Bool,
            transcriptHasUserLine: Bool, planBuilt: Bool, planInFlight: Bool, activeVoiceTurn: Bool
        ) {
            self.runningStep = runningStep
            self.sendOffInProgress = sendOffInProgress
            self.debugInterviewOnlyRun = debugInterviewOnlyRun
            self.signedIn = signedIn
            self.transcriptHasUserLine = transcriptHasUserLine
            self.planBuilt = planBuilt
            self.planInFlight = planInFlight
            self.activeVoiceTurn = activeVoiceTurn
        }
    }

    /// Exact: drawn tour enabled (constant true), step is finale, no send-off, not the debug interview-only run, signed
    /// in, a user line in the transcript, the plan built or not in flight, and no voice turn running.
    public static func canStart(_ g: GateInputs) -> Bool {
        g.runningStep == .finale && !g.sendOffInProgress && !g.debugInterviewOnlyRun && g.signedIn && g.transcriptHasUserLine
            && (g.planBuilt || !g.planInFlight) && !g.activeVoiceTurn
    }

    public private(set) var generation = 0
    public private(set) var isStarting = false
    public private(set) var startedGeneration: Int?
    public private(set) var didFail = false
    public private(set) var startedAt: Date?

    public init() {}

    /// Whether a held turn exists for the current generation.
    public var isLive: Bool { startedGeneration == generation && !didFail }

    /// Nothing new while one is starting or already started. True when the caller should start one.
    public mutating func begin(now: Date) -> Bool {
        guard !isStarting, startedGeneration != generation else { return false }
        isStarting = true
        startedAt = now
        return true
    }

    /// The host reports whether its lane took the held turn. A lane that can't hold one fails the prefetch, so Show me starts fresh.
    public mutating func started(_ ok: Bool) {
        isStarting = false
        startedGeneration = generation
        didFail = !ok
    }

    /// A live turn not yet adopted. Adoption hands the turn to the tour and clears this object by generation, so a
    /// later run can prefetch again.
    public mutating func adopt() -> Bool {
        guard isLive else { return false }
        reset()
        return true
    }

    /// Discard by generation. Returns true when a turn was live (an adopted one is already cleared), so the host should
    /// cancel it.
    @discardableResult
    public mutating func discard() -> Bool {
        let cancel = isLive
        reset()
        return cancel
    }

    private mutating func reset() {
        generation += 1
        isStarting = false
        startedGeneration = nil
        didFail = false
        startedAt = nil
    }
}
