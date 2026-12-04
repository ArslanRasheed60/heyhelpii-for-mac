import HelpiiModel
import Foundation

/// One line a person sees. The model's own history is `ConversationRecord.thread`.
public struct ConversationMessage: Codable, Equatable, Identifiable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user, assistant, tool, system
    }

    public struct Attachment: Codable, Equatable, Sendable {
        public var name: String
        public var path: String
        public var mimeType: String

        public init(name: String, path: String, mimeType: String) {
            self.name = name
            self.path = path
            self.mimeType = mimeType
        }
    }

    public var id: UUID
    public var role: Role
    public var text: String
    public var attachments: [Attachment]
    public var date: Date
    public var toolName: String?
    public var toolUseID: String?
    public var isError: Bool
    public var structuredContent: JSONValue?
    /// An assistant message's tool summary, `called a, b`.
    public var actionSummary: String? = nil
    /// A user message passed to a job or Helpii: "Sent to <name>" under it. Key `job:<id>` or `helpii:<slug>` when
    /// known.
    public var sentToAgentName: String? = nil
    public var sentToAgentKey: String? = nil

    public init(
        id: UUID = UUID(), role: Role, text: String, attachments: [Attachment] = [], date: Date = Date(), toolName: String? = nil,
        toolUseID: String? = nil, isError: Bool = false, structuredContent: JSONValue? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.attachments = attachments
        self.date = date
        self.toolName = toolName
        self.toolUseID = toolUseID
        self.isError = isError
        self.structuredContent = structuredContent
    }
}

/// A conversation. Job threads point at it by `threadKey`, which is `id.uuidString` (JobsKit: "Thread id").
public struct ConversationRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    /// `StoredRoster` slug, nil for the main Helpii.
    public var agentSlug: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var messages: [ConversationMessage]
    public var thread: ConversationThread

    public init(
        id: UUID = UUID(), title: String, agentSlug: String? = nil, createdAt: Date = Date(), updatedAt: Date = Date(),
        messages: [ConversationMessage] = [], thread: ConversationThread = ConversationThread()
    ) {
        self.id = id
        self.title = title
        self.agentSlug = agentSlug
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.thread = thread
    }

    public var threadKey: String { id.uuidString }
}

/// One JSON file per conversation, so saving a long chat never rewrites the others. No package owns conversations
/// (JobsKit keeps them "where they are"), so the spine does. All three features read; Work and Companion write.
public struct ConversationStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    private var indexFile: URL { directory.appendingPathComponent("index.json") }

    private struct Index: Codable {
        var selected: UUID?
    }

    private func file(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".json")
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public func exists(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: file(for: id).path)
    }

    public func load(_ id: UUID) throws -> ConversationRecord? {
        guard exists(id) else { return nil }
        return try Self.decoder().decode(ConversationRecord.self, from: Data(contentsOf: file(for: id)))
    }

    public func load(threadKey: String) throws -> ConversationRecord? {
        guard let id = UUID(uuidString: threadKey) else { return nil }
        return try load(id)
    }

    public func save(_ record: ConversationRecord) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encoder().encode(record).write(to: file(for: record.id), options: .atomic)
    }

    public func delete(_ id: UUID) throws {
        guard exists(id) else { return }
        try FileManager.default.removeItem(at: file(for: id))
    }

    /// Newest first. An unreadable file is left where it is and skipped, so one bad file does not hide the rest.
    public func all() -> [ConversationRecord] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = Self.decoder()
        return urls.filter { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
            .compactMap { try? decoder.decode(ConversationRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func selectedID() -> UUID? {
        guard let data = try? Data(contentsOf: indexFile) else { return nil }
        return (try? JSONDecoder().decode(Index.self, from: data))?.selected
    }

    public func setSelectedID(_ id: UUID?) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Index(selected: id)).write(to: indexFile, options: .atomic)
    }
}
