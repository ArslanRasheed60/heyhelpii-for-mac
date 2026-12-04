import Foundation

public enum ProactiveAgentSuggestionResolution: String, Codable, CaseIterable, Sendable {
    case approved
    case denied
    case expired
    case replaced
}

/// Invisible store fed back to the sweep.
public struct ProactiveAgentSuggestionHistoryEntry: Codable, Equatable, Sendable {
    public var title: String
    public var description: String?
    public var resolution: ProactiveAgentSuggestionResolution
    public var decidedAt: Date
    public var denyReason: String?
    public var wasViewed: Bool?

    public init(
        title: String,
        description: String?,
        resolution: ProactiveAgentSuggestionResolution,
        decidedAt: Date,
        denyReason: String? = nil,
        wasViewed: Bool? = nil
    ) {
        self.title = title
        self.description = description
        self.resolution = resolution
        self.decidedAt = decidedAt
        self.denyReason = denyReason
        self.wasViewed = wasViewed
    }
}

public struct RecentAgentSuggestion: Codable, Equatable, Sendable {
    public var title: String
    public var description: String
    public var status: String
    public var hoursAgo: Double
    public var denyReason: String?

    public init(title: String, description: String, status: String, hoursAgo: Double, denyReason: String?) {
        self.title = title
        self.description = description
        self.status = status
        self.hoursAgo = hoursAgo
        self.denyReason = denyReason
    }

    enum CodingKeys: String, CodingKey {
        case title, description, status
        case hoursAgo = "hours_ago"
        case denyReason = "deny_reason"
    }
}

/// Backing store for history. Pure value operations; persistence is separate so tests can drive them directly.
public enum ProactiveSuggestionHistory {
    /// Load filter: `decidedAt` strictly after `now - 2592000`.
    public static func withinWindow(
        _ entries: [ProactiveAgentSuggestionHistoryEntry],
        now: Date
    ) -> [ProactiveAgentSuggestionHistoryEntry] {
        let cutoff = now.addingTimeInterval(-ProactiveConstants.historyWindow)
        return entries.filter { $0.decidedAt > cutoff }
    }

    /// Insert at 0 and keep the first 80..
    public static func appending(
        _ entry: ProactiveAgentSuggestionHistoryEntry,
        to entries: [ProactiveAgentSuggestionHistoryEntry]
    ) -> [ProactiveAgentSuggestionHistoryEntry] {
        Array(([entry] + entries).prefix(ProactiveConstants.historyCapacity))
    }

    /// Expired and replaced record an entry only for a card the user saw. An unseen card leaves nothing.
    public static func entry(
        forUnactioned card: ProactiveSuggestedAgentCard,
        resolution: ProactiveAgentSuggestionResolution,
        now: Date
    ) -> ProactiveAgentSuggestionHistoryEntry? {
        guard card.viewedAt != nil else { return nil }
        return ProactiveAgentSuggestionHistoryEntry(
            title: card.title,
            description: card.description,
            resolution: resolution,
            decidedAt: now,
            denyReason: nil,
            wasViewed: true
        )
    }

    /// Approved and denied always record; `wasViewed` stays absent.
    public static func entry(
        title: String,
        description: String?,
        resolution: ProactiveAgentSuggestionResolution,
        reason: String?,
        now: Date
    ) -> ProactiveAgentSuggestionHistoryEntry {
        ProactiveAgentSuggestionHistoryEntry(
            title: title,
            description: description,
            resolution: resolution,
            decidedAt: now,
            denyReason: reason,
            wasViewed: nil
        )
    }

    /// The resolution raw value, except unactioned viewed entries become `viewed_no_action`.
    public static func modelStatus(_ entry: ProactiveAgentSuggestionHistoryEntry) -> String {
        switch entry.resolution {
        case .expired, .replaced:
            return entry.wasViewed == true ? "viewed_no_action" : entry.resolution.rawValue
        case .approved, .denied:
            return entry.resolution.rawValue
        }
    }

    /// Decided first 40, plus viewed-unactioned first 10, merged newest first.
    public static func recentForModel(
        _ entries: [ProactiveAgentSuggestionHistoryEntry],
        now: Date
    ) -> [RecentAgentSuggestion] {
        let inWindow = withinWindow(entries, now: now)
        let decided = inWindow
            .filter { $0.resolution == .approved || $0.resolution == .denied }
            .prefix(ProactiveConstants.recentDecidedLimit)
        let viewed = inWindow
            .filter { ($0.resolution == .expired || $0.resolution == .replaced) && $0.wasViewed == true }
            .prefix(ProactiveConstants.recentViewedLimit)
        return (Array(decided) + Array(viewed))
            .sorted { $0.decidedAt > $1.decidedAt }
            .map { entry in
                RecentAgentSuggestion(
                    title: entry.title,
                    description: entry.description ?? "",
                    status: modelStatus(entry),
                    hoursAgo: max(0, now.timeIntervalSince(entry.decidedAt) / 3600),
                    denyReason: entry.denyReason
                )
            }
    }
}

/// Persistent history at `helpii.proactiveAgents.recentSuggestions.v1`.
public final class ProactiveSuggestionHistoryStore {
    private let store: ProactiveKeyValueStore

    public init(store: ProactiveKeyValueStore) {
        self.store = store
    }

    public func load(now: Date) -> [ProactiveAgentSuggestionHistoryEntry] {
        let entries = store.decoded([ProactiveAgentSuggestionHistoryEntry].self, forKey: ProactiveKeys.recentSuggestions) ?? []
        return ProactiveSuggestionHistory.withinWindow(entries, now: now)
    }

    public func append(_ entry: ProactiveAgentSuggestionHistoryEntry, now: Date) {
        store.store(ProactiveSuggestionHistory.appending(entry, to: load(now: now)), forKey: ProactiveKeys.recentSuggestions)
    }

    public func removeAll() {
        store.removeObject(forKey: ProactiveKeys.recentSuggestions)
    }
}
