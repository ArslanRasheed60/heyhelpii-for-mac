import Testing
@testable import DictationKitUI

@Suite struct DictationSettingsOrderTests {
    @Test func dictionaryComesAboveLanguage() {
        #expect(DictationSettingsContent.sectionOrder == [.dictionary, .language])
    }
}
