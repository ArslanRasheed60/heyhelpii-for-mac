import Foundation
import Testing

@testable import VoiceKit

@Suite(.serialized) struct HeardScriptsTests {
    private static let suite = "voicekit.tests.heardScripts"

    private func fresh() -> UserDefaults {
        let defaults = UserDefaults(suiteName: Self.suite)!
        defaults.removePersistentDomain(forName: Self.suite)
        return defaults
    }

    @Test func theNamesAreTheFixed26() {
        #expect(EarsScript.allCases.count == 26)
        #expect(EarsScript.latin.rawValue == "latin" && EarsScript.thaana.rawValue == "thaana")
        #expect(EarsLanguage.scripts(in: "Привет hello 123 🙂") == [.cyrillic, .latin])
        #expect(EarsLanguage.scripts(in: "ދިވެހި") == [.thaana])
    }

    @Test func eachKeptPressIsOneSortedEntryAndOnlyTheLast30Stay() {
        let defaults = fresh()
        defer { defaults.removePersistentDomain(forName: Self.suite) }
        let heard = HeardScripts(defaults: defaults)
        heard.record([])
        #expect(defaults.object(forKey: HeardScripts.key) == nil)
        heard.record(text: "Привет Helpii")
        #expect(heard.load() == [["cyrillic", "latin"]])
        for index in 0..<35 { heard.record(index.isMultiple(of: 2) ? [.greek] : [.latin]) }
        #expect(heard.load().count == 30)
        #expect(heard.load().first == ["latin"])
    }

    @Test func aScriptIsTrustedOnceSeenInTwoPresses() {
        #expect(HeardScripts.recurring(in: [["arabic", "latin"], ["latin"]]) == [.latin])
        #expect(HeardScripts.recurring(in: [["arabic", "arabic"], ["latin"]]).isEmpty)
        #expect(HeardScripts.recurring(in: [["arabic"], ["arabic", "latin"]]) == [.arabic])
        let allowed = EarsLanguage.allowedScripts(languages: [], history: [["arabic"], ["arabic"]], systemLanguages: ["ru-RU", "en"])
        #expect(allowed == [.latin, .arabic, .cyrillic])
    }

    @Test func theFilterWaitsForTenPresses() {
        let defaults = fresh()
        defer { defaults.removePersistentDomain(forName: Self.suite) }
        let heard = HeardScripts(defaults: defaults)
        for _ in 0..<9 { heard.record([.latin]) }
        #expect(!heard.hasLearned)
        heard.record([.latin])
        #expect(heard.hasLearned)
    }

    @Test func nothingRememberedReadsEmptyAndWritesNothing() {
        let empty = fresh()
        defer { empty.removePersistentDomain(forName: Self.suite) }
        #expect(HeardScripts(defaults: empty).load().isEmpty)
        #expect(empty.object(forKey: HeardScripts.key) == nil)
    }

    @Test func aSecondStrayPressInTheSameScriptWithinThreeMinutesIsBelieved() {
        var confirmation = StrayPressConfirmation()
        let start = Date(timeIntervalSince1970: 0)
        let first = confirmation.judge("Привет мир", allowed: [.latin], now: start)
        #expect(first.text.isEmpty && first.dropped == .wholePress && first.learn == nil)
        let second = confirmation.judge("Как дела", allowed: [.latin], now: start.addingTimeInterval(180))
        #expect(second.text == "Как дела" && second.dropped == nil && second.learn == [.cyrillic])
        #expect(!confirmation.isHolding)

        // Too late: held again instead.
        _ = confirmation.judge("Привет", allowed: [.latin], now: start)
        let late = confirmation.judge("Привет", allowed: [.latin], now: start.addingTimeInterval(181))
        #expect(late.text.isEmpty && confirmation.isHolding)
        // A kept press clears what was held.
        _ = confirmation.judge("hello there", allowed: [.latin], now: start.addingTimeInterval(182))
        #expect(!confirmation.isHolding)
    }

    @MainActor @Test func theMacsLanguagesAreReadAtMostEveryTenMinutes() {
        var reads = 0
        var clock = Date(timeIntervalSince1970: 0)
        let languages = SystemLanguages(read: { reads += 1; return ["en"] }, now: { clock })
        _ = languages.current()
        clock = clock.addingTimeInterval(599)
        _ = languages.current()
        #expect(reads == 1)
        clock = clock.addingTimeInterval(1)
        _ = languages.current()
        #expect(reads == 2)
    }
}
