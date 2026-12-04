import Foundation

/// The dictionary as one raw string.
public enum DictationCustomVocabulary {
    public static let defaultRawWords = "HeyHelpii\nClaude"
    public static let maxWords = 50
    public static let maxWordLength = 60
    public static let tutorialWords = ["Claude", "HeyHelpii"]

    /// Split on newline and comma, trim, skip empty or over 60 characters, case-insensitive dedupe, at most 50.
    public static func parse(_ raw: String) -> [String] {
        var words: [String] = []
        var seen = Set<String>()
        for piece in raw.components(separatedBy: CharacterSet(charactersIn: "\n,")) {
            let word = piece.trimmedForDictation
            guard !word.isEmpty, word.count <= maxWordLength else { continue }
            guard seen.insert(word.lowercased()).inserted else { continue }
            words.append(word)
            if words.count >= maxWords { break }
        }
        return words
    }

    /// Trim; at most 60; not already present; append with a newline.
    public static func adding(_ word: String, to raw: String) -> (raw: String, added: Bool) {
        let trimmed = word.trimmedForDictation
        guard !trimmed.isEmpty, trimmed.count <= maxWordLength else { return (raw, false) }
        let lowered = trimmed.lowercased()
        guard !parse(raw).contains(where: { $0.lowercased() == lowered }) else { return (raw, false) }
        let separator = raw.isEmpty || raw.hasSuffix("\n") ? "" : "\n"
        return (raw + separator + trimmed, true)
    }

    /// Per line and comma-aware, so `Foo, Bar` keeps `Bar`. A line left blank goes away.
    public static func removing(_ word: String, from raw: String) -> String {
        let target = word.trimmedForDictation.lowercased()
        guard !target.isEmpty else { return raw }
        let lines: [String] = raw.components(separatedBy: "\n").compactMap { line in
            let kept = line.components(separatedBy: ",").filter {
                $0.trimmingCharacters(in: .whitespaces).lowercased() != target
            }
            if kept.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { return nil }
            return kept.joined(separator: ",")
        }
        return lines.joined(separator: "\n")
    }

    /// The settings page rewrites its parsed list plus the word, so a duplicate or a 51st word simply fails to change
    /// the parsed count. Returns whether the list grew.
    public static func addingFromSettings(_ word: String, to raw: String) -> (raw: String, added: Bool) {
        let trimmed = word.trimmedForDictation
        guard !trimmed.isEmpty else { return (raw, false) }
        let words = parse(raw)
        let rewritten = (words + [trimmed]).joined(separator: "\n")
        return (rewritten, parse(rewritten).count != words.count)
    }

    /// Filter with `caseInsensitiveCompare`, rejoin by newline.
    public static func removingFromSettings(_ word: String, from raw: String) -> String {
        parse(raw).filter { $0.caseInsensitiveCompare(word) != .orderedSame }.joined(separator: "\n")
    }

    /// Words for a session. While the onboarding tutorial runs, `Claude` and `HeyHelpii` go first when absent.
    public static func sessionWords(from words: [String], isOnboardingTutorialActive: Bool) -> [String] {
        guard isOnboardingTutorialActive else { return Array(words.prefix(maxWords)) }
        let missing = tutorialWords.filter { !words.contains($0) }
        return Array((missing + words).prefix(maxWords))
    }

    /// The name's first 3 words, cleaned, or none for a name that is really an email.
    public static func accountNameWords(_ name: String) -> [String] {
        let trimmed = name.trimmedForDictation
        guard !trimmed.isEmpty, !trimmed.contains("@") else { return [] }
        let kept = CharacterSet.letters.union(CharacterSet(charactersIn: "-'")).inverted
        let cleaned = trimmed.components(separatedBy: .whitespaces)
            .map { $0.trimmingCharacters(in: kept) }
            .filter { !$0.isEmpty }
        return Array(cleaned.prefix(3))
    }
}

/// The vocabulary bound to its stored key.
public final class DictationVocabulary {
    private let store: any DictationKeyValueStore

    public init(store: any DictationKeyValueStore) {
        self.store = store
    }

    public var rawWords: String {
        get { store.string(forKey: DictationDefaultsKey.customWords) ?? DictationCustomVocabulary.defaultRawWords }
        set { store.set(newValue, forKey: DictationDefaultsKey.customWords) }
    }

    public var words: [String] {
        DictationCustomVocabulary.parse(rawWords)
    }

    @discardableResult
    public func add(_ word: String) -> Bool {
        let result = DictationCustomVocabulary.adding(word, to: rawWords)
        if result.added { rawWords = result.raw }
        return result.added
    }

    public func remove(_ word: String) {
        guard !word.trimmedForDictation.isEmpty else { return }
        rawWords = DictationCustomVocabulary.removing(word, from: rawWords)
    }

    /// The settings page always writes, and the caller clears its draft either way. Returns whether the list grew.
    @discardableResult
    public func addFromSettings(_ word: String) -> Bool {
        guard !word.trimmedForDictation.isEmpty else { return false }
        let result = DictationCustomVocabulary.addingFromSettings(word, to: rawWords)
        rawWords = result.raw
        return result.added
    }

    public func removeFromSettings(_ word: String) {
        rawWords = DictationCustomVocabulary.removingFromSettings(word, from: rawWords)
    }

    public func sessionWords(isOnboardingTutorialActive: Bool) -> [String] {
        DictationCustomVocabulary.sessionWords(from: words, isOnboardingTutorialActive: isOnboardingTutorialActive)
    }

    /// Adds `Claude` once when the words key already exists. From app start.
    public func seedClaudeIfNeeded() {
        guard !store.bool(forKey: DictationDefaultsKey.claudeSeeded) else { return }
        if store.string(forKey: DictationDefaultsKey.customWords) != nil {
            add("Claude")
        }
        store.set(true, forKey: DictationDefaultsKey.claudeSeeded)
    }

    public func seedAccountName(_ name: String?) {
        guard let name else { return }
        let trimmed = name.trimmedForDictation
        guard !trimmed.isEmpty, !trimmed.contains("@") else { return }
        guard store.string(forKey: DictationDefaultsKey.accountNameSeeded) != trimmed else { return }
        for word in DictationCustomVocabulary.accountNameWords(trimmed) {
            add(word)
        }
        store.set(trimmed, forKey: DictationDefaultsKey.accountNameSeeded)
    }
}

public enum DictationContextTerms {
    public static let maxTerms = 12
    public static let minTermLength = 2
    public static let maxTermLength = 60
    private static let edgePunctuation = CharacterSet(charactersIn: ".,;:!?\"'()[]{}")

    public static func extract(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var terms: [String] = []
        var seen = Set<String>()

        func add(_ term: String) {
            let cleaned = term.trimmingCharacters(in: edgePunctuation)
            guard (minTermLength...maxTermLength).contains(cleaned.count) else { return }
            if seen.insert(cleaned.lowercased()).inserted {
                terms.append(cleaned)
            }
        }

        var index = 0
        while index < tokens.count, terms.count < maxTerms {
            if isCapitalized(tokens[index]) {
                var end = index + 1
                while end < tokens.count, isCapitalized(tokens[end]) { end += 1 }
                if end - index >= 2 {
                    add(tokens[index..<end].joined(separator: " "))
                    index = end
                    continue
                }
            }
            if qualifiesAlone(tokens[index]) {
                add(tokens[index])
            }
            index += 1
        }
        return terms
    }

    static func isCapitalized(_ token: String) -> Bool {
        token.first?.isUppercase == true
    }

    static func qualifiesAlone(_ token: String) -> Bool {
        let cleaned = token.trimmingCharacters(in: edgePunctuation)
        guard cleaned.count >= 2 else { return false }
        if cleaned.contains("_") { return true }
        if (2...6).contains(cleaned.count),
           cleaned.allSatisfy({ $0.isUppercase || $0.isNumber }),
           cleaned.contains(where: \.isLetter) {
            return true
        }
        return cleaned.first?.isLowercase == true && cleaned.dropFirst().contains(where: \.isUppercase)
    }
}
