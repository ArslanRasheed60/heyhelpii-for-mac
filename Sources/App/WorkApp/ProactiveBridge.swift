import Combine
import Foundation
import JobsKit
import AppCore
import ProactiveKit

/// Adapters from ProactiveKit's services onto this composition. ProactiveKit "What the app supplies".
@MainActor
final class ProactiveAdapters: ProactiveAppStateProviding, ProactiveSoundPlaying, ProactiveJobLaunching, ProactiveVoiceLane, ProactiveNavigating,
    ProactiveSweepContextProviding, LearningSkillCatalogProviding
{
    let jobs: JobsLane
    let platform: WorkPlatform
    let environment: AppContext
    let late: WorkLateBindings
    weak var routines: HelpiiRoutinesController?
    private var routineTasks: [UUID: String] = [:]
    private var finishedRoutineRuns: [UUID: RoutineRunOutcome] = [:]

    init(jobs: JobsLane, platform: WorkPlatform, environment: AppContext, late: WorkLateBindings) {
        self.jobs = jobs
        self.platform = platform
        self.environment = environment
        self.late = late
    }

    // ProactiveAppStateProviding: the shell's facts, overlaid with what the composition knows.
    var snapshot: ProactiveAppSnapshot {
        var facts = platform.appFacts()
        let state = environment.companionState
        facts.voiceIdle = state.voiceState == .idle
        facts.textResponseInProgress = state.isTextResponseInProgress
        facts.voiceBubbleShowing = state.showsCursorBubble
        facts.quietContext = state.isQuiet
        facts.secureCommerceMode = state.isSecureCommerceCompatibilityModeActive
        facts.screenCaptureMode = state.isSystemCaptureCompatibilityModeActive
        facts.compatibilityMode = state.isCompatibilityModeActive
        return facts
    }

    func play(_ chime: ProactiveChime, volume: Double) { platform.chimes.play(chime, volume: volume) }

    // ProactiveJobLaunching
    func launchSuggestionJob(_ request: SuggestionJobLaunchRequest) -> ProactiveJobLaunchOutcome {
        // Reuses the job offered for the card, so the deck's card becomes the running job.
        if let card = request.cardID, let offered = jobs.store.book.job(forCard: card), offered.isOffered {
            jobs.store.startOfferedJob(id: offered.id)
            let job = jobs.startJob(Self.suggestionStart(request), contextNote: request.contextNote, offersCancelWindow: false, dormant: jobs.store.book.job(id: offered.id))
            return ProactiveJobLaunchOutcome(dispatched: true, jobID: job.id, taskIdentifier: jobs.tasks[job.id]?.taskID)
        }
        // Card approval is the person's explicit start, so no extra window.
        let job = jobs.startJob(Self.suggestionStart(request), contextNote: request.contextNote, offersCancelWindow: false)
        return ProactiveJobLaunchOutcome(dispatched: true, jobID: job.id, taskIdentifier: jobs.tasks[job.id]?.taskID)
    }

    func launchRoutineRun(_ request: RoutineRunLaunchRequest) -> ProactiveJobLaunchOutcome {
        let dormant = request.jobID.flatMap { jobs.store.book.job(id: $0) }
        let job = dormant ?? jobs.store.createJob(prompt: request.userText, title: request.title, startsNow: true)
        jobs.routineRunByJob[job.id] = request.routineID
        jobs.routineStatusLines[job.id] = request.statusLine
        if job.threadID != nil, dormant != nil {
            jobs.followUp(jobID: job.id, text: request.userText, modelNote: request.contextNote, screenshotRule: .routine)
        } else {
            jobs.startJob(Self.routineStart(request.title, request.userText), contextNote: request.contextNote, offersCancelWindow: false, dormant: job)
        }
        jobs.tasks[job.id]?.latestActivityText = request.statusLine
        let identifier = jobs.tasks[job.id]?.taskID
        if let identifier { routineTasks[identifier] = job.id }
        return ProactiveJobLaunchOutcome(dispatched: true, jobID: job.id, taskIdentifier: identifier)
    }

    func jobTitle(jobID: String) -> String? { jobs.store.book.job(id: jobID)?.displayName }

    /// An approved suggestion starts from their screen; a routine run never does.
    static func suggestionStart(_ request: SuggestionJobLaunchRequest) -> JobStartRequest {
        var start = JobStartRequest(title: request.title, prompt: request.userText)
        start.screenshotRule = JobScreenshotRule(source: .proactiveSuggestion)
        return start
    }

    static func routineStart(_ title: String, _ prompt: String) -> JobStartRequest {
        var start = JobStartRequest(title: title, prompt: prompt)
        start.screenshotRule = .routine
        return start
    }

    func routineTaskStatus(taskIdentifier: UUID) -> RoutineTaskStatus {
        if let finished = finishedRoutineRuns[taskIdentifier] { return .finished(finished) }
        if let jobID = routineTasks[taskIdentifier], jobs.tasks[jobID]?.lifecycle.isTerminal == false { return .running }
        return .missing
    }

    /// Reports each run's end (`routines.runEnded`) from the job's turn end.
    func turnEnded(jobID: String, task: JobTaskSnapshot, outcome: HelpiiJob.Outcome) {
        jobs.routineStatusLines[jobID] = nil
        guard let routineID = jobs.routineRunByJob.removeValue(forKey: jobID) else { return }
        let run = RoutineRunOutcome(
            summary: task.finalSummary ?? task.failureSummary, failed: outcome == .failed,
            interrupted: task.lifecycle == .interrupted, stoppedByUser: outcome == .stopped
        )
        finishedRoutineRuns[task.taskID] = run
        routines?.runEnded(id: routineID, outcome: run)
    }

    // ProactiveVoiceLane: the full lane when connected. `speak` also works through `CompanionInterface`.
    func addAppNote(_ text: String) { late.voice?.addAppNote(text) }
    func speakExactLine(_ line: String) {
        if let voice = late.voice { voice.speakExactLine(line) } else { environment.features.companion?.speak(line) }
    }
    var suppressesSpokenAcknowledgement: Bool { late.voice?.suppressesSpokenAcknowledgement ?? true }
    func beginAdjustmentTurn(cardID: UUID, note: String) { late.voice?.beginAdjustmentTurn(cardID: cardID, note: note) }
    func endAdjustmentTurn(cardID: UUID) { late.voice?.endAdjustmentTurn(cardID: cardID) }
    func playMorningPaper(voiceText: String, noteJSON: String) -> Bool { late.voice?.playMorningPaper(voiceText: voiceText, noteJSON: noteJSON) ?? false }
    func narrateMorningInvitation(instruction: String, inputJSON: String, voiceLaneNote: String) {
        late.voice?.narrateMorningInvitation(instruction: instruction, inputJSON: inputJSON, voiceLaneNote: voiceLaneNote)
    }

    func foldNotchAway() { late.collapseNotchPeek() }

    // ProactiveSweepContextProviding
    func helpiiSummaries() -> [ProactiveSweepRequestBody.HelpiiSummary] {
        jobs.roster.identities.map { identity in
            let threads = environment.conversations.all().filter { $0.agentSlug == identity.slug }.map(\.threadKey)
            return .init(slug: identity.slug, name: identity.name, role: identity.roleText, description: identity.oneLiner, threadIDs: threads)
        }
    }

    // LearningSkillCatalogProviding: no skill file is offered for the app in front, so the prompt never shows.
    var availableLearningSkillIDs: Set<String> { [] }
    func activateLearningSkill(_ suggestion: ActiveSidecarLearningSuggestion) {}
}

/// Owns the coordinator and links it to jobs. Starts nothing until `start()`.
@MainActor
public final class ProactiveBridge {
    public let coordinator: ProactiveCoordinator
    let adapters: ProactiveAdapters
    private var cancellables: Set<AnyCancellable> = []

    init(adapters: ProactiveAdapters, environment: AppContext, platform: WorkPlatform, clock: any ProactiveClock, store: any ProactiveKeyValueStore) {
        self.adapters = adapters
        let services = ProactiveServices(
            appState: adapters, idle: platform.idle, sound: adapters, jobs: adapters, voice: adapters, navigation: adapters, sweepContext: adapters,
            sweepBackend: LocalProactiveSweepBackend(runner: platform.sweepRunner), catalog: adapters, frontmost: platform.frontmost,
            calendar: platform.calendar, greetingPresenter: platform.greeting, network: platform.network, display: platform.display, keepAwake: platform.keepAwake
        )
        coordinator = ProactiveCoordinator(services: services, store: store, researchFileURL: environment.paths.proactiveResearchFile, clock: clock)
        adapters.routines = coordinator.routines

        let jobs = adapters.jobs
        // JobsKit "Offered jobs": the card list relinks, and routines mark their jobs.
        coordinator.suggestions.$cards
            .sink { cards in
                jobs.store.relinkOfferedJobs(cards: cards.map { OfferedJobCard(id: $0.id, title: $0.title, agentPrompt: $0.agentPrompt) })
            }
            .store(in: &cancellables)
        coordinator.routines.$routines
            .sink { routines in jobs.store.setJobIDsWithRoutines(Set(routines.compactMap(\.jobID))) }
            .store(in: &cancellables)
        // "Show … in the routine's chat."
        coordinator.routines.onRoutineChatLine = { routine, line in
            guard let id = routine.jobID else { return }
            jobs.appendSystemLine(line, jobID: id)
        }
        coordinator.routines.onRoutinePaused = { routine in
            guard let id = routine.jobID else { return }
            jobs.appendSystemLine("Paused \(routine.title) after repeated failures.", jobID: id)
        }
    }

    /// Offered card to job.
    public func startOffered(jobID: String, adjustedWords: String?) {
        let jobs = adapters.jobs
        guard let job = jobs.store.book.job(id: jobID) else { return }
        // Through approve, the card leaves the queue and its history and routine are kept.
        if let card = job.suggestionCardID, coordinator.suggestions.cards.contains(where: { $0.id == card }) {
            coordinator.suggestions.approve(cardID: card, adjustmentText: adjustedWords)
            return
        }
        jobs.store.startOfferedJob(id: jobID)
        let prompt = adjustedWords.map { JobPrompts.adjustedOfferPrompt(original: job.prompt, userWords: $0) } ?? job.prompt
        jobs.startJob(JobStartRequest(title: job.title, prompt: prompt), offersCancelWindow: false, dormant: jobs.store.book.job(id: jobID))
    }

    public func offerTourJob(title: String, description: String, prompt: String, now: Date = Date()) {
        let card = ProactiveSuggestedAgentCard(title: title, description: description, agentPrompt: prompt, checkReason: .onboarding, createdAt: now)
        guard coordinator.suggestions.addOffer(card).added else { return }
        adapters.jobs.store.offerJob(card: OfferedJobCard(id: card.id, title: title, agentPrompt: prompt))
    }

    /// `FinalReply.routineJSON`: decoded here, in front of it the review step.
    public func applyRoutineRequest(json: String, jobID: String?, threadKey: String?, turnID: String?, approvals: ApprovalCenter) async -> HelpiiRoutine? {
        guard let request = CodexAgentRoutineRequest.parse(json) else { return nil }
        let decision = await approvals.request(ApprovalRequest(
            kind: .externalTool, title: "Routine: \(request.title)", detail: request.action.rawValue, payload: json, threadKey: threadKey, turnID: turnID
        ))
        guard decision != .decline else { return nil }
        return coordinator.routines.apply(request, jobID: jobID)
    }
}
