import Foundation

/// The writing system of a heard word, as far as the ears filter needs it.
public enum EarsScript: String, Hashable, Sendable, CaseIterable {
    case latin, cyrillic, greek, arabic, hebrew, thaana, devanagari, bengali, gurmukhi, gujarati, oriya, tamil, telugu, kannada, malayalam, sinhala
    case thai, lao, khmer, myanmar, georgian, armenian, ethiopic, hangul, kana, han
}

public enum EarsLanguage {
    public enum Dropped: String, Sendable, Equatable {
        case edges = "the edges"
        case wholePress = "the whole press"
    }

    public static func logLine(_ dropped: Dropped) -> String { "ears: removed words written in a script the user doesn't read (\(dropped.rawValue))" }

    /// The scripts a language is written in, by its base code. Anything not listed is written in Latin.
    public static func scripts(forLanguage code: String) -> Set<EarsScript> {
        let base = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? code.lowercased()
        switch base {
        case "ru", "uk", "be", "bg", "mk", "kk", "ky", "mn", "tg", "tt", "ba", "cv": return [.cyrillic]
        case "sr": return [.cyrillic, .latin]
        case "el": return [.greek]
        case "ar", "fa", "ur", "ps", "sd", "ug", "ckb", "ks": return [.arabic]
        case "dv": return [.thaana]
        case "he", "yi": return [.hebrew]
        case "hi", "mr", "ne", "sa", "bho", "mai", "kok", "doi": return [.devanagari]
        case "bn", "as", "mni": return [.bengali]
        case "pa": return [.gurmukhi]
        case "gu": return [.gujarati]
        case "or": return [.oriya]
        case "ta": return [.tamil]
        case "te": return [.telugu]
        case "kn": return [.kannada]
        case "ml": return [.malayalam]
        case "si": return [.sinhala]
        case "th": return [.thai]
        case "lo": return [.lao]
        case "km": return [.khmer]
        case "my": return [.myanmar]
        case "zh", "yue", "cmn", "wuu": return [.han]
        case "ja": return [.han, .kana]
        case "ko": return [.hangul, .han]
        case "hy": return [.armenian]
        case "ka": return [.georgian]
        case "am", "ti": return [.ethiopic]
        default: return [.latin]
        }
    }

    /// Nil for anything that is not a letter of a known script: digits, punctuation, symbols, emoji.
    public static func script(of scalar: Unicode.Scalar) -> EarsScript? {
        guard scalar.properties.isAlphabetic else { return nil }
        switch scalar.value {
        case 0x0041...0x024F, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xFF21...0xFF5A: return .latin
        case 0x0370...0x03FF, 0x1F00...0x1FFF: return .greek
        case 0x0400...0x052F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F: return .cyrillic
        case 0x0530...0x058F: return .armenian
        case 0x0590...0x05FF, 0xFB1D...0xFB4F: return .hebrew
        case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return .arabic
        case 0x0780...0x07BF: return .thaana
        case 0x0900...0x097F, 0xA8E0...0xA8FF: return .devanagari
        case 0x0980...0x09FF: return .bengali
        case 0x0A00...0x0A7F: return .gurmukhi
        case 0x0A80...0x0AFF: return .gujarati
        case 0x0B00...0x0B7F: return .oriya
        case 0x0B80...0x0BFF: return .tamil
        case 0x0C00...0x0C7F: return .telugu
        case 0x0C80...0x0CFF: return .kannada
        case 0x0D00...0x0D7F: return .malayalam
        case 0x0D80...0x0DFF: return .sinhala
        case 0x0E00...0x0E7F: return .thai
        case 0x0E80...0x0EFF: return .lao
        case 0x1000...0x109F: return .myanmar
        case 0x10A0...0x10FF, 0x2D00...0x2D2F: return .georgian
        case 0x1200...0x139F: return .ethiopic
        case 0x1780...0x17FF: return .khmer
        case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: return .hangul
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: return .kana
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F: return .han
        default: return nil
        }
    }

    /// The script of a word's first letter; nil for a word with none.
    public static func script(ofWord word: Substring) -> EarsScript? { word.unicodeScalars.lazy.compactMap(script(of:)).first }

    /// Every script with a letter in the text: one letter is enough.
    public static func scripts(in text: String) -> Set<EarsScript> { Set(text.unicodeScalars.compactMap(script(of:))) }

    /// The scripts a press may use: Latin; any script heard in at least two of the remembered presses; and the scripts
    /// of the picked languages and of the Mac's own and keyboard languages.
    public static func allowedScripts(languages: [String], history: [[String]], systemLanguages: [String]) -> Set<EarsScript> {
        var allowed: Set<EarsScript> = [.latin]
        allowed.formUnion(HeardScripts.recurring(in: history))
        for language in languages + systemLanguages { allowed.formUnion(scripts(forLanguage: language)) }
        return allowed
    }

    /// The transcript with stray-script words removed, and what was dropped. With no languages there is nothing to judge, so it is unchanged.
    public static func filter(_ transcript: String, languages: [String]) -> (text: String, dropped: Dropped?) {
        guard !languages.isEmpty else { return (transcript, nil) }
        return filter(transcript, allowed: languages.reduce(into: Set<EarsScript>([.latin])) { $0.formUnion(scripts(forLanguage: $1)) })
    }

    /// Scripts written densely, where one word can hold many syllables.
    static let denseScripts: Set<EarsScript> = [.thai, .lao, .khmer, .myanmar, .kana, .han]
    /// More than this much stray weight and no kept word keeps the press as heard.
    public static let wholePressWeightLimit = 6
    /// At most this many stray words are trimmed from the edges.
    public static let edgeTrimLimit = 2

    /// A word is stray when it has letters and none of them is in an allowed script.
    static func isStray(_ word: Substring, allowed: Set<EarsScript>) -> Bool {
        let scripts = Set(word.unicodeScalars.compactMap(script(of:)))
        return !scripts.isEmpty && scripts.isDisjoint(with: allowed)
    }

    /// A stray word's weight: 1, or half its dense-script letters rounded up.
    static func strayWeight(_ word: Substring) -> Int {
        let dense = word.unicodeScalars.filter { script(of: $0).map(denseScripts.contains) ?? false }.count
        return dense == 0 ? 1 : max(1, (dense + 1) / 2)
    }

    /// The edge filter over a given allowed set. Latin is always allowed. Nothing stray: the text as it was. No word
    /// with an allowed letter: the whole press goes when the stray weight is at most 6, else it is kept as heard.
    /// Otherwise stray words are trimmed from the start and the end, neutral words (no letters) stopping the trim; the
    /// trim stands only when it removed every stray word and at most two of them, else the text is kept as it was.
    public static func filter(_ transcript: String, allowed: Set<EarsScript>) -> (text: String, dropped: Dropped?) {
        let allowed = allowed.union([.latin])
        let words = transcript.split(whereSeparator: \.isWhitespace)
        let stray = words.filter { isStray($0, allowed: allowed) }
        guard !stray.isEmpty else { return (transcript, nil) }
        let hasKeptWord = words.contains { !isStray($0, allowed: allowed) && script(ofWord: $0) != nil }
        guard hasKeptWord else {
            let weight = stray.reduce(0) { $0 + strayWeight($1) }
            return weight <= wholePressWeightLimit ? ("", .wholePress) : (transcript, nil)
        }
        var kept = words[...]
        var removed = 0
        while let first = kept.first, isStray(first, allowed: allowed) { kept = kept.dropFirst(); removed += 1 }
        while let last = kept.last, isStray(last, allowed: allowed) { kept = kept.dropLast(); removed += 1 }
        guard removed == stray.count, removed <= edgeTrimLimit else { return (transcript, nil) }
        return (kept.joined(separator: " "), .edges)
    }
}
