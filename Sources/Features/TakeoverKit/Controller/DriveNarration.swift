import Foundation

public enum DriveNarration {
    /// The prose of one response, fences removed and whitespace folded. Nil when nothing is left to speak, or when the text is
    /// program text (`say(`, `step(`) that the narrator speaks itself.
    public static func spokenProse(from text: String) -> String? {
        var rest = Substring(text)
        var prose = ""
        while let open = rest.range(of: "```") {
            prose += rest[..<open.lowerBound]
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "```") else {
                rest = ""
                break
            }
            rest = after[close.upperBound...]
        }
        prose += rest
        let folded = prose.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !folded.isEmpty, !folded.contains("say("), !folded.contains("step(") else { return nil }
        return folded
    }
}
