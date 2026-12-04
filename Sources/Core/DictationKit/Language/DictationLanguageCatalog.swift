import Foundation

public struct DictationLanguage: Sendable, Equatable, Hashable, Identifiable {
    public var code: String
    public var displayName: String
    public var nativeName: String?

    public init(code: String, displayName: String, nativeName: String? = nil) {
        self.code = code
        self.displayName = displayName
        self.nativeName = nativeName
    }

    public var id: String { code }

    /// `name, native`, the language cell's accessibility label.
    public var accessibilityLabel: String {
        nativeName.map { "\(displayName), \($0)" } ?? displayName
    }
}

public enum DictationLanguageCatalog {
    public static let autoCode = "multi"
    public static let defaultCode = "en"
    /// The picker's head.
    public static let popularCodes = ["en", "es", "fr", "de", "hi", "zh", "ja", "ko", "pt", "ru", "ar", "it"]

    public static let all: [DictationLanguage] = entries.map {
        DictationLanguage(code: $0.0, displayName: $0.1, nativeName: $0.2)
    }

    public static let selectable: [DictationLanguage] = all.filter { $0.code != autoCode }

    /// Popular first in their fixed order, then the rest by display name.
    public static let pickerOrder: [DictationLanguage] = {
        let byCode = Dictionary(uniqueKeysWithValues: selectable.map { ($0.code, $0) })
        let popular = popularCodes.compactMap { byCode[$0] }
        let popularSet = Set(popularCodes)
        let rest = selectable.filter { !popularSet.contains($0.code) }.sorted { $0.displayName < $1.displayName }
        return popular + rest
    }()

    /// The code, then `en`, then the first entry.
    public static func language(forCode code: String) -> DictationLanguage {
        all.first { $0.code == code } ?? all.first { $0.code == defaultCode } ?? all[0]
    }

    /// Trimmed of spaces and lowercased; names match by substring, the code exactly.
    public static func filter(_ languages: [DictationLanguage], query: String) -> [DictationLanguage] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return languages }
        return languages.filter { language in
            language.displayName.lowercased().contains(needle)
                || language.nativeName?.lowercased().contains(needle) == true
                || language.code.lowercased() == needle
        }
    }

    private static let entries: [(String, String, String?)] = [
        ("multi", "Automatic", "Multilingual"),
        ("af", "Afrikaans", nil),
        ("am", "Amharic", "አማርኛ"),
        ("ar", "Arabic", "العربية"),
        ("hy", "Armenian", "Հայերեն"),
        ("rup", "Aromanian", "Armãneashti"),
        ("as", "Assamese", "অসমীয়া"),
        ("az", "Azerbaijani", "Azərbaycanca"),
        ("be", "Belarusian", "Беларуская"),
        ("bn", "Bengali", "বাংলা"),
        ("bs", "Bosnian", "Bosanski"),
        ("bg", "Bulgarian", "Български"),
        ("my", "Burmese", "မြန်မာ"),
        ("yue", "Cantonese", "粵語"),
        ("kea", "Cape Verdean Creole", "Kabuverdianu"),
        ("ca", "Catalan", "Català"),
        ("ceb", "Cebuano", "Sinugboanon"),
        ("zh", "Chinese", "中文"),
        ("hr", "Croatian", "Hrvatski"),
        ("cs", "Czech", "Čeština"),
        ("da", "Danish", "Dansk"),
        ("nl", "Dutch", "Nederlands"),
        ("en", "English", nil),
        ("et", "Estonian", "Eesti"),
        ("fi", "Finnish", "Suomi"),
        ("fr", "French", "Français"),
        ("gl", "Galician", "Galego"),
        ("ka", "Georgian", "ქართული"),
        ("de", "German", "Deutsch"),
        ("el", "Greek", "Ελληνικά"),
        ("gu", "Gujarati", "ગુજરાતી"),
        ("ha", "Hausa", nil),
        ("he", "Hebrew", "עברית"),
        ("hi", "Hindi", "हिन्दी"),
        ("hu", "Hungarian", "Magyar"),
        ("is", "Icelandic", "Íslenska"),
        ("id", "Indonesian", "Bahasa Indonesia"),
        ("it", "Italian", "Italiano"),
        ("ja", "Japanese", "日本語"),
        ("jv", "Javanese", "Basa Jawa"),
        ("kn", "Kannada", "ಕನ್ನಡ"),
        ("kk", "Kazakh", "Қазақ тілі"),
        ("km", "Khmer", "ខ្មែរ"),
        ("ko", "Korean", "한국어"),
        ("ky", "Kyrgyz", "Кыргызча"),
        ("lv", "Latvian", "Latviešu"),
        ("ln", "Lingala", "Lingála"),
        ("lt", "Lithuanian", "Lietuvių"),
        ("mk", "Macedonian", "Македонски"),
        ("ms", "Malay", "Bahasa Melayu"),
        ("ml", "Malayalam", "മലയാളം"),
        ("mt", "Maltese", "Malti"),
        ("mr", "Marathi", "मराठी"),
        ("mn", "Mongolian", "Монгол"),
        ("ne", "Nepali", "नेपाली"),
        ("no", "Norwegian", "Norsk"),
        ("or", "Odia", "ଓଡ଼ିଆ"),
        ("ps", "Pashto", "پښتو"),
        ("fa", "Persian", "فارسی"),
        ("pl", "Polish", "Polski"),
        ("pt", "Portuguese", "Português"),
        ("pa", "Punjabi", "ਪੰਜਾਬੀ"),
        ("ro", "Romanian", "Română"),
        ("ru", "Russian", "Русский"),
        ("sr", "Serbian", "Српски"),
        ("sd", "Sindhi", "سنڌي"),
        ("si", "Sinhala", "සිංහල"),
        ("sk", "Slovak", "Slovenčina"),
        ("sl", "Slovenian", "Slovenščina"),
        ("so", "Somali", "Soomaali"),
        ("es", "Spanish", "Español"),
        ("sw", "Swahili", "Kiswahili"),
        ("sv", "Swedish", "Svenska"),
        ("tl", "Tagalog", nil),
        ("tg", "Tajik", "Тоҷикӣ"),
        ("ta", "Tamil", "தமிழ்"),
        ("te", "Telugu", "తెలుగు"),
        ("th", "Thai", "ไทย"),
        ("tr", "Turkish", "Türkçe"),
        ("uk", "Ukrainian", "Українська"),
        ("ur", "Urdu", "اردو"),
        ("uz", "Uzbek", "Oʻzbekcha"),
        ("vi", "Vietnamese", "Tiếng Việt"),
        ("yo", "Yoruba", "Yorùbá"),
    ]
}

/// The stored language choice. Keys and defaults.
public final class DictationLanguageSettings {
    private let store: any DictationKeyValueStore

    public init(store: any DictationKeyValueStore) {
        self.store = store
    }

    /// Absent, or not a Bool, means on.
    public var isAutoDetectEnabled: Bool {
        get { store.object(forKey: DictationDefaultsKey.autoDetect) as? Bool ?? true }
        set { store.set(newValue, forKey: DictationDefaultsKey.autoDetect) }
    }

    public var selectedCode: String {
        get { store.string(forKey: DictationDefaultsKey.language) ?? DictationLanguageCatalog.defaultCode }
        set { store.set(newValue, forKey: DictationDefaultsKey.language) }
    }

    /// Auto-detect gives `multi`, otherwise a stored code that is pinnable, otherwise `en`.
    public var effectiveLanguageCode: String {
        if isAutoDetectEnabled { return DictationLanguageCatalog.autoCode }
        let stored = store.string(forKey: DictationDefaultsKey.language)
        if let stored, DictationLanguageCatalog.selectable.contains(where: { $0.code == stored }) { return stored }
        return DictationLanguageCatalog.defaultCode
    }

    /// The settings page resets a stored `multi` when it appears.
    public func normalizeStoredCodeForSettings() {
        if store.string(forKey: DictationDefaultsKey.language) == DictationLanguageCatalog.autoCode {
            selectedCode = DictationLanguageCatalog.defaultCode
        }
    }
}

/// Catalog codes to Apple Speech locales. `multi` has no local equivalent and stays a recorded gap: it follows the
/// Mac's language.
public enum DictationRecognizerLocales {
    public static let fallbackIdentifier = "en-US"

    /// Language tags the recognizer may list a catalog code under, best first.
    private static let aliases: [String: [String]] = [
        "no": ["nb", "no", "nn"],
        "tl": ["fil", "tl"],
        "he": ["he", "iw"],
        "id": ["id", "in"],
        "yue": ["yue", "zh-HK"],
    ]
    /// Where a language has no region matching its own code.
    private static let preferredRegions: [String: String] = [
        "en": "en-US", "es": "es-ES", "pt": "pt-BR", "zh": "zh-CN", "ar": "ar-SA", "hi": "hi-IN", "ja": "ja-JP",
        "ko": "ko-KR", "da": "da-DK", "sv": "sv-SE", "cs": "cs-CZ", "el": "el-GR", "uk": "uk-UA", "vi": "vi-VN",
        "ms": "ms-MY", "he": "he-IL", "ca": "ca-ES", "nb": "nb-NO", "yue": "yue-CN", "fil": "fil-PH",
    ]

    /// The recognizer locale for a catalog code, or nil when this Mac has no local recognizer for it.
    /// Parameters
    /// - supported: `SFSpeechRecognizer.supportedLocales()` identifiers.
    /// - preferred: the Mac's preferred locale identifiers, best first.
    public static func identifier(forCode code: String, supported: [String], preferred: [String]) -> String? {
        let normalized = supported.map(normalize)
        func canonical(_ identifier: String) -> String? {
            let wanted = normalize(identifier)
            return normalized.firstIndex { $0.caseInsensitiveCompare(wanted) == .orderedSame }.map { normalized[$0] }
        }

        if code == DictationLanguageCatalog.autoCode {
            for candidate in preferred {
                if let exact = canonical(candidate) { return exact }
                if let sameLanguage = match(language: languageTag(of: normalize(candidate)), in: normalized, preferred: preferred) {
                    return sameLanguage
                }
            }
            return canonical(fallbackIdentifier) ?? normalized.sorted().first
        }

        for tag in aliases[code] ?? [code] {
            if tag.contains("-") {
                if let exact = canonical(tag) { return exact }
            } else if let found = match(language: tag, in: normalized, preferred: preferred) {
                return found
            }
        }
        return nil
    }

    private static func match(language: String, in supported: [String], preferred: [String]) -> String? {
        let candidates = supported.filter { languageTag(of: $0).caseInsensitiveCompare(language) == .orderedSame }
        guard !candidates.isEmpty else { return nil }
        for preference in preferred.map(normalize) where candidates.contains(preference) {
            return preference
        }
        if let region = preferredRegions[language.lowercased()], candidates.contains(region) { return region }
        let selfRegion = "\(language.lowercased())-\(language.uppercased())"
        if candidates.contains(selfRegion) { return selfRegion }
        return candidates.sorted().first
    }

    private static func normalize(_ identifier: String) -> String {
        identifier.replacingOccurrences(of: "_", with: "-")
    }

    private static func languageTag(of identifier: String) -> String {
        String(identifier.prefix { $0 != "-" })
    }
}
