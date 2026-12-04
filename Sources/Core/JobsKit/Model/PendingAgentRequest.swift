import Foundation

/// Restored on launch.
public struct HelpiiPendingAgentRequest: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case computerUse, extraUsage }

    public var threadID: String
    public var kind: Kind
    public var requestText: String
    public var leaseID: String?
    public var leaseTurnID: String?
    public var helpiiSlug: String?
    public var jobID: String?
    public var title: String?
    public var prompt: String
    public var finalSummary: String?
    public var askedAt: Date

    public init(threadID: String, kind: Kind, requestText: String, leaseID: String? = nil, leaseTurnID: String? = nil, helpiiSlug: String? = nil, jobID: String? = nil, title: String? = nil, prompt: String, finalSummary: String? = nil, askedAt: Date) {
        self.threadID = threadID
        self.kind = kind
        self.requestText = requestText
        self.leaseID = leaseID
        self.leaseTurnID = leaseTurnID
        self.helpiiSlug = helpiiSlug
        self.jobID = jobID
        self.title = title
        self.prompt = prompt
        self.finalSummary = finalSummary
        self.askedAt = askedAt
    }
}

public struct PendingRequestStore: Sendable {
    public let documents: JobDocumentStore

    public init(documents: JobDocumentStore) {
        self.documents = documents
    }

    public func load() -> [HelpiiPendingAgentRequest] {
        guard let data = documents.data(forKey: JobKeys.pendingRequests) else { return [] }
        return (try? JobJSON.decoder().decode([HelpiiPendingAgentRequest].self, from: data)) ?? []
    }

    public func save(_ requests: [HelpiiPendingAgentRequest]) throws {
        try documents.set(try JobJSON.encoder().encode(requests), forKey: JobKeys.pendingRequests)
    }
}

public struct HelpiiRestartInterruptedTurn: Codable, Equatable, Sendable {
    public var slug: String
    public var threadID: String?
    public var startedAt: Date
    public var interruptedAt: Date?
    public var isInChat: Bool?

    public init(slug: String, threadID: String? = nil, startedAt: Date, interruptedAt: Date? = nil, isInChat: Bool? = nil) {
        self.slug = slug
        self.threadID = threadID
        self.startedAt = startedAt
        self.interruptedAt = interruptedAt
        self.isInChat = isInChat
    }
}
