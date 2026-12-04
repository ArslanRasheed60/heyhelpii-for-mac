import Foundation

/// The cadence getter returns daily in this build; the other tables stay for the settings copy.
public enum ProactiveSuggestionCadence: String, Codable, CaseIterable, Sendable {
    case daily
    case threeTimes
    case fiveTimes

    public var slotHours: [Int] {
        switch self {
        case .daily: return [6]
        case .threeTimes: return [6, 12, 18]
        case .fiveTimes: return [6, 9, 12, 15, 18]
        }
    }

    public var settingsLabel: String {
        switch self {
        case .daily: return "Once a day"
        case .threeTimes: return "3 times a day"
        case .fiveTimes: return "5 times a day"
        }
    }

    public var settingsDetail: String {
        switch self {
        case .daily: return "Runs once a day after 6 am when you're active, even with suggestions still waiting."
        case .threeTimes: return "Runs after 6 am, noon and 6 pm when you're active."
        case .fiveTimes: return "Runs after 6 am, 9 am, noon, 3 pm and 6 pm when you're active."
        }
    }

    public static let active: ProactiveSuggestionCadence = .daily
}

public struct ProactiveAgentSlotDayState: Codable, Equatable, Sendable {
    public var dayKey: String
    public var morningFiredAt: Date?
    public var retryAfter: Date?
    public var consecutiveFailedAttempts: Int?

    public init(dayKey: String, morningFiredAt: Date? = nil, retryAfter: Date? = nil, consecutiveFailedAttempts: Int? = nil) {
        self.dayKey = dayKey
        self.morningFiredAt = morningFiredAt
        self.retryAfter = retryAfter
        self.consecutiveFailedAttempts = consecutiveFailedAttempts
    }
}

/// Pure suggestion rules. No clock, no store: every input is a parameter. PRO-2.
public enum SuggestionPolicy {
    // MARK: Slots

    public static func slotDates(cadence: ProactiveSuggestionCadence, now: Date, calendar: Calendar) -> [Date] {
        let startOfToday = calendar.startOfDay(for: now)
        return cadence.slotHours.compactMap { hour in
            calendar.date(bySettingHour: hour, minute: 0, second: 0, of: startOfToday)
        }
    }

    public static func shouldFire(
        now: Date,
        firedAt: Date?,
        retryAfter: Date?,
        calendar: Calendar,
        cadence: ProactiveSuggestionCadence
    ) -> Bool {
        if let retryAfter, now < retryAfter { return false }
        guard let lastSlot = slotDates(cadence: cadence, now: now, calendar: calendar).last(where: { $0 <= now }) else {
            return false
        }
        guard let firedAt else { return true }
        return firedAt < lastSlot
    }

    /// N ≤ 1 → 300 s; 2 → 900 s; 3 → 3600 s; otherwise 10800 s.
    public static func backoff(consecutiveFailures n: Int) -> TimeInterval {
        switch n {
        case ...1: return ProactiveConstants.backoffFirst
        case 2: return ProactiveConstants.backoffSecond
        case 3: return ProactiveConstants.backoffThird
        default: return ProactiveConstants.backoffLater
        }
    }

    /// `Y-M-D` with no zero padding, in the current calendar.
    public static func dayKey(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    /// `local_day` of the sweep request: `%04d-%02d-%02d`.
    public static func localDay(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Stored day state, replaced by an empty state when it belongs to another day.
    public static func currentDayState(_ stored: ProactiveAgentSlotDayState?, now: Date, calendar: Calendar) -> ProactiveAgentSlotDayState {
        let today = dayKey(for: now, calendar: calendar)
        if let stored, stored.dayKey == today { return stored }
        return ProactiveAgentSlotDayState(dayKey: today)
    }

    public static func dayStateAfterJobStart(_ state: ProactiveAgentSlotDayState, now: Date) -> ProactiveAgentSlotDayState {
        var next = state
        next.retryAfter = now.addingTimeInterval(ProactiveConstants.retryAfterOnJobStart)
        return next
    }

    public static func dayStateAfterSuccess(_ state: ProactiveAgentSlotDayState, now: Date) -> ProactiveAgentSlotDayState {
        var next = state
        next.morningFiredAt = now
        next.retryAfter = nil
        next.consecutiveFailedAttempts = nil
        return next
    }

    public static func dayStateAfterFailure(_ state: ProactiveAgentSlotDayState, now: Date) -> ProactiveAgentSlotDayState {
        var next = state
        let count = (state.consecutiveFailedAttempts ?? 0) + 1
        next.consecutiveFailedAttempts = count
        next.retryAfter = now.addingTimeInterval(backoff(consecutiveFailures: count))
        return next
    }

    public static func isPostOnboardingQuiet(now: Date, firstCompletedAt: Date?, calendar: Calendar) -> Bool {
        guard let firstCompletedAt else { return false }
        guard
            let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: firstCompletedAt)),
            let sixAM = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: nextDay)
        else { return true }
        return now < sixAM
    }

    // MARK: Cards

    public static func expiresAt(createdAt: Date, reason: ProactiveAgentCheckReason) -> Date? {
        switch reason {
        case .morning, .homeSpace, .conversation: return createdAt.addingTimeInterval(ProactiveConstants.cardExpiryDefault)
        case .debug: return createdAt.addingTimeInterval(ProactiveConstants.cardExpiryDebug)
        case .onboarding: return nil
        }
    }

    /// `now >= expiresAt`, never for nil.
    public static func isExpired(_ card: ProactiveSuggestedAgentCard, now: Date) -> Bool {
        guard let expiry = expiresAt(createdAt: card.createdAt, reason: card.checkReason) else { return false }
        return now >= expiry
    }

    /// Earliest expiry among live cards, for the expiry task.
    public static func earliestExpiry(among cards: [ProactiveSuggestedAgentCard]) -> Date? {
        cards.compactMap { expiresAt(createdAt: $0.createdAt, reason: $0.checkReason) }.min()
    }

    /// Card `every_minutes` clamped to 2...10080.
    public static func clampedRoutineMinutes(_ minutes: Int) -> Int {
        min(max(minutes, ProactiveConstants.routineMinimumEveryMinutes), ProactiveConstants.routineMaximumEveryMinutes)
    }

    /// Deny reason as the skip flow stores it: trimmed, at most 500 characters, empty is nil.
    public static func normalizedDenyReason(_ reason: String?) -> String? {
        guard let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let limited = String(trimmed.prefix(ProactiveConstants.denyReasonLimit))
        return limited.isEmpty ? nil : limited
    }

    /// Entries with an empty title, description or prompt are dropped.
    public static func isUsable(title: String, description: String, prompt: String) -> Bool {
        !title.isEmpty && !description.isEmpty && !prompt.isEmpty
    }

    public static func mayAnnounceOffer(now: Date, lastOfferAt: Date?) -> Bool {
        guard let lastOfferAt else { return true }
        return now.timeIntervalSince(lastOfferAt) >= ProactiveConstants.offerAnnounceLimit
    }

    /// Cards replaced by a sweep: everything except the deny-thanks card.
    public static func cardsToReplace(_ cards: [ProactiveSuggestedAgentCard], sparing denyThanksID: UUID?) -> [ProactiveSuggestedAgentCard] {
        cards.filter { $0.id != denyThanksID }
    }
}
