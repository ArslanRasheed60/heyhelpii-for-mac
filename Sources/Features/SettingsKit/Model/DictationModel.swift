import Foundation

/// settings "Dictation". Same keys as DictationKit's `DictationSettingsModel`; this one drives the page drawn with
/// HelpiiDesign's controls.
@MainActor
public final class DictationPageModel: ObservableObject {
    public static let wordLimit = 50
    /// Longer words are skipped.
    public static let wordLengthLimit = 60
    public static let defaultWords = "HeyHelpii\nClaude"
    public static let multiLanguageSentinel = "multi"

    @Published public private(set) var isAutoDetectEnabled: Bool
    @Published public private(set) var selectedLanguageCode: String
    @Published public private(set) var words: [String]
    @Published public var languageSearchText = ""
    @Published public var draftWord = ""

    public let languages: [SettingsLanguage]
    private let store: SettingsKeyValueStore

    public init(store: SettingsKeyValueStore, languages: [SettingsLanguage]) {
        self.store = store
        self.languages = languages
        isAutoDetectEnabled = store.bool(forKey: SettingsKey.dictationAutoDetect) ?? true
        selectedLanguageCode = store.string(forKey: SettingsKey.dictationLanguage) ?? "en"
        words = Self.parse(store.string(forKey: SettingsKey.dictationCustomWords) ?? Self.defaultWords)
    }

    public func pageAppeared() {
        if selectedLanguageCode == Self.multiLanguageSentinel {
            selectedLanguageCode = "en"
            store.set("en", forKey: SettingsKey.dictationLanguage)
        }
    }

    public var visibleLanguages: [SettingsLanguage] {
        SettingsLanguageFilter.filter(languages, query: languageSearchText)
            .sorted { $0.name.caseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public var noMatchesText: String? { visibleLanguages.isEmpty ? "No languages match \"\(languageSearchText)\"." : nil }
    public var isDraftEmpty: Bool { draftWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public func setAutoDetect(_ enabled: Bool) {
        isAutoDetectEnabled = enabled
        store.set(enabled, forKey: SettingsKey.dictationAutoDetect)
    }

    public func selectLanguage(_ code: String) {
        guard code != selectedLanguageCode else { return }
        selectedLanguageCode = code
        store.set(code, forKey: SettingsKey.dictationLanguage)
    }

    /// The parsed list plus the word is written back, and the word counts as added only when the parsed list grew, so a
    /// duplicate (any case), an over-long word or a 51st word changes nothing and leaves the draft alone.
    public func addDraftWord() {
        let word = draftWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        let rewritten = (words + [word]).joined(separator: "\n")
        guard Self.parse(rewritten).count != words.count else { return }
        write(Self.parse(rewritten))
        draftWord = ""
    }

    /// Every spelling of the word goes, whatever its case.
    public func removeWord(_ word: String) {
        write(words.filter { $0.caseInsensitiveCompare(word) != .orderedSame })
    }

    private func write(_ newWords: [String]) {
        words = newWords
        store.set(newWords.joined(separator: "\n"), forKey: SettingsKey.dictationCustomWords)
    }

    /// Dictation's own reading of the saved text: split at line breaks and commas, trimmed, empty or over-60 words
    /// skipped, duplicates dropped whatever their case, at most 50.
    static func parse(_ text: String) -> [String] {
        var words: [String] = []
        var seen = Set<String>()
        for piece in text.components(separatedBy: CharacterSet(charactersIn: "\n,")) {
            let word = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, word.count <= wordLengthLimit, seen.insert(word.lowercased()).inserted else { continue }
            words.append(word)
            if words.count >= wordLimit { break }
        }
        return words
    }
}
