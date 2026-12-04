import Foundation

/// Everything `HomeSpaceSuggestionsPage` draws, as data. Pure: build it from the controller's published state.
public struct SuggestionsPageViewModel: Equatable, Sendable {
    public enum SweepState: Equatable, Sendable {
        case finding
        case failed
        case caughtUp
        case neverChecked

        public var title: String {
            switch self {
            case .finding: return "Finding ideas"
            case .failed: return "Couldn't find ideas"
            case .caughtUp: return "You're all caught up"
            case .neverChecked: return "No suggestions yet"
            }
        }
    }

    public struct Button: Equatable, Sendable {
        public var title: String
        public var symbol: String

        public init(title: String, symbol: String) {
            self.title = title
            self.symbol = symbol
        }
    }

    public struct CardPresentation: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var title: String
        public var description: String
        public var senderName: String
        public var senderRole: String?
        /// `Has an idea for you` or `A new Helpii for this idea`.
        public var senderCaption: String
        public var askLine: String
        public var routineLine: String?
        public var isAwaitingDenyReason: Bool
        public var denyPrompt: String
        public var noButton: Button
        public var adjustButton: Button
        public var yesButton: Button
        public var viewAccessibilityLabel: String
        /// The held card's portrait key, `agent.slug ?? card.id.uuidString`.
        public var appearanceKey: String
        /// Under the name only when no existing Helpii sends it.
        public var newHelpiiCaption: String?
    }

    public static let noThanksBubble = "No thanks."
    public static let routineSymbol = "repeat"
    public static let previousLabel = "Previous suggestion"
    public static let nextLabel = "Next suggestion"
    public static let adjustCancelTitle = "Cancel"
    public static let adjustCancelHelp = "Cancel adjustment (Esc)"

    public var statusLine: String
    public var sweepState: SweepState
    public var sweepSubtitle: String
    public var error: String?
    public var cards: [CardPresentation]
    public var selection: HomeSpaceSuggestionSelection
    public var adjustingCardID: UUID?

    public init(
        cards: [ProactiveSuggestedAgentCard],
        fetchInFlight: Bool,
        fetchError: String?,
        lastFetchedAt: Date?,
        selection: HomeSpaceSuggestionSelection,
        awaitingDenyReason: Set<UUID>,
        adjustingCardID: UUID?,
        helpiiName: (String) -> String?,
        calendar: Calendar
    ) {
        statusLine = Self.statusLine(
            cardCount: cards.count,
            fetchInFlight: fetchInFlight,
            fetchError: fetchError,
            lastFetchedAt: lastFetchedAt,
            calendar: calendar
        )
        sweepState = Self.sweepState(fetchInFlight: fetchInFlight, fetchError: fetchError, lastFetchedAt: lastFetchedAt)
        sweepSubtitle = fetchInFlight
            ? "This can take 5–10 minutes."
            : "New ideas arrive tomorrow."
        error = fetchError
        self.selection = selection
        self.adjustingCardID = adjustingCardID
        self.cards = cards.map { card in
            let name = Self.senderName(for: card, helpiiName: helpiiName)
            return CardPresentation(
                id: card.id,
                title: card.title,
                description: card.description,
                senderName: name,
                senderRole: card.newHelpii?.role,
                senderCaption: card.newHelpii != nil ? "A new Helpii for this idea" : "Has an idea for you",
                askLine: Self.askLine(for: card),
                routineLine: card.routine.map { "\(RoutineCadence.cardLabel(everyMinutes: $0.everyMinutes)), while this Mac is awake" },
                isAwaitingDenyReason: awaitingDenyReason.contains(card.id),
                denyPrompt: "Tell \(name) why",
                noButton: Button(title: "No", symbol: "xmark"),
                adjustButton: Button(title: "Adjust", symbol: "slider.horizontal.3"),
                yesButton: Self.yesButton(for: card),
                viewAccessibilityLabel: "View suggestion: \(card.title)",
                appearanceKey: Self.existingSlug(card, helpiiName: helpiiName) ?? card.id.uuidString,
                newHelpiiCaption: Self.existingSlug(card, helpiiName: helpiiName) == nil ? "A new Helpii for this idea" : nil
            )
        }
    }

    public static func statusLine(cardCount: Int, fetchInFlight: Bool, fetchError: String?, lastFetchedAt: Date?, calendar: Calendar) -> String {
        if fetchInFlight {
            return cardCount == 0
                ? "Looking for ideas."
                : "Looking for fresh ideas."
        }
        if let fetchError { return fetchError }
        let base: String
        switch cardCount {
        case 0: base = "No new suggestions"
        case 1: base = "1 idea"
        default: base = "\(cardCount) ideas"
        }
        guard let lastFetchedAt else { return base }
        return "\(base) · Last checked \(RoutineWhen.time(lastFetchedAt, calendar: calendar))"
    }

    public static func sweepState(fetchInFlight: Bool, fetchError: String?, lastFetchedAt: Date?) -> SweepState {
        if fetchInFlight { return .finding }
        if let fetchError, !fetchError.isEmpty { return .failed }
        return lastFetchedAt != nil ? .caughtUp : .neverChecked
    }

    /// The card's existing Helpii's name, else a non-empty proposed name, else `A new Helpii`.
    public static func senderName(for card: ProactiveSuggestedAgentCard, helpiiName: (String) -> String?) -> String {
        if let slug = card.helpiiSlug, let name = helpiiName(slug) { return name }
        if let name = card.newHelpii?.name, !name.isEmpty { return name }
        return "A new Helpii"
    }

    /// The card's Helpii when it is one they have.
    static func existingSlug(_ card: ProactiveSuggestedAgentCard, helpiiName: (String) -> String?) -> String? {
        card.helpiiSlug.flatMap { helpiiName($0) == nil ? nil : $0 }
    }

    public static func askLine(for card: ProactiveSuggestedAgentCard) -> String {
        if let newHelpii = card.newHelpii {
            let role = newHelpii.role.trimmingCharacters(in: .whitespacesAndNewlines)
            return role.isEmpty ? "Want to bring me on for this?" : "Want to bring me on as your \(role.lowercased())?"
        }
        if let routine = card.routine {
            return "Want me to keep doing this \(RoutineCadence.cardProse(everyMinutes: routine.everyMinutes))?"
        }
        return "Want me to do it?"
    }

    public static func yesButton(for card: ProactiveSuggestedAgentCard) -> Button {
        if card.newHelpii != nil { return Button(title: "Yes, make it and go", symbol: "checkmark") }
        return Button(title: card.routine != nil ? "Yes, keep it going" : "Yes, do it", symbol: "checkmark")
    }

    /// `Suggestion <i> of <n>` and `<i> of <n>`.
    public static func browsePosition(index: Int, count: Int) -> (spoken: String, shown: String) {
        ("Suggestion \(index) of \(count)", "\(index) of \(count)")
    }

    /// `Hold <shortcut> to answer`. Compact and full adjustment pill.
    public static func adjustHint(shortcut: String) -> String { "Hold \(shortcut) to answer" }

    public static let adjustHintAccessibilitySuffix = ". Let go to send, or press Escape to stop adjusting."
}

/// Time text shared by the routine rows and the page.
public enum RoutineWhen {
    public static func time(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute(.defaultDigits)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        if let locale = calendar.locale { style.locale = locale }
        return style.format(date)
    }

    /// `today <time>`, `tomorrow <time>`, else `<weekday> <time>`.
    public static func label(_ date: Date, now: Date, calendar: Calendar) -> String {
        let clock = time(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return "today \(clock)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow \(clock)"
        }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        if let locale = calendar.locale { style.locale = locale }
        return "\(style.format(date)) \(clock)"
    }
}

/// One row of the routines settings.
public struct RoutineRowViewModel: Equatable, Sendable {
    public var routine: HelpiiRoutine
    public var isRunning: Bool

    public init(routine: HelpiiRoutine, isRunning: Bool) {
        self.routine = routine
        self.isRunning = isRunning
    }

    public static let settingsHintCreate = "and say what HeyHelpii should do, and when."
    public static let settingsHintManage = "and ask HeyHelpii to add, edit, pause or remove a routine."
    public static let showMore = "Show more"
    public static let showLess = "Show less"
    public static let runNow = "Run now"
    public static let kindLabel = "Routine"
    public static let deleteConfirmation = "Delete it? Earlier runs remain in the chat."
    public static let cancel = "Cancel"
    public static let delete = "Delete"

    public var deleteHelp: String { "Delete this routine" }
    public var deleteAccessibility: String { "Delete \(routine.title)" }
    public var pauseAccessibility: String { routine.isPaused ? "Turn \(routine.title) back on" : "Pause \(routine.title)" }
    public var pauseHelp: String { routine.isPaused ? "Turn this routine back on" : "Pause this routine" }

    /// Paused with more than 2 failures on record.
    public var pausedByFailures: Bool {
        routine.isPaused && (routine.consecutiveFailedRunCount ?? 0) > ProactiveConstants.routinePauseAfterFailures
    }

    /// Cadence: the calendar label for a time of day; otherwise the interval, with 10080 minutes reading `Every week`.
    public func cadence(calendar: Calendar) -> String {
        if routine.isTimeOfDaySchedule { return RoutineCadence.label(for: routine, calendar: calendar) }
        let minutes = routine.intervalMinutes
        return minutes == ProactiveConstants.weeklyIntervalMinutes ? "Every week" : RoutineCadence.intervalLabel(minutes: minutes)
    }

    public func status(now: Date, calendar: Calendar) -> String {
        if pausedByFailures { return "Paused after \(routine.consecutiveFailedRunCount ?? 0) failed runs" }
        if routine.isPaused { return "Paused" }
        if isRunning { return "Running now" }
        if let retry = routine.pendingRetryAt { return "Retrying \(RoutineWhen.label(retry, now: now, calendar: calendar))" }
        if routine.lastRunFailed { return "Last run failed" }
        return "Next \(RoutineWhen.label(routine.nextRunAt, now: now, calendar: calendar))"
    }

    public func detailLine(now: Date, calendar: Calendar) -> String {
        var parts = [cadence(calendar: calendar), status(now: now, calendar: calendar)]
        if routine.runCount > 0 { parts.append("Ran \(routine.runCount)×") }
        return parts.joined(separator: " · ")
    }
}
