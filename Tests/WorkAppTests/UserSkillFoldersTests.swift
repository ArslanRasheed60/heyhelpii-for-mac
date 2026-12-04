import Foundation
import Testing
@testable import WorkApp

@Suite(.serialized) @MainActor
struct UserSkillFoldersTests {
    @Test func theirSkillsAreListedAndReadable() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("their-skills-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let voice = home.appendingPathComponent(".claude/skills/my-voice", isDirectory: true)
        let plain = home.appendingPathComponent(".agents/skills/release-notes", isDirectory: true)
        try FileManager.default.createDirectory(at: voice, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        try "---\nname: My voice\ndescription: How I write emails.\n---\nBe brief.".write(to: voice.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "Steps for release notes.".write(to: plain.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude/skills/empty", isDirectory: true), withIntermediateDirectories: true)
        let folders = UserSkillFolders.directories(home: home)
        #expect(folders.map(\.lastPathComponent) == ["release-notes", "my-voice"])
        let block = try #require(UserSkillFolders.block(folders))
        #expect(block.hasPrefix("<their_skills>\nSkills that belong to the user and live on this Mac"))
        // The temporary folder may read back as /private/var; the tail is what matters.
        #expect(block.contains("- release-notes:  (use the read tool on ") && block.contains("/.agents/skills/release-notes/SKILL.md before relying on it)"))
        #expect(block.contains("- My voice: How I write emails. (use the read tool on ") && block.contains("/.claude/skills/my-voice/SKILL.md before relying on it)"))
        h.work.userHomeOverride = home
        #expect(h.work.jobReadOnlyRoots.contains(home.appendingPathComponent(".claude/skills", isDirectory: true)))
        #expect(UserSkillFolders.block([]) == nil)
    }
}
