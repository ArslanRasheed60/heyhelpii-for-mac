import Foundation

public enum JobTaskLifecycle: String, Codable, CaseIterable, Sendable {
    case queued, running, completed, failed, interrupted

    public var isTerminal: Bool {
        switch self {
        case .queued, .running: false
        case .completed, .failed, .interrupted: true
        }
    }
}

/// The part of the app's in-memory agent task that job rules read. The app fills this from its
/// own turn loop; this package never runs turns.
public struct JobTaskSnapshot: Equatable, Sendable {
    public var taskID: UUID
    public var jobIdentifier: String?
    public var threadID: String?
    public var currentTurnID: String?
    public var lifecycle: JobTaskLifecycle
    public var pendingComputerUseRequest: String?
    public var requiresExtraEffortApproval: Bool
    public var pendingUserStep: HelpiiJobUserStep?
    public var latestActivityText: String?
    public var latestThinkingHeading: String?
    public var finalResponseMarkdown: String?
    public var finalSummary: String?
    /// The files this turn created, changed or deleted (`fileDiffItems`), reset with each turn, never saved.
    public var fileDiffItems: [JobFileDiffItem] = []
    public var failureSummary: String?
    public var userFacingArtifactPaths: [String]
    public var learnedHowTos: [String]
    public var finalAnswer: HelpiiAnswer?
    /// `<DONE_TITLE>`. The job's title is not changed by it; surfaces show it.
    public var completedThreadName: String?
    public var suggestedNextActions: [String] = []
    public var routineJSON: String?
    /// What each `Reading:` status line named this turn, for the chat's sites
    /// chip.
    public var sitesReadThisTurn: [String] = []

    public init(
        taskID: UUID = UUID(),
        jobIdentifier: String? = nil,
        threadID: String? = nil,
        currentTurnID: String? = nil,
        lifecycle: JobTaskLifecycle,
        pendingComputerUseRequest: String? = nil,
        requiresExtraEffortApproval: Bool = false,
        pendingUserStep: HelpiiJobUserStep? = nil,
        latestActivityText: String? = nil,
        latestThinkingHeading: String? = nil,
        finalResponseMarkdown: String? = nil,
        finalSummary: String? = nil,
        failureSummary: String? = nil,
        userFacingArtifactPaths: [String] = [],
        learnedHowTos: [String] = [],
        finalAnswer: HelpiiAnswer? = nil
    ) {
        self.taskID = taskID
        self.jobIdentifier = jobIdentifier
        self.threadID = threadID
        self.currentTurnID = currentTurnID
        self.lifecycle = lifecycle
        self.pendingComputerUseRequest = pendingComputerUseRequest
        self.requiresExtraEffortApproval = requiresExtraEffortApproval
        self.pendingUserStep = pendingUserStep
        self.latestActivityText = latestActivityText
        self.latestThinkingHeading = latestThinkingHeading
        self.finalResponseMarkdown = finalResponseMarkdown
        self.finalSummary = finalSummary
        self.failureSummary = failureSummary
        self.userFacingArtifactPaths = userFacingArtifactPaths
        self.learnedHowTos = learnedHowTos
        self.finalAnswer = finalAnswer
    }

    /// Report wiring: a parsed final reply fills the task the job rules read.
    public mutating func apply(_ reply: FinalReply) {
        finalResponseMarkdown = reply.body
        finalSummary = reply.summary
        userFacingArtifactPaths = reply.artifacts
        learnedHowTos = reply.learned
        pendingUserStep = reply.userStep
        finalAnswer = reply.answer
        completedThreadName = reply.doneTitle
        suggestedNextActions = reply.nextActions
        routineJSON = reply.routineJSON
        if let request = reply.computerUseRequest { pendingComputerUseRequest = request }
    }

    public var isPausedOnRequest: Bool {
        pendingComputerUseRequest != nil || requiresExtraEffortApproval
    }
}
