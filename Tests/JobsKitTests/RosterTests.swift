import Foundation
import Testing
@testable import JobsKit

@Suite("Roster rules")
struct RosterRuleTests {
    @Test func slugRules() {
        #expect(HelpiiRosterRules.slug(name: "Research Buddy!", taken: []) == "research-buddy")
        #expect(HelpiiRosterRules.slug(name: "  ***  ", taken: []) == "helpii")
        #expect(HelpiiRosterRules.slug(name: "Shippy", taken: ["shippy"]) == "shippy-2")
        #expect(HelpiiRosterRules.slug(name: "Shippy", taken: ["shippy", "shippy-2"]) == "shippy-3")
    }

    @Test func baseHueFormula() {
        #expect(HelpiiRosterRules.baseHue(slug: "a") == 0.908)
        #expect(HelpiiRosterRules.baseHue(slug: "") == 0.381)
        let long = HelpiiRosterRules.baseHue(slug: String(repeating: "overflow-", count: 40))
        #expect(long >= 0 && long < 1)
    }

    @Test func starterCastIdentity() {
        let cast = HelpiiRosterRules.starterCast
        #expect(cast.map(\.slug) == ["research-buddy", "shippy"])
        #expect(cast.map(\.name) == ["Research Buddy", "Shippy"])
        #expect(cast.map(\.roleText) == ["Researcher", "Web builder"])
        #expect(cast.allSatisfy { $0.suggestedAsks.count == 3 })
    }

    @Test func greetingShape() {
        #expect(HelpiiRosterRules.greeting(name: "Ada", role: "Analyst", oneLiner: "Reads numbers.") == "Hey! I'm Ada, your Analyst. Reads numbers. What do you want to do?")
        #expect(HelpiiRosterRules.greeting(name: "Ada", role: nil, oneLiner: nil) == "Hey! I'm Ada. What do you want to do?")
    }

    @Test func agentsFileShape() {
        let text = HelpiiRosterRules.agentsFile(name: "Ada", role: "Analyst", oneLiner: "Reads numbers.")
        #expect(text.hasPrefix("# Ada\n\nYou are Ada, the user's persistent Analyst agent in HeyHelpii.\nWhat you do: Reads numbers.\n"))
        for piece in ["## Identity", "- Name: Ada", "- Role: Analyst", "- Speak as Ada", "## Standing preferences", "## Notes"] {
            #expect(text.contains(piece))
        }
    }

    @Test func spawnSlugAllowList() {
        #expect(HelpiiRosterRules.sanitizedSpawnSlug("Re Search_Buddy-1!") == "researchbuddy-1")
    }
}

@MainActor
@Suite("Roster store")
struct RosterStoreTests {
    func make() -> (InMemoryJobFileAccess, JobDocumentStore, JobRootResolver, HelpiiRoster) {
        let files = InMemoryJobFileAccess()
        let documents = JobDocumentStore(directory: "/d", files: files)
        let root = JobRootResolver(paths: JobPaths(support: "/s"), files: files, now: { referenceDate })
        return (files, documents, root, HelpiiRoster(documents: documents, root: root, environment: testEnvironment()))
    }

    @Test func starterCastLockedUntilOnboardingUnlocks() {
        let (files, documents, root, roster) = make()
        #expect(roster.identities.isEmpty)
        roster.unlockStarterCast()
        #expect(roster.identities.map(\.slug) == ["research-buddy", "shippy"])
        #expect(files.fileExists(atPath: "/s/projects/agents/shippy/AGENTS.md"))
        #expect(HelpiiRoster(documents: documents, root: root).isStarterCastUnlocked)
    }

    @Test func createOverrideArchiveAndPersist() {
        let (files, documents, root, roster) = make()
        let created = roster.createHelpii(name: "Ada Lovelace", role: "Analyst", oneLiner: "Reads numbers.")
        #expect(created.slug == "ada-lovelace")
        #expect(created.baseHue == HelpiiRosterRules.baseHue(slug: "ada-lovelace"))
        #expect(files.fileExists(atPath: "/s/projects/agents/ada-lovelace/AGENTS.md"))
        roster.setOverride(.init(name: "Ada", oneLiner: "  "), slug: "ada-lovelace")
        #expect(roster.identity(slug: "ada-lovelace")?.name == "Ada")
        #expect(roster.identity(slug: "ada-lovelace")?.oneLiner == "Reads numbers.")
        roster.setArchived(true, slug: "ada-lovelace")
        #expect(roster.identities.isEmpty)
        let reloaded = HelpiiRoster(documents: documents, root: root)
        #expect(reloaded.stored.createdHelpiis.count == 1)
        #expect(reloaded.stored.archivedSlugs == ["ada-lovelace"])
    }

    /// Build list 132.
    @Test func archiveKeepsOrderAndRestoreByNameBringsItBack() {
        let (_, documents, root, roster) = make()
        roster.createHelpii(name: "Zed", role: "r", oneLiner: "o")
        roster.createHelpii(name: "Ada Lovelace", role: "r", oneLiner: "o")
        roster.archive(slug: "zed")
        roster.archive(slug: "ada-lovelace")
        roster.archive(slug: "zed")
        // Archive order, not sorted; once only.
        #expect(roster.stored.archivedSlugs == ["zed", "ada-lovelace"])
        #expect(roster.identities.isEmpty && roster.isArchived(slug: "zed"))
        #expect(roster.archivedIdentities.map(\.slug) == ["zed", "ada-lovelace"])
        #expect(roster.identity(slug: "zed") == nil && roster.identityIncludingArchived(slug: "zed")?.name == "Zed")
        roster.unarchive(slug: "missing")
        #expect(roster.stored.archivedSlugs == ["zed", "ada-lovelace"])
        // The name is compared lowercased with everything but letters and digits removed.
        #expect(HelpiiRoster.normalizedName("Ada  Love-lace!") == "adalovelace")
        #expect(roster.resolveNewHelpii(name: "ada lovelace", role: nil, oneLiner: nil) == .restored("ada-lovelace"))
        #expect(roster.stored.archivedSlugs == ["zed"])
        #expect(roster.resolveNewHelpii(name: "ADA-LOVELACE", role: nil, oneLiner: nil) == .existing("ada-lovelace"))
        let founded = roster.resolveNewHelpii(name: "Nova", role: " ", oneLiner: nil)
        #expect(founded == .founded("nova") && roster.identity(slug: "nova")?.roleText == "Agent")
        #expect(HelpiiRoster(documents: documents, root: root).stored.archivedSlugs == ["zed"])
    }

    @Test func collisionWithStarterSlug() {
        let (_, _, _, roster) = make()
        #expect(roster.createHelpii(name: "Shippy", role: "r", oneLiner: "o").slug == "shippy-2")
    }

    @Test func workspaceIsNotOverwritten() throws {
        let (files, _, _, roster) = make()
        roster.createHelpii(name: "Ada", role: "r", oneLiner: "o")
        try files.writeText("MY NOTES", toPath: "/s/projects/agents/ada/AGENTS.md")
        roster.ensureWorkspace(slug: "ada")
        #expect(files.readText(atPath: "/s/projects/agents/ada/AGENTS.md") == "MY NOTES")
    }

    @Test func greetingUsesStarterLineUnlessOverridden() {
        let (_, _, _, roster) = make()
        roster.unlockStarterCast()
        #expect(roster.greeting(slug: "shippy")?.hasPrefix("Hey! I'm Shippy. Describe") == true)
        roster.setOverride(.init(name: "Ship"), slug: "shippy")
        #expect(roster.greeting(slug: "shippy")?.hasPrefix("Hey! I'm Ship, your Web builder.") == true)
    }

    @Test func unknownPortraitDataSurvivesARoundTrip() throws {
        let json = #"{"overridesBySlug":{},"createdHelpiis":[],"portraitAppearancesBySlug":{"a":{"hair":"red","size":2,"on":true,"list":[1,null]}},"userCustomizedPortraitSlugs":["a"]}"#
        let decoded = try JobJSON.decoder().decode(StoredRoster.self, from: Data(json.utf8))
        let again = try JobJSON.decoder().decode(StoredRoster.self, from: JobJSON.encoder().encode(decoded))
        #expect(again == decoded)
        #expect(decoded.portraitAppearancesBySlug?["a"] == .object(["hair": .string("red"), "size": .number(2), "on": .bool(true), "list": .array([.number(1), .null])]))
    }
}

@Suite("Work piece text")
struct WorkPieceTextTests {
    @Test func summaryRemovesMarkdownAndTakesFirstSentence() {
        #expect(WorkPieceText.summary("# Title\n**Bold** [link](https://x) text. Second sentence.") == "Title Bold link text.")
    }

    @Test func summaryCutsLongTextAtLimit() {
        let text = String(repeating: "a", count: 300)
        let summary = WorkPieceText.summary(text)
        #expect(summary.count == 220 && summary.hasSuffix("…"))
        #expect(WorkPieceText.summary("") == "")
        #expect(WorkPieceText.summary("Short") == "Short")
    }

    @Test func routineSuffix() {
        #expect(WorkPieceText.removingRoutineSuffix("Check prices · run 12") == "Check prices")
        #expect(WorkPieceText.removingRoutineSuffix("Check prices") == "Check prices")
    }

    @Test func listMarkers() {
        #expect(WorkPieceText.strippingListMarker("- *Do* this") == "Do this")
        #expect(WorkPieceText.strippingListMarker("2) `Next`") == "Next")
        #expect(WorkPieceText.strippingListMarker("• Item") == "Item")
    }

    @Test func questionDetection() {
        #expect(WorkPieceText.endsWithQuestion("Line\nWhich one?"))
        #expect(WorkPieceText.endsWithQuestion("どれ？"))
        #expect(WorkPieceText.endsWithQuestion("أي واحد؟"))
        #expect(WorkPieceText.endsWithQuestion("**Which?**"))
        #expect(!WorkPieceText.endsWithQuestion("Which one?\nDone."))
        #expect(!WorkPieceText.endsWithQuestion(""))
    }

    @Test func pendingQuestionsTakeThreeFromLastSix() {
        let text = "Old?\n1\n- First?\n2. Second?\nThird?\nFourth?\nEnd"
        #expect(WorkPieceText.pendingQuestions(text) == "First?\nSecond?\nThird?")
        #expect(WorkPieceText.pendingQuestions("No questions here.") == "No questions here.")
    }

    @Test func slugSanitize() {
        #expect(WorkPieceText.sanitizedSlug("a/b c_d-1") == "abc_d-1")
        #expect(WorkPieceText.sanitizedSlug("///") == "helpii")
    }
}

@MainActor
@Suite("Work piece store")
struct WorkPieceStoreTests {
    @Test func savesPerSlugUnderAppSupportAndLoadsOnDemand() throws {
        let files = InMemoryJobFileAccess()
        let paths = JobPaths(support: "/s")
        let store = WorkPieceStore(paths: paths, files: files)
        let piece = HelpiiWorkPiece(id: "1", slug: "a/b", ask: "A", title: "T", summary: "S", reply: "R", finishedAt: referenceDate)
        try store.save(piece)
        #expect(files.fileExists(atPath: "/s/HelpiiApps/ab/works.json"))
        var updated = piece
        updated.title = "T2"
        try store.save(updated)
        #expect(store.worksBySlug["a/b"] == [updated])
        let fresh = WorkPieceStore(paths: paths, files: files)
        #expect(fresh.worksBySlug.isEmpty)
        fresh.load(slug: "a/b")
        #expect(fresh.worksBySlug["a/b"]?.first?.title == "T2")
        #expect(fresh.loadedSlugs == ["a/b"])
    }

    @Test func pieceJSONKeysAreFieldNames() throws {
        let piece = HelpiiWorkPiece(id: "1", slug: "s", threadID: "t", ask: "A", title: "T", summary: "S", reply: "R", artifactPaths: ["/a"], finishedAt: referenceDate, failed: true, isRoutineRun: true)
        let object = try JSONSerialization.jsonObject(with: JobJSON.encoder().encode(piece)) as! [String: Any]
        for key in ["id", "slug", "threadID", "ask", "title", "summary", "reply", "artifactPaths", "finishedAt", "failed", "isRoutineRun"] {
            #expect(object[key] != nil, "missing \(key)")
        }
    }
}
