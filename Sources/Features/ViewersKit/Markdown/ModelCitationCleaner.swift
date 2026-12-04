import Foundation

/// Takes the model's in-band citation and entity markers out of its text before it is shown. A marker runs from U+E200
/// to U+E201; an `entity` marker (`entity` U+E202 a JSON array) becomes its second element, any other is dropped along
/// with the spaces before it. Stray U+E200–U+E2FF characters go. Then `[text](turnNsearchN)` links keep their text and
/// `citeturnN…` runs go.
public enum ModelCitationCleaner {
    static let start: Character = "\u{E200}"
    static let end: Character = "\u{E201}"
    static let separator: Character = "\u{E202}"

    static let turnLink = try? NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(turn\d+(?:search|news|view|fetch|open|image|file)\d+\)"#)
    static let citeRun = try? NSRegularExpression(pattern: #"\s*(?:file)?cite(?:\s*turn\d+(?:search|news|view|fetch|open|image|file)\d+)+"#)

    static func isSpecial(_ scalar: Unicode.Scalar) -> Bool { (0xE200...0xE2FF).contains(scalar.value) }

    public static func clean(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isSpecial) else { return post(text) }
        var out = ""
        out.reserveCapacity(text.count)
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c == start {
                guard let e = text[i...].firstIndex(of: end) else { break }
                if let name = decode(String(text[text.index(after: i)..<e])) {
                    out.append(name)
                } else {
                    while out.last == " " { out.removeLast() }
                }
                i = text.index(after: e)
            } else {
                if !c.unicodeScalars.contains(where: isSpecial) { out.append(c) }
                i = text.index(after: i)
            }
        }
        return post(out)
    }

    static func decode(_ token: String) -> String? {
        let parts = token.split(separator: separator, maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 2, parts[0] == "entity", let data = parts[1].data(using: .utf8),
            let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any], array.count >= 2, let name = array[1] as? String
        else { return nil }
        return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name
    }

    static func post(_ input: String) -> String {
        var s = input
        if s.contains("](turn"), let turnLink {
            s = turnLink.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1")
        }
        if s.contains("turn"), s.contains("cite"), let citeRun {
            return citeRun.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        return s
    }
}
