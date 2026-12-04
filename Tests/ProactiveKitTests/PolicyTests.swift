import Foundation
import Testing
@testable import ProactiveKit

@Suite struct SlotPolicyTests {
    @Test func slotHoursPerCadence() {
        #expect(ProactiveSuggestionCadence.daily.slotHours == [6])
        #expect(ProactiveSuggestionCadence.threeTimes.slotHours == [6, 12, 18])
        #expect(ProactiveSuggestionCadence.fiveTimes.slotHours == [6, 9, 12, 15, 18])
        #expect(ProactiveSuggestionCadence.active == .daily)
    }

    @Test func shouldFireFollowsTheLastSlotRule() {
        func fire(_ now: Date, fired: Date? = nil, retry: Date? = nil, cadence: ProactiveSuggestionCadence = .daily) -> Bool {
            SuggestionPolicy.shouldFire(now: now, firedAt: fired, retryAfter: retry, calendar: utc, cadence: cadence)
        }
        #expect(!fire(at(2026, 3, 7, 5, 59, 59)))
        #expect(fire(at(2026, 3, 7, 6)))
        #expect(!fire(at(2026, 3, 7, 7), retry: at(2026, 3, 7, 7, 0, 1)))
        #expect(fire(at(2026, 3, 7, 7), retry: at(2026, 3, 7, 7)))
        #expect(fire(at(2026, 3, 7, 7), fired: at(2026, 3, 7, 5)))
        #expect(!fire(at(2026, 3, 7, 7), fired: at(2026, 3, 7, 6)))
        #expect(!fire(at(2026, 3, 7, 11), fired: at(2026, 3, 7, 7), cadence: .threeTimes))
        #expect(fire(at(2026, 3, 7, 12), fired: at(2026, 3, 7, 7), cadence: .threeTimes))
    }

    @Test(arguments: [(0, 300.0), (1, 300), (2, 900), (3, 3600), (4, 10800), (40, 10800)])
    func backoffTable(failures: Int, seconds: Double) {
        #expect(SuggestionPolicy.backoff(consecutiveFailures: failures) == seconds)
    }

    @Test func dayKeysAreUnpaddedAndLocalDayIsPadded() {
        #expect(SuggestionPolicy.dayKey(for: at(2026, 3, 7, 9), calendar: utc) == "2026-3-7")
        #expect(SuggestionPolicy.localDay(for: at(2026, 3, 7, 9), calendar: utc) == "2026-03-07")
    }

    @Test func dayStateTransitions() {
        let now = at(2026, 3, 7, 8)
        let stale = ProactiveAgentSlotDayState(dayKey: "2026-3-6", morningFiredAt: at(2026, 3, 6, 8))
        var state = SuggestionPolicy.currentDayState(stale, now: now, calendar: utc)
        #expect(state == ProactiveAgentSlotDayState(dayKey: "2026-3-7"))

        state = SuggestionPolicy.dayStateAfterJobStart(state, now: now)
        #expect(state.retryAfter == now.addingTimeInterval(300))

        state = SuggestionPolicy.dayStateAfterFailure(state, now: now)
        #expect(state.consecutiveFailedAttempts == 1)
        #expect(state.retryAfter == now.addingTimeInterval(300))
        state = SuggestionPolicy.dayStateAfterFailure(state, now: now)
        #expect(state.retryAfter == now.addingTimeInterval(900))
        state = SuggestionPolicy.dayStateAfterFailure(state, now: now)
        #expect(state.retryAfter == now.addingTimeInterval(3600))
        state = SuggestionPolicy.dayStateAfterFailure(state, now: now)
        #expect(state.retryAfter == now.addingTimeInterval(10800))

        state = SuggestionPolicy.dayStateAfterSuccess(state, now: now)
        #expect(state.morningFiredAt == now)
        #expect(state.retryAfter == nil)
        #expect(state.consecutiveFailedAttempts == nil)
    }

    @Test func postOnboardingQuietEndsAtSixTheNextDay() {
        let completed = at(2026, 3, 7, 14)
        #expect(!SuggestionPolicy.isPostOnboardingQuiet(now: at(2026, 3, 7, 15), firstCompletedAt: nil, calendar: utc))
        #expect(SuggestionPolicy.isPostOnboardingQuiet(now: at(2026, 3, 8, 5, 59, 59), firstCompletedAt: completed, calendar: utc))
        #expect(!SuggestionPolicy.isPostOnboardingQuiet(now: at(2026, 3, 8, 6), firstCompletedAt: completed, calendar: utc))
    }
}

@Suite struct CardPolicyTests {
    @Test func expiryByReason() {
        let created = at(2026, 3, 7, 8)
        for reason in [ProactiveAgentCheckReason.morning, .homeSpace, .conversation] {
            #expect(SuggestionPolicy.expiresAt(createdAt: created, reason: reason) == created.addingTimeInterval(86400))
        }
        #expect(SuggestionPolicy.expiresAt(createdAt: created, reason: .debug) == created.addingTimeInterval(300))
        #expect(SuggestionPolicy.expiresAt(createdAt: created, reason: .onboarding) == nil)
    }

    @Test func expiredAtExactlyTheBoundaryAndNeverForOnboarding() {
        let created = at(2026, 3, 7, 8)
        let morning = card(createdAt: created)
        #expect(!SuggestionPolicy.isExpired(morning, now: created.addingTimeInterval(86399)))
        #expect(SuggestionPolicy.isExpired(morning, now: created.addingTimeInterval(86400)))
        #expect(!SuggestionPolicy.isExpired(card(reason: .onboarding, createdAt: created), now: created.addingTimeInterval(1e9)))
    }

    @Test func checkReasonRawStrings() {
        #expect(ProactiveAgentCheckReason.allCases.map(\.rawValue) == ["morning", "debug", "agent_space", "onboarding", "conversation"])
    }

    @Test func clampsAndNormalizes() {
        #expect(SuggestionPolicy.clampedRoutineMinutes(1) == 2)
        #expect(SuggestionPolicy.clampedRoutineMinutes(60) == 60)
        #expect(SuggestionPolicy.clampedRoutineMinutes(20000) == 10080)
        #expect(SuggestionPolicy.normalizedDenyReason("  \n ") == nil)
        #expect(SuggestionPolicy.normalizedDenyReason(nil) == nil)
        #expect(SuggestionPolicy.normalizedDenyReason(" no ") == "no")
        #expect(SuggestionPolicy.normalizedDenyReason(String(repeating: "x", count: 600))?.count == 500)
    }

    @Test func offerAnnounceLimit() {
        let now = at(2026, 3, 7, 8)
        #expect(SuggestionPolicy.mayAnnounceOffer(now: now, lastOfferAt: nil))
        #expect(!SuggestionPolicy.mayAnnounceOffer(now: now, lastOfferAt: now.addingTimeInterval(-2699)))
        #expect(SuggestionPolicy.mayAnnounceOffer(now: now, lastOfferAt: now.addingTimeInterval(-2700)))
    }

    @Test func persistedCardDefaults() throws {
        let json = #"{"title":"T","description":"D","agentPrompt":"P","fetchedAt":100}"#
        let persisted = try JSONDecoder().decode(PersistedHomeSpaceSuggestedCard.self, from: Data(json.utf8))
        let restored = persisted.restored()
        #expect(restored.checkReason == .homeSpace)
        #expect(restored.viewedAt == nil)
        #expect(restored.title == "T")
    }

    @Test func persistedCardRoundTrips() throws {
        let original = card("A", reason: .conversation, createdAt: at(2026, 3, 7), viewedAt: at(2026, 3, 8), routine: .init(everyMinutes: 60, title: "R"))
        let data = try JSONEncoder().encode(PersistedHomeSpaceSuggestedCard(original))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["cardID", "title", "description", "agentPrompt", "fetchedAt", "routine", "checkReason", "viewedAt"] {
            #expect(object[key] != nil, "missing \(key)")
        }
        #expect(try JSONDecoder().decode(PersistedHomeSpaceSuggestedCard.self, from: data).restored() == original)
    }

    @Test func selectionPrefersNextThenPreviousThenFirst() {
        let ids = (0..<4).map { _ in UUID() }
        var selection = HomeSpaceSuggestionSelection(cardIDs: ids, selectedCardID: ids[1])
        selection.update(cardIDs: ids)
        #expect(selection.selectedCardID == ids[1])
        selection.update(cardIDs: [ids[0], ids[2], ids[3]])
        #expect(selection.selectedCardID == ids[2])
        selection.update(cardIDs: [ids[0], ids[3]])
        #expect(selection.selectedCardID == ids[3])
        selection.update(cardIDs: [ids[0]])
        #expect(selection.selectedCardID == ids[0])
        selection.update(cardIDs: [])
        #expect(selection.selectedCardID == nil)
    }
}

@Suite struct VoiceActionTests {
    let id = UUID()

    @Test func approveAndSkipReferences() {
        let upper = id.uuidString
        #expect(ProactiveSuggestionVoiceAction.parse(task: "[Approve suggested task \(upper)]") == .approve(cardID: id, adjustmentText: nil))
        #expect(ProactiveSuggestionVoiceAction.parse(task: "[Skip suggested task \(upper)]") == .skip(cardID: id, reason: nil))
        #expect(ProactiveSuggestionVoiceAction.approveReference(id) == "[Approve suggested task \(upper)]")
    }

    @Test func remainingLinesBecomeTrimmedDetail() {
        let text = "[Approve suggested task \(id.uuidString)]\n  only the first draft \nand short  "
        #expect(ProactiveSuggestionVoiceAction.parse(task: text) == .approve(cardID: id, adjustmentText: "only the first draft \nand short"))
        #expect(ProactiveSuggestionVoiceAction.parse(task: "[Skip suggested task \(id.uuidString)]\n   ") == .skip(cardID: id, reason: nil))
    }

    @Test func shapesThatAreInvalidOrUnrelated() {
        #expect(ProactiveSuggestionVoiceAction.parse(task: "[Approve suggested task nonsense]") == .invalid)
        #expect(ProactiveSuggestionVoiceAction.parse(task: "[Skip suggested task \(id.uuidString)") == .invalid)
        #expect(ProactiveSuggestionVoiceAction.parse(task: "Write a report") == .notSuggestionAction)
        #expect(ProactiveSuggestionVoiceAction.parse(task: "") == .notSuggestionAction)
    }
}

@Suite struct HistoryTests {
    let now = at(2026, 3, 30, 12)

    func entry(_ resolution: ProactiveAgentSuggestionResolution, ago: TimeInterval, viewed: Bool? = nil, reason: String? = nil) -> ProactiveAgentSuggestionHistoryEntry {
        .init(title: "t\(ago)", description: nil, resolution: resolution, decidedAt: now.addingTimeInterval(-ago), denyReason: reason, wasViewed: viewed)
    }

    @Test func keepsEightyNewestFirst() {
        var entries: [ProactiveAgentSuggestionHistoryEntry] = []
        for index in 0..<85 {
            entries = ProactiveSuggestionHistory.appending(entry(.approved, ago: Double(index)), to: entries)
        }
        #expect(entries.count == 80)
        #expect(entries[0].title == "t84.0")
    }

    @Test func windowIsThirtyDaysExclusive() {
        let kept = ProactiveSuggestionHistory.withinWindow([entry(.approved, ago: 2_591_999), entry(.approved, ago: 2_592_000)], now: now)
        #expect(kept.map(\.title) == ["t2591999.0"])
    }

    @Test func unactionedOnlyRecordsWhatWasSeen() {
        let unseen = card(createdAt: now)
        let seen = card(createdAt: now, viewedAt: now)
        #expect(ProactiveSuggestionHistory.entry(forUnactioned: unseen, resolution: .expired, now: now) == nil)
        let record = ProactiveSuggestionHistory.entry(forUnactioned: seen, resolution: .replaced, now: now)
        #expect(record?.wasViewed == true)
        #expect(record?.denyReason == nil)
        let decided = ProactiveSuggestionHistory.entry(title: "x", description: nil, resolution: .denied, reason: "no", now: now)
        #expect(decided.wasViewed == nil)
        #expect(decided.denyReason == "no")
    }

    @Test func modelStatusMapping() {
        #expect(ProactiveSuggestionHistory.modelStatus(entry(.approved, ago: 1)) == "approved")
        #expect(ProactiveSuggestionHistory.modelStatus(entry(.denied, ago: 1)) == "denied")
        #expect(ProactiveSuggestionHistory.modelStatus(entry(.expired, ago: 1, viewed: true)) == "viewed_no_action")
        #expect(ProactiveSuggestionHistory.modelStatus(entry(.replaced, ago: 1, viewed: true)) == "viewed_no_action")
    }

    @Test func recentListCapsFortyPlusTenSortedDescending() {
        var entries = (0..<50).map { entry(.approved, ago: Double($0 * 2 + 1)) }
        entries += (0..<15).map { entry(.expired, ago: Double($0 * 2), viewed: true) }
        entries.append(entry(.replaced, ago: 5000, viewed: nil))
        let recent = ProactiveSuggestionHistory.recentForModel(entries, now: now)
        #expect(recent.count == 50)
        #expect(recent.filter { $0.status == "approved" }.count == 40)
        #expect(recent.filter { $0.status == "viewed_no_action" }.count == 10)
        #expect(recent.map(\.hoursAgo) == recent.map(\.hoursAgo).sorted())
    }

    @Test func recentEntryShape() throws {
        let recent = ProactiveSuggestionHistory.recentForModel([entry(.denied, ago: 7200, reason: "busy")], now: now)
        #expect(recent[0].description == "")
        #expect(recent[0].hoursAgo == 2)
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(recent[0])) as? [String: Any])
        #expect(object["hours_ago"] as? Double == 2)
        #expect(object["deny_reason"] as? String == "busy")
    }

    @Test func storeUsesTheContractKey() {
        let store = InMemoryProactiveStore()
        let history = ProactiveSuggestionHistoryStore(store: store)
        history.append(entry(.approved, ago: 1), now: now)
        #expect(store.keys == ["helpii.proactiveAgents.recentSuggestions.v1"])
        #expect(history.load(now: now).count == 1)
        #expect(history.load(now: now.addingTimeInterval(2_592_001)).isEmpty)
    }
}

@Suite struct InvitationPolicyTests {
    typealias Policy = MorningSuggestionsInvitationPolicy
    let now = at(2026, 3, 7, 9)

    func inputs(
        cards: [ProactiveSuggestedAgentCard],
        active: Bool = false,
        gate: Bool = true,
        history: Policy.DismissalHistory = .init(),
        settled: Date? = nil,
        settle: Bool = false
    ) -> Policy.RebuildInputs {
        .init(noticeActive: active, suggestionsOn: gate, history: history, settledDay: settled, settleWhenEligible: settle, cards: cards, greetingPresentedAt: nil, sweepStartedAt: nil, now: now)
    }

    @Test func eligibleNeedsMorningTodayLive() {
        let good = card(createdAt: at(2026, 3, 7, 7))
        let other = card(reason: .conversation, createdAt: at(2026, 3, 7, 7))
        let yesterday = card(createdAt: at(2026, 3, 6, 10))
        #expect(Policy.eligibleCards([good, other, yesterday], now: now, calendar: utc) == [good])
    }

    @Test func decisionNothingToDoCases() {
        let cards = [card(createdAt: at(2026, 3, 7, 7))]
        #expect(Policy.rebuildDecision(inputs(cards: cards, active: true), calendar: utc) == .nothingToDo)
        #expect(Policy.rebuildDecision(inputs(cards: cards, gate: false), calendar: utc) == .nothingToDo)
        #expect(Policy.rebuildDecision(inputs(cards: cards, history: .init(restingUntil: now.addingTimeInterval(1))), calendar: utc) == .nothingToDo)
        #expect(Policy.rebuildDecision(inputs(cards: cards, settled: at(2026, 3, 7, 1)), calendar: utc) == .nothingToDo)
        #expect(Policy.rebuildDecision(inputs(cards: []), calendar: utc) == .nothingToDo)
    }

    @Test func decisionSettleAndRebuild() {
        let early = card("a", createdAt: at(2026, 3, 7, 7))
        let late = card("b", createdAt: at(2026, 3, 7, 8))
        #expect(Policy.rebuildDecision(inputs(cards: [early], settle: true), calendar: utc) == .settleForToday)
        #expect(Policy.rebuildDecision(inputs(cards: [late, early], settled: at(2026, 3, 6, 9)), calendar: utc)
            == .rebuild(cardIDs: [early.id, late.id], createdAt: early.createdAt, presentNotBefore: early.createdAt))
    }

    @Test func presentNotBeforeOrder() {
        func value(greeting: Date? = nil, sweep: Date? = nil, card: Date? = nil) -> Date {
            Policy.presentNotBefore(greetingPresentedAt: greeting, sweepStartedAt: sweep, earliestCardAt: card, now: now, calendar: utc)
        }
        #expect(value(greeting: at(2026, 3, 7, 8), sweep: at(2026, 3, 7, 7)) == at(2026, 3, 7, 8))
        #expect(value(greeting: at(2026, 3, 6, 8), sweep: at(2026, 3, 7, 7), card: at(2026, 3, 7, 6)) == at(2026, 3, 7, 7))
        #expect(value(sweep: at(2026, 3, 7, 10), card: at(2026, 3, 7, 6)) == at(2026, 3, 7, 6))
        #expect(value(sweep: at(2026, 3, 6, 7), card: at(2026, 3, 7, 10)) == now)
    }

    @Test func threeConsecutiveDismissalsRestFiveDays() {
        var history = Policy.DismissalHistory()
        history = Policy.recordingDismissal(history, now: at(2026, 3, 5, 9), calendar: utc)
        history = Policy.recordingDismissal(history, now: at(2026, 3, 5, 18), calendar: utc)
        #expect(history.dismissedDays == [at(2026, 3, 5)])
        history = Policy.recordingDismissal(history, now: at(2026, 3, 6, 9), calendar: utc)
        #expect(history.restingUntil == nil)
        history = Policy.recordingDismissal(history, now: now, calendar: utc)
        #expect(history.restingUntil == now.addingTimeInterval(432_000))
        #expect(history.dismissedDays.isEmpty)
        #expect(Policy.isResting(history, now: now.addingTimeInterval(431_999)))
        #expect(!Policy.isResting(history, now: now.addingTimeInterval(432_000)))
    }

    @Test func gapResetsTheStreakAndAPastRestClears() {
        var history = Policy.DismissalHistory(dismissedDays: [at(2026, 3, 1), at(2026, 3, 2)], restingUntil: at(2026, 3, 3))
        history = Policy.recordingDismissal(history, now: at(2026, 3, 5, 9), calendar: utc)
        #expect(history.restingUntil == nil)
        #expect(history.dismissedDays == [at(2026, 3, 1), at(2026, 3, 2), at(2026, 3, 5)])
    }

    @Test func narrationGreetingBands() {
        #expect(MorningNarration.greeting(hour: 4) == "Hey")
        #expect(MorningNarration.greeting(hour: 5) == "Good morning")
        #expect(MorningNarration.greeting(hour: 12) == "Good afternoon")
        #expect(MorningNarration.greeting(hour: 17) == "Good evening")
        #expect(MorningNarration.greeting(hour: 22) == "Hey")
    }

    @Test func narrationLimitsIdeasToThree() throws {
        let cards = (0..<5).map { card("c\($0)", createdAt: now) }
        let input = MorningNarration.input(hour: 9, firstName: "Sam", cards: cards)
        #expect(input.taskCount == 5)
        #expect(input.taskIdeas.count == 3)
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        #expect(object["first_name"] as? String == "Sam")
        #expect(object["task_count"] as? Int == 5)
        #expect((object["task_ideas"] as? [Any])?.count == 3)
    }

    @Test func holdReasonRawValues() {
        #expect(MorningInvitationHoldReason.userAway.rawValue == "user_away")
        #expect(MorningInvitationHoldReason.postOnboardingQuietHour.rawValue == "post_onboarding_quiet_hour")
        #expect(MorningCallPresenceReason.allCases.map(\.rawValue).sorted() == ["camera_in_use", "meeting_window_on_screen", "microphone_in_use_by_another_app"])
    }
}

@Suite struct PresentabilityTests {
    let now = at(2026, 3, 7, 9)

    func inputs(_ snapshot: ProactiveAppSnapshot = .init(), claimed: Bool = true, idle: TimeInterval = 1, notBefore: Date? = nil, quiet: Bool = false, gate: Bool = true) -> MorningPresentability.Inputs {
        let notice = MorningSuggestionsNotice(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, cardIDs: [UUID()], createdAt: at(2026, 3, 7, 7), presentNotBefore: notBefore ?? at(2026, 3, 7, 8))
        return .init(notice: notice, liveCardCount: 1, snapshot: snapshot, suggestionsOn: gate, postOnboardingQuiet: quiet, settledToday: false, claimedNoticeID: claimed ? notice.id : nil, alreadyShowingThisNotice: false, idleSeconds: idle, now: now)
    }

    @Test func allClearPresents() {
        #expect(MorningPresentability.isPresentable(inputs(), calendar: utc))
        #expect(MorningPresentability.readinessStep(inputs(), liveEventIsMorningNotice: false, calendar: utc) == .present)
    }

    @Test func gateOffBlocksEverything() {
        #expect(!MorningPresentability.isPresentable(inputs(gate: false), calendar: utc))
    }

    @Test func readinessOrder() {
        func step(_ value: MorningPresentability.Inputs) -> MorningPresentability.ReadinessStep {
            MorningPresentability.readinessStep(value, liveEventIsMorningNotice: false, calendar: utc)
        }
        let later = now.addingTimeInterval(60)
        #expect(step(inputs(.init(callPresenceReason: .cameraInUse), idle: 99, notBefore: later)) == .waitUntil(later))
        #expect(step(inputs(.init(callPresenceReason: .cameraInUse), idle: 31)) == .hold(.userAway))
        #expect(step(inputs(.init(callPresenceReason: .cameraInUse, focusModeIsDoNotDisturb: true))) == .hold(.cameraInUse))
        #expect(step(inputs(.init(focusModeIsDoNotDisturb: true))) == .hold(.doNotDisturb))
        #expect(step(inputs(claimed: false)) == .claim)
        #expect(step(inputs(.init(notchFree: false))) == .hold(.notchBusy))
        #expect(step(inputs(.init(notchExpanded: true))) == .hold(.notchExpanded))
    }

    @Test func idleAtExactlyThirtyStillPresents() {
        #expect(MorningPresentability.isPresentable(inputs(idle: 30), calendar: utc))
        #expect(!MorningPresentability.isPresentable(inputs(idle: 30.5), calendar: utc))
    }

    @Test func holdReasonOrder() {
        let all = ProactiveAppSnapshot(onboardingTutorialEngaged: true, secureCommerceMode: true, screenCaptureMode: true, notchExpanded: true, textResponseInProgress: true, quietContext: true)
        #expect(MorningPresentability.holdReason(all, postOnboardingQuiet: true) == .secureCommerceMode)
        var next = all
        next.secureCommerceMode = false
        #expect(MorningPresentability.holdReason(next, postOnboardingQuiet: true) == .screenCaptureMode)
        next.screenCaptureMode = false
        #expect(MorningPresentability.holdReason(next, postOnboardingQuiet: true) == .onboarding)
        next.onboardingTutorialEngaged = false
        #expect(MorningPresentability.holdReason(next, postOnboardingQuiet: true) == .notchExpanded)
        next.notchExpanded = false
        #expect(MorningPresentability.holdReason(next, postOnboardingQuiet: true) == .textResponse)
        next.textResponseInProgress = false
        #expect(MorningPresentability.holdReason(next, postOnboardingQuiet: true) == .postOnboardingQuietHour)
        #expect(MorningPresentability.holdReason(next, postOnboardingQuiet: false) == .quietContext)
        next.quietContext = false
        #expect(MorningPresentability.holdReason(next, postOnboardingQuiet: false) == nil)
    }
}

@Suite struct GreetingPolicyTests {
    @Test func windowIsSevenThroughEleven() {
        #expect(!MorningGreetingPolicy.isInWindow(at(2026, 3, 7, 6, 59, 59), calendar: utc))
        #expect(MorningGreetingPolicy.isInWindow(at(2026, 3, 7, 7), calendar: utc))
        #expect(MorningGreetingPolicy.isInWindow(at(2026, 3, 7, 11, 59, 59), calendar: utc))
        #expect(!MorningGreetingPolicy.isInWindow(at(2026, 3, 7, 12), calendar: utc))
    }

    @Test func nextDelay() {
        #expect(MorningGreetingPolicy.nextDelay(now: at(2026, 3, 7, 8), greetedToday: false, calendar: utc) == 15)
        #expect(MorningGreetingPolicy.nextDelay(now: at(2026, 3, 7, 6), greetedToday: false, calendar: utc) == 3600)
        #expect(MorningGreetingPolicy.nextDelay(now: at(2026, 3, 7, 6, 59, 55), greetedToday: false, calendar: utc) == 15)
        #expect(MorningGreetingPolicy.nextDelay(now: at(2026, 3, 7, 8), greetedToday: true, calendar: utc) == 23 * 3600)
        #expect(MorningGreetingPolicy.nextDelay(now: at(2026, 3, 7, 13), greetedToday: false, calendar: utc) == 18 * 3600)
    }

    @Test func tables() {
        #expect(MorningGreetingPolicy.faces.count == 17)
        #expect(MorningGreetingPolicy.phrases.count == 18)
        #expect(MorningGreetingPolicy.greetingText(random: FixedRandom(value: 0)) == "＼(^_^ ) good morning sunshine. today's looking good.")
        #expect(MorningGreetingPolicy.fallbackPhrase == "good morning")
    }

    @Test func triggerGuardOrder() {
        func bail(_ app: ProactiveAppSnapshot = .init(), armed: Bool = false, firing: Bool = false, greeted: Bool = false, idle: TimeInterval = 1, now: Date = at(2026, 3, 7, 8)) -> MorningGreetingPolicy.Bail? {
            MorningGreetingPolicy.triggerBail(.init(snapshot: app, isArmed: armed, isFiring: firing, greetedToday: greeted, idleSeconds: idle, now: now), calendar: utc)
        }
        #expect(bail() == nil)
        #expect(bail(.init(onboardingComplete: false), armed: true) == .onboardingOrPermissions)
        #expect(bail(.init(compatibilityMode: true), armed: true) == .visualSurfacesSuppressed)
        #expect(bail(armed: true, greeted: true) == .alreadyArmed)
        #expect(bail(greeted: true, now: at(2026, 3, 7, 13)) == .outsideWindow)
        #expect(bail(greeted: true, idle: 99) == .alreadyGreeted)
        #expect(bail(idle: 31) == .noRecentInput)
        #expect(bail(idle: 30) == nil)
        #expect(bail(.init(voiceIdle: false)) == .busy)
        #expect(bail(.init(voiceBubbleShowing: true)) == .busy)
        #expect(bail(firing: true) == .alreadyFiring)
    }

    @Test func fireRechecks() {
        let now = at(2026, 3, 7, 8)
        func bail(_ app: ProactiveAppSnapshot = .init(), greeted: Bool = false, day: String = "2026-3-7", now date: Date? = nil) -> MorningGreetingPolicy.Bail? {
            MorningGreetingPolicy.fireBail(.init(snapshot: app, isArmed: true, isFiring: false, greetedToday: greeted, idleSeconds: 999, now: date ?? now), armedDayKey: day, calendar: utc)
        }
        #expect(bail() == nil)
        #expect(bail(day: "2026-3-6") == .dayRolledOver)
        #expect(bail(.init(quietContext: true)) == .quietContext)
        #expect(bail(greeted: true) == .alreadyGreeted)
        #expect(bail(now: at(2026, 3, 7, 12)) == .outsideWindow)
    }
}

@Suite struct MeetingPolicyTests {
    let now = at(2026, 3, 7, 9)

    func event(startsIn seconds: TimeInterval, end: TimeInterval? = nil, allDay: Bool = false, url: String? = nil, location: String? = nil) -> UpcomingCalendarEvent {
        UpcomingCalendarEvent(id: "e", title: "Sync", startsAt: now.addingTimeInterval(seconds), endsAt: end.map { now.addingTimeInterval($0) }, isAllDay: allDay, meetingURL: url.flatMap(URL.init(string:)), location: location)
    }

    @Test func eligibilityUsesSeventyFiveSecondLead() {
        #expect(MeetingCountdownPolicy.isEligible(event(startsIn: 75), announced: [], now: now))
        #expect(!MeetingCountdownPolicy.isEligible(event(startsIn: 76), announced: [], now: now))
        #expect(MeetingCountdownPolicy.isEligible(event(startsIn: -60), announced: [], now: now))
        #expect(!MeetingCountdownPolicy.isEligible(event(startsIn: -3700), announced: [], now: now))
        #expect(!MeetingCountdownPolicy.isEligible(event(startsIn: 10, allDay: true), announced: [], now: now))
        let announced = event(startsIn: 10)
        #expect(!MeetingCountdownPolicy.isEligible(announced, announced: [MeetingCountdownPolicy.announcementKey(for: announced)], now: now))
    }

    @Test func announcementKeyShape() {
        let key = MeetingCountdownPolicy.announcementKey(for: event(startsIn: 0))
        #expect(key == "e|\(now.timeIntervalSince1970)")
    }

    @Test func defaultLengthIsAnHour() {
        #expect(MeetingCountdownPolicy.isOngoing(event(startsIn: -3599), now: now))
        #expect(!MeetingCountdownPolicy.isOngoing(event(startsIn: -3600), now: now))
        #expect(MeetingCountdownPolicy.isOngoing(event(startsIn: -7000, end: 10), now: now))
        #expect(MeetingCountdownPolicy.hasEnded(event(startsIn: -3601), now: now))
        #expect(!MeetingCountdownPolicy.hasEnded(event(startsIn: 30), now: now))
    }

    @Test func countdownLabels() {
        func label(_ seconds: TimeInterval) -> String {
            MeetingCountdownPolicy.countdownLabel(startsAt: now.addingTimeInterval(seconds), now: now)
        }
        #expect(label(75) == "Starting in 1:15")
        #expect(label(9) == "Starting in 0:09")
        #expect(label(0) == "Starting now")
        #expect(label(-59) == "Starting now")
        #expect(label(-300) == "Started 5m ago")
        #expect(label(-7500) == "Started 2h 5m ago")
    }

    @Test func refreshIntervals() {
        #expect(MeetingCountdownPolicy.refreshInterval(forced: true, hasPreviousRefresh: true, backendConnected: false) == 30)
        #expect(MeetingCountdownPolicy.refreshInterval(forced: false, hasPreviousRefresh: true, backendConnected: false) == 1800)
        #expect(MeetingCountdownPolicy.refreshInterval(forced: false, hasPreviousRefresh: false, backendConnected: false) == 300)
        #expect(MeetingCountdownPolicy.refreshInterval(forced: false, hasPreviousRefresh: true, backendConnected: true) == 300)
    }

    @Test func primaryAction() {
        #expect(MeetingCountdownPolicy.primaryAction(for: event(startsIn: 0, url: "https://meet.google.com/abc")) == .join)
        #expect(MeetingCountdownPolicy.primaryAction(for: event(startsIn: 0, url: "https://acme.zoom.us/j/1")) == .join)
        #expect(MeetingCountdownPolicy.primaryAction(for: event(startsIn: 0, url: "https://example.com/x")) == .open)
        #expect(MeetingCountdownPolicy.primaryAction(for: event(startsIn: 0, location: "Main St")) == .directions)
        #expect(MeetingCountdownPolicy.primaryAction(for: event(startsIn: 0)) == nil)
    }

    @Test func linkExtractorOnlyAcceptsConferencingHosts() {
        #expect(MeetingLinkExtractor.meetingURL(in: [nil, "see https://example.com", "join https://meet.google.com/abc now"])?.host == "meet.google.com")
        #expect(MeetingLinkExtractor.meetingURL(in: ["see https://example.com"]) == nil)
    }
}

@Suite struct AppTipPolicyTests {
    let now = at(2026, 3, 7, 9)

    @Test func addressBarParsing() {
        #expect(FrontmostBrowserMatcher.hostAndPath(fromAddressBarValue: "Linear.app/team")?.host == "linear.app")
        #expect(FrontmostBrowserMatcher.hostAndPath(fromAddressBarValue: "two words") == nil)
        #expect(FrontmostBrowserMatcher.isAddressField(identifier: "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD", description: nil, title: nil))
        #expect(FrontmostBrowserMatcher.isAddressField(identifier: nil, description: "Smart Search Field", title: nil))
        #expect(!FrontmostBrowserMatcher.isAddressField(identifier: "body", description: "text", title: "doc"))
    }

    @Test func quietForThreeHundredSeconds() {
        typealias Policy = AppTipPolicy
        #expect(Policy.isInPostOnboardingQuiet(firstCompletedAt: now.addingTimeInterval(-299), tutorialCompletedAt: 0, now: now))
        #expect(!Policy.isInPostOnboardingQuiet(firstCompletedAt: now.addingTimeInterval(-300), tutorialCompletedAt: 0, now: now))
        #expect(Policy.isInPostOnboardingQuiet(firstCompletedAt: nil, tutorialCompletedAt: now.timeIntervalSince1970 - 299, now: now))
        #expect(!Policy.isInPostOnboardingQuiet(firstCompletedAt: nil, tutorialCompletedAt: 0, now: now))
    }

    @Test func holdReasonsMatchTheContractList() {
        let expected: Set<String> = ["signedOut", "accessibilityMissing", "permissionsIncomplete", "onboardingIncomplete", "compatibilityMode", "quietContext", "notchExpanded", "spotifyVoiceTipAlreadyActive", "sidecarLearningSuggestionAlreadyActive", "voiceBusy", "screenContentProbeActive", "postOnboardingQuietPeriod", "onboardingTutorialEngaged", "onboardingIntroActive", "onboardingVideoActive", "responseInProgress", "textInputActive"]
        #expect(Set(AppTipHoldReason.allCases.map(\.rawValue)) == expected)
    }

    @Test func suppressionStartsWithSignedOut() {
        func reason(_ app: ProactiveAppSnapshot, quiet: Bool = false) -> AppTipHoldReason? {
            AppTipPolicy.suppressionReason(app, spotifyTipActive: false, learningSuggestionActive: false, postOnboardingQuiet: quiet)
        }
        #expect(reason(.init()) == nil)
        #expect(reason(.init(isSignedIn: false, accessibilityGranted: false)) == .signedOut)
        #expect(reason(.init(accessibilityGranted: false)) == .accessibilityMissing)
        #expect(reason(.init(voiceIdle: false)) == .voiceBusy)
        #expect(reason(.init(), quiet: true) == .postOnboardingQuietPeriod)
    }
}
