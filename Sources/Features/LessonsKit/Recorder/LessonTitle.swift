import Foundation

/// The `lessonTitle(...)` call in program text and the fallback from spoken words.
public enum LessonTitle {
    public static let fallbackWordLimit = 7

    private nonisolated(unsafe) static let call = #/lessonTitle\(\s*(?:"([^"\n]{1,80})"|'([^'\n]{1,80})')\s*\)/#

    /// The eligibility test used by the Save path.
    public static func programNamesItself(_ program: String) -> Bool {
        program.firstMatch(of: call) != nil
    }

    /// The trimmed capture of the first call, or nil when there is no call or its text is only spaces.
    public static func named(in program: String) -> String? {
        guard let match = program.firstMatch(of: call) else { return nil }
        let capture = match.output.1 ?? match.output.2 ?? ""
        let trimmed = capture.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Up to seven words of the fallback, with `…` when there were more.
    public static func fallback(from text: String) -> String {
        let cleaned = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let words = cleaned.split(separator: " ", omittingEmptySubsequences: true)
        let kept = words.prefix(fallbackWordLimit).joined(separator: " ")
        return words.count > fallbackWordLimit ? kept + "…" : kept
    }

    public static func resolve(program: String, spokenLines: [String], question: String) -> String {
        named(in: program) ?? fallback(from: spokenLines.first ?? question)
    }
}
