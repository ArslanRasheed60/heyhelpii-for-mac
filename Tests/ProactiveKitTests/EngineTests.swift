import Foundation
import Testing
@testable import ProactiveKit

@MainActor @Suite struct SuggestionsControllerTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore()
    let jobs = FakeJobs()
    let voice = FakeVoice()
    let routines = FakeRoutines()
    let events = RecordingEvents()

    func make() -> ProactiveSuggestionsController {
        ProactiveSuggestionsController(store: store, clock: clock, jobs: jobs, voice: voice, routines: routines, events: events)
    }

    @Test func approveRunsOneJobWithFullText() {
        let controller = make()
        let target = card("Report", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        let result = controller.approve(cardID: target.id, adjustmentText: "make it short")

        #expect(controller.cards.isEmpty)
        #expect(jobs.suggestionRequests.count == 1)
        let request = jobs.suggestionRequests[0]
        #expect(request.userText.contains("[Suggested task \"Report\" approved]"))
        #expect(request.userText.contains("Report prompt"))
        #expect(request.userText.contains("Before it started, the user adjusted this task. Their words: \"make it short\""))
        #expect(request.contextNote.hasPrefix(SuggestionTexts.approvalPreface))
        #expect(result?.queueStatus == .starting)
        #expect(result?.helpiiName == "a job along the right side of the screen")
        #expect(voice.notes == ["[App] \"Report\" (the job offered on its card) is already running (see [Your jobs]): do not start it a second time."])
        #expect(controller.historyEntries().map(\.resolution) == [.approved])
        let analytics = events.named("proactive_agent_approved")[0]
        #expect(analytics["queued"] == "false")
        #expect(analytics["launched_as_job"] == "true")
        #expect(analytics["launch_dispatched"] == "true")
    }

    @Test func approveSpeaksOnlyWhenAskedAndNotSuppressed() {
        let controller = make()
        let first = card("A", createdAt: clock.now)
        let second = card("B", createdAt: clock.now)
        let third = card("C", createdAt: clock.now)
        controller.present(newCards: [first, second, third], isMorning: false)
        controller.approve(cardID: first.id)
        #expect(voice.spoken.isEmpty)
        controller.approve(cardID: second.id, announces: true)
        #expect(voice.spoken == ["On it."])
        voice.suppressesSpokenAcknowledgement = true
        controller.approve(cardID: third.id, announces: true)
        #expect(voice.spoken == ["On it."])
    }

    @Test func approveRegistersCardRoutineOnTheJob() {
        let controller = make()
        let target = card("R", createdAt: clock.now, routine: .init(everyMinutes: 60, title: "Hourly"))
        controller.present(newCards: [target], isMorning: false)
        controller.approve(cardID: target.id)
        #expect(routines.registered.map(\.title) == ["Hourly"])
        #expect(routines.registered[0].jobID == "job-1")
        #expect(jobs.suggestionRequests[0].contextNote.contains("Do not output a <ROUTINE> block for it."))
    }

    @Test func refusedLaunchConsumesTheCardWithoutANote() {
        jobs.outcome = .refused
        let controller = make()
        let target = card("R", createdAt: clock.now, routine: .init(everyMinutes: 60, title: "Hourly"))
        controller.present(newCards: [target], isMorning: false)
        let result = controller.approve(cardID: target.id)
        #expect(result?.launchDispatched == false)
        #expect(controller.cards.isEmpty)
        #expect(voice.notes.isEmpty)
        #expect(routines.registered.isEmpty)
    }

    @Test func expiredCardCannotBeApproved() {
        let controller = make()
        let target = card("Old", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        clock.advance(86400)
        #expect(controller.approve(cardID: target.id) == nil)
        #expect(jobs.suggestionRequests.isEmpty)
    }

    @Test func onboardingCardsAddFirstJobOverrides() {
        let controller = make()
        let target = card("First", reason: .onboarding, createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        controller.approve(cardID: target.id)
        #expect(jobs.suggestionRequests[0].contextNote.contains(SuggestionTexts.onboardingFinishOverride))
    }

    @Test func skipRecordsReasonAndSource() {
        let controller = make()
        let target = card("S", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        controller.noTapped(cardID: target.id)
        #expect(controller.cardsAwaitingDenyReason == [target.id])
        controller.submitDenyReason(cardID: target.id, text: " busy ")
        #expect(controller.cards.isEmpty)
        #expect(controller.cardsAwaitingDenyReason.isEmpty)
        let entry = controller.historyEntries()[0]
        #expect(entry.resolution == .denied)
        #expect(entry.denyReason == "busy")
        #expect(entry.wasViewed == nil)
        let analytics = events.named("proactive_agent_denied")[0]
        #expect(analytics["source"] == "text")
        #expect(analytics["has_feedback"] == "true")
    }

    @Test func emptyDenyComesFromTheButton() {
        let controller = make()
        let target = card("S", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        controller.submitDenyReason(cardID: target.id, text: "  ")
        #expect(events.named("proactive_agent_denied")[0]["source"] == "button")
        #expect(controller.historyEntries()[0].denyReason == nil)
    }

    @Test func expirySweepOnlyHistoriesViewedCards() {
        let controller = make()
        let seen = card("Seen", createdAt: clock.now, viewedAt: clock.now)
        let unseen = card("Unseen", createdAt: clock.now)
        let keeper = card("Keeper", reason: .onboarding, createdAt: clock.now)
        controller.present(newCards: [seen, unseen, keeper], isMorning: false)
        clock.advance(86400)
        controller.expireCards()
        #expect(controller.cards == [keeper])
        let history = controller.historyEntries()
        #expect(history.map(\.title) == ["Seen"])
        #expect(history[0].resolution == .expired)
        #expect(history[0].wasViewed == true)
    }

    @Test func expiryTaskSleepsUntilTheEarliestCard() async {
        let controller = make()
        controller.present(newCards: [card("A", createdAt: clock.now), card("B", reason: .debug, createdAt: clock.now)], isMorning: false)
        #expect(await eventually { !clock.sleeps.isEmpty })
        #expect(clock.sleeps == [300])
        controller.resetCardsAndHistory()
    }

    @Test func newSweepReplacesAllAndHistoriesOnlyViewed() {
        let controller = make()
        let seen = card("Seen", createdAt: clock.now, viewedAt: clock.now)
        controller.present(newCards: [seen, card("Unseen", createdAt: clock.now)], isMorning: false)
        let fresh = card("Fresh", createdAt: clock.now)
        controller.present(newCards: [fresh], isMorning: false)
        #expect(controller.cards == [fresh])
        #expect(controller.historyEntries().map(\.resolution) == [.replaced])
        #expect(controller.historyEntries()[0].title == "Seen")
    }

    @Test func emptySweepLeavesCardsAlone() {
        let controller = make()
        let existing = card("E", createdAt: clock.now)
        controller.present(newCards: [existing], isMorning: false)
        controller.present(newCards: [], isMorning: true)
        #expect(controller.cards == [existing])
    }

    @Test func denyThanksCardIsSparedFromReplaceHistory() {
        let controller = make()
        let thanked = card("Thanks", createdAt: clock.now, viewedAt: clock.now)
        controller.present(newCards: [thanked], isMorning: false)
        controller.denyKeepingThanks(cardID: thanked.id, reason: "no")
        #expect(controller.denyThanksCardID == thanked.id)
        controller.present(newCards: [card("New", createdAt: clock.now)], isMorning: false)
        #expect(controller.denyThanksCardID == nil)
        #expect(controller.historyEntries().map(\.resolution) == [.denied])
    }

    @Test func morningArmNeedsMorningFlagAndCard() {
        let controller = make()
        var armed = 0
        controller.onMorningCardsPresented = { _ in armed += 1 }
        controller.present(newCards: [card(reason: .conversation, createdAt: clock.now)], isMorning: true)
        #expect(armed == 0)
        controller.present(newCards: [card(createdAt: clock.now)], isMorning: false)
        #expect(armed == 0)
        controller.present(newCards: [card(createdAt: clock.now)], isMorning: true)
        #expect(armed == 1)
    }

    @Test func offersDeduplicateByLiveTitleAndLimitAnnouncements() {
        let controller = make()
        let first = controller.addOffer(card("Offer", reason: .conversation, createdAt: clock.now))
        #expect(first == .init(added: true, mayAnnounce: true))
        #expect(controller.addOffer(card("Offer", reason: .conversation, createdAt: clock.now)).added == false)
        clock.advance(2699)
        #expect(controller.addOffer(card("Other", reason: .conversation, createdAt: clock.now)) == .init(added: true, mayAnnounce: false))
        clock.advance(1)
        #expect(controller.addOffer(card("Third", reason: .conversation, createdAt: clock.now)) == .init(added: true, mayAnnounce: true))
    }

    @Test func viewedIsStampedOnce() {
        let controller = make()
        let target = card("V", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        let stamp = clock.now
        controller.markViewed(cardID: target.id)
        clock.advance(10)
        controller.markViewed(cardID: target.id)
        #expect(controller.cards[0].viewedAt == stamp)
    }

    @Test func cardsPersistAndRestoreThroughTheContractKey() {
        let first = make()
        let target = card("P", createdAt: clock.now)
        first.present(newCards: [target], isMorning: false)
        #expect(store.object(forKey: "helpii.agentSpace.suggestedAgents.v1") != nil)
        let second = make()
        second.loadPersistedCards()
        #expect(second.cards == [target])
        second.resetCardsAndHistory()
    }

    @Test func loadExpiresWhatLapsedWhileAway() {
        let first = make()
        first.present(newCards: [card("Old", createdAt: clock.now, viewedAt: clock.now)], isMorning: false)
        clock.advance(90000)
        let second = make()
        second.loadPersistedCards()
        #expect(second.cards.isEmpty)
        #expect(second.historyEntries()[0].resolution == .expired)
    }

    @Test func adjustmentFlow() {
        let controller = make()
        let target = card("A", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        #expect(controller.beginAdjustment(cardID: target.id, compatibilityMode: true) == nil)

        let attempt = controller.beginAdjustment(cardID: target.id, compatibilityMode: false)
        #expect(attempt?.answerCount == 0)
        #expect(voice.adjustmentNotes[0].hasPrefix("\n[Adjusting this suggestion] TWO questions at most in all, the opening one included. "))
        #expect(voice.adjustmentNotes[0].contains("Question 1 of 2: ask a single short question about what should change, then wait. Don't start yet. When ready, call sessions_spawn"))
        #expect(SuggestionTexts.adjustmentBudgetNote(answersSoFar: 1).contains("Never combine several questions into one. When ready,"))
        #expect(SuggestionTexts.adjustmentBudgetNote(answersSoFar: 2).hasSuffix("If they call off the adjustment, leave this card as it is."))
        #expect(controller.recordAdjustmentAnswer()?.contains("question 1 of 2") == true)
        #expect(controller.recordAdjustmentAnswer()?.contains("No questions are left") == true)

        controller.cancelAdjustment(source: .escapeKey)
        #expect(controller.adjustment == nil)
        #expect(voice.endedAdjustments == [target.id])
        let analytics = events.named("suggestion_card_action").last
        #expect(analytics?["action"] == "cancel_adjustment")
        #expect(analytics?["source"] == "escape_key")
    }

    @Test func approvingDuringAdjustmentEndsIt() {
        let controller = make()
        let target = card("A", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        controller.beginAdjustment(cardID: target.id, compatibilityMode: false)
        controller.approve(cardID: target.id)
        #expect(controller.adjustment == nil)
        #expect(voice.endedAdjustments == [target.id])
    }

    @Test func voiceActionResults() {
        let controller = make()
        let target = card("V", createdAt: clock.now)
        let other = card("W", createdAt: clock.now)
        controller.present(newCards: [target, other], isMorning: false)

        #expect(controller.handleVoiceAction(task: "ordinary task") == nil)
        #expect(controller.handleVoiceAction(task: "[Approve suggested task x]") == .invalid)

        let skipped = controller.handleVoiceAction(task: ProactiveSuggestionVoiceAction.skipReference(target.id) + "\nnot now")
        #expect(skipped?.skippedSuggestion == true)
        #expect(skipped?.remainingCount == 1)
        #expect(controller.historyEntries()[0].denyReason == "not now")
        #expect(events.named("proactive_agent_denied")[0]["source"] == "voice")

        #expect(controller.handleVoiceAction(task: ProactiveSuggestionVoiceAction.skipReference(target.id)) == .skipUnavailable)
        #expect(controller.handleVoiceAction(task: ProactiveSuggestionVoiceAction.approveReference(target.id)) == .approveUnavailable)

        let approved = controller.handleVoiceAction(task: ProactiveSuggestionVoiceAction.approveReference(other.id))
        #expect(approved?.acceptedSuggestion == true)
        #expect(jobs.suggestionRequests.count == 1)
    }

    @Test func perTurnNote() {
        let controller = make()
        #expect(controller.perTurnNote(selectedCardID: nil).hasPrefix("[Suggestions page] Suggestions is open, but no task is on screen"))
        let target = card("N", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        let note = controller.perTurnNote(selectedCardID: target.id)
        #expect(note.contains(ProactiveSuggestionVoiceAction.approveReference(target.id)))
        #expect(note.contains(ProactiveSuggestionVoiceAction.skipReference(target.id)))
    }

    @Test func developerResetClearsCardsHistoryAndRowKey() {
        store.set(clock.now, forKey: ProactiveKeys.suggestionsRowLastSeenAt)
        let controller = make()
        let target = card("R", createdAt: clock.now)
        controller.present(newCards: [target], isMorning: false)
        controller.skip(cardID: target.id)
        controller.lastFetchedAt = clock.now
        controller.resetCardsAndHistory()
        #expect(controller.cards.isEmpty)
        #expect(controller.historyEntries().isEmpty)
        #expect(controller.lastFetchedAt == nil)
        #expect(store.object(forKey: "helpii.homeSpace.suggestionsRow.lastSeenAt.v1") == nil)
    }
}

@MainActor @Suite struct SweepControllerTests {
    let clock = TestClock(at(2026, 3, 7, 7), fastForward: [4, 30])
    let store = InMemoryProactiveStore([ProactiveKeys.suggestionsGateOverride: true])
    let app = FakeAppState()
    let idle = FakeIdle()
    let context = FakeSweepContext()
    let jobs = FakeJobs()
    let voice = FakeVoice()
    let routinesFake = FakeRoutines()
    let events = RecordingEvents()

    func make(backend: FakeSweepBackend) -> (ProactiveSweepController, ProactiveSuggestionsController) {
        let suggestions = ProactiveSuggestionsController(store: store, clock: clock, jobs: jobs, voice: voice, routines: routinesFake)
        let sweep = ProactiveSweepController(store: store, clock: clock, calendar: utc, flags: ProactiveFlags(store: store), appState: app, idle: idle, backend: backend, context: context, routines: { [] }, suggestions: suggestions, events: events)
        return (sweep, suggestions)
    }

    var slotKey: String { "helpii.proactiveAgents.dailySlots.v1.local.local" }
    var pendingKey: String { "helpii.agentSpace.suggestionJob.v2.local.local" }

    func succeeded(_ agents: [ProactiveSuggestedAgentPayload] = [.init(title: "T", description: "D", agentPrompt: "P")]) -> ProactiveSweepJobStatus {
        .init(jobID: "j1", status: .succeeded, suggestedAgents: agents)
    }

    @Test func gateOffMeansNoSweepByDefault() {
        store.removeObject(forKey: ProactiveKeys.suggestionsGateOverride)
        let backend = FakeSweepBackend()
        let (sweep, _) = make(backend: backend)
        #expect(!sweep.slotCheck())
        #expect(!sweep.startSweep(reason: .morning, resumeOnly: false))
        sweep.startSlotTimer()
        #expect(clock.sleeps.isEmpty)
    }

    @Test func slotCheckGuards() {
        let (sweep, _) = make(backend: FakeSweepBackend())
        app.snapshot.onboardingComplete = false
        #expect(!sweep.slotCheck())
        app.snapshot.onboardingComplete = true

        store.set(clock.now, forKey: ProactiveKeys.onboardingFirstCompletedAt)
        #expect(!sweep.slotCheck())
        store.removeObject(forKey: ProactiveKeys.onboardingFirstCompletedAt)

        sweep.isResting = { _ in true }
        #expect(!sweep.slotCheck())
        sweep.isResting = { _ in false }

        store.set(clock.now.addingTimeInterval(10), forKey: slotKey + ".ignoredSuggestionsBreakUntil")
        #expect(!sweep.slotCheck())
        store.removeObject(forKey: slotKey + ".ignoredSuggestionsBreakUntil")

        clock.set(at(2026, 3, 7, 5, 59))
        #expect(!sweep.slotCheck())
    }

    @Test func tickOnlyChecksSlotsWithRecentInput() {
        let (sweep, suggestions) = make(backend: FakeSweepBackend())
        var rebuilt: [String] = []
        sweep.rebuildNotice = { rebuilt.append($0) }
        idle.seconds = 31
        sweep.tick()
        #expect(rebuilt == ["rebuilt from today's cards"])
        #expect(!suggestions.fetchInFlight)
    }

    @Test func successfulSweepPresentsCardsAndRecordsTheSlot() async throws {
        let backend = FakeSweepBackend(poll: .success(succeeded()))
        let (sweep, suggestions) = make(backend: backend)
        idle.seconds = 1
        #expect(sweep.slotCheck())
        #expect(suggestions.fetchInFlight)
        #expect(sweep.morningSweepStartedAt == clock.now)
        #expect(sweep.loadDayState(now: clock.now).retryAfter == clock.now.addingTimeInterval(300))
        #expect(!sweep.startSweep(reason: .morning, resumeOnly: false))

        #expect(await eventually { !sweep.isJobRunning })
        #expect(suggestions.cards.map(\.title) == ["T"])
        #expect(suggestions.cards[0].checkReason == .morning)
        #expect(!suggestions.fetchInFlight)
        #expect(suggestions.lastFetchedAt != nil)
        let state = sweep.loadDayState(now: clock.now)
        #expect(state.morningFiredAt != nil)
        #expect(state.retryAfter == nil)
        #expect(store.object(forKey: pendingKey) == nil)
        #expect(!sweep.slotCheck())
        suggestions.resetCardsAndHistory()

        let body = try #require(backend.startedBodies.first)
        #expect(body.checkReason == .morning)
        #expect(body.supportsMorningNotch == true)
        #expect(body.localDay == "2026-03-07")
    }

    @Test func silenceStillCountsAsSuccess() async {
        let backend = FakeSweepBackend(poll: .success(succeeded([.init(title: "", description: "D", agentPrompt: "P")])))
        let (sweep, suggestions) = make(backend: backend)
        let existing = card("Keep", createdAt: clock.now)
        suggestions.present(newCards: [existing], isMorning: false)
        sweep.startSweep(reason: .morning, resumeOnly: false)
        #expect(await eventually { !sweep.isJobRunning })
        #expect(suggestions.cards == [existing])
        #expect(events.named("proactive_agent_silence").count == 1)
        #expect(sweep.loadDayState(now: clock.now).morningFiredAt != nil)
        suggestions.resetCardsAndHistory()
    }

    @Test func failedJobBacksOffAndShowsTheError() async {
        let backend = FakeSweepBackend(poll: .success(.init(jobID: "j1", status: .failed, error: "x")))
        let (sweep, suggestions) = make(backend: backend)
        sweep.startSweep(reason: .morning, resumeOnly: false)
        #expect(await eventually { !sweep.isJobRunning })
        #expect(suggestions.fetchError == "Could not load suggestions. We’ll try again in a little while.")
        let state = sweep.loadDayState(now: clock.now)
        #expect(state.consecutiveFailedAttempts == 1)
        #expect(state.retryAfter == clock.now.addingTimeInterval(300))
        #expect(store.object(forKey: pendingKey) == nil)
    }

    @Test func startFailureCountsAsFailure() async {
        let backend = FakeSweepBackend()
        backend.startError = StubError()
        let (sweep, suggestions) = make(backend: backend)
        sweep.startSweep(reason: .morning, resumeOnly: false)
        #expect(await eventually { !sweep.isJobRunning })
        #expect(suggestions.fetchError != nil)
        #expect(sweep.loadDayState(now: clock.now).consecutiveFailedAttempts == 1)
    }

    @Test func eightPollFailuresGiveUp() async {
        let backend = FakeSweepBackend(poll: .failure(StubError()))
        let (sweep, suggestions) = make(backend: backend)
        sweep.startSweep(reason: .morning, resumeOnly: false)
        #expect(await eventually { !sweep.isJobRunning })
        #expect(events.named("suggestion_job_poll_failed").count == 8)
        #expect(suggestions.fetchError != nil)
    }

    @Test func pollingSlowsAfterNineHundredSecondsAndTimesOutAtSixHours() async {
        let backend = FakeSweepBackend()
        let (sweep, suggestions) = make(backend: backend)
        let started = clock.now
        sweep.startSweep(reason: .morning, resumeOnly: false)
        #expect(await eventually({ !sweep.isJobRunning }, limit: 500_000))
        #expect(clock.sleeps.prefix(225).allSatisfy { $0 == 4 })
        #expect(clock.sleeps[225] == 30)
        #expect(clock.sleeps.last == 30)
        #expect(clock.now.timeIntervalSince(started) >= 21600)
        #expect(events.named("suggestion_job_timed_out").count == 1)
        #expect(store.object(forKey: pendingKey) == nil)
        #expect(suggestions.fetchError != nil)
    }

    @Test func pendingJobPersistsResumesAndExpires() async {
        let pending = ProactiveSweepPendingJob(jobID: "old", startedAt: clock.now.addingTimeInterval(-100), checkReason: .conversation)
        store.store(pending, forKey: pendingKey)
        let backend = FakeSweepBackend(poll: .success(.init(jobID: "old", status: .succeeded, suggestedAgents: [.init(title: "T", description: "D", agentPrompt: "P")])))
        let (sweep, suggestions) = make(backend: backend)
        #expect(sweep.startSweep(reason: .morning, resumeOnly: true))
        #expect(await eventually { !sweep.isJobRunning })
        #expect(backend.startedBodies.isEmpty)
        #expect(suggestions.cards[0].checkReason == .conversation)
        suggestions.resetCardsAndHistory()

        store.store(ProactiveSweepPendingJob(jobID: "stale", startedAt: clock.now.addingTimeInterval(-21601), checkReason: .morning), forKey: pendingKey)
        #expect(!sweep.startSweep(reason: .morning, resumeOnly: true))
        #expect(store.object(forKey: pendingKey) == nil)
    }

    @Test func breakUntilIsStoredFromAResponse() async {
        let backend = FakeSweepBackend(poll: .success(.init(jobID: "j1", status: .succeeded, suggestedAgents: [], breakUntil: "2026-03-09T00:00:00Z")))
        let (sweep, _) = make(backend: backend)
        sweep.startSweep(reason: .morning, resumeOnly: false)
        #expect(await eventually { !sweep.isJobRunning })
        #expect(sweep.isOnIgnoredBreak(now: clock.now))
        #expect(!sweep.isOnIgnoredBreak(now: at(2026, 3, 9)))
    }

    @Test func signOutDuringPollEndsWithoutAVerdict() async {
        let backend = FakeSweepBackend()
        let (sweep, suggestions) = make(backend: backend)
        sweep.startSweep(reason: .morning, resumeOnly: false)
        #expect(await eventually { !clock.sleeps.isEmpty })
        app.snapshot.isSignedIn = false
        #expect(await eventually { !suggestions.fetchInFlight })
        #expect(suggestions.fetchError == nil)
        #expect(store.object(forKey: pendingKey) != nil)
    }

    @Test func resetRemovesSlotAndPendingKeys() async {
        let (sweep, _) = make(backend: FakeSweepBackend())
        store.set(Data(), forKey: slotKey)
        store.set(Data(), forKey: pendingKey)
        sweep.resetSweepState()
        #expect(store.object(forKey: slotKey) == nil)
        #expect(store.object(forKey: pendingKey) == nil)
    }
}

@Suite struct SweepWireTests {
    func body(_ reason: ProactiveAgentCheckReason, research: Bool = false, paper: Bool = false) throws -> [String: Any] {
        let value = ProactiveSweepRequestBody(helpiis: [], checkReason: reason, recentAgentSuggestions: [], localDay: "2026-03-07", researchOnlyForGoodMorning: research, readsForMorningPaper: paper, existingRoutines: [])
        return try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    @Test func morningFlagsOnlyWhenTrue() throws {
        let morning = try body(.morning)
        #expect(morning["supports_morning_notch"] as? Bool == true)
        #expect(morning["check_reason"] as? String == "morning")
        #expect(morning["jobs"] as? Bool == true)
        #expect(morning["reports_suggestion_views"] as? Bool == true)
        #expect(morning["helpiis"] == nil)
        #expect(morning["routines"] == nil)
        #expect(morning["custom_connectors"] == nil)
        #expect(morning["connected_integrations"] == nil)
        #expect(morning["research_only"] == nil)
        #expect(morning["brief_style"] == nil)

        #expect(try body(.homeSpace)["supports_morning_notch"] == nil)
        #expect(try body(.homeSpace)["check_reason"] as? String == "agent_space")
        #expect(try body(.morning, paper: true)["brief_style"] as? String == "good_morning")
        let research = try body(.morning, research: true)
        #expect(research["research_only"] as? Bool == true)
        #expect(research["brief_style"] as? String == "good_morning")
    }

    @Test func payloadMappingDropsEmptyFields() {
        let now = at(2026, 3, 7)
        #expect(ProactiveSuggestedAgentPayload(title: "T", description: "", agentPrompt: "P").card(reason: .morning, now: now) == nil)
        #expect(ProactiveSuggestedAgentPayload(title: nil, description: "D", agentPrompt: "P").card(reason: .morning, now: now) == nil)
        let mapped = ProactiveSuggestedAgentPayload(title: "T", description: "D", agentPrompt: "P").card(reason: .conversation, now: now)
        #expect(mapped?.createdAt == now)
        #expect(mapped?.viewedAt == nil)
        #expect(mapped?.checkReason == .conversation)
    }

    @Test func parseToleratesProseAndBraces() {
        let text = #"Here you go: {"suggested_agents":[{"title":"a } b","description":"D","agent_prompt":"P","routine":{"every_minutes":60,"title":"R"}}],"morning_headline":"H"} done"#
        let status = ProactiveSweepPrompt.parseResult(text, jobID: "j")
        #expect(status.status == .succeeded)
        #expect(status.suggestedAgents?[0].title == "a } b")
        #expect(status.suggestedAgents?[0].routine?.everyMinutes == 60)
        #expect(status.morningHeadline == "H")
    }

    @Test func unparsableResponseFails() {
        let status = ProactiveSweepPrompt.parseResult("sorry", jobID: "j")
        #expect(status.status == .failed)
        #expect(status.error == "The suggestion service sent back a response we couldn't read.")
    }

    @Test func keysFollowTheContractShape() {
        let identity = ProactiveIdentity(scope: "s", userID: nil)
        #expect(ProactiveKeys.dailySlots(identity) == "helpii.proactiveAgents.dailySlots.v1.s.signed-out")
        #expect(ProactiveKeys.ignoredSuggestionsBreakUntil(identity) == "helpii.proactiveAgents.dailySlots.v1.s.signed-out.ignoredSuggestionsBreakUntil")
        #expect(ProactiveKeys.pendingSweepJob(.init(scope: "s", userID: "u")) == "helpii.agentSpace.suggestionJob.v2.s.u")
        #expect(ProactiveKeys.approvedTaskQueue(.init(scope: "s", userID: "u")) == "helpii.approvedTaskQueue.v1.s.u")
    }
}

@Suite struct LocalBackendTests {
    struct Runner: ProactiveSweepModelRunning {
        var output: String
        func runSweep(systemPrompt: String, requestJSON: String, researchOnly: Bool) async throws -> String { output }
    }

    @Test func runsAndReportsAndOrphansFail() async throws {
        let backend = LocalProactiveSweepBackend(runner: Runner(output: #"{"suggested_agents":[]}"#))
        let body = ProactiveSweepRequestBody(helpiis: [], checkReason: .morning, recentAgentSuggestions: [], localDay: "d", researchOnlyForGoodMorning: false, readsForMorningPaper: false, existingRoutines: [])
        let started = try await backend.startJob(body)
        #expect(started.status == .running)
        var status = started
        for _ in 0..<50_000 where status.status == .running {
            status = try await backend.pollJob(jobID: started.jobID)
            await Task.yield()
        }
        #expect(status.status == .succeeded)
        #expect(try await backend.pollJob(jobID: "unknown").status == .failed)
    }
}

@MainActor @Suite struct InvitationControllerTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore([ProactiveKeys.suggestionsGateOverride: true])
    let app = FakeAppState()
    let idle = FakeIdle()
    let sound = FakeSound()
    let voice = FakeVoice()
    let events = RecordingEvents()

    func make(cards: [ProactiveSuggestedAgentCard]) -> MorningInvitationController {
        let controller = MorningInvitationController(store: store, clock: clock, calendar: utc, flags: ProactiveFlags(store: store), appState: app, idle: idle, sound: sound, voice: voice, events: events)
        controller.cardsProvider = { cards }
        return controller
    }

    /// Walks the loop past the claim, letting real time separation stand for `now > presentNotBefore`.
    func armed(cards: [ProactiveSuggestedAgentCard]) -> MorningInvitationController {
        let controller = make(cards: cards)
        controller.arm(cards: cards)
        clock.advance(1)
        controller.advanceReadiness()
        return controller
    }

    let earlier = at(2026, 3, 7, 8)

    @Test func staysClosedWhenTheGateIsOff() {
        store.removeObject(forKey: ProactiveKeys.suggestionsGateOverride)
        let cards = [card(createdAt: earlier)]
        let controller = make(cards: cards)
        controller.arm(cards: cards)
        #expect(controller.notice == nil)
        #expect(controller.viewModel == nil)
    }

    @Test func armClearsSettledDayAndBuildsWithEighteenSeconds() {
        store.set(at(2026, 3, 7, 1), forKey: ProactiveKeys.settledDay)
        let cards = [card(createdAt: earlier)]
        let controller = make(cards: cards)
        controller.arm(cards: cards)
        #expect(store.object(forKey: "helpii.morningSuggestions.settledDay.v1") == nil)
        #expect(controller.notice?.isReadyToPresent == true)
        #expect(controller.remainingSeconds == 18)
        #expect(controller.notice?.presentNotBefore == earlier)
        controller.clearNotice()
    }

    @Test func presentsOnceWithChimeAndNarration() throws {
        let cards = [card(createdAt: earlier)]
        let controller = armed(cards: cards)
        #expect(controller.advanceReadiness() == nil)
        #expect(controller.isPresented)
        #expect(sound.played.count == 1)
        #expect(sound.played[0].0 == .helpiiQuestion)
        #expect(sound.played[0].0.rawValue == 8)
        #expect(sound.played[0].1 == 0.28)
        #expect(voice.narrations.count == 1)
        #expect(events.named("morning_suggestions_invitation_action")[0]["action"] == "shown")
        let model = try #require(controller.viewModel)
        #expect(model.title == "1 thing I could do for you today")
        controller.advanceReadiness()
        #expect(sound.played.count == 1)
    }

    @Test func holdsReportOncePerReason() {
        let cards = [card(createdAt: earlier)]
        let controller = make(cards: cards)
        controller.arm(cards: cards)
        idle.seconds = 99
        #expect(controller.advanceReadiness() == 30)
        #expect(controller.advanceReadiness() == 30)
        #expect(controller.heldBackReasons == [.userAway])
        let held = events.named("morning_suggestions_invitation_held_back")
        #expect(held.count == 1)
        #expect(held[0]["reason"] == "user_away")
        controller.clearNotice()
    }

    @Test func snoozeMovesNotBefore() {
        let cards = [card(createdAt: earlier)]
        let controller = armed(cards: cards)
        controller.advanceReadiness()
        controller.snooze()
        #expect(controller.notice?.presentNotBefore == clock.now.addingTimeInterval(300))
        #expect(!controller.isPresented)
        #expect(controller.remainingSeconds == 18)
        #expect(controller.advanceReadiness() == 300)
        controller.clearNotice()
    }

    @Test func dismissSettlesAndThreeInARowStartRest() {
        let cards = [card(createdAt: earlier)]
        let controller = make(cards: cards)
        store.store(MorningSuggestionsInvitationPolicy.DismissalHistory(dismissedDays: [at(2026, 3, 5), at(2026, 3, 6)]), forKey: ProactiveKeys.dismissalHistory)
        controller.arm(cards: cards)
        controller.dismiss()
        #expect(controller.notice == nil)
        #expect(store.date(ProactiveKeys.settledDay) == clock.now)
        #expect(controller.isResting(now: clock.now))
        let actions = events.named("morning_suggestions_invitation_action").map { $0["action"] }
        #expect(actions == ["rest_started", "dismiss"])
        controller.rebuild(reason: "x")
        #expect(controller.notice == nil)
    }

    @Test func showMeAndReadPaper() {
        let cards = [card(createdAt: earlier)]
        let controller = make(cards: cards)
        var folded = 0
        var papers: [String] = []
        controller.foldNotch = { folded += 1 }
        controller.playPaper = { papers.append($0) }
        controller.arm(cards: cards)
        controller.showMe()
        #expect(folded == 1)
        #expect(controller.notice == nil)
        controller.arm(cards: cards)
        controller.readPaper()
        #expect(papers == ["notch_read_it"])
    }

    @Test func closesWhenAllCardsLeave() {
        var live = [card(createdAt: earlier)]
        let snapshot = live
        let controller = make(cards: [])
        controller.cardsProvider = { live }
        controller.arm(cards: snapshot)
        controller.cardsDidChange()
        #expect(controller.notice != nil)
        live = []
        controller.cardsDidChange()
        #expect(controller.notice == nil)
    }
}

@MainActor @Suite struct GreetingControllerTests {
    let clock = TestClock(at(2026, 3, 7, 8))
    let store = InMemoryProactiveStore()
    let app = FakeAppState()
    let idle = FakeIdle()
    let presenter = FakeGreeting()

    func make() -> MorningGreetingController {
        MorningGreetingController(store: store, clock: clock, calendar: utc, random: FixedRandom(value: 1), appState: app, idle: idle, presenter: presenter)
    }

    @Test func triggerArmsAndRunsSlotCheckThenWaitsTen() async {
        let controller = make()
        var passed = 0
        controller.onTriggerPassed = { passed += 1 }
        #expect(controller.evaluateTrigger() == nil)
        #expect(passed == 1)
        #expect(controller.isArmed)
        #expect(controller.evaluateTrigger() == .alreadyArmed)
        #expect(await eventually { clock.sleeps.contains(10) })
        controller.stop()
    }

    @Test func fireWritesBothKeysAndStreams() {
        let controller = make()
        #expect(controller.fire(armedDayKey: "2026-3-7") == nil)
        #expect(store.text("helpii.morningGreeting.lastGreetedDay.v1") == "2026-3-7")
        #expect(store.date("helpii.morningGreeting.lastPresentedAt.v1") == clock.now)
        #expect(presenter.overlays == 1)
        #expect(presenter.streamed[0].0 == "( ^_^)／ morning! water first, then everything else.")
        #expect(presenter.streamed[0].1 == 5)
        #expect(controller.greetedToday(now: clock.now))
        #expect(controller.evaluateTrigger() == .alreadyGreeted)
        #expect(!controller.isFiring)
    }

    @Test func notBehindTheSuggestionsGate() {
        #expect(store.object(forKey: ProactiveKeys.suggestionsGateOverride) == nil)
        #expect(make().evaluateTrigger() == nil)
    }

    @Test func compatibilitySkipsOverlaysViaBail() {
        app.snapshot.compatibilityMode = true
        #expect(make().fire(armedDayKey: "2026-3-7") == .visualSurfacesSuppressed)
        #expect(presenter.streamed.isEmpty)
    }
}

@MainActor @Suite struct MeetingControllerTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore([ProactiveKeys.upcomingMeetingsEnabled: true])
    let app = FakeAppState()
    let provider = FakeCalendar()
    let sound = FakeSound()
    let events = RecordingEvents()

    func make() -> UpcomingMeetingsController {
        UpcomingMeetingsController(clock: clock, flags: ProactiveFlags(store: store), appState: app, provider: provider, sound: sound, events: events)
    }

    func meeting(in seconds: TimeInterval, id: String = "m") -> UpcomingCalendarEvent {
        UpcomingCalendarEvent(id: id, title: "Sync", startsAt: clock.now.addingTimeInterval(seconds), endsAt: clock.now.addingTimeInterval(seconds + 1800))
    }

    func loaded(_ events: [UpcomingCalendarEvent]) async -> UpcomingMeetingsController {
        provider.result = .init(connected: true, events: events)
        let controller = make()
        controller.refresh(force: false)
        await controller.waitForRefresh()
        return controller
    }

    @Test func offByDefaultAndClears() async {
        store.removeObject(forKey: ProactiveKeys.upcomingMeetingsEnabled)
        let controller = make()
        controller.schedulerTick()
        await controller.waitForRefresh()
        #expect(provider.fetches == 0)
        #expect(controller.events.isEmpty)
    }

    @Test func presentsWithinLeadOnceWithChime() async {
        let controller = await loaded([meeting(in: 76)])
        controller.countdownTick()
        #expect(controller.activeEvent == nil)
        clock.advance(1)
        controller.countdownTick()
        #expect(controller.activeEvent?.id == "m")
        #expect(sound.played.count == 1)
        #expect(sound.played[0].0.rawValue == 11)
        #expect(sound.played[0].1 == 0.85)
        #expect(controller.viewModel?.accessibilityLabel == "Meeting starting soon: Sync")

        controller.dismiss()
        #expect(events.named("meeting_countdown_dismissed")[0]["reason"] == "closed_by_user")
        controller.countdownTick()
        #expect(controller.activeEvent == nil)
        #expect(sound.played.count == 1)
    }

    @Test func endedAndRemovedReasons() async {
        let controller = await loaded([meeting(in: 10)])
        controller.countdownTick()
        clock.advance(4000)
        controller.countdownTick()
        #expect(controller.activeEvent == nil)
        #expect(events.named("meeting_countdown_dismissed")[0]["reason"] == "meeting_ended")

        let again = await loaded([meeting(in: 10, id: "n")])
        again.countdownTick()
        provider.result = .init(connected: true, events: [])
        clock.advance(300)
        again.refresh(force: false)
        await again.waitForRefresh()
        again.countdownTick()
        #expect(again.activeEvent == nil)
        #expect(events.named("meeting_countdown_dismissed").last?["reason"] == "removed_from_schedule")
    }

    @Test func requiresOnboardingAndPermissions() async {
        let controller = await loaded([meeting(in: 10)])
        app.snapshot.corePermissionsGranted = false
        controller.countdownTick()
        #expect(controller.activeEvent == nil)
    }

    @Test func refreshGapsAndFailureCooldown() async {
        let controller = await loaded([])
        #expect(provider.fetches == 1)
        clock.advance(299)
        controller.refresh(force: false)
        await controller.waitForRefresh()
        #expect(provider.fetches == 1)
        controller.refresh(force: true)
        await controller.waitForRefresh()
        #expect(provider.fetches == 2)

        provider.error = StubError()
        clock.advance(300)
        controller.refresh(force: false)
        await controller.waitForRefresh()
        #expect(provider.fetches == 3)
        clock.advance(59)
        controller.refresh(force: true)
        await controller.waitForRefresh()
        #expect(provider.fetches == 3)
        clock.advance(1)
        controller.refresh(force: true)
        await controller.waitForRefresh()
        #expect(provider.fetches == 4)
    }

    @Test func notConnectedRefreshesEveryThirtyMinutesAndHasNoEvents() async {
        provider.result = .init(connected: false, events: [meeting(in: 10)])
        let controller = make()
        controller.refresh(force: false)
        await controller.waitForRefresh()
        #expect(controller.events.isEmpty)
        clock.advance(1799)
        controller.refresh(force: false)
        await controller.waitForRefresh()
        #expect(provider.fetches == 1)
        clock.advance(1)
        controller.refresh(force: false)
        await controller.waitForRefresh()
        #expect(provider.fetches == 2)
    }

    @Test func staleFetchAfterClearIsIgnored() async {
        provider.result = .init(connected: true, events: [meeting(in: 10)])
        let controller = make()
        controller.refresh(force: false)
        controller.clear()
        await Task.yield()
        #expect(controller.events.isEmpty)
    }

    @Test func tapReturnsTheURLAndCloses() async {
        var event = meeting(in: 10)
        event.meetingURL = URL(string: "https://meet.google.com/a")
        let controller = await loaded([event])
        controller.countdownTick()
        #expect(controller.tapPrimaryAction()?.host == "meet.google.com")
        #expect(controller.activeEvent == nil)
        #expect(events.named("meeting_countdown_action_clicked").count == 1)
    }
}

@MainActor @Suite struct FrontmostAppTipsControllerTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore()
    let app = FakeAppState()
    let frontmost = FakeFrontmost()
    let catalog = FakeCatalog()
    let sound = FakeSound()

    func make() -> FrontmostAppTipsController {
        FrontmostAppTipsController(store: store, clock: clock, appState: app, frontmost: frontmost, catalog: catalog, sound: sound)
    }

    func dwell(_ controller: FrontmostAppTipsController, seconds: TimeInterval, step: TimeInterval = 5) {
        controller.sample()
        var elapsed: TimeInterval = 0
        while elapsed < seconds {
            clock.advance(step)
            elapsed += step
            controller.sample()
        }
    }

    @Test func spotifyTipAtSevenAndAHalfSecondsAndOnlyOnce() {
        frontmost.context = .init(bundleIdentifier: "com.spotify.client")
        let controller = make()
        controller.sample()
        clock.advance(7)
        controller.sample()
        #expect(!controller.spotifyTipActive)
        clock.advance(0.5)
        controller.sample()
        #expect(controller.spotifyTipActive)
        #expect(store.flag("helpii.spotifyVoiceTip.acknowledged.v1"))
        controller.dismissSpotifyTip()
        clock.advance(30)
        controller.sample()
        #expect(!controller.spotifyTipActive)
    }

    @Test func spotifyAlsoMatchesTheWebHostInAKnownBrowser() {
        frontmost.context = .init(bundleIdentifier: "com.apple.Safari", browserPage: .init(host: "open.spotify.com"))
        let controller = make()
        dwell(controller, seconds: 10)
        #expect(controller.spotifyTipActive)
    }

    @Test func suppressionStopsSamplingAndResetsNoState() {
        frontmost.context = .init(bundleIdentifier: "com.spotify.client")
        app.snapshot.voiceIdle = false
        let controller = make()
        dwell(controller, seconds: 30)
        #expect(!controller.spotifyTipActive)
        #expect(controller.currentSuppressionReason(now: clock.now) == .voiceBusy)
    }

    @Test func quietAfterOnboarding() {
        store.set(clock.now.addingTimeInterval(-299), forKey: ProactiveKeys.onboardingFirstCompletedAt)
        #expect(make().currentSuppressionReason(now: clock.now) == .postOnboardingQuietPeriod)
    }

    @Test func learningCandidatesAreAcknowledgedAndNotShownByDefault() throws {
        let entry = try #require(LearningSkillRegistry.entries.first)
        let bundle = try #require(entry.bundleIdentifiers.first)
        frontmost.context = .init(bundleIdentifier: bundle)
        let silent = make()
        dwell(silent, seconds: 10)
        #expect(silent.activeLearning == nil)
        #expect(store.strings(ProactiveKeys.sidecarAcknowledgedSkillIDs) == [entry.skillID])

        store.removeObject(forKey: ProactiveKeys.sidecarAcknowledgedSkillIDs)
        catalog.availableLearningSkillIDs = [entry.skillID]
        let showing = make()
        showing.presentsLearningPrompts = true
        dwell(showing, seconds: 10)
        #expect(showing.activeLearning?.skillID == entry.skillID)
        showing.activateLearningSkill()
        #expect(catalog.activated == [entry.skillID])
        #expect(showing.activeLearning == nil)
    }
}

@MainActor @Suite struct BriefControllerTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore([ProactiveKeys.morningPaperEnabled: true])
    let app = FakeAppState()
    let voice = FakeVoice()
    let events = RecordingEvents()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("proactive-tests-\(UUID().uuidString)")

    func make(backend: ProactiveSweepBackend = FakeSweepBackend()) -> GoodMorningBriefController {
        GoodMorningBriefController(fileURL: directory.appendingPathComponent("GoodMorningResearch.json"), clock: clock, calendar: utc, flags: ProactiveFlags(store: store), appState: app, backend: backend, voice: voice, events: events)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: directory) }

    let status = ProactiveSweepJobStatus(jobID: "j", status: .succeeded, curatedEvidence: "evidence", morningHeadline: "H", morningHeadlineLine: "L")

    @Test func paperIsOffWithoutTheKey() {
        defer { cleanUp() }
        store.removeObject(forKey: ProactiveKeys.morningPaperEnabled)
        let brief = make()
        #expect(!brief.readsForMorningPaper(reason: .morning))
        brief.saveResearch(from: status)
        #expect(brief.loadResearch() == nil)
        #expect(!brief.paperReady)
    }

    @Test func readsOnlyOnMorningSweeps() {
        let brief = make()
        #expect(brief.readsForMorningPaper(reason: .morning))
        #expect(!brief.readsForMorningPaper(reason: .conversation))
    }

    @Test func savedResearchIsTodayOnlyAndPerUser() {
        defer { cleanUp() }
        let brief = make()
        brief.saveResearch(from: status)
        #expect(brief.hasSavedResearch)
        #expect(brief.hasPaperToday)
        #expect(brief.paperReady)
        #expect(brief.notchHeadline == "H")
        clock.advance(86400)
        brief.refresh()
        #expect(!brief.paperReady)
        #expect(!brief.hasPaperToday)
        #expect(brief.notchHeadline == nil)
        app.snapshot.userID = "someone-else"
        #expect(brief.loadResearch() == nil)
    }

    @Test func playWithoutResearchSkips() {
        let brief = make()
        #expect(!brief.play(source: "notch_read_it"))
        #expect(brief.researchStatusLine == "Nothing saved yet: run the research first.")
        #expect(events.named("good_morning_paper")[0]["action"] == "play_skipped")
        #expect(events.named("good_morning_paper")[0]["reason"] == "no_research")
    }

    @Test func playSendsTheNoteAndReportsOutcomes() throws {
        defer { cleanUp() }
        let brief = make()
        brief.saveResearch(from: status)
        brief.cardsProvider = { [card("C", createdAt: clock.now)] }
        #expect(brief.play(source: "notch_read_it"))
        let object = try #require(JSONSerialization.jsonObject(with: Data(voice.paperNotes[0].utf8)) as? [String: Any])
        #expect(object["evidence"] as? String == "evidence")
        #expect(object["headline"] as? String == "H")
        #expect((object["cards"] as? [Any])?.count == 1)
        #expect(object["calendar"] != nil)
        #expect(object["researched_ago"] != nil)
        #expect(brief.isPreparingMorning)

        clock.advance(10)
        brief.playEnded(source: "s", drewAnything: true, cardsShown: 1)
        #expect(events.named("good_morning_paper").last?["outcome"] == "finished")
        #expect(!brief.isPreparingMorning)

        brief.play(source: "s")
        clock.advance(5)
        brief.playEnded(source: "s", drewAnything: false, cardsShown: 0)
        #expect(events.named("good_morning_paper").last?["outcome"] == "no_drawing")

        brief.play(source: "s")
        clock.advance(180)
        brief.playEnded(source: "s", drewAnything: true, cardsShown: 0)
        #expect(events.named("good_morning_paper").last?["outcome"] == "narration_timeout")
    }

    /// The morning drawing lists the first four suggested tasks as c1 to c4, and the drawing's suggestion registry maps
    /// those names to the cards.
    @Test func theMorningDrawingNamesItsCardsC1ToC4() throws {
        defer { cleanUp() }
        let brief = make()
        brief.saveResearch(from: status)
        let cards = (1...5).map { card("Task \($0)", createdAt: clock.now) }
        brief.cardsProvider = { cards }
        var registry: [String: UUID] = [:]
        brief.onSuggestionCards = { registry = $0 }
        #expect(brief.play(source: "notch_read_it"))
        let object = try #require(JSONSerialization.jsonObject(with: Data(voice.paperNotes[0].utf8)) as? [String: Any])
        let listed = try #require(object["cards"] as? [[String: Any]])
        #expect(listed.compactMap { $0["id"] as? String } == ["c1", "c2", "c3", "c4"])
        #expect(registry == ["c1": cards[0].id, "c2": cards[1].id, "c3": cards[2].id, "c4": cards[3].id])
    }

    @Test func researchRequiresSignIn() {
        app.snapshot.isSignedIn = false
        let brief = make()
        brief.startResearch()
        #expect(brief.researchStatusLine == "Sign in first.")
        #expect(!brief.isResearching)
    }
}

@MainActor @Suite struct CoordinatorTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore()
    let app = FakeAppState()
    let idle = FakeIdle()
    let sound = FakeSound()
    let jobs = FakeJobs()
    let voice = FakeVoice()
    let navigation = FakeNavigation()
    let context = FakeSweepContext()
    let backend = FakeSweepBackend()
    let catalog = FakeCatalog()
    let frontmost = FakeFrontmost()
    let calendarFake = FakeCalendar()
    let presenter = FakeGreeting()
    let network = FakeNetwork()
    let display = FakeDisplay()
    let keepAwake = FakeKeepAwake()

    func make() -> ProactiveCoordinator {
        ProactiveCoordinator(
            services: ProactiveServices(appState: app, idle: idle, sound: sound, jobs: jobs, voice: voice, navigation: navigation, sweepContext: context, sweepBackend: backend, catalog: catalog, frontmost: frontmost, calendar: calendarFake, greetingPresenter: presenter, network: network, display: display, keepAwake: keepAwake),
            store: store,
            researchFileURL: FileManager.default.temporaryDirectory.appendingPathComponent("unused-\(UUID().uuidString).json"),
            clock: clock,
            calendar: utc,
            random: FixedRandom(value: 0)
        )
    }

    @Test func defaultsKeepHiddenFeaturesOff() {
        let coordinator = make()
        #expect(!coordinator.flags.suggestionsOn)
        #expect(!coordinator.flags.morningPaperEnabled)
        #expect(!coordinator.flags.upcomingMeetingsEnabled)
        #expect(coordinator.flags.cadence == .daily)
        #expect(!coordinator.sweep.startSweep(reason: .morning, resumeOnly: false))
    }

    @Test func gateKeyOpensTheSweepAndCardsArmTheNotice() async {
        store.set(true, forKey: ProactiveKeys.suggestionsGateOverride)
        let coordinator = make()
        #expect(coordinator.flags.suggestionsOn)
        #expect(coordinator.sweep.startSweep(reason: .morning, resumeOnly: false))
        coordinator.sweep.cancelJob()

        coordinator.suggestions.present(newCards: [card(createdAt: clock.now)], isMorning: true)
        #expect(coordinator.invitation.notice != nil)
        coordinator.suggestions.resetCardsAndHistory()
        #expect(coordinator.invitation.notice == nil)
        coordinator.stop()
    }

    @Test func offerCardsWorkWithTheGateOff() {
        let coordinator = make()
        let offer = card("Offer", reason: .conversation, createdAt: clock.now)
        coordinator.suggestions.addOffer(offer)
        coordinator.suggestions.approve(cardID: offer.id)
        #expect(jobs.suggestionRequests.count == 1)
        coordinator.stop()
    }

    @Test func startThenStopRunsCleanly() async {
        let coordinator = make()
        coordinator.start()
        await Task.yield()
        coordinator.stop()
    }
}

@Suite struct ViewModelTests {
    let now = at(2026, 3, 7, 9)

    @Test func morningNoticeCopyAndSizes() {
        let plain = MorningNoticeViewModel(noticeID: UUID(), taskCount: 2, hasPaperToday: false, headline: nil, headlineLine: nil, remainingSeconds: 18)
        #expect(plain.title == "2 things I could do for you today")
        #expect(plain.subtitle == "Choose what I should handle.")
        #expect(plain.primaryAction == .init(title: "Show me", symbol: "lightbulb.fill", help: "Open Suggestions"))
        #expect(plain.secondaryAction.title == "Dismiss")
        let small = plain.notchSize(closedWidth: 200, topInset: 30)
        #expect(small.width == 440)
        #expect(small.height == 122)
        #expect(plain.notchSize(closedWidth: 300, topInset: 0).width == 520)

        let paper = MorningNoticeViewModel(noticeID: UUID(), taskCount: 1, hasPaperToday: true, headline: "H", headlineLine: nil, remainingSeconds: 18)
        #expect(paper.primaryAction.title == "Read it")
        #expect(paper.primaryAction.symbol == "newspaper.fill")
        #expect(paper.secondaryAction.title == "Not now")
        let large = paper.notchSize(closedWidth: 200, topInset: 30)
        #expect(large.width == 540)
        #expect(large.height == 160)
        #expect(MorningNoticeViewModel.contentSize.width == 260)
        #expect(MorningNoticeViewModel.contentSize.height == 94)
    }

    @Test func statusLines() {
        func line(_ count: Int, fetching: Bool = false, error: String? = nil, last: Date? = nil) -> String {
            SuggestionsPageViewModel.statusLine(cardCount: count, fetchInFlight: fetching, fetchError: error, lastFetchedAt: last, calendar: utc)
        }
        #expect(line(0) == "No new suggestions")
        #expect(line(1) == "1 idea")
        #expect(line(3) == "3 ideas")
        #expect(line(0, fetching: true) == "Looking for ideas.")
        #expect(line(2, fetching: true) == "Looking for fresh ideas.")
        #expect(line(1, last: now).hasPrefix("1 idea · Last checked "))
    }

    @Test func sweepStateTitles() {
        typealias VM = SuggestionsPageViewModel
        #expect(VM.sweepState(fetchInFlight: true, fetchError: "e", lastFetchedAt: now).title == "Finding ideas")
        #expect(VM.sweepState(fetchInFlight: false, fetchError: "e", lastFetchedAt: now).title == "Couldn't find ideas")
        #expect(VM.sweepState(fetchInFlight: false, fetchError: nil, lastFetchedAt: now).title == "You're all caught up")
        #expect(VM.sweepState(fetchInFlight: false, fetchError: nil, lastFetchedAt: nil).title == "No suggestions yet")
    }

    @Test func cardCopyVariants() {
        typealias VM = SuggestionsPageViewModel
        let plain = card(createdAt: now)
        let repeating = card(createdAt: now, routine: .init(everyMinutes: 120, title: "R"))
        let founding = card(createdAt: now, newHelpii: .init(name: "Scout", role: "Researcher", description: "d"))
        let roleless = card(createdAt: now, newHelpii: .init(name: "Scout", role: " ", description: "d"))
        #expect(VM.askLine(for: plain) == "Want me to do it?")
        #expect(VM.askLine(for: repeating) == "Want me to keep doing this every 2 hours?")
        #expect(VM.askLine(for: founding) == "Want to bring me on as your researcher?")
        #expect(VM.askLine(for: roleless) == "Want to bring me on for this?")
        #expect(VM.yesButton(for: plain).title == "Yes, do it")
        #expect(VM.yesButton(for: repeating).title == "Yes, keep it going")
        #expect(VM.yesButton(for: founding).title == "Yes, make it and go")
        #expect(VM.senderName(for: founding, helpiiName: { _ in nil }) == "Scout")
        #expect(VM.senderName(for: plain, helpiiName: { _ in nil }) == "A new Helpii")
        // A Helpii they have comes first, then the proposed name.
        var both = founding
        both.helpiiSlug = "ada"
        #expect(VM.senderName(for: both, helpiiName: { $0 == "ada" ? "Ada" : nil }) == "Ada")
        #expect(VM.senderName(for: both, helpiiName: { _ in nil }) == "Scout")
    }

    /// The held card's caption only without a Helpii of theirs; the portrait key is its slug or the card's id.
    @Test func theHeldCardKnowsItsHelpii() {
        var owned = card(createdAt: now)
        owned.helpiiSlug = "ada"
        let fresh = card(createdAt: now, newHelpii: .init(name: "Scout", role: "Researcher", description: "d"))
        let page = SuggestionsPageViewModel(cards: [owned, fresh], fetchInFlight: false, fetchError: nil, lastFetchedAt: nil, selection: .init(), awaitingDenyReason: [], adjustingCardID: nil, helpiiName: { $0 == "ada" ? "Ada" : nil }, calendar: utc)
        #expect(page.cards[0].appearanceKey == "ada" && page.cards[0].newHelpiiCaption == nil)
        #expect(page.cards[1].appearanceKey == fresh.id.uuidString && page.cards[1].newHelpiiCaption == "A new Helpii for this idea")
    }

    @Test func pagePresentation() {
        let repeating = card(createdAt: now, routine: .init(everyMinutes: 60, title: "R"))
        let page = SuggestionsPageViewModel(cards: [repeating], fetchInFlight: false, fetchError: nil, lastFetchedAt: nil, selection: .init(), awaitingDenyReason: [repeating.id], adjustingCardID: nil, helpiiName: { _ in nil }, calendar: utc)
        let presented = page.cards[0]
        #expect(presented.routineLine == "Every hour, while this Mac is awake")
        #expect(presented.isAwaitingDenyReason)
        #expect(presented.denyPrompt == "Tell A new Helpii why")
        #expect(presented.noButton == .init(title: "No", symbol: "xmark"))
        #expect(presented.adjustButton == .init(title: "Adjust", symbol: "slider.horizontal.3"))
        #expect(page.sweepSubtitle == "New ideas arrive tomorrow.")
        #expect(SuggestionsPageViewModel.noThanksBubble == "No thanks.")
    }

    @Test func routineRowStatusOrder() {
        func row(paused: Bool = false, failures: Int? = nil, running: Bool = false, retry: Date? = nil, failed: Bool = false) -> String {
            let record = HelpiiRoutine(title: "R", taskPrompt: "p", intervalSeconds: 3600, createdAt: now, isPaused: paused, nextRunAt: now.addingTimeInterval(3600), lastRunFailed: failed, pendingRetryAt: retry, consecutiveFailedRunCount: failures)
            return RoutineRowViewModel(routine: record, isRunning: running).status(now: now, calendar: utc)
        }
        #expect(row(paused: true, failures: 3) == "Paused after 3 failed runs")
        #expect(row(paused: true, failures: 2) == "Paused")
        #expect(row(running: true) == "Running now")
        #expect(row(retry: now.addingTimeInterval(300)).hasPrefix("Retrying today "))
        #expect(row(failed: true) == "Last run failed")
        #expect(row().hasPrefix("Next today "))
    }

    @Test func queueStatusCopy() {
        typealias S = ProactiveTaskQueueStatus
        #expect(S.ready.statusText == "Ready to start")
        #expect(S.starting.statusText == "Starting")
        #expect(S.paused.statusText == "Ready to resume")
        #expect(S.waitingForHelpii.statusText == "Up next")
        #expect(S.waitingForEarlierTask(isPaused: false).statusText == "Queued")
        #expect(S.starting.spokenLine == "On it.")
        #expect(S.ready.spokenLine == "On it.")
        #expect(S.paused.spokenLine == "Saved for later.")
        #expect(S.waitingForHelpii.spokenLine == "Queued up.")
        #expect(S.ready.detailText(helpiiName: "x") == "Approved — starting shortly")
        #expect(S.waitingForEarlierTask(isPaused: true).detailText(helpiiName: "x") == "Pick up the earlier approved task first")
    }

    @Test func spokenWrapperText() {
        #expect(SuggestionTexts.spokenWrapper(line: "On it.") == "Approval recorded for the suggested task. Say exactly: \"On it.\" and nothing more. No recap of the task, no introducing the Helpii, no explaining the routine, no promised update and no follow-up question.")
    }

    @Test func spotifyTipCopy() {
        #expect(SpotifyVoiceTipViewModel.headline == "I can play songs on Spotify")
        #expect(SpotifyVoiceTipViewModel.actionTitle == "Got it")
    }
}

/// The frontmost-app monitor samples every 2.5 s.
@Suite struct FrontmostMonitorTimingTests {
    @Test func theMonitorSamplesEveryTwoAndAHalfSeconds() {
        #expect(ProactiveConstants.defaultMonitorSamplePeriod == 2.5)
    }
}
