import Foundation

/// Per-job fields with no place in `HelpiiJob`, kept beside it for the app's own features (agents, skill research,
/// suggestion sweeps, queued follow-ups).
public struct JobLocalExtras: Codable, Equatable, Sendable {
    public var agentID: UUID?
    public var conversationID: UUID?
    public var skillResearchTopic: String?
    public var skillDraftID: UUID?
    public var suggestionSweepID: UUID?
    public var suggestionReadToolNames: [String]?
    public var suggestionReadStartIndex: Int?
    public var suggestionSweepSavedAt: Date?
    public var suggestionSourceNamespaces: [String: String]?
    public var queuedFollowUps: [String]?

    public init() {}
}

public struct JobExtrasStore: Sendable {
    public static let key = "heyhelpii.jobExtras.v1"
    public let documents: JobDocumentStore

    public init(documents: JobDocumentStore) {
        self.documents = documents
    }

    public func load() -> [String: JobLocalExtras] {
        guard let data = documents.data(forKey: Self.key) else { return [:] }
        return (try? JobJSON.decoder().decode([String: JobLocalExtras].self, from: data)) ?? [:]
    }

    public func save(_ extras: [String: JobLocalExtras]) throws {
        try documents.set(try JobJSON.encoder().encode(extras), forKey: Self.key)
    }
}
