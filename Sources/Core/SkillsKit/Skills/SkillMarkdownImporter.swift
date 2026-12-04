import Foundation

public enum SkillMarkdownImporter {
    public enum ImportError: LocalizedError, Equatable, Sendable {
        case notMarkdown, unreadable, empty

        public var errorDescription: String? {
            switch self {
            case .notMarkdown: return SkillCopy.importNotMarkdown
            case .unreadable: return SkillCopy.importUnreadable
            case .empty: return SkillCopy.importEmpty
            }
        }
    }

    private static let slugCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")

    /// Lowercase; anything outside the slug alphabet becomes a dash; runs and ends collapse.
    public static func slug(_ text: String) -> String {
        let scalars = text.lowercased().unicodeScalars.map { slugCharacters.contains($0) ? Character($0) : "-" }
        return String(scalars).split(separator: "-").joined(separator: "-")
    }

    /// `my-cool-skill` to `My Cool Skill`, for files with no `name`.
    public static func prettyName(fromSlug slug: String) -> String {
        slug.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// `---` fenced `key: value` lines. Keys lowercase, last wins, empty keys or values skipped. Without a closing fence the whole
    /// text is the body.
    public static func splitFrontmatter(_ text: String) -> (fields: [String: String], body: String) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---",
            let closing = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return ([:], normalized) }

        var fields: [String: String] = [:]
        for line in lines[1..<closing] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !value.isEmpty { fields[key] = value }
        }
        return (fields, lines[(closing + 1)...].joined(separator: "\n"))
    }

    private static func flag(_ value: String?) -> Bool {
        guard let value = value?.lowercased() else { return false }
        return value == "true" || value == "yes" || value == "1"
    }

    private static func trimmedField(_ fields: [String: String], _ key: String) -> String? {
        guard let value = fields[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        return value
    }

    /// The skill in a file, or nil when neither its `name` nor its file name gives a usable slug.
    public static func parse(text: String, fileURL: URL, origin: PowerUp.Origin = .imported) -> PowerUp? {
        let (fields, body) = splitFrontmatter(text)
        let baseSlug = slug(fileURL.deletingPathExtension().lastPathComponent)
        let displayName = fields["name"] ?? prettyName(fromSlug: baseSlug)
        let id = slug(fields["name"] ?? baseSlug)
        guard !id.isEmpty else { return nil }
        let tags = (fields["tags"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return PowerUp(
            id: id,
            displayName: displayName,
            creator: fields["author"] ?? displayName,
            blurb: fields["blurb"] ?? fields["description"] ?? "",
            tags: Array(tags.prefix(SkillLibraryConstants.maximumTags)),
            category: trimmedField(fields, "category") ?? SkillLibraryConstants.defaultCategory,
            isFeatured: flag(fields["featured"]),
            isVerified: flag(fields["verified"]),
            builtForAppName: trimmedField(fields, "built_for"),
            builtForProgramSlug: trimmedField(fields, "built_for_program"),
            avatarURL: fields["avatar"].flatMap(URL.init(string:)),
            logoURL: fields["logo"].flatMap(URL.init(string:)),
            content: body.trimmingCharacters(in: .whitespacesAndNewlines),
            origin: origin,
            fileURL: fileURL
        )
    }

    /// Checks a file before it is copied into the imported folder.
    public static func read(fileURL: URL, reader: (URL) throws -> Data = { try Data(contentsOf: $0) }) throws -> (text: String, skill: PowerUp) {
        guard fileURL.pathExtension.lowercased() == "md" else { throw ImportError.notMarkdown }
        guard let data = try? reader(fileURL), let text = String(data: data, encoding: .utf8),
            let skill = parse(text: text, fileURL: fileURL)
        else { throw ImportError.unreadable }
        guard !skill.content.isEmpty else { throw ImportError.empty }
        return (text, skill)
    }
}

/// Catalog flags (featured, verified) stay behind, and only web addresses go out for pictures, so no local path leaves
/// the Mac.
public enum SkillMarkdownExporter {
    public static func fileName(for skill: PowerUp) -> String {
        let base = SkillMarkdownImporter.slug(skill.displayName)
        return "\(base.isEmpty ? skill.id : base).md"
    }

    /// A skill still being written, or one with nothing in it, has nothing to export (the importer would refuse it).
    public static func canExport(_ skill: PowerUp) -> Bool {
        !skill.isCreating && !skill.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func markdown(for skill: PowerUp) -> String {
        var lines = ["---"]
        func add(_ key: String, _ value: String?) {
            guard let value = value.map(oneLine), !value.isEmpty else { return }
            lines.append("\(key): \(value)")
        }
        add("name", skill.displayName)
        add("author", skill.creator)
        add("blurb", skill.blurb)
        add("tags", skill.tags.map(oneLine).filter { !$0.isEmpty }.joined(separator: ", "))
        add("category", skill.category)
        add("built_for", skill.builtForAppName)
        add("built_for_program", skill.builtForProgramSlug)
        add("avatar", webAddress(skill.avatarURL))
        add("logo", webAddress(skill.logoURL))
        lines.append("---")
        return lines.joined(separator: "\n") + "\n\n" + skill.content.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func webAddress(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url.absoluteString
    }
}
