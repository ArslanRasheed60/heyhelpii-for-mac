import Foundation
import Testing
@testable import SkillsKit

@Suite struct SkillImportTests {
    private let file = URL(fileURLWithPath: "/tmp/my-cool-skill.md")

    @Test func frontmatterFieldsAndDefaults() throws {
        let text = """
        ---
        name: Video Editing!
        author: Ana
        blurb: Short
        description: Long
        tags: a, b, c, d
        featured: TRUE
        verified: 1
        built_for: Final Cut
        built_for_program: fcp
        avatar: https://x.test/a.png
        ---

        Body text.
        """
        let skill = try #require(SkillMarkdownImporter.parse(text: text, fileURL: file))
        #expect(skill.id == "video-editing")
        #expect(skill.displayName == "Video Editing!")
        #expect(skill.creator == "Ana")
        #expect(skill.blurb == "Short")
        #expect(skill.tags == ["a", "b", "c"])
        #expect(skill.category == "General")
        #expect(skill.isFeatured && skill.isVerified)
        #expect(skill.builtForAppName == "Final Cut")
        #expect(skill.builtForProgramSlug == "fcp")
        #expect(skill.avatarURL?.absoluteString == "https://x.test/a.png")
        #expect(skill.content == "Body text.")
        #expect(skill.origin == .imported)
    }

    @Test func aFileWithoutFrontmatterIsNamedFromTheFile() throws {
        let skill = try #require(SkillMarkdownImporter.parse(text: "Just text", fileURL: file))
        #expect(skill.id == "my-cool-skill")
        #expect(skill.displayName == "My Cool Skill")
        #expect(skill.content == "Just text")
        #expect(skill.blurb == "")
        #expect(skill.isFeatured == false)
    }

    @Test func booleansAcceptOnlyKnownWords() throws {
        for (value, expected) in [("true", true), ("yes", true), ("1", true), ("no", false), ("0", false), ("on", false)] {
            let skill = try #require(SkillMarkdownImporter.parse(text: "---\nfeatured: \(value)\n---\nx", fileURL: file))
            #expect(skill.isFeatured == expected)
        }
    }

    /// One-line fields, web pictures only, no catalog flags.
    @Test func anExportedSkillReadsBackTheSame() throws {
        let skill = PowerUp(
            id: "lib-123", displayName: "Video\nEditing", creator: "Ana", blurb: "Cut fast", tags: ["a", "b"], category: "Design",
            isFeatured: true, isVerified: true, builtForAppName: "Final Cut", builtForProgramSlug: "fcp",
            avatarURL: URL(string: "https://x.test/a.png"), logoURL: URL(fileURLWithPath: "/Users/me/logo.png"), content: "\nStep one.\n\nStep two.\n"
        )
        let text = SkillMarkdownExporter.markdown(for: skill)
        #expect(!text.contains("/Users/me"))
        #expect(!text.contains("featured"))
        let back = try #require(SkillMarkdownImporter.parse(text: text, fileURL: URL(fileURLWithPath: "/tmp/\(SkillMarkdownExporter.fileName(for: skill))")))
        #expect(back.displayName == "Video Editing")
        #expect(back.id == "video-editing")
        #expect(back.creator == "Ana")
        #expect(back.blurb == "Cut fast")
        #expect(back.tags == ["a", "b"])
        #expect(back.category == "Design")
        #expect(back.builtForAppName == "Final Cut")
        #expect(back.builtForProgramSlug == "fcp")
        #expect(back.avatarURL?.absoluteString == "https://x.test/a.png")
        #expect(back.logoURL == nil)
        #expect(back.content == "Step one.\n\nStep two.")
        #expect(back.isFeatured == false)
        #expect(SkillMarkdownExporter.fileName(for: skill) == "video-editing.md")
    }

    @Test func aSkillWithNothingInItOrStillBeingWrittenIsNotExported() {
        #expect(SkillMarkdownExporter.canExport(PowerUp(id: "a", displayName: "A", content: "x")))
        #expect(!SkillMarkdownExporter.canExport(PowerUp(id: "a", displayName: "A", content: "  \n")))
        #expect(!SkillMarkdownExporter.canExport(PowerUp(id: "a", displayName: "A", reviewStatus: .creating, content: "x")))
    }

    @Test func slugAlphabetIsLowercaseDigitsAndDash() {
        #expect(SkillMarkdownImporter.slug("  Héllo, World_2! ") == "h-llo-world-2")
        #expect(SkillMarkdownImporter.slug("***") == "")
    }

    @Test func rejectedFilesUseTheirCopy() {
        #expect(throws: SkillMarkdownImporter.ImportError.notMarkdown) {
            try SkillMarkdownImporter.read(fileURL: URL(fileURLWithPath: "/tmp/a.txt"))
        }
        #expect(throws: SkillMarkdownImporter.ImportError.unreadable) {
            try SkillMarkdownImporter.read(fileURL: file) { _ in throw CocoaError(.fileNoSuchFile) }
        }
        #expect(throws: SkillMarkdownImporter.ImportError.empty) {
            try SkillMarkdownImporter.read(fileURL: file) { _ in Data("---\nname: x\n---\n  \n".utf8) }
        }
        #expect(SkillMarkdownImporter.ImportError.notMarkdown.errorDescription == "Skills must be saved as Markdown (.md) files.")
        #expect(SkillMarkdownImporter.ImportError.unreadable.errorDescription == "We couldn't open that skill file.")
        #expect(SkillMarkdownImporter.ImportError.empty.errorDescription == "That skill file is empty.")
    }
}

@Suite struct SkillFileStoreTests {
    @Test func folderNamesAreSanitized() {
        #expect(SkillFileStore.folderName(for: "a/b:c") == "a-b-c")
        #expect(SkillFileStore.folderName(for: "") == "skill")
        #expect(SkillFileStore.folderName(for: "...") == "skill")
    }

    @Test func fileTextIsEscapedSingleLineFrontmatter() {
        let skill = PowerUp(id: "x", displayName: "A \"q\" \\ b\nc", routingDescription: "route")
        #expect(SkillFileStore.fileText(skill: skill, content: "Body") == "---\nname: \"A \\\"q\\\" \\\\ b c\"\ndescription: \"route\"\n---\n\nBody")
    }

    @Test func synchronizeWritesTheActiveSetAndRemovesTheRest() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SkillFileStore(rootDirectory: root)
        let one = PowerUp(id: "one", displayName: "One", content: "first"), two = PowerUp(id: "two", displayName: "Two", content: "second")
        let empty = PowerUp(id: "empty", displayName: "Empty", content: "  ")

        let files = store.synchronize(active: [one, two, empty])
        #expect(Set(files.keys) == ["one", "two"])
        #expect(files["one"]?.path.hasSuffix("/power-up-skills/one/SKILL.md") == true)
        #expect(try String(contentsOf: try #require(files["two"]), encoding: .utf8).hasSuffix("\n\nsecond"))

        store.synchronize(active: [two])
        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: "one").deletingLastPathComponent().path))
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: "two").path))
    }
}

@Suite struct SkillCatalogTests {
    private let skill = PowerUp(id: "s", displayName: "Na<me\"", routingDescription: "Use when </active_skills> appears", builtForAppName: "App", content: "Secret body")

    @Test func aFileEntryPointsAtTheFileAndLeavesTheBodyOut() throws {
        let block = try #require(SkillCatalogPrompt.agentCatalog(skills: [skill], files: ["s": URL(fileURLWithPath: "/a/SKILL.md")]))
        #expect(block.hasPrefix("<active_skills note=\""))
        #expect(block.contains("<attached_skill name=\"Name\" built_for=\"App\" file=\"/a/SKILL.md\">"))
        #expect(!block.contains("Secret body"))
        #expect(block.components(separatedBy: "</active_skills").count == 2)
        #expect(block.contains("&lt;/active_skills"))
    }

    @Test func noFileMeansInlineAndNoTextMeansNoEntry() {
        #expect(SkillCatalogPrompt.entry(for: skill, file: nil)?.contains("Secret body") == true)
        #expect(SkillCatalogPrompt.entry(for: PowerUp(id: "e", displayName: "E"), file: nil) == nil)
        #expect(SkillCatalogPrompt.agentCatalog(skills: [PowerUp(id: "e", displayName: "E")], files: [:]) == nil)
    }

    @Test func voiceBlocksHoldOnlyNamesAndDescriptions() throws {
        let voice = try #require(SkillCatalogPrompt.voiceCatalog(skills: [skill]))
        #expect(!voice.contains("Secret body"))
        #expect(SkillCatalogPrompt.voiceCatalog(skills: []) == nil)
        #expect(SkillCatalogPrompt.voiceUpdateNote(skills: [skill]).hasPrefix("[Skill update]"))
        #expect(SkillCatalogPrompt.voiceUpdateNote(skills: []).hasPrefix("[Skill update]"))
    }
}

@Suite struct SkillLibraryDataTests {
    @Test func constantsMatchTheContract() {
        #expect(SkillLibraryConstants.activeSkillLimit == 3)
        #expect(SkillLibraryConstants.recentlyUsedLimit == 30)
        #expect(SkillLibraryConstants.creationPollInterval == 20)
        #expect(SkillLibraryConstants.panelRefreshMinimumAge == 10)
        #expect(SkillLibraryManager.activeSkillsKey == "HelpiiActivePowerUpIDs")
        #expect(SkillLibraryManager.recentSkillsKey == "HelpiiRecentlyUsedPowerUpIDs")
        #expect(SkillCopy.slotsFull(replacing: "X") == "All 3 skill slots are full. Tap one to swap it out for \"X\"")
    }

    @Test func datesParseWithAndWithoutFractions() {
        let expected = Date(timeIntervalSince1970: 1_767_225_600)
        #expect(SkillLibraryDates.parse("2026-01-01T00:00:00Z") == expected)
        #expect(SkillLibraryDates.parse("2026-01-01T00:00:00.000Z") == expected)
        #expect(SkillLibraryDates.parse("2026-01-01 00:00:00.000+00") == expected)
        #expect(SkillLibraryDates.parse("yesterday") == nil)
    }

    @Test func aCachedLibraryRowUsesTheObservedKeys() throws {
        let body = json([
            "slug": "s", "display_name": "S", "author": "A", "blurb": "b", "tags": ["t"], "category": "C", "featured": true, "content": "c",
            "users_count": 4, "built_for": "App", "is_mine": true, "status": "in_review", "team_shared": false,
        ])
        let row = try JSONDecoder().decode(LibrarySkill.self, from: body)
        let skill = PowerUp(row: row, usage: SkillUsage(slug: "s", usersCount: 9, activeUsersCount: 2))
        #expect(skill.displayName == "S")
        #expect(skill.builtForAppName == "App")
        #expect(skill.isMine)
        #expect(row.reviewStatus == SkillReviewStatus(rawValue: "in_review"))
        #expect(skill.remoteUsersCount == 9)
        #expect(skill.remoteActiveUsersCount == 2)
    }

    @Test func programsMatchByBundleAndHostSuffix() {
        let program = SkillProgram(slug: "p", name: "P", bundleIDs: ["com.p.app"], hostSuffixes: ["p.test"])
        #expect(program.matches(bundleID: "com.p.app"))
        #expect(!program.matches(bundleID: "com.p"))
        #expect(program.matches(host: "p.test"))
        #expect(program.matches(host: "www.p.test"))
        #expect(!program.matches(host: "notp.test"))
    }

    @Test func optimisticNameUsesTheGivenNameThenTheNotes() {
        #expect(SkillLibraryManager.optimisticName(rawText: "ignored", displayName: "  Given ") == "Given")
        #expect(SkillLibraryManager.optimisticName(rawText: "one two three four five", displayName: nil) == "one two three four")
        #expect(SkillLibraryManager.optimisticName(rawText: "  ", displayName: nil) == "New skill")
    }

    @Test func researchOnlyAcceptsSourcesTheSearchesReturned() throws {
        let observed = [ResearchSource(url: "https://a.test/", title: "A")]
        #expect(try SkillResearch.citedSources(requested: .array([.string("https://a.test/")]), observed: observed) == observed)
        #expect(throws: SkillError.self) { try SkillResearch.citedSources(requested: .array([.string("https://b.test/")]), observed: observed) }
        #expect(throws: SkillError.self) { try SkillResearch.citedSources(requested: .array([]), observed: observed) }
    }
}

@MainActor
@Suite struct SkillLibraryManagerTests {
    @MainActor private final class Environment {
        let root = temporaryDirectory()
        let defaults = InMemoryKeyValueStore()
        let clock = TestClock()
        let sleeps = Box<[TimeInterval]>([])
        var imports: URL { root.appendingPathComponent("PowerUps", isDirectory: true) }
        var store: SkillFileStore { SkillFileStore(rootDirectory: root.appendingPathComponent("home", isDirectory: true)) }
        lazy var backend = LocalSkillLibraryBackend(fileURL: root.appendingPathComponent(LocalSkillLibraryBackend.fileName), now: { [clock] in clock.now })

        deinit { try? FileManager.default.removeItem(at: root) }

        func manager(backend override: SkillLibraryBackend? = nil) -> SkillLibraryManager {
            let sleeps = self.sleeps, clock = self.clock
            return SkillLibraryManager(
                defaults: defaults, fileStore: store, importDirectory: imports, backend: override ?? backend, now: { clock.now },
                sleep: { seconds in
                    sleeps.value.append(seconds)
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
            )
        }

        func imported(_ manager: SkillLibraryManager, _ name: String, body: String = "Body") throws -> PowerUp {
            let source = root.appendingPathComponent("\(name).md")
            try body.write(to: source, atomically: true, encoding: .utf8)
            return try manager.importSkill(from: source)
        }
    }

    @Test func threeSlotsThenASwap() throws {
        let environment = Environment()
        let manager = environment.manager()
        let changes = Box<[[String]]>([])
        manager.onActiveSetChanged = { changes.value.append($0) }
        let skills = try ["a", "b", "c", "d"].map { try environment.imported(manager, $0) }

        for skill in skills.prefix(3) { #expect(manager.activate(skill)) }
        #expect(!manager.canActivateMore)
        #expect(manager.activate(skills[3]) == false)
        #expect(manager.activePowerUpIDs == ["a", "b", "c"])
        #expect(manager.activate(skills[0]))
        #expect(changes.value.count == 3)

        #expect(manager.swap(out: "b", for: skills[3]))
        #expect(manager.activePowerUpIDs == ["a", "c", "d"])
        #expect(environment.defaults.stringArray(forKey: SkillLibraryManager.activeSkillsKey) == ["a", "c", "d"])
        #expect(FileManager.default.fileExists(atPath: environment.store.fileURL(for: "d").path))
        #expect(!FileManager.default.fileExists(atPath: environment.store.fileURL(for: "b").path))
        #expect(manager.agentCatalog?.contains("SKILL.md") == true)
    }

    @Test func aSkillWithoutTextCannotBeActivated() {
        let manager = Environment().manager()
        #expect(manager.activate(PowerUp(id: "empty", displayName: "Empty")) == false)
        #expect(manager.activePowerUpIDs.isEmpty)
    }

    @Test func recentsAreNewestFirstWithoutRepeatsAndCappedAtThirty() {
        let environment = Environment()
        let manager = environment.manager()
        for index in 0..<31 {
            let skill = PowerUp(id: "s\(index)", displayName: "S", content: "x")
            manager.activate(skill)
            manager.deactivate(skill.id)
        }
        #expect(manager.recentlyUsedPowerUpIDs.count == 30)
        #expect(manager.recentlyUsedPowerUpIDs.first == "s30")
        #expect(!manager.recentlyUsedPowerUpIDs.contains("s0"))
        manager.activate(PowerUp(id: "s10", displayName: "S", content: "x"))
        #expect(manager.recentlyUsedPowerUpIDs.first == "s10")
        #expect(manager.recentlyUsedPowerUpIDs.filter { $0 == "s10" }.count == 1)
    }

    @Test func eventsCarryTheirNames() throws {
        let environment = Environment()
        let manager = environment.manager()
        let events = Box<[SkillLibraryEvent]>([])
        manager.onEvent = { events.value.append($0) }
        let skill = try environment.imported(manager, "a")
        manager.activate(skill)
        manager.deactivate(skill.id)
        manager.activate(skill)
        manager.removeAll()
        #expect(events.value == [
            .activated(slug: "a", activeCount: 1), .deactivated(slug: "a", activeCount: 0), .activated(slug: "a", activeCount: 1), .removedAll(count: 1),
        ])
        #expect(events.value.map(\.name) == ["activated", "deactivated", "activated", "removed-all"])
        #expect(manager.activePowerUpIDs.isEmpty)
    }

    @Test func refreshIsSkippedWhileTheLastFetchIsYoung() async throws {
        let environment = Environment()
        let manager = environment.manager()
        await manager.refreshForPanelOpen()
        _ = try await environment.backend.create(SkillWrite(displayName: "New", content: "x"))
        environment.clock.advance(9)
        await manager.refreshForPanelOpen()
        #expect(manager.powerUps.isEmpty)
        environment.clock.advance(1)
        await manager.refreshForPanelOpen()
        #expect(manager.powerUps.map(\.id) == ["new"])
    }

    @Test func creatingShowsAPlaceholderPollsEveryTwentySecondsAndReportsTheEnd() async throws {
        let environment = Environment()
        let manager = environment.manager()
        let events = Box<[SkillLibraryEvent]>([])
        let finished = Box<[Bool]>([])
        manager.onEvent = { events.value.append($0) }
        manager.onOwnSkillCreationFinished = { _, success in finished.value.append(success) }

        let slug = try await manager.startCreation(rawText: "make me an expert at editing video", displayName: nil)
        #expect(slug == "make-me-an-expert")
        #expect(manager.powerUps.first?.isCreating == true)
        #expect(manager.powerUps.first?.displayName == "make me an expert")
        #expect(events.value.first == .creationStarted(slug: slug, rawMaterialLength: 34))

        environment.clock.advance(1)
        try await environment.backend.finishCreation(
            slug: slug, skill: LocalSkill(name: "Video", summary: "Edits video", instructions: "Do it"), durationMs: 1234
        )
        try await waitUntil { !finished.value.isEmpty }

        #expect(finished.value == [true])
        #expect(events.value.last == .creationSucceeded(slug: slug, durationMs: 1234))
        let skill = try #require(manager.powerUps.first { $0.id == slug })
        #expect(skill.reviewStatus == .draft)
        #expect(skill.displayName == "Video")
        #expect(environment.sleeps.value.allSatisfy { $0 == 20 })
        #expect(!environment.sleeps.value.isEmpty)

        let count = environment.sleeps.value.count
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(environment.sleeps.value.count <= count + 1)
    }

    @Test func aFailedCreationStaysVisibleAndIsReported() async throws {
        let environment = Environment()
        let manager = environment.manager()
        let finished = Box<[Bool]>([])
        manager.onOwnSkillCreationFinished = { _, success in finished.value.append(success) }
        let slug = try await manager.startCreation(rawText: "notes", displayName: "Named")
        try await environment.backend.failCreation(slug: slug)
        try await waitUntil { !finished.value.isEmpty }
        #expect(finished.value == [false])
        #expect(manager.powerUps.first { $0.id == slug }?.isFailed == true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(nanoseconds: 4_000_000) }
        #expect(condition())
    }

    @Test func activeSkillsSurviveARestartAndUnknownOnesAreDroppedAfterALibraryLoad() async throws {
        let environment = Environment()
        let first = environment.manager()
        let made = try await first.createSkill(SkillWrite(displayName: "Kept", content: "text"))
        first.activate(made)
        environment.defaults.set(["kept", "gone"], forKey: SkillLibraryManager.activeSkillsKey)

        let second = environment.manager()
        #expect(second.activePowerUpIDs == ["kept", "gone"])
        await second.refreshLibrary()
        #expect(second.activePowerUpIDs == ["kept"])
        #expect(FileManager.default.fileExists(atPath: environment.store.fileURL(for: "kept").path))
    }

    @Test func deletingFreesTheSlotAndRemovesTheSkill() async throws {
        let environment = Environment()
        let manager = environment.manager()
        let imported = try environment.imported(manager, "file-skill")
        let library = try await manager.createSkill(SkillWrite(displayName: "Row", content: "text"))
        manager.activate(imported)
        manager.activate(library)
        try await manager.delete(imported)
        try await manager.delete(library)
        #expect(manager.activePowerUpIDs.isEmpty)
        #expect(manager.powerUps.isEmpty)
        #expect(try await environment.backend.fetchLibrary().skills.isEmpty)
    }

    // Hosted actions never report false success.
    @Test func hostedActionsFailWithTheirCopy() async {
        let manager = Environment().manager()
        await #expect(throws: SkillLibraryError.hostedActionUnavailable("Couldn't submit for review.")) { try await manager.publish(slug: "x") }
        await #expect(throws: SkillLibraryError.hostedActionUnavailable("Couldn't unpublish.")) { try await manager.unpublish(slug: "x") }
        await #expect(throws: SkillLibraryError.hostedActionUnavailable("Sharing with your team didn't work.")) { try await manager.shareWithTeam(slug: "x") }
        await #expect(throws: SkillLibraryError.hostedActionUnavailable("Removing it from your team didn't work.")) { try await manager.unshareFromTeam(slug: "x") }
    }

    @Test func theLocalLibrarySurvivesAndKeepsSlugsUnique() async throws {
        let environment = Environment()
        let url = environment.root.appendingPathComponent("lib.json")
        let backend = LocalSkillLibraryBackend(fileURL: url)
        let one = try await backend.create(SkillWrite(displayName: "Same Name", content: "1"))
        let two = try await backend.create(SkillWrite(displayName: "Same Name", content: "2"))
        #expect(one.slug == "same-name")
        #expect(two.slug == "same-name-2")
        _ = try await backend.update(slug: "same-name", SkillWrite(displayName: "Changed", content: "3"))
        let reopened = try await LocalSkillLibraryBackend(fileURL: url).fetchLibrary()
        #expect(reopened.skills.first { $0.slug == "same-name" }?.content == "3")
        await #expect(throws: SkillLibraryError.notFound("none")) { try await backend.delete(slug: "none") }
    }

    @Test func theLocalLibraryCountsThePersonWhoTurnedASkillOn() async throws {
        let environment = Environment()
        let url = environment.root.appendingPathComponent("lib.json")
        let backend = LocalSkillLibraryBackend(fileURL: url)
        _ = try await backend.create(SkillWrite(displayName: "Used", content: "1"))
        _ = try await backend.create(SkillWrite(displayName: "Unused", content: "2"))
        let first = try await backend.syncActivations(activeSlugs: ["used"])
        #expect(first == [SkillUsage(slug: "used", usersCount: 1, activeUsersCount: 1)])
        let later = try await backend.syncActivations(activeSlugs: [])
        #expect(later == [SkillUsage(slug: "used", usersCount: 1, activeUsersCount: 0)])
        let reopened = try await LocalSkillLibraryBackend(fileURL: url).fetchLibrary()
        #expect(reopened.skills.first { $0.slug == "used" }?.usersCount == 1)
        #expect(reopened.skills.first { $0.slug == "unused" }?.usersCount == 0)
    }

    @Test func anImportedSkillCountsThePersonWhoTurnedItOn() throws {
        let environment = Environment()
        let file = environment.root.appendingPathComponent("cutter.md")
        try "---\nname: Cutter\n---\nCut clips.".write(to: file, atomically: true, encoding: .utf8)
        let manager = environment.manager()
        let skill = try manager.importSkill(from: file)
        #expect(skill.remoteUsersCount == nil)
        #expect(manager.activate(skill))
        let counted = try #require(manager.powerUps.first { $0.id == skill.id })
        #expect(counted.remoteUsersCount == 1 && counted.remoteActiveUsersCount == 1)
    }
}
