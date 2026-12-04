import Combine
import Foundation

/// The dictation settings page's state.
@MainActor
public final class DictationSettingsModel: ObservableObject {
    public static let dimmedLanguageListOpacity = 0.35
    public static let dimAnimationDuration = 0.2
    public static let disabledAddOpacity = 0.5

    @Published public var languageSearchText = ""
    @Published public var draftWord = ""
    @Published public private(set) var isAutoDetectEnabled: Bool
    @Published public private(set) var selectedLanguageCode: String
    @Published public private(set) var words: [String]

    private let settings: DictationLanguageSettings
    private let vocabulary: DictationVocabulary
    private let hasLocalRecognizer: (String) -> Bool

    /// Parameter hasLocalRecognizer: whether this Mac has a recognizer for a catalog code, so the page can mark the
    /// ones that do not. The default treats every code as available.
    public init(store: any DictationKeyValueStore, hasLocalRecognizer: @escaping (String) -> Bool = { _ in true }) {
        settings = DictationLanguageSettings(store: store)
        vocabulary = DictationVocabulary(store: store)
        self.hasLocalRecognizer = hasLocalRecognizer
        isAutoDetectEnabled = settings.isAutoDetectEnabled
        selectedLanguageCode = settings.selectedCode
        words = vocabulary.words
    }

    /// And picks up changes made elsewhere such as a learned word.
    public func pageAppeared() {
        settings.normalizeStoredCodeForSettings()
        selectedLanguageCode = settings.selectedCode
        isAutoDetectEnabled = settings.isAutoDetectEnabled
        words = vocabulary.words
    }

    public var visibleLanguages: [DictationLanguage] {
        DictationLanguageCatalog.filter(DictationLanguageCatalog.pickerOrder, query: languageSearchText)
    }

    /// `No languages match "<query>"`, shown with the query as typed but trimmed the way the filter trims it.
    public var emptyResultsText: String? {
        visibleLanguages.isEmpty ? DictationCopy.settingsNoLanguagesMatch(languageSearchText.trimmingCharacters(in: .whitespaces)) : nil
    }

    /// The list is at 0.35 and takes no clicks while auto-detect is on.
    public var languageListOpacity: Double {
        isAutoDetectEnabled ? Self.dimmedLanguageListOpacity : 1
    }

    public var isLanguageListEnabled: Bool {
        !isAutoDetectEnabled
    }

    public func isLanguageAvailableLocally(_ language: DictationLanguage) -> Bool {
        hasLocalRecognizer(language.code)
    }

    public func isSelected(_ language: DictationLanguage) -> Bool {
        language.code == selectedLanguageCode
    }

    public func setAutoDetect(_ enabled: Bool) {
        settings.isAutoDetectEnabled = enabled
        isAutoDetectEnabled = enabled
    }

    public func selectLanguage(_ language: DictationLanguage) {
        guard language.code != selectedLanguageCode else { return }
        settings.selectedCode = language.code
        selectedLanguageCode = language.code
    }

    public var isDraftEmpty: Bool {
        draftWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var addButtonOpacity: Double {
        isDraftEmpty ? Self.disabledAddOpacity : 1
    }

    /// The draft clears whether or not the list grew.
    public func addDraftWord() {
        guard !isDraftEmpty else { return }
        vocabulary.addFromSettings(draftWord)
        words = vocabulary.words
        draftWord = ""
    }

    public func removeWord(_ word: String) {
        vocabulary.removeFromSettings(word)
        words = vocabulary.words
    }
}
