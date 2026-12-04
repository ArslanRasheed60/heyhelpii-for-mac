import Foundation

/// A final agent reply split into its visible body and tag blocks.
public struct FinalReply: Equatable, Sendable {
    public var body: String
    public var summary: String?
    public var nextActions: [String]
    public var doneTitle: String?
    public var artifacts: [String]
    /// Raw JSON. Routines live outside this package, so the consumer decodes it.
    public var routineJSON: String?
    public var computerUseRequest: String?
    public var userStep: HelpiiJobUserStep?
    public var learned: [String]
    public var answer: HelpiiAnswer?

    public init(body: String = "", summary: String? = nil, nextActions: [String] = [], doneTitle: String? = nil, artifacts: [String] = [], routineJSON: String? = nil, computerUseRequest: String? = nil, userStep: HelpiiJobUserStep? = nil, learned: [String] = [], answer: HelpiiAnswer? = nil) {
        self.body = body
        self.summary = summary
        self.nextActions = nextActions
        self.doneTitle = doneTitle
        self.artifacts = artifacts
        self.routineJSON = routineJSON
        self.computerUseRequest = computerUseRequest
        self.userStep = userStep
        self.learned = learned
        self.answer = answer
    }
}

public enum FinalReplyParser {
    public static let tags = ["SUMMARY", "NEXT_ACTIONS", "DONE_TITLE", "ARTIFACTS", "ROUTINE", "COMPUTER_USE_REQUEST", "WAIT_FOR", "LEARNED", "ANSWER"]

    // Size caps.
    public static let nextActionsCap = 4
    public static let doneTitleCap = 60
    public static let artifactsCap = 8
    public static let summaryCap = 320
    public static let computerUseRequestCap = 400
    public static let learnedCap = 3

    private static let tagRegex = JobText.regex(
        "<\\s*(/?)\\s*(SUMMARY|NEXT_ACTIONS|DONE_TITLE|ARTIFACTS|ROUTINE|COMPUTER_USE_REQUEST|WAIT_FOR|LEARNED|ANSWER)\\s*>",
        options: .caseInsensitive
    )

    /// Normalizes tag spacing and closes an unclosed SUMMARY.
    public static func normalized(_ text: String) -> String {
        guard text.contains("<") else { return text }
        var result = JobText.replacing(tagRegex, in: text, with: "<$1$2>")
        if let open = result.range(of: "<SUMMARY>", options: [.caseInsensitive, .backwards]),
           result.range(of: "</SUMMARY>", options: .caseInsensitive, range: open.upperBound..<result.endIndex) == nil {
            result += "</SUMMARY>"
        }
        return result
    }

    /// Extraction order of.
    public static func parse(_ reply: String, now: Date) -> FinalReply {
        var text = normalized(reply)
        var result = FinalReply()
        if let raw = take("NEXT_ACTIONS", from: &text) { result.nextActions = listLines(raw, trim: "\"'`.,;:", cap: nextActionsCap) }
        if let raw = take("DONE_TITLE", from: &text) { result.doneTitle = doneTitle(raw) }
        if let raw = take("ARTIFACTS", from: &text) { result.artifacts = listLines(raw, trim: "\"'`", cap: artifactsCap) }
        result.answer = HelpiiAnswerParser.parse(take("ANSWER", from: &text))
        if let raw = take("SUMMARY", from: &text), let summary = JobText.nonEmpty(raw) {
            result.summary = JobText.capped(summary, summaryCap)
        }
        // When SUMMARY is missing the answer's line is the summary.
        if result.summary == nil { result.summary = result.answer?.line }
        result.routineJSON = JobText.nonEmpty(take("ROUTINE", from: &text))
        if let raw = take("COMPUTER_USE_REQUEST", from: &text), let request = JobText.nonEmpty(raw) {
            result.computerUseRequest = JobText.capped(request, computerUseRequestCap)
        }
        result.userStep = UserSteps.parse(take("WAIT_FOR", from: &text), now: now)
        result.learned = learnedLines(take("LEARNED", from: &text))
        result.body = JobText.trimmed(text)
        return result
    }

    /// Removes every complete tag block. Used on stored replies.
    public static func visibleBody(of reply: String) -> String {
        var text = normalized(reply)
        for tag in tags {
            let regex = JobText.regex("(?s)<\(tag)>.*?</\(tag)>", options: .caseInsensitive)
            text = JobText.replacing(regex, in: text, with: "")
        }
        return JobText.trimmed(text)
    }

    /// First block of `tag`, case-insensitively; removes it from `text`. Without a closing tag nothing is taken.
    private static func take(_ tag: String, from text: inout String) -> String? {
        guard let open = text.range(of: "<\(tag)>", options: .caseInsensitive),
              let close = text.range(of: "</\(tag)>", options: .caseInsensitive, range: open.upperBound..<text.endIndex) else { return nil }
        let inner = JobText.trimmed(String(text[open.upperBound..<close.lowerBound]))
        text.removeSubrange(open.lowerBound..<close.upperBound)
        return inner
    }

    private static func strippedMarkers(_ line: Substring) -> String {
        var value = JobText.trimmed(String(line))
        while value.hasPrefix("-") || value.hasPrefix("*") || value.hasPrefix("•") {
            value = JobText.trimmed(String(value.dropFirst()))
        }
        return value
    }

    private static func listLines(_ raw: String, trim: String, cap: Int) -> [String] {
        let trimSet = CharacterSet(charactersIn: trim)
        let items = raw.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line -> String? in
            let cleaned = JobText.trimmed(strippedMarkers(line).trimmingCharacters(in: trimSet))
            return cleaned.isEmpty ? nil : cleaned
        }
        return Array(items.prefix(cap))
    }

    private static func doneTitle(_ raw: String) -> String? {
        let cleaned = JobText.trimmed(JobText.trimmed(raw).trimmingCharacters(in: CharacterSet(charactersIn: "\"'`.")))
        return cleaned.isEmpty ? nil : JobText.capped(cleaned, doneTitleCap)
    }

    /// With the marker trim of.
    public static func learnedLines(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        let set = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-*•"))
        let lines = raw.split(separator: "\n").map { $0.trimmingCharacters(in: set) }.filter { !$0.isEmpty }
        return Array(lines.prefix(learnedCap))
    }
}

/// The lighter reply split used for stored transcripts and reports.
public struct WorkReplyParts: Equatable, Sendable {
    public var title: String?
    public var summary: String?
    public var artifacts: [String]
    public var body: String

    public init(reply: String) {
        let parsed = FinalReplyParser.parse(reply, now: .distantPast)
        title = parsed.doneTitle
        summary = parsed.summary
        artifacts = parsed.artifacts.compactMap { path in
            if path.lowercased().hasPrefix("http") { return path }
            let expanded = (path as NSString).expandingTildeInPath
            return expanded.hasPrefix("/") ? expanded : nil
        }
        body = FinalReplyParser.visibleBody(of: reply)
    }
}
