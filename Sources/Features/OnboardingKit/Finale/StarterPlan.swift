import Foundation

public struct OnboardingStarterPlanRequest: Codable, Sendable, Equatable {
    public var interview: [OnboardingInterviewTranscriptLine]
    public var helpiis: [String]
    public var firstAsksForHelpii: [String: [String]]
    public var interviewSaved: Bool
    public var jobs: [String]

    enum CodingKeys: String, CodingKey {
        case interview, helpiis, jobs
        case firstAsksForHelpii = "first_asks_for_helpii"
        case interviewSaved = "interview_saved"
    }

    public init(
        interview: [OnboardingInterviewTranscriptLine], helpiis: [String] = [], firstAsksForHelpii: [String: [String]] = [:],
        interviewSaved: Bool = false, jobs: [String] = []
    ) {
        self.interview = interview
        self.helpiis = helpiis
        self.firstAsksForHelpii = firstAsksForHelpii
        self.interviewSaved = interviewSaved
        self.jobs = jobs
    }
}

/// Both `interval_minutes` and `every_minutes` decode; it encodes `interval_minutes`.
public struct OnboardingStarterRoutine: Codable, Sendable, Equatable {
    public var title: String
    public var taskPrompt: String?
    public var intervalMinutes: Int?

    enum CodingKeys: String, CodingKey {
        case title
        case taskPrompt = "task_prompt"
        case intervalMinutes = "interval_minutes"
        case everyMinutes = "every_minutes"
    }

    public init(title: String, taskPrompt: String? = nil, intervalMinutes: Int? = nil) {
        self.title = title
        self.taskPrompt = taskPrompt
        self.intervalMinutes = intervalMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        taskPrompt = try c.decodeIfPresent(String.self, forKey: .taskPrompt)
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes)
            ?? c.decodeIfPresent(Int.self, forKey: .everyMinutes)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(taskPrompt, forKey: .taskPrompt)
        try c.encodeIfPresent(intervalMinutes, forKey: .intervalMinutes)
    }
}

public struct OnboardingStarterHelpii: Codable, Sendable, Equatable {
    public var key: String
    public var name: String
    public var role: String?
    public var description: String?
    public var introMessages: [String]?
    public var revealLine: String?
    public var routine: OnboardingStarterRoutine?
    public var firstAsks: [String]?

    enum CodingKeys: String, CodingKey {
        case key, name, role, description, routine
        case introMessages = "intro_messages"
        case revealLine = "reveal_line"
        case firstAsks = "first_asks"
    }

    public init(key: String, name: String, role: String? = nil, description: String? = nil, introMessages: [String]? = nil, revealLine: String? = nil, routine: OnboardingStarterRoutine? = nil, firstAsks: [String]? = nil) {
        self.key = key
        self.name = name
        self.role = role
        self.description = description
        self.introMessages = introMessages
        self.revealLine = revealLine
        self.routine = routine
        self.firstAsks = firstAsks
    }
}

public struct OnboardingSuggestedAgent: Codable, Sendable, Equatable {
    public var title: String
    public var description: String?
    public var agentPrompt: String?
    public var suggestionID: String?
    public var helpiiSlug: String?
    public var helpiiKey: String?
    public var routine: OnboardingStarterRoutine?

    enum CodingKeys: String, CodingKey {
        case title, description, routine
        case agentPrompt = "agent_prompt"
        case suggestionID = "suggestion_id"
        case helpiiSlug = "helpii_slug"
        case helpiiKey = "helpii_key"
    }
}

public struct OnboardingStarterPlanResponse: Codable, Sendable, Equatable {
    public var helpiis: [OnboardingStarterHelpii]
    public var suggestedAgents: [OnboardingSuggestedAgent]
    public var agentFamiliarity: String?
    public var goalLine: String?

    enum CodingKeys: String, CodingKey {
        case helpiis
        case suggestedAgents = "suggested_agents"
        case agentFamiliarity = "agent_familiarity"
        case goalLine = "goal_line"
    }

    public init(helpiis: [OnboardingStarterHelpii] = [], suggestedAgents: [OnboardingSuggestedAgent] = [], agentFamiliarity: String? = nil, goalLine: String? = nil) {
        self.helpiis = helpiis
        self.suggestedAgents = suggestedAgents
        self.agentFamiliarity = agentFamiliarity
        self.goalLine = goalLine
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        helpiis = try c.decodeIfPresent([OnboardingStarterHelpii].self, forKey: .helpiis) ?? []
        suggestedAgents = try c.decodeIfPresent([OnboardingSuggestedAgent].self, forKey: .suggestedAgents) ?? []
        agentFamiliarity = try c.decodeIfPresent(String.self, forKey: .agentFamiliarity)
        goalLine = try c.decodeIfPresent(String.self, forKey: .goalLine)
    }

    public var userKnowsAgents: Bool { agentFamiliarity == "familiar" }
}

public protocol OnboardingStarterPlanBuilding: Sendable {
    func buildPlan(_ request: OnboardingStarterPlanRequest) async throws -> OnboardingStarterPlanResponse
}

public enum StarterPlanRunner {
    public static let attempts = 2
    public static let retryDelay = 2.0

    /// Up to two attempts, 2 s between.
    public static func run(
        _ request: OnboardingStarterPlanRequest, builder: OnboardingStarterPlanBuilding, clock: OnboardingClock
    ) async -> OnboardingStarterPlanResponse? {
        for attempt in 1...attempts {
            if let plan = try? await builder.buildPlan(request) { return plan }
            if attempt < attempts { try? await clock.sleep(seconds: retryDelay) }
        }
        return nil
    }
}

public enum FinaleDecision: Equatable, Sendable {
    case drawnTour
    case waitForPlanThenReveal
    case homeReveal
    case endPlainly

    public static func decide(
        sendOffInProgress: Bool, transcriptHasUserLine: Bool, planBuilt: Bool, planInFlight: Bool, hasStarterCast: Bool
    ) -> FinaleDecision {
        if !sendOffInProgress && transcriptHasUserLine { return .drawnTour }
        if !planBuilt && !planInFlight && !hasStarterCast { return .endPlainly }
        return !planBuilt && planInFlight ? .waitForPlanThenReveal : .homeReveal
    }

    /// The flag's meaning is unread; `longLimit` selects 180 s, otherwise 120 s.
    public static func planWaitLimit(longLimit: Bool) -> Double { longLimit ? 180 : 120 }
    public static let planWaitPoll = 0.25
}

/// Finale drawn tour.
public struct DrawnTourNote: Encodable, Sendable, Equatable {
    public struct PlannedCard: Encodable, Sendable, Equatable {
        public struct Routine: Encodable, Sendable, Equatable {
            public var title: String
            public var every_minutes: Int?
            public init(title: String, every_minutes: Int?) {
                self.title = title
                self.every_minutes = every_minutes
            }
        }
        public var id: String
        public var title: String
        public var description: String
        public var routine: Routine?
        public init(id: String, title: String, description: String, routine: Routine? = nil) {
            self.id = id
            self.title = title
            self.description = description
            self.routine = routine
        }
    }

    public var kind = "tour_finale"
    public var notch_showcase: Bool
    public var user_name: String
    public var talk_keys: String
    public var interview: [OnboardingInterviewTranscriptLine]
    public var planned_cards: [PlannedCard]?

    /// `planned_cards` omitted when empty. Blank first name reads "there".
    public init(notchShowcase: Bool, firstName: String?, talkKeys: [String], interview: [OnboardingInterviewTranscriptLine], plannedCards: [PlannedCard]) {
        notch_showcase = notchShowcase
        user_name = firstName.flatMap { $0.isEmpty ? nil : $0 } ?? "there"
        talk_keys = Self.joinKeys(talkKeys)
        self.interview = interview
        planned_cards = plannedCards.isEmpty ? nil : plannedCards
    }

    /// Joined with " + ".
    public static func joinKeys(_ keys: [String]) -> String { keys.joined(separator: " + ") }

    public func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}

public enum DrawnTourTiming {
    public static let poll = 0.15
    public static let streamQuiet = 0.6
    public static let limit = 180.0
    public static let endPause = 0.9
    public static let cardToast = "try this after the demo!"
    public static let notchToast = "once we're done, kick these off from the notch!"
    public static let toastDuration = 2.0
    public static let toastThrottle = 4.0
    /// The morning brief's wait before unstarted cards move to suggestions; the tour's end tucks instead.
    public static let parkedToSuggestions = 125.0
    public static let tuckStagger = 0.17
    public static let tuckSettle = 0.65
    public static let tuckWhooshVolume: Float = 0.4
    public static let tuckChimeVolume: Float = 0.35
    public static let pillStagger = 0.32
    public static let pillTimeout = 120.0
}

public struct DrawnTourWaitLoop: Sendable, Equatable {
    public enum Outcome: String, Sendable { case noDrawing = "no_drawing", finished, narrationTimeout = "narration_timeout" }

    public let startedAt: Date
    public private(set) var notStreamingSince: Date?
    public private(set) var drew = false

    public init(startedAt: Date) { self.startedAt = startedAt }

    /// The 0.6 s timer runs only while narration is not streaming and the voice state does not hold it; a held state
    /// clears it. So a turn still thinking keeps the loop waiting, and idle with nothing streaming ends it 0.6 s later.
    /// `voiceIdle` must be false from the moment the turn begins.
    public mutating func tick(now: Date, liveDrawing: Bool, streaming: Bool, voiceIdle: Bool) -> Outcome? {
        if liveDrawing { drew = true }
        if now.timeIntervalSince(startedAt) >= DrawnTourTiming.limit { return .narrationTimeout }
        if streaming || !voiceIdle {
            notStreamingSince = nil
        } else {
            let since = notStreamingSince ?? now
            notStreamingSince = since
            if now.timeIntervalSince(since) >= DrawnTourTiming.streamQuiet { return drew ? .finished : .noDrawing }
        }
        return nil
    }
}

/// `tourjob`, `tourtuck`, `tourasks`, `tournotch`, `tourfade`.
public enum TourRole: Equatable, Sendable {
    case job(TourJob)
    case tuck
    case asks([TourNextQuestion])
    case notch(apps: Bool)
    case fade

    public static let refusedNoTour = " not run: neither a tour nor a morning is in progress"
}

extension TourJob {
    /// The model's program writes `tourJob({...,newHelpii})` (helpii-draw-pieces.js:524, passed as given) and the card
    /// reads `new_helpii`. `helpiiSlug` likewise.
    private enum ProgramKeys: String, CodingKey { case newHelpii, helpiiSlug }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let program = try decoder.container(keyedBy: ProgramKeys.self)
        title = try c.decode(String.self, forKey: .title)
        pitch = try c.decodeIfPresent(String.self, forKey: .pitch)
        task = try c.decodeIfPresent(String.self, forKey: .task)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        newHelpii = try c.decodeIfPresent(NewHelpii.self, forKey: .newHelpii) ?? program.decodeIfPresent(NewHelpii.self, forKey: .newHelpii)
        helpiiSlug = try c.decodeIfPresent(String.self, forKey: .helpiiSlug) ?? program.decodeIfPresent(String.self, forKey: .helpiiSlug)
    }
}

public struct TourJob: Codable, Equatable, Sendable {
    public struct NewHelpii: Codable, Equatable, Sendable {
        public var name: String
        public var role: String?
        public var description: String?
    }

    public var title: String
    public var pitch: String?
    public var task: String?
    public var label: String?
    public var color: String?
    public var newHelpii: NewHelpii?
    public var helpiiSlug: String?

    enum CodingKeys: String, CodingKey {
        case title, pitch, task, label, color
        case newHelpii = "new_helpii"
        case helpiiSlug = "helpii_slug"
    }

    /// The source of the key's tail was not recorded.
    public var key: String { "tour-job:" + title.lowercased() }

    /// Stock art group by first matching keyword of title and pitch.
    public enum ArtGroup: String, CaseIterable, Sendable {
        case travel, money, meetings, design, shopping, news

        var keywords: [String] {
            switch self {
            case .travel: return ["flight", "trip", "travel", "hotel", "fare", "lisbon", "tokyo", "airbnb"]
            case .money: return ["inbox", "email", "mail", "invoice", "revenue", "price", "budget", "stock", "money", "$"]
            case .meetings: return ["meeting", "board", "calendar", "sync", "prep", "agenda"]
            case .design: return ["draw", "sketch", "design", "photo"]
            case .shopping: return ["buy", "shop", "list", "desk", "groceries"]
            case .news: return ["news", "digest", "brief", "summary", "trend"]
            }
        }
    }

    public var artGroup: ArtGroup? {
        let haystack = (title + " " + (pitch ?? "")).lowercased()
        return ArtGroup.allCases.first { group in group.keywords.contains { haystack.contains($0) } }
    }
}

public struct TourNextQuestion: Codable, Equatable, Sendable {
    public var text: String
    public var plan: String?
    public var ask: String?
    public init(text: String, plan: String? = nil, ask: String? = nil) {
        self.text = text
        self.plan = plan
        self.ask = ask
    }
}

public enum TourCardLayout {
    public static let cardScale: CGFloat = 0.68
    public static let hostPadding: CGFloat = 44
    public static let windowLevel = 999
    public static let appearDuration = 0.22
    public static let dropDamping: CGFloat = 14
    public static let dropStiffness: CGFloat = 180
    public static let dropFromScale: CGFloat = 0.92
    public static let dropFromY: CGFloat = 14
    public static let startDelay = 1.1
    public static let startingLabel = "Starting in the background"

    public static func hostedSize(cardSize: CGSize) -> CGSize {
        CGSize(width: cardSize.width * cardScale + hostPadding, height: cardSize.height * cardScale + hostPadding)
    }

    public static func origin(index: Int, cardSize: CGSize, visibleFrame: CGRect) -> CGPoint {
        let w = cardSize.width * cardScale
        let h = cardSize.height * cardScale
        return CGPoint(
            x: visibleFrame.maxX - w - 56 - 22,
            y: visibleFrame.maxY - (70 + CGFloat(index) * (h + 16)) - h
        )
    }
}

/// Card lifecycle of `HelpiiTourJobCards`.
public struct TourJobDeck: Sendable, Equatable {
    public private(set) var shown: [TourJob] = []
    public private(set) var startedKeys: Set<String> = []
    public private(set) var parkedKeys: Set<String> = []
    public private(set) var clickedDuringTour: Set<String> = []
    public private(set) var isTucked = false
    private var lastToastAt: Date?

    public init() {}

    public mutating func place(_ job: TourJob) -> Int {
        shown.append(job)
        return shown.count - 1
    }

    /// Returns true when the toast should show, within the 4 s throttle.
    public mutating func clickDuringTour(key: String, now: Date) -> Bool {
        clickedDuringTour.insert(key)
        return allowToast(now: now)
    }

    public mutating func allowToast(now: Date) -> Bool {
        if let last = lastToastAt, now.timeIntervalSince(last) < DrawnTourTiming.toastThrottle { return false }
        lastToastAt = now
        return true
    }

    public mutating func tuck() { isTucked = true }

    public mutating func start(key: String) -> Bool { startedKeys.insert(key).inserted }

    /// `tuckedJobs`: jobs tucked by the `tourtuck` role during this tour, kept for the end.
    public private(set) var tuckedJobs: [TourJob] = []
    /// `parkedCountThisTour`, reported as `cards_parked` at the end.
    public private(set) var parkedCountThisTour = 0

    public mutating func takeShownForTuck() -> [TourJob] {
        let jobs = shown
        shown = []
        if !jobs.isEmpty { isTucked = true }
        return jobs
    }

    public mutating func tuckedByRole(_ jobs: [TourJob]) -> [TourJob] {
        tuckedJobs += jobs
        return jobs.filter { !startedKeys.contains($0.key) }
    }

    /// `tuckedJobs` empties, the started and parked sets clear.
    public mutating func tuckedAtTourEnd(_ jobs: [TourJob]) -> [TourJob] {
        let combined = tuckedJobs + jobs
        tuckedJobs = []
        let keep = combined.filter { !startedKeys.contains($0.key) && !parkedKeys.contains($0.key) }
        startedKeys = []
        parkedKeys = []
        return keep
    }

    /// Returns the newly parked ones.
    public mutating func park(_ jobs: [TourJob]) -> [TourJob] {
        var parked: [TourJob] = []
        for job in jobs where parkedKeys.insert(job.key).inserted {
            parked.append(job)
            parkedCountThisTour += 1
        }
        return parked
    }

    /// After the end's park: the parked set clears again, and the count is returned and reset.
    public mutating func finishTourEndPark() -> Int {
        parkedKeys = []
        defer { parkedCountThisTour = 0 }
        return parkedCountThisTour
    }

    /// The morning brief's end: unstarted cards stay up and after 125 s move to suggestions. The tour's own end tucks
    /// instead (`tuckedAtTourEnd`).
    public mutating func parkUnstarted() -> [TourJob] {
        let unstarted = shown.filter { !startedKeys.contains($0.key) }
        parkedKeys.formUnion(unstarted.map(\.key))
        return unstarted
    }
}

/// Home reveal beats.
public struct RevealBeat: Equatable, Sendable {
    public var key: String
    public var fallback: String
    public var wait: Double
    public var opensNotch = false
    public var foldsNotch = false

    public init(key: String, fallback: String, wait: Double, opensNotch: Bool = false, foldsNotch: Bool = false) {
        self.key = key
        self.fallback = fallback
        self.wait = wait
        self.opensNotch = opensNotch
        self.foldsNotch = foldsNotch
    }

    public static func plan(starterNames: [String], extraCount: Int, helpiis: [(slug: String, name: String, revealLine: String?)]) -> [RevealBeat] {
        var intro: String
        if starterNames.isEmpty {
            intro = "Helpiis are AI agents with their own memory that get work done for you on your Mac."
        } else {
            let joined = starterNames.count > 1
                ? starterNames.dropLast().joined(separator: ", ") + " and " + starterNames.last!
                : starterNames[0]
            intro = "Arslan made \(joined), which everyone starts with. Every Helpii is an AI agent that works for you on your Mac and remembers on its own."
            if extraCount > 0 { intro += " And I made \(extraCount) more just for you." }
        }
        var beats = [
            RevealBeat(key: "opener", fallback: "Okay, look at this. My home is your Mac's notch. Here it is.", wait: 12, opensNotch: true),
            RevealBeat(key: "intro", fallback: intro, wait: 30),
        ]
        for helpii in helpiis {
            beats.append(RevealBeat(key: "helpii:\(helpii.slug)", fallback: [helpii.name + ".", helpii.revealLine].compactMap { $0 }.joined(separator: " "), wait: 12))
        }
        beats.append(RevealBeat(
            key: "ending",
            fallback: "Everything sits up here in your Mac's notch; hover over it whenever you like. From anywhere on your Mac, hold Control and Option and talk to me. Good luck!",
            wait: 45, foldsNotch: true
        ))
        return beats
    }

    public static let audioArrivalLimit = 60.0
    public static let audioPlayLimit = 30.0
    public static let endBubbleDuration = 25.0
    public static let endQuiet = 0.2
    public static let endPoll = 0.1
    /// Double Escape abort uses `onboardingRevealEscapeArmedAt`.
    public static let defaultAbortEscapeWindow = 2.0
}
