import Testing

@testable import VoiceKit

@Suite struct MacVoiceChoiceTests {
    private func voice(_ id: String, _ name: String, _ language: String, _ quality: SystemVoiceInfo.Quality) -> MacVoiceChoice.Candidate {
        MacVoiceChoice.Candidate(identifier: id, name: name, language: language, quality: quality)
    }

    @Test func premiumBeatsEnhancedBeatsPlain() {
        let plain = voice("plain", "Samantha", "en-US", .standard)
        let enhanced = voice("enhanced", "Ava", "en-US", .enhanced)
        let premium = voice("premium", "Zoe", "en-US", .premium)
        #expect(MacVoiceChoice.best(from: [plain, enhanced, premium], language: "en-US") == "premium")
        #expect(MacVoiceChoice.best(from: [plain, enhanced], language: "en-US") == "enhanced")
        #expect(MacVoiceChoice.best(from: [plain], language: "en-US") == "plain")
    }

    @Test func onlyTheSpokenLanguageIsPicked() {
        let german = voice("de", "Anna", "de-DE", .premium)
        let english = voice("en", "Ava", "en-US", .standard)
        #expect(MacVoiceChoice.best(from: [german, english], language: "en-US") == "en")
        #expect(MacVoiceChoice.best(from: [german, english], language: "de-DE") == "de")
        #expect(MacVoiceChoice.best(from: [german], language: "fr-FR") == nil)
    }

    @Test func theLanguagesOwnRegionWinsAmongEquals() {
        let british = voice("gb", "Daniel", "en-GB", .enhanced)
        let american = voice("us", "Evan", "en-US", .enhanced)
        #expect(MacVoiceChoice.best(from: [british, american], language: "en-US") == "us")
        #expect(MacVoiceChoice.best(from: [british, american], language: "en-GB") == "gb")
        // Quality still comes first: a better voice from another region beats a plainer one from this region.
        let premiumBritish = voice("gb-premium", "Jamie", "en-GB", .premium)
        #expect(MacVoiceChoice.best(from: [premiumBritish, american], language: "en-US") == "gb-premium")
    }

    @Test func theSystemDefaultBreaksATie() {
        let eddy = voice("eddy", "Eddy", "en-US", .standard)
        let samantha = voice("samantha", "Samantha", "en-US", .standard)
        #expect(MacVoiceChoice.best(from: [eddy, samantha], language: "en-US") == "eddy")
        #expect(MacVoiceChoice.best(from: [eddy, samantha], language: "en-US", systemDefault: "samantha") == "samantha")
    }

    @Test func noveltyVoicesAreSkippedInAnyLanguage() {
        let novelties = ["Albert", "Bad News", "Bahh", "Bells", "Boing", "Bubbles", "Cellos", "Wobble", "Fred", "Good News", "Jester",
                         "Junior", "Organ", "Pipe Organ", "Superstar", "Ralph", "Trinoids", "Whisper", "Zarvox", "Deranged", "Hysterical"]
        for name in novelties { #expect(MacVoiceChoice.isNovelty(name: name), "\(name)") }
        #expect(!MacVoiceChoice.isNovelty(name: "Samantha"))
        #expect(!MacVoiceChoice.isNovelty(name: "Frederic"))
        let odd = novelties.enumerated().map { voice("n\($0.offset)", $0.element, "en-US", .premium) }
        #expect(MacVoiceChoice.best(from: odd, language: "en-US") == nil)
        #expect(MacVoiceChoice.best(from: odd + [voice("real", "Ava", "en-US", .standard)], language: "en-US") == "real")
        #expect(MacVoiceChoice.best(from: [voice("de-novelty", "Bubbles", "de-DE", .premium)], language: "de-DE") == nil)
    }

    @Test func nothingInstalledPicksNothing() {
        #expect(MacVoiceChoice.best(from: [], language: "en-US") == nil)
    }

    @Test func theTargetLanguageComesFromTheSpokenLanguagesFirst() {
        #expect(MacVoiceChoice.targetLanguage(spoken: ["de", "en"], preferred: ["fr-FR"]) == "de")
        #expect(MacVoiceChoice.targetLanguage(spoken: [], preferred: ["fr-FR", "en-GB"]) == "fr-FR")
        #expect(MacVoiceChoice.targetLanguage(spoken: ["en"], preferred: ["en-GB"]) == "en-US")
        #expect(MacVoiceChoice.targetLanguage(spoken: [], preferred: ["en"]) == "en-US")
        #expect(MacVoiceChoice.targetLanguage(spoken: [], preferred: ["en-GB"]) == "en-GB")
        #expect(MacVoiceChoice.targetLanguage(spoken: ["zh-Hans"], preferred: []) == "zh-CN")
        #expect(MacVoiceChoice.targetLanguage(spoken: ["zh-Hant"], preferred: []) == "zh-TW")
        #expect(MacVoiceChoice.targetLanguage(spoken: [], preferred: []) == nil)
    }

    @Test func languageTagsAreReadWithUnderscoresAndScripts() {
        let chinese = voice("zh", "Tingting", "zh_CN", .enhanced)
        #expect(MacVoiceChoice.best(from: [chinese], language: "zh-Hans-CN") == "zh")
        let chineseParts = MacVoiceChoice.parts(of: "zh-Hans-CN")
        #expect([chineseParts.base, chineseParts.script, chineseParts.region] == ["zh", "hans", "cn"])
        let spanishParts = MacVoiceChoice.parts(of: "es-419")
        #expect([spanishParts.base, spanishParts.script, spanishParts.region] == ["es", nil, "419"])
    }
}
