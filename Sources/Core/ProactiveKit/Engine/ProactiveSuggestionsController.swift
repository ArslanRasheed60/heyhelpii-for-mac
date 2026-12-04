import Combine
import Foundation

/// Hidden switches. Keys are read each time so a `defaults write` takes effect without a restart.
public struct ProactiveFlags {
    private let store: ProactiveKeyValueStore

    public init(store: ProactiveKeyValueStore) {
        self.store = store
    }

    /// `suggestionsOn`. PRO-1 stays the user's call.
    public var suggestionsOn: Bool { store.flag(ProactiveKeys.suggestionsGateOverride) }

    /// Absent means off.
    public var morningPaperEnabled: Bool { store.flag(ProactiveKeys.morningPaperEnabled) }

    public var upcomingMeetingsEnabled: Bool { store.flag(ProactiveKeys.upcomingMeetingsEnabled) }

    /// Is constant daily.
    public var cadence: ProactiveSuggestionCadence { .active }
}

/// Card list, history, expiry, and the approve, skip and adjust flows.
@MainActor
public final class ProactiveSuggestionsController: ObservableObject {
    public struct Adjustment: Equatable, Sendable {
        public var attemptID: UUID
        public var cardID: UUID
        public var answerCount: Int

        public init(attemptID: UUID, cardID: UUID, answerCount: Int) {
            self.attemptID = attemptID
            self.cardID = cardID
            self.answerCount = answerCount
        }
    }

    public enum AdjustmentCancelSource: String, Sendable {
        case keyboard
        case escapeKey = "escape_key"
    }

    @Published public private(set) var cards: [ProactiveSuggestedAgentCard] = []
    @Published public var lastFetchedAt: Date?
    @Published public var fetchInFlight = false
    @Published public var fetchError: String?
    @Published public private(set) var cardsAwaitingDenyReason: Set<UUID> = []
    @Published public private(set) var adjustment: Adjustment?
    @Published public private(set) var denyThanksCardID: UUID?

    public var onCardsChanged: (() -> Void)?
    /// Armed when a morning sweep presents.
    public var onMorningCardsPresented: (([ProactiveSuggestedAgentCard]) -> Void)?

    private let store: ProactiveKeyValueStore
    private let history: ProactiveSuggestionHistoryStore
    private let clock: ProactiveClock
    private let jobs: ProactiveJobLaunching
    private let voice: ProactiveVoiceLane
    private let routines: ApprovedRoutineRegistering
    private let events: ProactiveEventSink

    private var expiryTask: Task<Void, Never>?
    private var denyThanksTask: Task<Void, Never>?
    private var lastViewedCardID: UUID?
    private var lastOfferAt: Date?

    public init(
        store: ProactiveKeyValueStore,
        clock: ProactiveClock,
        jobs: ProactiveJobLaunching,
        voice: ProactiveVoiceLane,
        routines: ApprovedRoutineRegistering,
        events: ProactiveEventSink = SilentProactiveEventSink()
    ) {
        self.store = store
        history = ProactiveSuggestionHistoryStore(store: store)
        self.clock = clock
        self.jobs = jobs
        self.voice = voice
        self.routines = routines
        self.events = events
    }

    deinit {
        expiryTask?.cancel()
        denyThanksTask?.cancel()
    }

    // MARK: Persistence

    private func setCards(_ newCards: [ProactiveSuggestedAgentCard]) {
        cards = newCards
        store.store(newCards.map(PersistedHomeSpaceSuggestedCard.init), forKey: ProactiveKeys.suggestedCards)
        onCardsChanged?()
    }

    /// Read, sweep what expired while away, arm the expiry task.
    public func loadPersistedCards() {
        let stored = store.decoded([PersistedHomeSpaceSuggestedCard].self, forKey: ProactiveKeys.suggestedCards) ?? []
        cards = stored.map { $0.restored() }
        expireCards()
        scheduleExpiryTask()
    }

    public func historyEntries() -> [ProactiveAgentSuggestionHistoryEntry] {
        history.load(now: clock.now)
    }

    public func recentForModel() -> [RecentAgentSuggestion] {
        ProactiveSuggestionHistory.recentForModel(history.load(now: clock.now), now: clock.now)
    }

    // MARK: Expiry

    public func expireCards() {
        let now = clock.now
        let expired = cards.filter { SuggestionPolicy.isExpired($0, now: now) }
        guard !expired.isEmpty else { return }
        for card in expired {
            recordUnactioned(card, resolution: .expired, now: now)
        }
        let ids = Set(expired.map(\.id))
        setCards(cards.filter { !ids.contains($0.id) })
    }

    /// Earliest expiry among live cards, sleep, rerun. No expiring cards: cancel only.
    public func scheduleExpiryTask() {
        expiryTask?.cancel()
        expiryTask = nil
        guard let earliest = SuggestionPolicy.earliestExpiry(among: cards) else { return }
        let delay = max(0, earliest.timeIntervalSince(clock.now))
        let clock = clock
        expiryTask = Task { [weak self] in
            do {
                try await clock.sleep(seconds: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.expireCards()
            self.scheduleExpiryTask()
        }
    }

    /// Plus the guard in skip: with no cards left cancel; otherwise make sure a task exists.
    private func refreshExpiryTaskAfterRemoval() {
        if cards.isEmpty {
            expiryTask?.cancel()
            expiryTask = nil
        } else if expiryTask == nil {
            scheduleExpiryTask()
        }
    }

    private func recordUnactioned(_ card: ProactiveSuggestedAgentCard, resolution: ProactiveAgentSuggestionResolution, now: Date) {
        if let entry = ProactiveSuggestionHistory.entry(forUnactioned: card, resolution: resolution, now: now) {
            history.append(entry, now: now)
        }
        events.record("proactive_agent_unactioned", properties: [
            "agent_title": card.title,
            "resolution": resolution.rawValue,
            "check_reason": card.checkReason.rawValue,
        ])
    }

    // MARK: New cards

    /// Everything but the deny-thanks card goes to history as replaced.
    public func present(newCards: [ProactiveSuggestedAgentCard], isMorning: Bool) {
        guard !newCards.isEmpty else { return }
        let now = clock.now
        let sparing = denyThanksCardID
        denyThanksCardID = nil
        denyThanksTask?.cancel()
        denyThanksTask = nil
        for card in SuggestionPolicy.cardsToReplace(cards, sparing: sparing) {
            recordUnactioned(card, resolution: .replaced, now: now)
        }
        setCards(newCards)
        events.record("proactive_agent_recommended", properties: [
            "agent_count": String(newCards.count),
            "agent_titles": newCards.map(\.title).joined(separator: "\n"),
        ])
        if isMorning, newCards.contains(where: { $0.checkReason == .morning }) {
            onMorningCardsPresented?(newCards)
        }
        scheduleExpiryTask()
    }

    public struct OfferResult: Equatable, Sendable {
        public var added: Bool
        /// Whether the new card may be announced.
        public var mayAnnounce: Bool
    }

    /// A spoken offer joins the list unless a live card already has that title.
    @discardableResult
    public func addOffer(_ card: ProactiveSuggestedAgentCard) -> OfferResult {
        let now = clock.now
        let live = cards.filter { !SuggestionPolicy.isExpired($0, now: now) }
        if live.contains(where: { $0.title == card.title }) {
            return OfferResult(added: false, mayAnnounce: false)
        }
        setCards(cards + [card])
        events.record("proactive_agent_recommended", properties: ["agent_count": "1", "agent_titles": card.title])
        scheduleExpiryTask()
        let announce = SuggestionPolicy.mayAnnounceOffer(now: now, lastOfferAt: lastOfferAt)
        if announce { lastOfferAt = now }
        return OfferResult(added: true, mayAnnounce: announce)
    }

    /// First time a card shows on the page. `lastViewedHomeSpaceSuggestionCardID` guards repeats.
    public func markViewed(cardID: UUID) {
        guard lastViewedCardID != cardID, let index = cards.firstIndex(where: { $0.id == cardID }) else { return }
        lastViewedCardID = cardID
        guard cards[index].viewedAt == nil else { return }
        var updated = cards
        updated[index].viewedAt = clock.now
        setCards(updated)
    }

    // MARK: Approve

    /// Nil means expired or already gone.
    @discardableResult
    public func approve(cardID: UUID, adjustmentText: String? = nil, announces: Bool = false) -> ProactiveSuggestionApprovalResult? {
        let now = clock.now
        guard let card = cards.first(where: { $0.id == cardID }), !SuggestionPolicy.isExpired(card, now: now) else { return nil }

        if adjustment?.cardID == cardID {
            voice.endAdjustmentTurn(cardID: cardID)
            adjustment = nil
        }
        cardsAwaitingDenyReason.remove(cardID)
        setCards(cards.filter { $0.id != cardID })
        refreshExpiryTaskAfterRemoval()
        history.append(
            ProactiveSuggestionHistory.entry(title: card.title, description: card.description, resolution: .approved, reason: nil, now: now),
            now: now
        )

        let brief = SuggestionTexts.briefWithAdjustment(prompt: card.agentPrompt, adjustment: adjustmentText)
        let request = SuggestionJobLaunchRequest(
            title: card.title,
            userText: SuggestionTexts.ApprovalMarker.chatLines(title: card.title, description: card.description, brief: brief),
            contextNote: SuggestionTexts.launchContext(reason: card.checkReason, routine: card.routine),
            checkReason: card.checkReason,
            cardID: card.id
        )
        let outcome = jobs.launchSuggestionJob(request)

        if outcome.dispatched {
            events.record("job_started", properties: ["action": "started", "from": "suggestion"])
            voice.addAppNote(SuggestionTexts.voiceLaneJobNote(title: card.title))
            if announces, !voice.suppressesSpokenAcknowledgement {
                voice.speakExactLine(ProactiveTaskQueueStatus.starting.spokenLine)
            }
            if let routine = card.routine {
                routines.registerApprovedCardRoutine(
                    title: routine.title,
                    taskPrompt: card.agentPrompt,
                    everyMinutes: routine.everyMinutes,
                    jobID: outcome.jobID,
                    taskIdentifier: outcome.taskIdentifier,
                    now: now
                )
            }
        }
        events.record("proactive_agent_approved", properties: [
            "queued": "false",
            "launch_dispatched": String(outcome.dispatched),
            "launched_as_job": "true",
            "seconds_since_recommended": String(Int(now.timeIntervalSince(card.createdAt))),
            "was_adjusted": String(adjustmentText?.isEmpty == false),
        ])
        return ProactiveSuggestionApprovalResult(
            helpiiSlug: "",
            helpiiName: SuggestionTexts.jobResultName,
            queueStatus: outcome.dispatched ? .starting : .paused,
            launchDispatched: outcome.dispatched
        )
    }

    // MARK: Skip

    /// Returns the removed card, or nil when it is already gone.
    @discardableResult
    public func skip(cardID: UUID, reason: String? = nil, source: String = "button") -> ProactiveSuggestedAgentCard? {
        let now = clock.now
        guard let card = cards.first(where: { $0.id == cardID }) else { return nil }
        let denyReason = SuggestionPolicy.normalizedDenyReason(reason)

        if adjustment?.cardID == cardID {
            voice.endAdjustmentTurn(cardID: cardID)
            adjustment = nil
        }
        cardsAwaitingDenyReason.remove(cardID)
        setCards(cards.filter { $0.id != cardID })
        refreshExpiryTaskAfterRemoval()
        history.append(
            ProactiveSuggestionHistory.entry(title: card.title, description: card.description, resolution: .denied, reason: denyReason, now: now),
            now: now
        )
        events.record("proactive_agent_denied", properties: [
            "source": source,
            "has_feedback": String(denyReason != nil),
            "provided_reason": denyReason ?? "",
            "seconds_since_recommended": String(Int(now.timeIntervalSince(card.createdAt))),
        ])
        return card
    }

    public func noTapped(cardID: UUID) {
        guard cards.contains(where: { $0.id == cardID }) else { return }
        endAdjustment()
        cardsAwaitingDenyReason.insert(cardID)
        events.record("suggestion_card_action", properties: ["action": "no", "tag": "home_space_suggestion_feedback"])
    }

    @discardableResult
    public func submitDenyReason(cardID: UUID, text: String?) -> ProactiveSuggestedAgentCard? {
        let hasReason = SuggestionPolicy.normalizedDenyReason(text) != nil
        return skip(cardID: cardID, reason: text, source: hasReason ? "text" : "button")
    }

    /// Compiled with no direct caller in the export; kept because replace and sync both spare this card.
    public func denyKeepingThanks(cardID: UUID, reason: String) {
        let now = clock.now
        guard let card = cards.first(where: { $0.id == cardID }) else { return }
        history.append(
            ProactiveSuggestionHistory.entry(
                title: card.title,
                description: card.description,
                resolution: .denied,
                reason: SuggestionPolicy.normalizedDenyReason(reason),
                now: now
            ),
            now: now
        )
        denyThanksCardID = cardID
        denyThanksTask?.cancel()
        let clock = clock
        denyThanksTask = Task { [weak self] in
            do {
                try await clock.sleep(seconds: ProactiveConstants.denyThanksDismissDelay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.dismissDenyThanks()
        }
    }

    public func dismissDenyThanks() {
        denyThanksTask?.cancel()
        denyThanksTask = nil
        guard let id = denyThanksCardID else { return }
        denyThanksCardID = nil
        setCards(cards.filter { $0.id != id })
        refreshExpiryTaskAfterRemoval()
    }

    // MARK: Adjust

    /// Nil when expired or in compatibility mode.
    @discardableResult
    public func beginAdjustment(cardID: UUID, compatibilityMode: Bool) -> Adjustment? {
        guard !compatibilityMode, let card = cards.first(where: { $0.id == cardID }),
              !SuggestionPolicy.isExpired(card, now: clock.now) else { return nil }
        endAdjustment()
        cardsAwaitingDenyReason.remove(cardID)
        let attempt = Adjustment(attemptID: UUID(), cardID: cardID, answerCount: 0)
        adjustment = attempt
        events.record("suggestion_card_action", properties: ["action": "adjust", "source": "button"])
        voice.beginAdjustmentTurn(cardID: cardID, note: SuggestionTexts.adjustmentBudgetNote(answersSoFar: 0))
        return attempt
    }

    /// One more answer in the two-question budget. Returns the note for the next turn.
    public func recordAdjustmentAnswer() -> String? {
        guard var current = adjustment else { return nil }
        current.answerCount += 1
        adjustment = current
        return SuggestionTexts.adjustmentBudgetNote(answersSoFar: current.answerCount)
    }

    public func cancelAdjustment(source: AdjustmentCancelSource) {
        guard adjustment != nil else { return }
        events.record("suggestion_card_action", properties: ["action": "cancel_adjustment", "source": source.rawValue])
        endAdjustment()
    }

    private func endAdjustment() {
        if let current = adjustment {
            voice.endAdjustmentTurn(cardID: current.cardID)
        }
        adjustment = nil
    }

    // MARK: Voice

    /// Handles a `sessions_spawn` task. Nil when the task is not a suggestion action, so normal routing continues.
    public func handleVoiceAction(task: String) -> SuggestionToolResult? {
        switch ProactiveSuggestionVoiceAction.parse(task: task) {
        case .notSuggestionAction:
            return nil
        case .invalid:
            return .invalid
        case let .approve(cardID, adjustmentText):
            guard let result = approve(cardID: cardID, adjustmentText: adjustmentText, announces: false) else {
                return .approveUnavailable
            }
            return .approved(result)
        case let .skip(cardID, reason):
            guard skip(cardID: cardID, reason: reason, source: "voice") != nil else { return .skipUnavailable }
            return .skipped(remainingCount: cards.count)
        }
    }

    /// Per-turn note while the Suggestions page shows `cardID`.
    public func perTurnNote(selectedCardID: UUID?) -> String {
        let now = clock.now
        let card = selectedCardID.flatMap { id in cards.first { $0.id == id && !SuggestionPolicy.isExpired($0, now: now) } }
        var note = SuggestionTexts.perTurnNote(card: card)
        if let card, let adjustment, adjustment.cardID == card.id {
            note += SuggestionTexts.adjustmentBudgetNote(answersSoFar: adjustment.answerCount)
        }
        return note
    }

    // MARK: Reset

    /// The signed-out branch of setup: the list and last fetch date go; history is keyed globally and stays.
    public func resetCardsAndHistoryKeepingHistory() {
        expiryTask?.cancel()
        expiryTask = nil
        setCards([])
        store.removeObject(forKey: ProactiveKeys.suggestedCards)
        lastFetchedAt = nil
    }

    /// Card, history and page parts of the Developer row. The sweep controller clears its own state.
    public func resetCardsAndHistory() {
        expiryTask?.cancel()
        expiryTask = nil
        denyThanksTask?.cancel()
        denyThanksTask = nil
        denyThanksCardID = nil
        endAdjustment()
        cardsAwaitingDenyReason = []
        lastViewedCardID = nil
        setCards([])
        history.removeAll()
        store.removeObject(forKey: ProactiveKeys.suggestionsRowLastSeenAt)
        lastFetchedAt = nil
        fetchError = nil
    }
}

/// Registers the routine an approved card carries. Implemented by `HelpiiRoutinesController`.
@MainActor
public protocol ApprovedRoutineRegistering: AnyObject {
    @discardableResult
    func registerApprovedCardRoutine(
        title: String,
        taskPrompt: String,
        everyMinutes: Int,
        jobID: String?,
        taskIdentifier: UUID?,
        now: Date
    ) -> HelpiiRoutine?
}
