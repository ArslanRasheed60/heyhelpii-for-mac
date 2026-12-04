import Foundation

public enum SkillError: LocalizedError, Equatable, Sendable {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        }
    }
}

/// A reviewable skill document on this Mac: what research and portable import/export work with. The library shows it through
/// `PowerUp(local:)`.
public struct LocalSkill: Identifiable, Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case draft, ready
    }

    public var sourceJobID: UUID?
    public var researchSources: [ResearchSource]?
    public var id: UUID
    public var name: String
    public var summary: String
    public var instructions: String
    public var status: Status
    public var isEnabled: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), name: String, summary: String, instructions: String, status: Status = .draft, isEnabled: Bool = true,
        createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.instructions = instructions
        self.status = status
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public func validated() throws -> Self {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.name.isEmpty, copy.name.count <= 100 else {
            throw SkillError.invalid("Give the skill a name of 1–100 characters.")
        }
        guard !copy.summary.isEmpty, copy.summary.count <= 1000 else {
            throw SkillError.invalid("Give the skill a description of 1–1000 characters.")
        }
        guard !copy.instructions.isEmpty, copy.instructions.utf8.count <= 120_000 else {
            throw SkillError.invalid("Skill instructions must contain text and fit within 120 KB.")
        }
        if let sources = copy.researchSources {
            guard sources.count <= 20 else { throw SkillError.invalid("Keep at most 20 skill source references.") }
            var seen: Set<String> = []
            copy.researchSources = []
            for source in sources {
                guard source.url.utf8.count <= 8192, !source.url.contains(where: { $0.isWhitespace }), let url = URL(string: source.url),
                    ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil, url.user == nil, url.password == nil,
                    source.title.count <= 500
                else {
                    throw SkillError.invalid("Skill source references need valid public HTTP(S) URLs and short titles.")
                }
                if seen.insert(source.url).inserted { copy.researchSources?.append(source) }
            }
        }
        return copy
    }
}

/// Portable instruction documents only. Importing never executes code, fetches remote resources, changes attachments or inherits
/// another machine's status.
public enum SkillDocument {
    private struct Envelope: Codable {
        var format = "heyhelpii-skill"
        var version = 1
        var skill: LocalSkill
    }

    public static func exportJSON(_ skill: LocalSkill) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(Envelope(skill: skill.validated()))
    }

    public static func exportMarkdown(_ skill: LocalSkill) throws -> String {
        let skill = try skill.validated()
        func quote(_ value: String) throws -> String {
            String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        }
        let body = instructionsWithSources(skill)
        guard body.utf8.count <= 120_000 else {
            throw SkillError.invalid("Including source references exceeds the Markdown instruction limit. Shorten the skill or export JSON.")
        }
        return try "---\nname: \(quote(skill.name))\ndescription: \(quote(skill.summary))\n---\n\n\(body)\n"
    }

    /// The instruction text with its references appended, as Markdown export and the library show it.
    public static func instructionsWithSources(_ skill: LocalSkill) -> String {
        guard let sources = skill.researchSources, !sources.isEmpty else { return skill.instructions }
        let list = sources.map { "- " + $0.title.replacingOccurrences(of: "\n", with: " ") + ": " + $0.url }.joined(separator: "\n")
        return skill.instructions + "\n\n## Source references\n" + list
    }

    public static func importData(_ data: Data, filename: String) throws -> LocalSkill {
        guard data.count <= 1_000_000 else { throw SkillError.invalid("The skill document exceeds 1 MB.") }
        if filename.lowercased().hasSuffix(".json") {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let envelope = try decoder.decode(Envelope.self, from: data)
            guard envelope.format == "heyhelpii-skill", envelope.version == 1 else {
                throw SkillError.invalid("Unsupported skill document format or version.")
            }
            var imported = LocalSkill(name: envelope.skill.name, summary: envelope.skill.summary, instructions: envelope.skill.instructions)
            imported.researchSources = envelope.skill.researchSources
            return try imported.validated()
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SkillError.invalid("Choose a UTF-8 Markdown or HeyHelpii skill JSON document.")
        }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n"),
            let end = normalized.range(of: "\n---\n", range: normalized.index(normalized.startIndex, offsetBy: 4)..<normalized.endIndex)
        else {
            throw SkillError.invalid("Markdown skills need name and description in a --- frontmatter block.")
        }
        let header = normalized[normalized.index(normalized.startIndex, offsetBy: 4)..<end.lowerBound]
        var fields: [String: String] = [:]
        for line in header.split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard ["name", "description"].contains(key) else { continue }
            guard fields[key] == nil else { throw SkillError.invalid("Duplicate skill metadata: \(key).") }
            if value.hasPrefix("\"") {
                guard let decoded = try? JSONDecoder().decode(String.self, from: Data(value.utf8)) else {
                    throw SkillError.invalid("Invalid quoted skill metadata.")
                }
                value = decoded
            } else if value.hasPrefix("'"), value.hasSuffix("'"), value.count >= 2 {
                value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
            } else if ["|", ">", "|-", ">-", "|+", ">+"].contains(value) {
                throw SkillError.invalid("Use a single-line name and description in skill frontmatter.")
            }
            fields[key] = value
        }
        return try LocalSkill(name: fields["name"] ?? "", summary: fields["description"] ?? "", instructions: String(normalized[end.upperBound...])).validated()
    }
}
