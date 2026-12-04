import Combine
import Foundation

/// One record, per user, in `GoodMorningResearch.json`.
public struct SavedMorningResearch: Codable, Equatable, Sendable {
    public var userID: String
    public var savedAt: Date
    public var jobID: String
    public var curatedEvidence: String
    public var headline: String?
    public var headlineLine: String?
    public var plateCards: [PersistedHomeSpaceSuggestedCard]?

    public init(
        userID: String,
        savedAt: Date,
        jobID: String,
        curatedEvidence: String,
        headline: String?,
        headlineLine: String?,
        plateCards: [PersistedHomeSpaceSuggestedCard]? = nil
    ) {
        self.userID = userID
        self.savedAt = savedAt
        self.jobID = jobID
        self.curatedEvidence = curatedEvidence
        self.headline = headline
        self.headlineLine = headlineLine
        self.plateCards = plateCards
    }
}

/// `{findings, summaries[{source, summary}]}` inside `curated_evidence`.
public struct ParsedMorningEvidence: Equatable, Sendable {
    public struct Summary: Equatable, Sendable {
        public var source: String
        public var summary: String

        public init(source: String, summary: String) {
            self.source = source
            self.summary = summary
        }
    }

    /// Only their count and raw JSON matter here.
    public var findingCount: Int
    public var summaries: [Summary]

    public init(findingCount: Int, summaries: [Summary]) {
        self.findingCount = findingCount
        self.summaries = summaries
    }

    public static func parse(_ curatedEvidence: String) -> ParsedMorningEvidence {
        guard let data = curatedEvidence.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ParsedMorningEvidence(findingCount: 0, summaries: [])
        }
        let findings = (object["findings"] as? [Any])?.count ?? 0
        let summaries = (object["summaries"] as? [[String: Any]] ?? []).compactMap { row -> Summary? in
            guard let source = row["source"] as? String, let summary = row["summary"] as? String else { return nil }
            return Summary(source: source, summary: summary)
        }
        return ParsedMorningEvidence(findingCount: findings, summaries: summaries)
    }
}

/// Fixed lines of the paper.
public enum MorningPaperText {
    public static let signInFirst = "Sign in first."
    public static let researching = "Reading the news… (a few minutes)"
    public static let tookTooLong = "Took over 20 minutes."
    public static let jobFailed = "The research job failed."
    public static let joinedSweep = "This joined a suggestion sweep that was already underway, and no research came back. Try again after it finishes."
    public static let noResearch = "No research saved yet."
    public static let researchFirst = "Nothing saved yet: run the research first."
    public static let playVoiceText = "[App] The user just sat down at their Mac for the first time this morning. Draw their good morning now, following the note."
    public static let notchSource = "notch_read_it"

    public static func researchFailed(_ error: String) -> String { "Research failed: \(error)" }

    public static func progress(elapsedMinutes: Int, status: String) -> String {
        "Reading the news… \(elapsedMinutes) min (\(status))"
    }

    public static func saved(ago: String, findingCount: Int) -> String {
        "Research saved \(ago) · \(findingCount) finding\(findingCount == 1 ? "" : "s")"
    }

    public static func calendarLine(_ event: UpcomingCalendarEvent, calendar: Calendar) -> String {
        let time: String
        if event.isAllDay {
            time = "all day"
        } else {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "h:mm a"
            time = formatter.string(from: event.startsAt)
        }
        return "- \(time): \(event.title)\(event.meetingURL == nil ? "" : " (video call)")"
    }
}

/// The note the drawing turn reads.
public struct MorningPaperNote: Encodable, Equatable, Sendable {
    public struct Card: Encodable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var description: String
        public var brief: String
    }

    public var kind = "morning"
    public var userName: String
    public var researchedAgo: String
    public var calendar: [String]
    public var cards: [Card]
    public var evidence: String
    public var headline: String?

    enum CodingKeys: String, CodingKey {
        case kind
        case userName = "user_name"
        case researchedAgo = "researched_ago"
        case calendar, cards, evidence, headline
    }

    /// `user_name` falls back to `them`.
    public init(
        userName: String?,
        researchedAgo: String,
        calendarLines: [String],
        cards: [ProactiveSuggestedAgentCard],
        research: SavedMorningResearch
    ) {
        self.userName = userName ?? "them"
        self.researchedAgo = researchedAgo
        calendar = calendarLines
        // "c" and the card's place counted from 1.
        self.cards = cards.enumerated().map { offset, card in
            Card(id: MorningPaperNote.cardKey(offset), title: card.title, description: card.description, brief: card.agentPrompt)
        }
        evidence = research.curatedEvidence
        headline = research.headline
    }

    /// The id a card has in the morning drawing and in the drawing's suggestion registry: `c1` to `c4`.
    public static func cardKey(_ offset: Int) -> String { "c\(offset + 1)" }

    /// How many suggested tasks the morning drawing lists.
    public static let cardLimit = 4

    public var jsonString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// Morning paper research and playback. Default off (`HelpiiMorningPaperEnabled`).
@MainActor
public final class GoodMorningBriefController: ObservableObject {
    @Published public private(set) var researchStatusLine = MorningPaperText.noResearch
    @Published public private(set) var isResearching = false
    @Published public private(set) var hasSavedResearch = false
    @Published public private(set) var isPreparingMorning = false
    @Published public private(set) var notchHeadline: String?
    @Published public private(set) var notchHeadlineLine: String?
    @Published public private(set) var hasPaperToday = false

    public var cardsProvider: () -> [ProactiveSuggestedAgentCard] = { [] }
    public var calendarEventsProvider: () -> [UpcomingCalendarEvent] = { [] }
    /// The drawing's suggestion registry, `c1`… to each card's id, set as it plays.
    public var onSuggestionCards: (([String: UUID]) -> Void)?

    private let fileURL: URL
    private let clock: ProactiveClock
    private let calendar: Calendar
    private let flags: ProactiveFlags
    private let appState: ProactiveAppStateProviding
    private let backend: ProactiveSweepBackend
    private let voice: ProactiveVoiceLane
    private let events: ProactiveEventSink

    private var researchTask: Task<Void, Never>?
    private var playTimeoutTask: Task<Void, Never>?
    private var playStartedAt: Date?

    public init(
        fileURL: URL,
        clock: ProactiveClock,
        calendar: Calendar,
        flags: ProactiveFlags,
        appState: ProactiveAppStateProviding,
        backend: ProactiveSweepBackend,
        voice: ProactiveVoiceLane,
        events: ProactiveEventSink = SilentProactiveEventSink()
    ) {
        self.fileURL = fileURL
        self.clock = clock
        self.calendar = calendar
        self.flags = flags
        self.appState = appState
        self.backend = backend
        self.voice = voice
        self.events = events
    }

    deinit {
        researchTask?.cancel()
        playTimeoutTask?.cancel()
    }

    public var isEnabled: Bool { flags.morningPaperEnabled }

    /// Whether a morning sweep should also read for the paper.
    public func readsForMorningPaper(reason: ProactiveAgentCheckReason) -> Bool {
        isEnabled && reason == .morning
    }

    // MARK: Store

    public func loadResearch() -> SavedMorningResearch? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(SavedMorningResearch.self, from: data),
              record.userID == appState.snapshot.userID else { return nil }
        return record
    }

    private func save(_ record: SavedMorningResearch) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(record) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Enabled and research for this user today.
    public var paperReady: Bool {
        guard isEnabled, let record = loadResearch() else { return false }
        return calendar.isDate(record.savedAt, inSameDayAs: clock.now)
    }

    /// Reloads published state from disk.
    public func refresh() {
        guard let record = loadResearch() else {
            hasSavedResearch = false
            researchStatusLine = MorningPaperText.noResearch
            notchHeadline = nil
            notchHeadlineLine = nil
            hasPaperToday = false
            return
        }
        hasSavedResearch = true
        let parsed = ParsedMorningEvidence.parse(record.curatedEvidence)
        researchStatusLine = MorningPaperText.saved(ago: relativeAgo(record.savedAt), findingCount: parsed.findingCount)
        let today = calendar.isDate(record.savedAt, inSameDayAs: clock.now)
        notchHeadline = today ? record.headline : nil
        notchHeadlineLine = today ? record.headlineLine : nil
        hasPaperToday = isEnabled && today
    }

    private func relativeAgo(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.calendar = calendar
        return formatter.localizedString(for: date, relativeTo: clock.now)
    }

    // MARK: Research

    public func saveResearch(from status: ProactiveSweepJobStatus) {
        guard isEnabled, let userID = appState.snapshot.userID,
              let evidence = status.curatedEvidence, !evidence.isEmpty else { return }
        save(SavedMorningResearch(
            userID: userID,
            savedAt: clock.now,
            jobID: status.jobID,
            curatedEvidence: evidence,
            headline: status.morningHeadline,
            headlineLine: status.morningHeadlineLine
        ))
        refresh()
    }

    /// The Developer research action, which also works when the paper is off.
    public func startResearch() {
        guard researchTask == nil else { return }
        let app = appState.snapshot
        guard app.isSignedIn, let userID = app.userID else {
            researchStatusLine = MorningPaperText.signInFirst
            return
        }
        isResearching = true
        researchStatusLine = MorningPaperText.researching
        researchTask = Task { [weak self] in
            await self?.runResearch(userID: userID)
        }
    }

    private func runResearch(userID: String) async {
        defer {
            isResearching = false
            researchTask = nil
        }
        let startedAt = clock.now
        let body = ProactiveSweepRequestBody(
            helpiis: [],
            checkReason: .morning,
            recentAgentSuggestions: [],
            localDay: SuggestionPolicy.localDay(for: startedAt, calendar: calendar),
            researchOnlyForGoodMorning: true,
            readsForMorningPaper: false,
            existingRoutines: []
        )
        do {
            var status = try await backend.startJob(body)
            let jobID = status.jobID
            while status.status == .queued || status.status == .running {
                let elapsed = clock.now.timeIntervalSince(startedAt)
                guard elapsed <= ProactiveConstants.researchLimit else {
                    researchStatusLine = MorningPaperText.tookTooLong
                    return
                }
                researchStatusLine = MorningPaperText.progress(elapsedMinutes: Int(elapsed / 60), status: status.status.rawValue)
                try await clock.sleep(seconds: 5)
                status = try await backend.pollJob(jobID: jobID)
            }
            guard status.status == .succeeded else {
                researchStatusLine = MorningPaperText.jobFailed
                return
            }
            guard let evidence = status.curatedEvidence, !evidence.isEmpty else {
                researchStatusLine = MorningPaperText.joinedSweep
                return
            }
            save(SavedMorningResearch(
                userID: userID,
                savedAt: clock.now,
                jobID: jobID,
                curatedEvidence: evidence,
                headline: status.morningHeadline,
                headlineLine: status.morningHeadlineLine
            ))
            refresh()
        } catch is CancellationError {
            return
        } catch {
            researchStatusLine = MorningPaperText.researchFailed(error.localizedDescription)
        }
    }

    // MARK: Play

    /// False means there was nothing to play.
    @discardableResult
    public func play(source: String) -> Bool {
        guard let record = loadResearch() else {
            researchStatusLine = MorningPaperText.researchFirst
            events.record("good_morning_paper", properties: ["action": "play_skipped", "source": source, "reason": "no_research"])
            return false
        }
        let now = clock.now
        let cards = Array(cardsProvider().prefix(MorningPaperNote.cardLimit))
        onSuggestionCards?(Dictionary(uniqueKeysWithValues: cards.enumerated().map { (MorningPaperNote.cardKey($0.offset), $0.element.id) }))
        let lines = calendarEventsProvider()
            .filter { calendar.isDate($0.startsAt, inSameDayAs: now) }
            .map { MorningPaperText.calendarLine($0, calendar: calendar) }
        let note = MorningPaperNote(
            userName: appState.snapshot.firstName,
            researchedAgo: relativeAgo(record.savedAt),
            calendarLines: lines,
            cards: cards,
            research: record
        )
        let parsed = ParsedMorningEvidence.parse(record.curatedEvidence)
        events.record("good_morning_paper", properties: [
            "action": "played",
            "source": source,
            "card_count": String(cards.count),
            "story_count": String(parsed.summaries.count),
            "has_headline": String(record.headline != nil),
            "calendar_event_count": String(lines.count),
            "research_age_minutes": String(Int(now.timeIntervalSince(record.savedAt) / 60)),
        ])
        guard voice.playMorningPaper(voiceText: MorningPaperText.playVoiceText, noteJSON: note.jsonString) else { return false }
        isPreparingMorning = true
        playStartedAt = now
        armPlayTimeout(source: source)
        return true
    }

    private func armPlayTimeout(source: String) {
        playTimeoutTask?.cancel()
        let clock = clock
        playTimeoutTask = Task { [weak self] in
            do {
                try await clock.sleep(seconds: ProactiveConstants.paperNarrationTimeout)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.playEnded(source: source, drewAnything: false, cardsShown: 0)
        }
    }

    /// The drawing turn ended.
    public func playEnded(source: String, drewAnything: Bool, cardsShown: Int) {
        guard let started = playStartedAt else { return }
        playStartedAt = nil
        playTimeoutTask?.cancel()
        playTimeoutTask = nil
        isPreparingMorning = false
        let duration = clock.now.timeIntervalSince(started)
        let outcome: String
        if duration >= ProactiveConstants.paperNarrationTimeout {
            outcome = "narration_timeout"
        } else if drewAnything {
            outcome = "finished"
        } else {
            outcome = "no_drawing"
        }
        events.record("good_morning_paper", properties: [
            "action": "ended",
            "source": source,
            "outcome": outcome,
            "duration_seconds": String(Int(duration)),
            "cards_shown_count": String(cardsShown),
        ])
    }
}
