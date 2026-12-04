import Foundation

public enum JobStepMatching {
    /// Words that say nothing about which step this is.
    public static let stopWords: Set<String> = [
        "this", "that", "with", "from", "into", "your", "their", "then", "when", "save", "file", "open", "the", "and",
        "for", "step", "mac", "screen", "folder", "user", "users",
    ]

    public static let minimumWordLength = 4

    /// Lowercased runs of letters, at least 4 long, minus the stop words.
    public static func significantWords(in text: String) -> Set<String> {
        let lowered = text.lowercased()
        let words = lowered.components(separatedBy: CharacterSet.letters.inverted)
        return Set(words.filter { $0.count >= minimumWordLength && !stopWords.contains($0) })
    }

    /// Two texts talk about the same step when they share more than one significant word.
    public static func sharesWords(_ a: String, _ b: String) -> Bool {
        significantWords(in: a).intersection(significantWords(in: b)).count > 1
    }

    /// Containment of the trimmed texts, either way.
    public static func contains(_ goal: String, step: String) -> Bool {
        let a = goal.trimmedForTakeOver
        let b = step.trimmedForTakeOver
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a.range(of: b, options: .caseInsensitive) != nil || b.range(of: a, options: .caseInsensitive) != nil
    }

    /// The first pending step containing the goal; failing that, the only pending step if it shares words with it.
    public static func match<Candidate>(goal: String, candidates: [Candidate], step: (Candidate) -> String) -> Candidate? {
        if let exact = candidates.first(where: { contains(goal, step: step($0)) }) { return exact }
        if candidates.count == 1, let only = candidates.first, sharesWords(goal, step(only)) { return only }
        return nil
    }
}
