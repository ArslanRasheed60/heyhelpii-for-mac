import Combine
import Foundation

/// The morning notice and its readiness loop. Cross-device claim is hosted; locally the claim is always granted.
@MainActor
public final class MorningInvitationController: ObservableObject {
    @Published public private(set) var notice: MorningSuggestionsNotice?
    /// `morningSuggestionsNoticeRemainingSeconds`. Starts at 18 and resets on snooze. A surface that wants auto-hide
    /// can read it.
    @Published public private(set) var remainingSeconds: TimeInterval = ProactiveConstants.noticeAutoHideSeconds
    /// True once presented. The surface shows `viewModel`.
    @Published public private(set) var isPresented = false

    public var foldNotch: () -> Void = {}
    public var playPaper: (String) -> Void = { _ in }
    public var cardsProvider: () -> [ProactiveSuggestedAgentCard] = { [] }
    public var sweepStartedAtProvider: () -> Date? = { nil }
    public var postOnboardingQuiet: (Date) -> Bool = { _ in false }
    public var hasPaperToday: () -> Bool = { false }
    public var headlineProvider: () -> (headline: String?, line: String?) = { (nil, nil) }

    private let store: ProactiveKeyValueStore
    private let clock: ProactiveClock
    private let calendar: Calendar
    private let flags: ProactiveFlags
    private let appState: ProactiveAppStateProviding
    private let idle: ProactiveIdleTimeProviding
    private let sound: ProactiveSoundPlaying
    private let voice: ProactiveVoiceLane
    private let events: ProactiveEventSink

    private var readinessTask: Task<Void, Never>?
    private var claimedNoticeID: UUID?
    private var chimedNoticeID: UUID?
    private var heldBackReasonsReported: Set<MorningInvitationHoldReason> = []

    public init(
        store: ProactiveKeyValueStore,
        clock: ProactiveClock,
        calendar: Calendar,
        flags: ProactiveFlags,
        appState: ProactiveAppStateProviding,
        idle: ProactiveIdleTimeProviding,
        sound: ProactiveSoundPlaying,
        voice: ProactiveVoiceLane,
        events: ProactiveEventSink = SilentProactiveEventSink()
    ) {
        self.store = store
        self.clock = clock
        self.calendar = calendar
        self.flags = flags
        self.appState = appState
        self.idle = idle
        self.sound = sound
        self.voice = voice
        self.events = events
    }

    deinit {
        readinessTask?.cancel()
    }

    // MARK: Stored state

    public var dismissalHistory: MorningSuggestionsInvitationPolicy.DismissalHistory {
        store.decoded(MorningSuggestionsInvitationPolicy.DismissalHistory.self, forKey: ProactiveKeys.dismissalHistory)
            ?? MorningSuggestionsInvitationPolicy.DismissalHistory()
    }

    public func isResting(now: Date) -> Bool {
        MorningSuggestionsInvitationPolicy.isResting(dismissalHistory, now: now)
    }

    private var settledDay: Date? { store.date(ProactiveKeys.settledDay) }

    private func settledToday(now: Date) -> Bool {
        guard let settledDay else { return false }
        return calendar.isDate(settledDay, inSameDayAs: now)
    }

    private func settleForToday(now: Date) {
        store.set(now, forKey: ProactiveKeys.settledDay)
    }

    // MARK: Arm and rebuild

    /// Clear the notice; a morning card clears the settled day and queues a rebuild.
    public func arm(cards: [ProactiveSuggestedAgentCard]) {
        clearNotice()
        if cards.contains(where: { $0.checkReason == .morning }) {
            store.removeObject(forKey: ProactiveKeys.settledDay)
            rebuild(reason: "queued")
        }
    }

    public func rebuild(reason: String) {
        let now = clock.now
        let inputs = MorningSuggestionsInvitationPolicy.RebuildInputs(
            noticeActive: notice != nil,
            suggestionsOn: flags.suggestionsOn,
            history: dismissalHistory,
            settledDay: settledDay,
            cards: cardsProvider(),
            greetingPresentedAt: store.date(ProactiveKeys.lastPresentedAt),
            sweepStartedAt: sweepStartedAtProvider(),
            now: now
        )
        switch MorningSuggestionsInvitationPolicy.rebuildDecision(inputs, calendar: calendar) {
        case .nothingToDo:
            return
        case .settleForToday:
            settleForToday(now: now)
        case let .rebuild(cardIDs, createdAt, presentNotBefore):
            publish(MorningSuggestionsNotice(cardIDs: cardIDs, createdAt: createdAt, presentNotBefore: presentNotBefore), reason: reason)
        }
    }

    private func publish(_ newNotice: MorningSuggestionsNotice, reason: String) {
        notice = newNotice
        remainingSeconds = ProactiveConstants.noticeAutoHideSeconds
        heldBackReasonsReported = []
        isPresented = false
        events.record("morning_invitation_built", properties: ["reason": reason, "card_count": String(newNotice.cardIDs.count)])
        spawnReadinessTask()
    }

    public func clearNotice() {
        readinessTask?.cancel()
        readinessTask = nil
        notice = nil
        claimedNoticeID = nil
        isPresented = false
        heldBackReasonsReported = []
    }

    /// Closes the active notice when none of its cards remain.
    public func cardsDidChange() {
        guard let notice else { return }
        let live = Set(cardsProvider().map(\.id))
        if notice.cardIDs.isDisjoint(with: live) { clearNotice() }
    }

    // MARK: Readiness

    private func spawnReadinessTask() {
        readinessTask?.cancel()
        guard flags.suggestionsOn else {
            readinessTask = nil
            return
        }
        let clock = clock
        readinessTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard let wait = self.advanceReadiness() else { return }
                do {
                    try await clock.sleep(seconds: wait)
                } catch {
                    return
                }
            }
        }
    }

    private func presentabilityInputs(notice: MorningSuggestionsNotice, now: Date) -> MorningPresentability.Inputs {
        let liveIDs = Set(cardsProvider().map(\.id))
        return MorningPresentability.Inputs(
            notice: notice,
            liveCardCount: notice.cardIDs.intersection(liveIDs).count,
            snapshot: appState.snapshot,
            suggestionsOn: flags.suggestionsOn,
            postOnboardingQuiet: postOnboardingQuiet(now),
            settledToday: settledToday(now: now),
            claimedNoticeID: claimedNoticeID,
            alreadyShowingThisNotice: isPresented,
            idleSeconds: idle.secondsSinceLastInput(),
            now: now
        )
    }

    /// One pass of the loop. Returns seconds to wait, or nil when the loop is done. Public so the state machine can be
    /// driven without timers.
    @discardableResult
    public func advanceReadiness() -> TimeInterval? {
        guard let notice else { return nil }
        let now = clock.now
        let inputs = presentabilityInputs(notice: notice, now: now)
        switch MorningPresentability.readinessStep(inputs, liveEventIsMorningNotice: isPresented, calendar: calendar) {
        case let .waitUntil(date):
            return max(0, date.timeIntervalSince(now))
        case let .hold(reason):
            reportHold(reason, notice: notice, now: now)
            return ProactiveConstants.readinessRetry
        case .claim:
            // POST /invitation-claim is cross-device and hosted. One Mac always wins it.
            claimedNoticeID = notice.id
            return 0
        case .present:
            present(notice: notice, now: now)
            return nil
        }
    }

    /// Once per reason per notice.
    private func reportHold(_ reason: MorningInvitationHoldReason, notice: MorningSuggestionsNotice, now: Date) {
        guard heldBackReasonsReported.insert(reason).inserted else { return }
        events.record("morning_suggestions_invitation_held_back", properties: [
            "reason": reason.rawValue,
            "invitation_id": notice.id.uuidString,
            "waiting_minutes": String(Int(now.timeIntervalSince(notice.createdAt) / 60)),
            "suggestion_count": String(notice.cardIDs.count),
        ])
    }

    /// Reasons reported so far for the current notice.
    public var heldBackReasons: Set<MorningInvitationHoldReason> { heldBackReasonsReported }

    /// Once per notice id, record, chime 0.28 id 8, narrate.
    private func present(notice: MorningSuggestionsNotice, now: Date) {
        isPresented = true
        guard chimedNoticeID != notice.id else { return }
        chimedNoticeID = notice.id
        events.record("morning_suggestions_invitation_action", properties: [
            "action": "shown",
            "invitation_id": notice.id.uuidString,
            "suggestion_count": String(notice.cardIDs.count),
            "waiting_minutes": String(Int(now.timeIntervalSince(notice.createdAt) / 60)),
            "held_back_reasons": heldBackReasonsReported.map(\.rawValue).sorted().joined(separator: ","),
        ])
        sound.play(.helpiiQuestion, volume: ProactiveConstants.noticeChimeVolume)
        narrate(notice: notice, now: now)
    }

    private func noticeCards(_ notice: MorningSuggestionsNotice) -> [ProactiveSuggestedAgentCard] {
        cardsProvider().filter { notice.cardIDs.contains($0.id) }
    }

    private func narrate(notice: MorningSuggestionsNotice, now: Date) {
        let cards = noticeCards(notice)
        let input = MorningNarration.input(
            hour: calendar.component(.hour, from: now),
            firstName: appState.snapshot.firstName,
            cards: cards
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = (try? encoder.encode(input)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        voice.narrateMorningInvitation(
            instruction: MorningNarration.instruction,
            inputJSON: json,
            voiceLaneNote: MorningNarration.voiceLaneHeader
        )
    }

    // MARK: Actions

    public func snooze(seconds: TimeInterval = ProactiveConstants.noticeSnooze) {
        guard let current = notice else { return }
        let now = clock.now
        notice = MorningSuggestionsInvitationPolicy.snoozed(current, seconds: seconds, now: now)
        remainingSeconds = ProactiveConstants.noticeAutoHideSeconds
        isPresented = false
        spawnReadinessTask()
    }

    public func dismiss() {
        guard let current = notice else { return }
        let now = clock.now
        let updated = MorningSuggestionsInvitationPolicy.recordingDismissal(dismissalHistory, now: now, calendar: calendar)
        store.store(updated, forKey: ProactiveKeys.dismissalHistory)
        if updated.restingUntil != nil {
            events.record("morning_suggestions_invitation_action", properties: ["action": "rest_started", "invitation_id": current.id.uuidString])
        }
        events.record("morning_suggestions_invitation_action", properties: ["action": "dismiss", "invitation_id": current.id.uuidString])
        settleForToday(now: now)
        clearNotice()
    }

    public func showMe() {
        guard let current = notice else { return }
        events.record("morning_suggestions_invitation_action", properties: ["action": "open", "invitation_id": current.id.uuidString])
        settleForToday(now: clock.now)
        clearNotice()
        foldNotch()  // Collapses and holds off hover.
    }

    public func readPaper() {
        guard let current = notice else { return }
        events.record("morning_suggestions_invitation_action", properties: ["action": "read_paper", "invitation_id": current.id.uuidString])
        settleForToday(now: clock.now)
        clearNotice()
        playPaper("notch_read_it")
    }

    /// What the morning notch draws. Nil when nothing should show.
    public var viewModel: MorningNoticeViewModel? {
        guard let notice, isPresented else { return nil }
        let headline = headlineProvider()
        return MorningNoticeViewModel(
            noticeID: notice.id,
            taskCount: noticeCards(notice).count,
            hasPaperToday: hasPaperToday(),
            headline: headline.headline,
            headlineLine: headline.line,
            remainingSeconds: remainingSeconds
        )
    }

    /// It does not touch dismissal history or the settled day.
    public func resetNoticeOnly() {
        clearNotice()
    }
}
