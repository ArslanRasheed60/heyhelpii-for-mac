import Foundation

public struct SkillFileStore: Sendable {
    public static let powerUpSkillsDirectoryName = "power-up-skills"
    public static let skillFileName = "SKILL.md"
    public static let emptyFolderName = "skill"

    public let directory: URL

    public init(rootDirectory: URL) {
        directory = rootDirectory.appendingPathComponent(Self.powerUpSkillsDirectoryName, isDirectory: true)
    }

    /// `/` and `:` become dashes, leading dots go, and an empty result becomes `skill`.
    public static func folderName(for skillID: String) -> String {
        let replaced = skillID.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let trimmed = replaced.drop { $0 == "." }
        return trimmed.isEmpty ? emptyFolderName : String(trimmed)
    }

    /// Quoted, one line: backslash and quote escaped, newlines become spaces.
    public static func singleLine(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped.components(separatedBy: .newlines).joined(separator: " ") + "\""
    }

    public static func fileText(skill: PowerUp, content: String) -> String {
        "---\nname: \(singleLine(skill.displayName))\ndescription: \(singleLine(skill.catalogDescription))\n---\n\n\(content)"
    }

    /// Writes the active set and removes every other folder here. Returns each written skill's file. A skill with no text gets none.
    @discardableResult
    public func synchronize(active skills: [PowerUp]) -> [String: URL] {
        let manager = FileManager.default
        var files: [String: URL] = [:]
        var kept: Set<String> = []
        for skill in skills {
            let content = skill.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            let folderName = Self.folderName(for: skill.id)
            let folder = directory.appendingPathComponent(folderName, isDirectory: true)
            let file = folder.appendingPathComponent(Self.skillFileName)
            do {
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                try Self.fileText(skill: skill, content: content).write(to: file, atomically: true, encoding: .utf8)
                files[skill.id] = file
                kept.insert(folderName)
            } catch {
                continue
            }
        }
        if let existing = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for item in existing where !kept.contains(item.lastPathComponent) {
                try? manager.removeItem(at: item)
            }
        }
        return files
    }

    /// Where a skill's file would be, whether or not it exists now.
    public func fileURL(for skillID: String) -> URL {
        directory.appendingPathComponent(Self.folderName(for: skillID), isDirectory: true).appendingPathComponent(Self.skillFileName)
    }
}
