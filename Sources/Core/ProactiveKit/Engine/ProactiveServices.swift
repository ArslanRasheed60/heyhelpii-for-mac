import Foundation

// What the app supplies. Everything is a small protocol so the engines stay testable and free of AppKit.

/// Current app facts, built fresh on each read.
@MainActor
public protocol ProactiveAppStateProviding: AnyObject {
    var snapshot: ProactiveAppSnapshot { get }
}

/// Minimum of the HID event ages and the push-to-talk monitor's keyboard activity.
@MainActor
public protocol ProactiveIdleTimeProviding: AnyObject {
    func secondsSinceLastInput() -> TimeInterval
}

public enum ProactiveChime: Int, Sendable {
    /// Morning invitation. `helpii-question.wav`, id 8.
    case helpiiQuestion = 8
    /// Meeting countdown and the Spotify voice tip. `connection-question.wav`, id 11.
    case connectionQuestion = 11
}

@MainActor
public protocol ProactiveSoundPlaying: AnyObject {
    func play(_ chime: ProactiveChime, volume: Double)
}

/// A job for an approved card. `userText` is the chat message; `contextNote` is the system-side note the job reads.
public struct SuggestionJobLaunchRequest: Equatable, Sendable {
    public var title: String
    public var userText: String
    public var contextNote: String
    public var checkReason: ProactiveAgentCheckReason
    public var cardID: UUID?

    public init(title: String, userText: String, contextNote: String, checkReason: ProactiveAgentCheckReason, cardID: UUID? = nil) {
        self.cardID = cardID
        self.title = title
        self.userText = userText
        self.contextNote = contextNote
        self.checkReason = checkReason
    }
}

public struct ProactiveJobLaunchOutcome: Equatable, Sendable {
    public var dispatched: Bool
    public var jobID: String?
    public var taskIdentifier: UUID?

    public init(dispatched: Bool, jobID: String? = nil, taskIdentifier: UUID? = nil) {
        self.dispatched = dispatched
        self.jobID = jobID
        self.taskIdentifier = taskIdentifier
    }

    public static let refused = ProactiveJobLaunchOutcome(dispatched: false)
}

/// One routine run. `userText` holds the marker and task; `contextNote` is the run-number line.
public struct RoutineRunLaunchRequest: Equatable, Sendable {
    public var routineID: String
    public var jobID: String?
    public var title: String
    public var runNumber: Int
    public var trigger: HelpiiRoutineRunTrigger
    public var userText: String
    public var contextNote: String
    /// `Running your routine: <title>`, shown while the run starts.
    public var statusLine: String

    public init(
        routineID: String,
        jobID: String?,
        title: String,
        runNumber: Int,
        trigger: HelpiiRoutineRunTrigger,
        userText: String,
        contextNote: String,
        statusLine: String
    ) {
        self.routineID = routineID
        self.jobID = jobID
        self.title = title
        self.runNumber = runNumber
        self.trigger = trigger
        self.userText = userText
        self.contextNote = contextNote
        self.statusLine = statusLine
    }
}

/// A job starts immediately with a visible cancel window.
@MainActor
public protocol ProactiveJobLaunching: AnyObject {
    func launchSuggestionJob(_ request: SuggestionJobLaunchRequest) -> ProactiveJobLaunchOutcome
    func launchRoutineRun(_ request: RoutineRunLaunchRequest) -> ProactiveJobLaunchOutcome
    /// The job's display title, for the routine status line.
    func jobTitle(jobID: String) -> String?
    /// Where a routine's run stands, for reconciling a run that lost its owner.
    func routineTaskStatus(taskIdentifier: UUID) -> RoutineTaskStatus
}

public enum RoutineTaskStatus: Equatable, Sendable {
    case running
    case finished(RoutineRunOutcome)
    /// No task with that identifier exists, typically after a restart.
    case missing
}

/// How a run ended.
public struct RoutineRunOutcome: Equatable, Sendable {
    public var summary: String?
    public var failed: Bool
    public var interrupted: Bool
    /// True when the user stopped this run; a stopped run never retries.
    public var stoppedByUser: Bool
    public var transientConnectivity: Bool

    public init(summary: String?, failed: Bool, interrupted: Bool = false, stoppedByUser: Bool = false, transientConnectivity: Bool = false) {
        self.summary = summary
        self.failed = failed
        self.interrupted = interrupted
        self.stoppedByUser = stoppedByUser
        self.transientConnectivity = transientConnectivity
    }
}

/// The voice lane as these features use it.
@MainActor
public protocol ProactiveVoiceLane: AnyObject {
    /// Silent context note, `[App] …`.
    func addAppNote(_ text: String)
    /// Speak this line exactly.
    func speakExactLine(_ line: String)
    /// When true the approve flow stays quiet.
    var suppressesSpokenAcknowledgement: Bool { get }
    /// Opens the voice turn that adjusts a card. The note carries the question budget.
    func beginAdjustmentTurn(cardID: UUID, note: String)
    func endAdjustmentTurn(cardID: UUID)
    /// `[App] …` draws the morning. Returns false when the turn could not start.
    func playMorningPaper(voiceText: String, noteJSON: String) -> Bool
    /// Speaks the invitation. The words are not fixed.
    func narrateMorningInvitation(instruction: String, inputJSON: String, voiceLaneNote: String)
}

/// `Show me` folds the notch away.
@MainActor
public protocol ProactiveNavigating: AnyObject {
    func foldNotchAway()
}

/// Sweep inputs the app knows.
@MainActor
public protocol ProactiveSweepContextProviding: AnyObject {
    func helpiiSummaries() -> [ProactiveSweepRequestBody.HelpiiSummary]
}

/// Runs the sweep.
public protocol ProactiveSweepBackend: AnyObject, Sendable {
    func startJob(_ body: ProactiveSweepRequestBody) async throws -> ProactiveSweepJobStatus
    func pollJob(jobID: String) async throws -> ProactiveSweepJobStatus
}

/// Returns the final text. The app decides the model.
public protocol ProactiveSweepModelRunning: Sendable {
    func runSweep(systemPrompt: String, requestJSON: String, researchOnly: Bool) async throws -> String
}

public protocol LearningSkillCatalogProviding: AnyObject {
    /// Skill files the app really has for the sidecar prompt. Rows without one are not offered.
    var availableLearningSkillIDs: Set<String> { get }
    func activateLearningSkill(_ suggestion: ActiveSidecarLearningSuggestion)
}

@MainActor
public protocol FrontmostAppContextProviding: AnyObject {
    /// Sampled once per monitor tick. Reads the browser page only for a known browser when `readBrowserPage` is true.
    func currentContext(readBrowserPage: Bool) -> FrontmostAppContext
}

/// Implemented over EventKit.
public protocol UpcomingCalendarProviding: AnyObject, Sendable {
    /// Connected means the source is usable: calendar access granted.
    func fetchUpcomingEvents(now: Date) async throws -> UpcomingCalendarFetchResult
    /// Asks for access when nobody has answered yet. Called only when the person turns the Developer row on.
    func requestAccessIfNeeded() async
}

extension UpcomingCalendarProviding {
    public func requestAccessIfNeeded() async {}
}

public struct UpcomingCalendarFetchResult: Equatable, Sendable {
    public var connected: Bool
    public var events: [UpcomingCalendarEvent]

    public init(connected: Bool, events: [UpcomingCalendarEvent]) {
        self.connected = connected
        self.events = events
    }
}
