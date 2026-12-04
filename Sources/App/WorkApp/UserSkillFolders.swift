import Foundation

/// Each is listed as "- <name>: <description, 300 characters> (use the read tool on <file> before relying on it)"
/// in `<their_skills>`, the name and description from the file's `name:` and `description:` lines (the folder's name
/// when it has none). Jobs may read those files.
public enum UserSkillFolders {
    public static let roots = [".agents/skills", ".claude/skills"]

    /// The skill folders under the two roots, in order, sorted by name within each.
    public static func directories(home: URL = FileManager.default.homeDirectoryForCurrentUser, files: FileManager = .default) -> [URL] {
        roots.flatMap { root -> [URL] in
            let folder = home.appendingPathComponent(root, isDirectory: true)
            let entries = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            return entries
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .filter { files.fileExists(atPath: $0.appendingPathComponent("SKILL.md").path) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    /// `F_`: the `name:` and `description:` lines.
    static func nameAndDescription(folder: URL, text: String) -> (name: String, description: String) {
        func field(_ key: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: "^\(key):\\s*(.+)$", options: [.anchorsMatchLines]),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            let value = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        return (field("name") ?? folder.lastPathComponent, field("description") ?? "")
    }

    /// The `<their_skills>` block; nil with none.
    public static func block(_ folders: [URL]) -> String? {
        let lines = folders.compactMap { folder -> String? in
            let file = folder.appendingPathComponent("SKILL.md")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let (name, description) = nameAndDescription(folder: folder, text: text)
            return "- \(name): \(String(description.prefix(300))) (use the read tool on \(file.path) before relying on it)"
        }
        guard !lines.isEmpty else { return nil }
        return """
            <their_skills>
            Skills that belong to the user and live on this Mac (picked or written by them: their writing style, how they like work done). When the task falls within one of them (writing in their voice, their messages, their process), read it first and let it take precedence over your own habits:
            \(lines.joined(separator: "\n"))
            </their_skills>
            """
    }
}
