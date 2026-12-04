import Foundation
import Testing
@testable import DictationKit

@Suite struct LanguageCatalogTests {
    @Test func theCatalogHas84UniqueEntries() {
        #expect(DictationLanguageCatalog.all.count == 84)
        #expect(Set(DictationLanguageCatalog.all.map(\.code)).count == 84)
    }

    @Test func entriesKeepTheirNames() {
        let auto = DictationLanguageCatalog.language(forCode: "multi")
        #expect(auto.displayName == "Automatic")
        #expect(auto.nativeName == "Multilingual")
        #expect(DictationLanguageCatalog.language(forCode: "en").nativeName == nil)
        #expect(DictationLanguageCatalog.language(forCode: "de").nativeName == "Deutsch")
        #expect(DictationLanguageCatalog.language(forCode: "yue").nativeName == "粵語")
        #expect(DictationLanguageCatalog.language(forCode: "de").accessibilityLabel == "German, Deutsch")
        #expect(DictationLanguageCatalog.language(forCode: "en").accessibilityLabel == "English")
    }

    @Test func thePickerLeadsWithThe12PopularThenSortsByName() {
        let order = DictationLanguageCatalog.pickerOrder
        #expect(order.prefix(12).map(\.code) == ["en", "es", "fr", "de", "hi", "zh", "ja", "ko", "pt", "ru", "ar", "it"])
        let rest = order.dropFirst(12).map(\.displayName)
        #expect(rest == rest.sorted())
        #expect(rest.first == "Afrikaans")
    }

    @Test func thePickerHasEveryPinnableLanguageOnce() {
        let codes = DictationLanguageCatalog.pickerOrder.map(\.code)
        #expect(codes.count == 83)
        #expect(Set(codes).count == 83)
        #expect(!codes.contains("multi"))
    }

    @Test func lookupFallsBackToEnglish() {
        #expect(DictationLanguageCatalog.language(forCode: "zzz").code == "en")
    }

    @Test(arguments: [
        ("deut", ["de"]),
        ("  GERMAN ", ["de"]),
        ("中文", ["zh"]),
        ("zzzz", []),
    ])
    func searchMatchesNames(query: String, codes: [String]) {
        let found = DictationLanguageCatalog.filter(DictationLanguageCatalog.pickerOrder, query: query)
        #expect(found.map(\.code) == codes)
    }

    @Test func searchMatchesACodeExactly() {
        let found = DictationLanguageCatalog.filter(DictationLanguageCatalog.pickerOrder, query: "FR")
        #expect(found.map(\.code).contains("fr"))
    }

    @Test func anEmptySearchShowsEverything() {
        let all = DictationLanguageCatalog.pickerOrder
        #expect(DictationLanguageCatalog.filter(all, query: "   ") == all)
    }
}

@Suite struct LanguageSettingsTests {
    private func make(_ values: [String: Any] = [:]) -> DictationLanguageSettings {
        let store = InMemoryStore()
        for (key, value) in values { store.set(value, forKey: key) }
        return DictationLanguageSettings(store: store)
    }

    @Test func theStoredKeyNamesAreKept() {
        #expect(DictationDefaultsKey.language == "HelpiiDictationLanguage")
        #expect(DictationDefaultsKey.autoDetect == "HelpiiDictationAutoDetect")
        #expect(DictationDefaultsKey.customWords == "HelpiiDictationCustomWords")
    }

    @Test func anAbsentAutoDetectKeyMeansOn() {
        let settings = make()
        #expect(settings.isAutoDetectEnabled)
        #expect(settings.effectiveLanguageCode == "multi")
        #expect(settings.selectedCode == "en")
    }

    @Test func autoDetectBeatsAStoredLanguage() {
        #expect(make([DictationDefaultsKey.language: "de"]).effectiveLanguageCode == "multi")
    }

    @Test func aPinnedLanguageIsUsed() {
        let settings = make([DictationDefaultsKey.autoDetect: false, DictationDefaultsKey.language: "de"])
        #expect(settings.effectiveLanguageCode == "de")
    }

    @Test(arguments: ["multi", "zzz"])
    func aStoredCodeThatCannotBePinnedGivesEnglish(code: String) {
        let settings = make([DictationDefaultsKey.autoDetect: false, DictationDefaultsKey.language: code])
        #expect(settings.effectiveLanguageCode == "en")
    }

    @Test func noStoredCodeGivesEnglish() {
        #expect(make([DictationDefaultsKey.autoDetect: false]).effectiveLanguageCode == "en")
    }

    @Test func theSettingsPageResetsAStoredMulti() {
        let settings = make([DictationDefaultsKey.language: "multi"])
        settings.normalizeStoredCodeForSettings()
        #expect(settings.selectedCode == "en")
    }

    @Test func theSettingsPageLeavesARealCodeAlone() {
        let settings = make([DictationDefaultsKey.language: "fr"])
        settings.normalizeStoredCodeForSettings()
        #expect(settings.selectedCode == "fr")
    }
}

@Suite struct RecognizerLocaleTests {
    @Test func aCodeWithNoLocalRecognizerIsNil() {
        #expect(DictationRecognizerLocales.identifier(forCode: "rup", supported: ["en-US", "de-DE"], preferred: []) == nil)
    }

    @Test func aMacPreferenceChoosesTheRegion() {
        let id = DictationRecognizerLocales.identifier(forCode: "en", supported: ["en-GB", "en-US"], preferred: ["en-GB"])
        #expect(id == "en-GB")
    }

    @Test func aPreferredRegionIsUsedWithoutAMacPreference() {
        #expect(DictationRecognizerLocales.identifier(forCode: "pt", supported: ["pt-PT", "pt-BR"], preferred: []) == "pt-BR")
    }

    @Test func aLanguageFallsBackToItsOwnRegion() {
        #expect(DictationRecognizerLocales.identifier(forCode: "de", supported: ["de-AT", "de-DE"], preferred: []) == "de-DE")
    }

    @Test func aliasesReachTheRecognizersTag() {
        #expect(DictationRecognizerLocales.identifier(forCode: "no", supported: ["nb-NO"], preferred: []) == "nb-NO")
        #expect(DictationRecognizerLocales.identifier(forCode: "he", supported: ["iw-IL"], preferred: []) == "iw-IL")
    }

    @Test func underscoreIdentifiersAreNormalized() {
        #expect(DictationRecognizerLocales.identifier(forCode: "fr", supported: ["fr_FR"], preferred: []) == "fr-FR")
    }

    @Test func multiFollowsTheMac() {
        #expect(DictationRecognizerLocales.identifier(forCode: "multi", supported: ["en-US", "de-DE"], preferred: ["de_CH"]) == "de-DE")
    }

    @Test func multiFallsBackToEnglishThenAnything() {
        #expect(DictationRecognizerLocales.identifier(forCode: "multi", supported: ["de-DE", "en-US"], preferred: ["xx-XX"]) == "en-US")
        #expect(DictationRecognizerLocales.identifier(forCode: "multi", supported: ["fr-FR", "de-DE"], preferred: []) == "de-DE")
    }
}

@Suite struct VocabularyParsingTests {
    @Test func parseSplitsTrimsAndDedupes() {
        #expect(DictationCustomVocabulary.parse("Foo, Bar\nfoo\n\n  Baz ,") == ["Foo", "Bar", "Baz"])
    }

    @Test func parseSkipsAWordOver60Characters() {
        let long = String(repeating: "a", count: 61)
        let limit = String(repeating: "b", count: 60)
        #expect(DictationCustomVocabulary.parse("\(long)\n\(limit)") == [limit])
    }

    @Test func parseKeepsAtMost50() {
        let raw = (0..<60).map { "w\($0)" }.joined(separator: "\n")
        let words = DictationCustomVocabulary.parse(raw)
        #expect(words.count == 50)
        #expect(words.last == "w49")
    }

    @Test func addAppendsWithANewline() {
        let result = DictationCustomVocabulary.adding(" New ", to: "Old")
        #expect(result.raw == "Old\nNew")
        #expect(result.added)
    }

    @Test func addToEmptyHasNoLeadingNewline() {
        #expect(DictationCustomVocabulary.adding("New", to: "").raw == "New")
    }

    @Test func addRefusesADuplicateInAnyCase() {
        let result = DictationCustomVocabulary.adding("OLD", to: "old")
        #expect(!result.added)
        #expect(result.raw == "old")
    }

    @Test func addRefusesOver60Characters() {
        #expect(!DictationCustomVocabulary.adding(String(repeating: "a", count: 61), to: "").added)
        #expect(DictationCustomVocabulary.adding(String(repeating: "a", count: 60), to: "").added)
    }

    @Test func addRefusesBlank() {
        #expect(!DictationCustomVocabulary.adding("  ", to: "x").added)
    }

    @Test func removeIsCommaAwareAndPerLine() {
        let raw = DictationCustomVocabulary.removing("bar", from: "Foo, Bar\nBaz\nBar")
        #expect(DictationCustomVocabulary.parse(raw) == ["Foo", "Baz"])
        #expect(!raw.contains("\n\n"))
    }

    @Test func removingAnAbsentWordKeepsTheWords() {
        #expect(DictationCustomVocabulary.parse(DictationCustomVocabulary.removing("zip", from: "a\nb")) == ["a", "b"])
    }

    @Test func theSettingsAddReportsWhetherTheListGrew() {
        #expect(DictationCustomVocabulary.addingFromSettings("c", to: "a,b") == (raw: "a\nb\nc", added: true))
        #expect(DictationCustomVocabulary.addingFromSettings("A", to: "a").added == false)
    }

    @Test func aFiftyFirstSettingsWordDoesNotGrowTheList() {
        let raw = (0..<50).map { "w\($0)" }.joined(separator: "\n")
        #expect(!DictationCustomVocabulary.addingFromSettings("extra", to: raw).added)
    }

    @Test func theSettingsRemoveIgnoresCase() {
        #expect(DictationCustomVocabulary.removingFromSettings("FOO", from: "foo,bar") == "bar")
    }

    @Test func theTutorialPrependsItsWordsWhenAbsent() {
        #expect(DictationCustomVocabulary.sessionWords(from: ["x"], isOnboardingTutorialActive: true) == ["Claude", "HeyHelpii", "x"])
        #expect(DictationCustomVocabulary.sessionWords(from: ["Claude", "x"], isOnboardingTutorialActive: true) == ["HeyHelpii", "Claude", "x"])
    }

    @Test func outsideTheTutorialWordsAreUntouched() {
        #expect(DictationCustomVocabulary.sessionWords(from: ["x"], isOnboardingTutorialActive: false) == ["x"])
    }

    @Test func sessionWordsStayWithin50() {
        let words = (0..<50).map { "w\($0)" }
        let session = DictationCustomVocabulary.sessionWords(from: words, isOnboardingTutorialActive: true)
        #expect(session.count == 50)
        #expect(session.first == "Claude")
    }

    @Test func anAccountNameGivesItsFirstThreeCleanWords() {
        #expect(DictationCustomVocabulary.accountNameWords("(Ada) O'Neil-Smith Jr. Extra") == ["Ada", "O'Neil-Smith", "Jr", ])
    }

    @Test func anEmailIsNotAName() {
        #expect(DictationCustomVocabulary.accountNameWords("ada@example.com").isEmpty)
    }
}

@Suite struct VocabularyStoreTests {
    @Test func theSeedKeysAreStable() {
        #expect(DictationDefaultsKey.claudeSeeded == "helpii.dictation.claudeSeeded.v1")
        #expect(DictationDefaultsKey.accountNameSeeded == "helpii.dictation.accountNameSeeded.v1")
    }

    @Test func anAbsentKeyGivesTheDefaultWords() {
        #expect(DictationVocabulary(store: InMemoryStore()).words == ["HeyHelpii", "Claude"])
    }

    @Test func claudeSeedsOnceWhenTheKeyExists() {
        let store = InMemoryStore()
        store.set("Mine", forKey: DictationDefaultsKey.customWords)
        let vocabulary = DictationVocabulary(store: store)
        vocabulary.seedClaudeIfNeeded()
        #expect(vocabulary.words == ["Mine", "Claude"])
        vocabulary.remove("Claude")
        vocabulary.seedClaudeIfNeeded()
        #expect(vocabulary.words == ["Mine"])
    }

    @Test func claudeSeedWritesNothingWithoutTheKey() {
        let store = InMemoryStore()
        DictationVocabulary(store: store).seedClaudeIfNeeded()
        #expect(store.string(forKey: DictationDefaultsKey.customWords) == nil)
        #expect(store.bool(forKey: DictationDefaultsKey.claudeSeeded))
    }

    @Test func theSameAccountNameSeedsOnce() {
        let store = InMemoryStore()
        store.set("", forKey: DictationDefaultsKey.customWords)
        let vocabulary = DictationVocabulary(store: store)
        vocabulary.seedAccountName("Ada Lovelace")
        #expect(vocabulary.words == ["Ada", "Lovelace"])
        vocabulary.remove("Ada")
        vocabulary.seedAccountName("Ada Lovelace")
        #expect(vocabulary.words == ["Lovelace"])
        #expect(store.string(forKey: DictationDefaultsKey.accountNameSeeded) == "Ada Lovelace")
    }

    @Test func aNewAccountNameSeedsAgain() {
        let store = InMemoryStore()
        store.set("", forKey: DictationDefaultsKey.customWords)
        let vocabulary = DictationVocabulary(store: store)
        vocabulary.seedAccountName("Ada")
        vocabulary.seedAccountName("Grace")
        #expect(vocabulary.words == ["Ada", "Grace"])
    }

    @Test func anEmailAccountNameIsSkippedAndNotRecorded() {
        let store = InMemoryStore()
        DictationVocabulary(store: store).seedAccountName("a@b.c")
        #expect(store.string(forKey: DictationDefaultsKey.accountNameSeeded) == nil)
    }
}

@Suite struct ContextTermTests {
    @Test func aRunOfCapitalizedTokensJoinsAndJargonQualifies() {
        let terms = DictationContextTerms.extract(from: "see Hello World. from snake_case and API2 with iPhone")
        #expect(terms == ["Hello World", "snake_case", "API2", "iPhone"])
    }

    @Test func aSingleOrdinaryCapitalizedWordDoesNot() {
        #expect(DictationContextTerms.extract(from: "the Alpha dog").isEmpty)
    }

    @Test func edgePunctuationIsTrimmed() {
        #expect(DictationContextTerms.extract(from: "(iPhone), \"snake_case\"") == ["iPhone", "snake_case"])
    }

    @Test func anAllCapsTokenMustBe2To6WithALetter() {
        #expect(DictationContextTerms.extract(from: "x ABCDEF x") == ["ABCDEF"])
        #expect(DictationContextTerms.extract(from: "x ABCDEFG x").isEmpty)
        #expect(DictationContextTerms.extract(from: "x 1234 x").isEmpty)
    }

    @Test func atMost12Terms() {
        let text = (10..<40).map { "T\($0) x" }.joined(separator: " ")
        #expect(DictationContextTerms.extract(from: text).count == 12)
    }

    @Test func termsDedupeByLowercase() {
        #expect(DictationContextTerms.extract(from: "foo_bar x FOO_BAR") == ["foo_bar"])
    }

    @Test func aTermOver60CharactersIsDropped() {
        let fits = "a_" + String(repeating: "b", count: 58)
        #expect(DictationContextTerms.extract(from: fits) == [fits])
        #expect(DictationContextTerms.extract(from: fits + "b").isEmpty)
    }

    @Test func emptyTextHasNoTerms() {
        #expect(DictationContextTerms.extract(from: "").isEmpty)
    }
}
