import Testing
@testable import OnboardingKit

@Suite struct DiscoveryChannelTests {
    @Test func theChannelsAreOfferedInOrderByTheirWords() {
        #expect(DiscoveryChannel.allCases.count == 13)
        #expect(DiscoveryChannel.allCases.first?.title == "Instagram Ad")
        #expect(DiscoveryChannel.allCases.last?.title == "Other")
    }
}

@Suite struct LanguageSectionTests {
    private let languages: [(code: String, name: String)] = [("en", "English"), ("fr", "French"), ("ur", "Urdu")]

    @Test func suggestedAndMoreWithoutASearch() {
        let sections = PreSignInIntroFlow.languageSections(languages, preferredCodes: ["fr-CA"], query: "")
        #expect(sections.map(\.title) == ["Suggested for you", "More languages"])
        #expect(sections[0].languages.map(\.code) == ["fr"])
        #expect(sections[1].languages.map(\.code) == ["en", "ur"])
    }

    @Test func noHeadingsWithoutSuggestionsOrDuringASearch() {
        #expect(PreSignInIntroFlow.languageSections(languages, preferredCodes: [], query: "").map(\.title) == [nil])
        let found = PreSignInIntroFlow.languageSections(languages, preferredCodes: ["fr"], query: "ur")
        #expect(found.map(\.title) == [nil])
        #expect(found[0].languages.map(\.code) == ["ur"])
    }
}
