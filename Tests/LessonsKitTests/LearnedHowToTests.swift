import Foundation
import Testing
@testable import LessonsKit

@Suite("Learned how-tos")
struct LearnedHowToTests {
    private func makeDefaults() -> UserDefaults {
        let name = "lessonskit-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func parseNilGivesNothing() {
        #expect(HelpiiLearnedHowTos.parse(nil) == [])
    }

    @Test func parseTrimsBulletsAndSpacesAndDropsEmpties() {
        let block = "- Notion: use the API token\n\n  * Slack: mention by id  \n• Mail: filters first\n-\n"
        #expect(HelpiiLearnedHowTos.parse(block) == [
            "Notion: use the API token",
            "Slack: mention by id",
            "Mail: filters first",
        ])
    }

    @Test func parseKeepsAtMostThreeLines() {
        #expect(HelpiiLearnedHowTos.parse("a\nb\nc\nd\ne") == ["a", "b", "c"])
    }

    @Test func parseCutsLinesAt240Characters() {
        let long = String(repeating: "x", count: 300)
        let parsed = HelpiiLearnedHowTos.parse(long)
        #expect(parsed.first?.count == 240)
    }

    @Test func addStoresJSONWithISODatesUnderItsKey() throws {
        let defaults = makeDefaults()
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let howTos = HelpiiLearnedHowTos(defaults: defaults, date: { stamp })
        howTos.add(["Notion: use the API token"], jobID: "job-1")

        let data = try #require(defaults.data(forKey: "helpii.jobs.learnedHowTos.v1"))
        let decoded = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(decoded.count == 1)
        #expect(decoded[0]["text"] as? String == "Notion: use the API token")
        #expect(decoded[0]["jobID"] as? String == "job-1")
        #expect(decoded[0]["learnedAt"] as? String == "2023-11-14T22:13:20Z")

        let reloaded = HelpiiLearnedHowTos(defaults: defaults)
        #expect(reloaded.howTos == [HelpiiLearnedHowTo(text: "Notion: use the API token", learnedAt: stamp, jobID: "job-1")])
    }

    @Test func unreadableStorageLoadsEmpty() {
        let defaults = makeDefaults()
        defaults.set(Data("not json".utf8), forKey: HelpiiLearnedHowTos.defaultsKey)
        #expect(HelpiiLearnedHowTos(defaults: defaults).howTos.isEmpty)
    }

    @Test func duplicatesCompareLowercaseLettersAndNumbersOnly() {
        let howTos = HelpiiLearnedHowTos(defaults: makeDefaults())
        howTos.add(["Notion: use the API-token!"], jobID: nil)
        howTos.add(["notion use the api token", "Slack: by id"], jobID: nil)
        #expect(howTos.howTos.map(\.text) == ["Notion: use the API-token!", "Slack: by id"])
    }

    @Test func aReplyRepeatingItselfKeepsBothBecauseOnlyStoredLinesAreChecked() {
        let howTos = HelpiiLearnedHowTos(defaults: makeDefaults())
        howTos.add(["same", "SAME"], jobID: nil)
        #expect(howTos.howTos.count == 2)
    }

    @Test func nothingNewWritesNothing() {
        let defaults = makeDefaults()
        let howTos = HelpiiLearnedHowTos(defaults: defaults)
        howTos.add([], jobID: nil)
        #expect(defaults.data(forKey: HelpiiLearnedHowTos.defaultsKey) == nil)
    }

    @Test func keepsTheLast60() {
        let howTos = HelpiiLearnedHowTos(defaults: makeDefaults())
        howTos.add((0..<65).map { "topic\($0)x" }, jobID: nil)
        #expect(howTos.howTos.count == 60)
        #expect(howTos.howTos.first?.text == "topic5x")
        #expect(howTos.howTos.last?.text == "topic64x")
    }

    @Test func queryWordsDropShortWordsAndStopWords() {
        #expect(HelpiiLearnedHowTos.queryWords("Find the Latest Notion API-tokens for my CRM!") == ["notion", "api", "tokens", "crm"])
    }

    @Test func allStopWordsFromTheContractAreListed() {
        let listed = "the, and, for, with, from, that, this, what, when, where, which, your, their, have, has, was, are, can, you, my, me, it, is, in, on, of, to, a, an, or, at, by, use, used, search, find, get, next, latest"
        #expect(HelpiiLearnedHowTos.stopWords == Set(listed.components(separatedBy: ", ")))
    }

    @Test func recallAlwaysIncludesTheNewestTen() {
        let texts = (0..<12).map { "item\($0)x" }
        #expect(HelpiiLearnedHowTos.recall(from: texts, request: "zebra") == Array(texts.suffix(10)))
    }

    @Test func recallAddsOlderMatchesWeakestFirstAheadOfRecent() {
        // Older lines (index 0 to 2) match the request with scores 1, 3 and 2.
        let older = ["notion tips", "notion slack gmail", "notion slack"]
        let recent = (0..<10).map { "recent\($0)x" }
        let recalled = HelpiiLearnedHowTos.recall(from: older + recent, request: "notion slack gmail")
        #expect(recalled == ["notion tips", "notion slack", "notion slack gmail"] + recent)
    }

    @Test func recallKeepsFiveOlderMatchesAtMost() {
        let older = (0..<8).map { "notion note\($0)x" }
        let recent = (0..<10).map { "recent\($0)x" }
        let recalled = HelpiiLearnedHowTos.recall(from: older + recent, request: "notion")
        #expect(recalled.count == 15)
        // Equal scores: the newest five, and after the final reverse the oldest of those leads.
        #expect(Array(recalled.prefix(5)) == ["notion note3x", "notion note4x", "notion note5x", "notion note6x", "notion note7x"])
    }

    @Test func promptSectionUsesTheExactHeaderAndDashLines() {
        #expect(HelpiiLearnedHowTos.promptSection(lines: []) == "")
        #expect(HelpiiLearnedHowTos.promptSection(lines: ["One", "Two"]) ==
            "\nNotes earlier jobs made about this user's setup (use what applies; some may be stale):\n- One\n- Two")
    }

    @Test func promptSectionFromTheStore() {
        let howTos = HelpiiLearnedHowTos(defaults: makeDefaults())
        #expect(howTos.promptSection(for: "anything") == "")
        howTos.add(["Notion: token"], jobID: nil)
        #expect(howTos.promptSection(for: "anything").hasSuffix("- Notion: token"))
    }

    @Test func resetClearsMemoryAndTheKey() {
        let defaults = makeDefaults()
        let howTos = HelpiiLearnedHowTos(defaults: defaults)
        howTos.add(["x"], jobID: nil)
        howTos.reset()
        #expect(howTos.howTos.isEmpty)
        #expect(defaults.object(forKey: HelpiiLearnedHowTos.defaultsKey) == nil)
    }
}

@Suite("Feature flags")
struct LessonFeatureFlagTests {
    @Test func offByDefault() {
        let flags = LessonFeatureFlags()
        #expect(!flags.keepsDrawingsInChat)
        #expect(!flags.savesLessons)
        #expect(!flags.createsRecorder)
        #expect(flags.clientCapabilities.isEmpty)
    }

    @Test func readsTheStoredKeyNames() {
        let name = "lessonskit-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(LessonFeatureFlags(defaults: defaults) == LessonFeatureFlags())
        defaults.set(true, forKey: "HelpiiScreenDrawingSavesLessons")
        #expect(LessonFeatureFlags(defaults: defaults).savesLessons)
        #expect(!LessonFeatureFlags(defaults: defaults).keepsDrawingsInChat)
        defaults.set(true, forKey: "HelpiiScreenDrawingKeepsDrawingsInChat")
        #expect(LessonFeatureFlags(defaults: defaults).keepsDrawingsInChat)
    }

    @Test func recorderExistsWhenEitherIsOn() {
        #expect(LessonFeatureFlags(keepsDrawingsInChat: true).createsRecorder)
        #expect(LessonFeatureFlags(savesLessons: true).createsRecorder)
    }

    @Test func saveOfferIsForcedOffWhenTheChatFlagIsOn() {
        #expect(LessonFeatureFlags(savesLessons: true).offersSave)
        #expect(!LessonFeatureFlags(keepsDrawingsInChat: true, savesLessons: true).offersSave)
    }

    @Test func capabilityIsSavesDrawingsTrue() {
        #expect(LessonFeatureFlags(savesLessons: true).clientCapabilities == ["saves_drawings": true])
    }
}
