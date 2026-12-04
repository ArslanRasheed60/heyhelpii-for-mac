import Foundation
import JobsKit

public enum HelpiiStickyHeaderState: Int, CaseIterable, Sendable {
    case queued, working, needsYou, failed, stopped, new, done, idle, pinning, suggested
}

public enum HelpiiLiveNoteState: String, Sendable {
    case writing, needsYou, ready, done

    /// Status order is `HelpiiJobRailPhase`'s.
    public init(phase: HelpiiJobRailPhase, isSeen: Bool) {
        switch phase {
        case .queued, .working: self = .writing
        case .needsYou, .failed: self = .needsYou
        case .done: self = isSeen ? .done : .ready
        case .stopped: self = .done
        }
    }
}

public extension HelpiiStickyHeaderState {
    init(job: HelpiiJob, phase: HelpiiJobRailPhase, isPinning: Bool = false) {
        if isPinning { self = .pinning; return }
        if job.isOffered { self = .suggested; return }
        switch phase {
        case .queued: self = .queued
        case .working: self = .working
        case .needsYou: self = .needsYou
        case .failed: self = .failed
        case .stopped: self = .stopped
        case .done: self = job.isSeen ? .done : .new
        }
    }
}

public enum DeckSubject: Equatable, Sendable {
    case helpii(slug: String)
    case job(id: String, isOffered: Bool)

    public var windowKind: String {
        switch self {
        case .helpii: "helpii"
        case .job(_, let isOffered): isOffered ? "suggested" : "job"
        }
    }
}

public struct DeckItem: Identifiable, Equatable, Sendable {
    public var railID: String
    public var key: String
    public var subject: DeckSubject
    public var title: String
    public var state: HelpiiLiveNoteState
    public var isPinned: Bool

    public var id: String { key }

    public init(subject: DeckSubject, title: String, state: HelpiiLiveNoteState, isPinned: Bool) {
        self.subject = subject
        self.title = title
        self.state = state
        self.isPinned = isPinned
        switch subject {
        case .helpii(let slug):
            railID = "helpii:\(slug)"
            key = "helpii:\(slug)"
        case .job(let id, _):
            railID = "job-slot:\(id)"
            key = "job:\(id)"
        }
    }
}

/// `HelpiiEdgeDockRecency`: active beats inactive, then newer beats older.
public struct DockRecency: Comparable, Sendable {
    public var isActive: Bool
    public var date: Date

    public init(isActive: Bool, date: Date) {
        self.isActive = isActive
        self.date = date
    }

    public static func < (a: DockRecency, b: DockRecency) -> Bool {
        if a.isActive != b.isActive { return !a.isActive }
        return a.date < b.date
    }

    /// Task start, else task creation, else thread history date, else distant past.
    public static func helpii(isActive: Bool, taskStartedAt: Date?, taskCreatedAt: Date?, threadDate: Date?) -> DockRecency {
        DockRecency(isActive: isActive, date: taskStartedAt ?? taskCreatedAt ?? threadDate ?? .distantPast)
    }

    /// `lastActive` and running-means-active are this package's reading.
    public static func job(_ job: HelpiiJob, phase: HelpiiJobRailPhase) -> DockRecency {
        DockRecency(isActive: phase == .queued || phase == .working, date: job.lastActive)
    }
}

/// `HelpiiEdgeShelfRailEntry.entries` and deck order.
public enum DockOrder {
    /// At most 30 Helpiis on the dock.
    public static let helpiiLimit = 30

    public struct Agent: Equatable, Sendable {
        public var slug: String
        public var title: String
        public var state: HelpiiLiveNoteState
        public var recency: DockRecency
        public init(slug: String, title: String, state: HelpiiLiveNoteState, recency: DockRecency) {
            self.slug = slug
            self.title = title
            self.state = state
            self.recency = recency
        }
    }

    public struct Job: Equatable, Sendable {
        public var id: String
        public var title: String
        public var state: HelpiiLiveNoteState
        public var isOffered: Bool
        public var recency: DockRecency
        public init(id: String, title: String, state: HelpiiLiveNoteState, isOffered: Bool, recency: DockRecency) {
            self.id = id
            self.title = title
            self.state = state
            self.isOffered = isOffered
            self.recency = recency
        }
    }

    /// Descending list.
    public static func entries(agents: [Agent], jobs: [Job], pinned: Set<String>, transitions: PinTransitions = .init()) -> [DeckItem] {
        let slotJobs: [String: String] = transitions.originJobIDBySlug.filter { transitions.pinningJobIDs.contains($0.value) }
        let hiddenJobs = Set(slotJobs.values).intersection(jobs.map(\.id))
        var ranked: [(recency: DockRecency, item: DeckItem)] = []
        for agent in agents {
            var recency = agent.recency
            if let origin = slotJobs[agent.slug], let job = jobs.first(where: { $0.id == origin }) { recency = job.recency }
            ranked.append((recency, DeckItem(subject: .helpii(slug: agent.slug), title: agent.title, state: agent.state, isPinned: pinned.contains(agent.slug))))
        }
        for job in jobs where !hiddenJobs.contains(job.id) {
            ranked.append((job.recency, DeckItem(subject: .job(id: job.id, isOffered: job.isOffered), title: job.title, state: job.state, isPinned: false)))
        }
        return ranked.enumerated()
            .sorted { $0.element.recency != $1.element.recency ? $0.element.recency > $1.element.recency : $0.offset < $1.offset }
            .map(\.element.item)
    }

    /// The list reversed, so the last index is the most active or recent.
    public static func deck(_ entries: [DeckItem]) -> [DeckItem] { entries.reversed() }

    /// `visibleJobs` already drops dismissed jobs.
    public static func dockJobs(visibleJobs: [HelpiiJob], offeredCardIDs: Set<UUID>) -> [HelpiiJob] {
        visibleJobs.filter { job in
            guard job.isOffered, let card = job.suggestionCardID else { return true }
            return offeredCardIDs.contains(card)
        }
    }
}

public enum DockMembership {
    public struct Task: Equatable, Sendable {
        public var slug: String
        public var isDemo: Bool
        public var isFinished: Bool
        public var startedAt: Date?
        public var createdAt: Date
        public init(slug: String, isDemo: Bool = false, isFinished: Bool, startedAt: Date? = nil, createdAt: Date) {
            self.slug = slug
            self.isDemo = isDemo
            self.isFinished = isFinished
            self.startedAt = startedAt
            self.createdAt = createdAt
        }
    }

    public struct Input: Equatable, Sendable {
        public var isEligible = true
        public var pinned: [String] = []
        public var roster: Set<String> = []
        public var tasks: [Task] = []
        public var recent: [String] = []
        public var docked: [String] = []
        public var recentlyUnpinned: [String] = []
        public var closedFromDockAt: [String: Date] = [:]
        public init() {}
    }

    public struct Output: Equatable, Sendable {
        public var slugs: [String] = []
        /// To record into the persisted docked list.
        public var newlyDocked: [String] = []
    }

    public static func resolve(_ input: Input) -> Output {
        var output = Output()
        guard input.isEligible else { return output }
        var seen = Set<String>()
        func add(_ slug: String) -> Bool {
            guard input.roster.contains(slug), seen.insert(slug).inserted else { return false }
            output.slugs.append(slug)
            return true
        }
        let docked = Set(input.docked)
        for slug in input.pinned where add(slug) && !docked.contains(slug) { output.newlyDocked.append(slug) }
        for task in input.tasks where !task.isDemo {
            let activity = task.startedAt ?? task.createdAt
            let wasClosed = input.closedFromDockAt[task.slug]
            guard !task.isFinished || wasClosed.map({ activity > $0 }) ?? true else { continue }
            if add(task.slug), !docked.contains(task.slug) { output.newlyDocked.append(task.slug) }
        }
        for slug in input.recent where input.closedFromDockAt[slug] == nil && add(slug) && !docked.contains(slug) {
            output.newlyDocked.append(slug)
        }
        for slug in input.docked { _ = add(slug) }
        for slug in input.recentlyUnpinned where input.closedFromDockAt[slug] == nil { _ = add(slug) }
        return output
    }
}

public struct PinTransitions: Equatable, Sendable {
    public var pinningJobIDs: Set<String>
    public var originJobIDBySlug: [String: String]
    public var recentlyUnpinnedSlugs: [String]
    public init(pinningJobIDs: Set<String> = [], originJobIDBySlug: [String: String] = [:], recentlyUnpinnedSlugs: [String] = []) {
        self.pinningJobIDs = pinningJobIDs
        self.originJobIDBySlug = originJobIDBySlug
        self.recentlyUnpinnedSlugs = recentlyUnpinnedSlugs
    }
}

/// String-array store, `UserDefaults.standard` in the app.
public protocol EdgeDeckDefaults: AnyObject {
    func stringArray(forKey key: String) -> [String]?
    func set(_ value: Any?, forKey key: String)
    func bool(forKey key: String) -> Bool
}

extension UserDefaults: EdgeDeckDefaults {}

/// `HelpiiStarterAgentPins`: its own list of pinned starter Helpiis.
@MainActor
public final class HelpiiStarterAgentPins {
    public static let pinnedKey = "helpii.starterAgents.pinnedSlugs.v1"

    public private(set) var pinned: [String]
    private let defaults: any EdgeDeckDefaults

    public init(defaults: any EdgeDeckDefaults = UserDefaults.standard) {
        self.defaults = defaults
        pinned = defaults.stringArray(forKey: Self.pinnedKey) ?? []
    }

    public func isPinned(_ slug: String) -> Bool { pinned.contains(slug) }

    public func setPinned(_ isPinned: Bool, slug: String) {
        pinned.removeAll { $0 == slug }
        if isPinned { pinned.append(slug) }
        defaults.set(pinned, forKey: Self.pinnedKey)
    }

    public func clear() {
        pinned = []
        defaults.set(nil, forKey: Self.pinnedKey)
    }
}

@MainActor
public final class HelpiiEdgeShelfPins: ObservableObject {
    public static let pinnedKey = "helpii.helpiiApps.pinnedSlugs.v1"
    public static let dockedKey = "helpii.helpiiApps.dockedUnpinnedSlugs.v1"
    public static let chimeVolume: Float = 0.22

    @Published public private(set) var pinned: [String]
    @Published public private(set) var docked: [String]
    @Published public var transitions = PinTransitions()
    /// The starter cast's own pin list, kept in step with this one.
    public let starterPins: HelpiiStarterAgentPins

    private let defaults: any EdgeDeckDefaults
    private let sound: (any EdgeDeckSoundPlaying)?

    public init(defaults: any EdgeDeckDefaults = UserDefaults.standard, sound: (any EdgeDeckSoundPlaying)? = nil) {
        self.defaults = defaults
        self.sound = sound
        pinned = defaults.stringArray(forKey: Self.pinnedKey) ?? []
        docked = defaults.stringArray(forKey: Self.dockedKey) ?? []
        starterPins = HelpiiStarterAgentPins(defaults: defaults)
    }

    public func isPinned(_ slug: String) -> Bool { pinned.contains(slug) }

    /// The pin chime (skillUp) or the unpin one (skillDown), at 0.22.
    public func playPinChime(pinned: Bool) {
        sound?.playChime(pinned ? .skillUp : .skillDown, volume: Self.chimeVolume)
    }

    public func togglePin(_ slug: String, playsSound: Bool = true, isDockOpen: Bool) {
        if let index = pinned.firstIndex(of: slug) {
            if playsSound { sound?.playChime(.skillDown, volume: Self.chimeVolume) }
            pinned.remove(at: index)
            addToDocked(slug)
            if isDockOpen, !transitions.recentlyUnpinnedSlugs.contains(slug) {
                transitions.recentlyUnpinnedSlugs.append(slug)
            }
        } else {
            if playsSound { sound?.playChime(.skillUp, volume: Self.chimeVolume) }
            transitions.recentlyUnpinnedSlugs.removeAll { $0 == slug }
            pinned.append(slug)
        }
        persist()
        if HelpiiRosterRules.starterCast.contains(where: { $0.slug == slug }) { starterPins.setPinned(pinned.contains(slug), slug: slug) }
    }

    public func addToDocked(_ slug: String) {
        guard !docked.contains(slug) else { return }
        docked.append(slug)
        persist()
    }

    public func removeFromDocked(_ slug: String) {
        docked.removeAll { $0 == slug }
        transitions.recentlyUnpinnedSlugs.removeAll { $0 == slug }
        persist()
    }

    public func dockDidClose() {
        transitions.recentlyUnpinnedSlugs = []
    }

    private func persist() {
        defaults.set(pinned, forKey: Self.pinnedKey)
        defaults.set(docked, forKey: Self.dockedKey)
    }
}
