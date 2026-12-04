import Foundation

/// `VoiceLanguageCatalog`: the 133 languages, the top list, the selection rule and the normalization.
public enum VoiceLanguageCatalog {
    public struct Language: Sendable, Equatable, Identifiable {
        public let code: String
        public let name: String
        public var id: String { code }
    }

    /// Nil when empty or the same as its English name. Scripts with case get a capital first letter (Latin, Greek,
    /// Cyrillic and Armenian ranges).
    public static func nativeName(code: String, englishName: String) -> String? {
        guard let raw = Locale(identifier: code).localizedString(forIdentifier: code)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        let english = Locale(identifier: "en").localizedString(forIdentifier: code) ?? ""
        guard raw.caseInsensitiveCompare(english) != .orderedSame, raw.caseInsensitiveCompare(englishName) != .orderedSame else { return nil }
        guard let scalar = raw.unicodeScalars.first?.value else { return nil }
        let hasCase = (0x41...0x24F).contains(scalar) || (0x1E00...0x1EFF).contains(scalar) || (0x370...0x3FF).contains(scalar) || (0x400...0x58F).contains(scalar)
        return hasCase ? raw.prefix(1).uppercased() + raw.dropFirst() : raw
    }

    public static let selectionLimit = 5  // settings, "Up to 5 languages"
    public static let defaultTopCodes = ["en", "es", "fr", "de", "pt", "it", "hi", "ja", "ko", "zh-Hans", "ar", "ru"]

    private static let table: [(String, String)] = [
        ("ace-Arab", "Acehnese (Arabic script)"), ("af", "Afrikaans"), ("ak", "Akan"), ("sq", "Albanian"),
        ("am", "Amharic"), ("ar", "Arabic"), ("ar-Latn", "Arabic (Latin script)"), ("hy", "Armenian"),
        ("as", "Assamese"), ("awa", "Awadhi"), ("az", "Azerbaijani"), ("ban", "Balinese"), ("bjn-Latn", "Banjar"),
        ("bjn-Arab", "Banjar (Arabic script)"), ("ba", "Bashkir"), ("eu", "Basque"), ("be", "Belarusian"),
        ("bem", "Bemba"), ("bn", "Bengali"), ("bho", "Bhojpuri"), ("bs", "Bosnian"), ("bug", "Buginese"),
        ("bg", "Bulgarian"), ("my", "Burmese"), ("yue", "Cantonese"), ("ca", "Catalan"), ("ceb", "Cebuano"),
        ("ckb", "Central Kurdish"), ("hne", "Chhattisgarhi"), ("zh-Hans", "Chinese (Simplified)"),
        ("zh-Hant", "Chinese (Traditional)"), ("crh", "Crimean Tatar"), ("hr", "Croatian"), ("cs", "Czech"),
        ("da", "Danish"), ("prs", "Dari"), ("nl", "Dutch"), ("dyu", "Dyula"), ("dz", "Dzongkha"),
        ("arz", "Egyptian Arabic"), ("en", "English"), ("et", "Estonian"), ("fil", "Filipino"), ("fi", "Finnish"),
        ("fr", "French"), ("fuv", "Fulfulde"), ("gl", "Galician"), ("lg", "Ganda"), ("ka", "Georgian"),
        ("de", "German"), ("el", "Greek"), ("gn", "Guarani"), ("gu", "Gujarati"), ("ht", "Haitian Creole"),
        ("ha", "Hausa"), ("he", "Hebrew"), ("hi", "Hindi"), ("hu", "Hungarian"), ("is", "Icelandic"),
        ("ig", "Igbo"), ("ilo", "Ilocano"), ("id", "Indonesian"), ("it", "Italian"), ("ja", "Japanese"),
        ("jv", "Javanese"), ("kab", "Kabyle"), ("kam", "Kamba"), ("kn", "Kannada"),
        ("ks-Arab", "Kashmiri (Arabic script)"), ("ks-Deva", "Kashmiri (Devanagari)"), ("kk", "Kazakh"),
        ("km", "Khmer"), ("ki", "Kikuyu"), ("rw", "Kinyarwanda"), ("kg", "Kongo"), ("ko", "Korean"),
        ("ky", "Kyrgyz"), ("lo", "Lao"), ("ltg", "Latgalian"), ("lv", "Latvian"), ("ln", "Lingala"),
        ("lt", "Lithuanian"), ("lb", "Luxembourgish"), ("mk", "Macedonian"), ("mag", "Magahi"),
        ("mai", "Maithili"), ("ms", "Malay"), ("ml", "Malayalam"), ("mt", "Maltese"), ("mni", "Manipuri"),
        ("mr", "Marathi"), ("min", "Minangkabau"), ("min-Arab", "Minangkabau (Arabic script)"), ("lus", "Mizo"),
        ("mn", "Mongolian"), ("ne", "Nepali"), ("nso", "Northern Sotho"), ("nb", "Norwegian Bokmål"),
        ("nn", "Norwegian Nynorsk"), ("ny", "Nyanja"), ("oc", "Occitan"), ("or", "Odia"), ("pag", "Pangasinan"),
        ("ps", "Pashto"), ("fa", "Persian"), ("pl", "Polish"), ("pt", "Portuguese"), ("pa", "Punjabi"),
        ("ro", "Romanian"), ("ru", "Russian"), ("sat", "Santali"), ("sr", "Serbian"), ("sd", "Sindhi"),
        ("si", "Sinhala"), ("sk", "Slovak"), ("sl", "Slovenian"), ("so", "Somali"), ("azb", "South Azerbaijani"),
        ("st", "Southern Sotho"), ("es", "Spanish"), ("sw", "Swahili"), ("ss", "Swati"), ("sv", "Swedish"),
        ("tg", "Tajik"), ("ta", "Tamil"), ("te", "Telugu"), ("th", "Thai"), ("ti", "Tigrinya"), ("tr", "Turkish"),
        ("ur", "Urdu"), ("ug", "Uyghur"), ("uz", "Uzbek"), ("vi", "Vietnamese"),
    ]

    public static let all: [Language] = table.map { Language(code: $0.0, name: $0.1) }

    public static func name(forCode code: String) -> String? {
        table.first { $0.0 == code }?.1
    }

    /// Search field filter: trimmed, case-insensitive, on name and code.
    public static func matching(_ query: String) -> [Language] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return all }
        return all.filter { $0.name.lowercased().contains(trimmed) || $0.code.lowercased().contains(trimmed) }
    }

    /// `no`→`nb`, `tl`→`fil`, `iw`→`he`, `in`→`id`, `zh`→`zh-Hans`; regions TW, HK, MO → `zh-Hant`.
    public static func normalize(languageCode: String, regionCode: String? = nil) -> String {
        let base = languageCode.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? languageCode
        switch base.lowercased() {
        case "no": return "nb"
        case "tl": return "fil"
        case "iw": return "he"
        case "in": return "id"
        case "zh":
            if languageCode.contains("Hant") { return "zh-Hant" }
            if languageCode.contains("Hans") { return "zh-Hans" }
            let region = regionCode ?? languageCode.split(whereSeparator: { $0 == "-" || $0 == "_" }).dropFirst().last.map(String.init)
            return ["TW", "HK", "MO"].contains(region?.uppercased() ?? "") ? "zh-Hant" : "zh-Hans"
        default:
            return table.contains { $0.0 == languageCode } ? languageCode : base.lowercased()
        }
    }

    /// Hints for the language step, from the system's preferred languages. Known codes only, in preference order, then
    /// the default top list.
    public static func suggestions(preferredLanguages: [String] = Locale.preferredLanguages) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for code in preferredLanguages.map({ normalize(languageCode: $0) }) + defaultTopCodes {
            guard name(forCode: code) != nil, seen.insert(code).inserted else { continue }
            result.append(code)
        }
        return result
    }
}

/// The Voice page's language picker rules. Empty codes mean automatic. settings, Voice group 2
public struct VoiceLanguageSelection: Sendable, Equatable {
    public private(set) var codes: [String]
    public private(set) var isChoosingLanguages = false
    public private(set) var limitReached = false

    public init(codes: [String] = []) {
        self.codes = codes
    }

    public var isAutomatic: Bool { codes.isEmpty && !isChoosingLanguages }

    public mutating func setAutomatic(_ automatic: Bool) {
        limitReached = false
        isChoosingLanguages = !automatic
        if automatic { codes = [] }
    }

    public mutating func toggle(_ code: String) {
        if let index = codes.firstIndex(of: code) {
            codes.remove(at: index)
            limitReached = false
        } else if codes.count < VoiceLanguageCatalog.selectionLimit {
            codes.append(code)
            limitReached = false
        } else {
            limitReached = true
        }
    }
}
