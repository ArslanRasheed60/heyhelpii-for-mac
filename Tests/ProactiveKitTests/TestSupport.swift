import Foundation
@testable import ProactiveKit

let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}()

func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
    utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
}

/// Manual time. Only durations listed in `fastForward` complete, advancing `now`; every other sleep waits for cancellation,
/// so an expiry or timer task armed by the code under test cannot fire behind a test's back.
final class TestClock: ProactiveClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var recorded: [TimeInterval] = []
    private var skippable: Set<TimeInterval>

    init(_ start: Date, fastForward: Set<TimeInterval> = []) {
        current = start
        skippable = fastForward
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    var sleeps: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func set(_ date: Date) {
        lock.lock()
        defer { lock.unlock() }
        current = date
    }

    func advance(_ seconds: TimeInterval) { set(now.addingTimeInterval(seconds)) }

    private func begin(_ seconds: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(seconds)
        guard skippable.contains(seconds) else { return false }
        current = current.addingTimeInterval(seconds)
        return true
    }

    func sleep(seconds: TimeInterval) async throws {
        if begin(seconds) {
            await Task.yield()
            try Task.checkCancellation()
            return
        }
        try await Task.sleep(nanoseconds: 3_600_000_000_000)
    }
}

struct FixedRandom: ProactiveRandomSource {
    var value: Int
    func index(below upperBound: Int) -> Int { min(value, upperBound - 1) }
}

@MainActor final class FakeAppState: ProactiveAppStateProviding {
    var snapshot = ProactiveAppSnapshot()
}

@MainActor final class FakeIdle: ProactiveIdleTimeProviding {
    var seconds: TimeInterval = 1
    func secondsSinceLastInput() -> TimeInterval { seconds }
}

@MainActor final class FakeSound: ProactiveSoundPlaying {
    var played: [(ProactiveChime, Double)] = []
    func play(_ chime: ProactiveChime, volume: Double) { played.append((chime, volume)) }
}

@MainActor final class FakeJobs: ProactiveJobLaunching {
    var suggestionRequests: [SuggestionJobLaunchRequest] = []
    var routineRequests: [RoutineRunLaunchRequest] = []
    var outcome = ProactiveJobLaunchOutcome(dispatched: true, jobID: "job-1", taskIdentifier: UUID())
    var taskStatus: RoutineTaskStatus = .running

    func launchSuggestionJob(_ request: SuggestionJobLaunchRequest) -> ProactiveJobLaunchOutcome {
        suggestionRequests.append(request)
        return outcome
    }

    func launchRoutineRun(_ request: RoutineRunLaunchRequest) -> ProactiveJobLaunchOutcome {
        routineRequests.append(request)
        return outcome
    }

    func jobTitle(jobID: String) -> String? { nil }
    func routineTaskStatus(taskIdentifier: UUID) -> RoutineTaskStatus { taskStatus }
}

@MainActor final class FakeVoice: ProactiveVoiceLane {
    var notes: [String] = []
    var spoken: [String] = []
    var suppressesSpokenAcknowledgement = false
    var adjustmentNotes: [String] = []
    var endedAdjustments: [UUID] = []
    var paperNotes: [String] = []
    var paperAccepted = true
    var narrations: [String] = []

    func addAppNote(_ text: String) { notes.append(text) }
    func speakExactLine(_ line: String) { spoken.append(line) }
    func beginAdjustmentTurn(cardID: UUID, note: String) { adjustmentNotes.append(note) }
    func endAdjustmentTurn(cardID: UUID) { endedAdjustments.append(cardID) }

    func playMorningPaper(voiceText: String, noteJSON: String) -> Bool {
        paperNotes.append(noteJSON)
        return paperAccepted
    }

    func narrateMorningInvitation(instruction: String, inputJSON: String, voiceLaneNote: String) { narrations.append(inputJSON) }
}

@MainActor final class FakeRoutines: ApprovedRoutineRegistering {
    var registered: [(title: String, everyMinutes: Int, jobID: String?)] = []

    func registerApprovedCardRoutine(
        title: String,
        taskPrompt: String,
        everyMinutes: Int,
        jobID: String?,
        taskIdentifier: UUID?,
        now: Date
    ) -> HelpiiRoutine? {
        registered.append((title, everyMinutes, jobID))
        return nil
    }
}

final class RecordingEvents: ProactiveEventSink {
    var recorded: [(name: String, properties: [String: String])] = []
    func record(_ name: String, properties: [String: String]) { recorded.append((name, properties)) }
    func named(_ name: String) -> [[String: String]] { recorded.filter { $0.name == name }.map(\.properties) }
}

@MainActor final class FakeNetwork: RoutineNetworkStatusProviding { var isOnline: Bool? = true }
@MainActor final class FakeDisplay: RoutineDisplayStateProviding { var isMainDisplayAsleep = false }

@MainActor final class FakeKeepAwake: RoutineKeepAwakeControlling {
    var isOnACPower = true
    var states: [Bool] = []
    func setKeepAwake(_ active: Bool) { states.append(active) }
}

@MainActor final class FakeSweepContext: ProactiveSweepContextProviding {
    func helpiiSummaries() -> [ProactiveSweepRequestBody.HelpiiSummary] { [] }
}

final class FakeSweepBackend: ProactiveSweepBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [ProactiveSweepRequestBody] = []
    private var pollScript: [Result<ProactiveSweepJobStatus, Error>] = []
    private var pollFallback: Result<ProactiveSweepJobStatus, Error>
    var startResponse: ProactiveSweepJobStatus
    var startError: Error?

    init(
        start: ProactiveSweepJobStatus = .init(jobID: "j1", status: .running),
        poll: Result<ProactiveSweepJobStatus, Error> = .success(.init(jobID: "j1", status: .running))
    ) {
        startResponse = start
        pollFallback = poll
    }

    var startedBodies: [ProactiveSweepRequestBody] {
        lock.lock()
        defer { lock.unlock() }
        return bodies
    }

    func startJob(_ body: ProactiveSweepRequestBody) async throws -> ProactiveSweepJobStatus {
        lock.lock()
        bodies.append(body)
        lock.unlock()
        if let startError { throw startError }
        return startResponse
    }

    func pollJob(jobID: String) async throws -> ProactiveSweepJobStatus {
        lock.lock()
        defer { lock.unlock() }
        return try (pollScript.isEmpty ? pollFallback : pollScript.removeFirst()).get()
    }
}

struct StubError: Error {}

@MainActor final class FakeCatalog: LearningSkillCatalogProviding {
    var availableLearningSkillIDs: Set<String> = []
    var activated: [String] = []

    func activateLearningSkill(_ suggestion: ActiveSidecarLearningSuggestion) { activated.append(suggestion.skillID) }
}

@MainActor final class FakeFrontmost: FrontmostAppContextProviding {
    var context = FrontmostAppContext(bundleIdentifier: nil)
    func currentContext(readBrowserPage: Bool) -> FrontmostAppContext { context }
}

final class FakeCalendar: UpcomingCalendarProviding, @unchecked Sendable {
    var result = UpcomingCalendarFetchResult(connected: true, events: [])
    var error: Error?
    var fetches = 0

    func fetchUpcomingEvents(now: Date) async throws -> UpcomingCalendarFetchResult {
        fetches += 1
        if let error { throw error }
        return result
    }
}

@MainActor final class FakeGreeting: MorningGreetingPresenting {
    var overlays = 0
    var streamed: [(String, Double)] = []
    func ensureOverlayWindows() { overlays += 1 }
    func streamGreeting(text: String, holdSeconds: Double) { streamed.append((text, holdSeconds)) }
}

@MainActor final class FakeNavigation: ProactiveNavigating {
    var folded = 0
    func foldNotchAway() { folded += 1 }
}

func card(
    _ title: String = "Task",
    reason: ProactiveAgentCheckReason = .morning,
    createdAt: Date,
    viewedAt: Date? = nil,
    routine: ProactiveSuggestedRoutine? = nil,
    newHelpii: ProactiveSuggestedNewHelpii? = nil
) -> ProactiveSuggestedAgentCard {
    ProactiveSuggestedAgentCard(
        title: title,
        description: "\(title) description",
        agentPrompt: "\(title) prompt",
        checkReason: reason,
        newHelpii: newHelpii,
        routine: routine,
        createdAt: createdAt,
        viewedAt: viewedAt
    )
}

@MainActor func eventually(_ condition: @MainActor () -> Bool, limit: Int = 50_000) async -> Bool {
    for _ in 0..<limit {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}
