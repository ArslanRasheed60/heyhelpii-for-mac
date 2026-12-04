import Foundation
import Combine

/// One finished piece of a Helpii's work.
public struct HelpiiWorkPiece: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var slug: String
    public var threadID: String?
    public var clientTurnKey: String?
    public var ask: String
    public var title: String
    public var summary: String
    public var reply: String
    public var artifactPaths: [String]
    public var finishedAt: Date
    public var failed: Bool
    public var isRoutineRun: Bool

    public init(id: String, slug: String, threadID: String? = nil, clientTurnKey: String? = nil, ask: String, title: String, summary: String, reply: String, artifactPaths: [String] = [], finishedAt: Date, failed: Bool = false, isRoutineRun: Bool = false) {
        self.id = id
        self.slug = slug
        self.threadID = threadID
        self.clientTurnKey = clientTurnKey
        self.ask = ask
        self.title = title
        self.summary = summary
        self.reply = reply
        self.artifactPaths = artifactPaths
        self.finishedAt = finishedAt
        self.failed = failed
        self.isRoutineRun = isRoutineRun
    }
}

/// Cleaning rules for pieces.
public enum WorkPieceText {
    public static let defaultSummaryLimit = 220

    private static let heading = JobText.regex("(?m)^#+\\s*")
    private static let marks = JobText.regex("[*_`>|]")
    private static let link = JobText.regex("\\[([^\\]]+)\\]\\([^)]+\\)")
    private static let whitespace = JobText.regex("\\s+")
    private static let sentenceEnd = JobText.regex("(?<=[.!?])\\s")
    private static let routineSuffix = JobText.regex("\\s*·\\s*run \\d+$")
    private static let listItem = JobText.regex("^([-*•]|\\d+[.)])\\s*")
    private static let inlineMarks = JobText.regex("[*_`]")

    /// Plain first sentence when it fits, else cut to the limit with an ellipsis.
    public static func summary(_ markdown: String, limit: Int = defaultSummaryLimit) -> String {
        var text = JobText.replacing(heading, in: markdown, with: "")
        text = JobText.replacing(marks, in: text, with: "")
        text = JobText.replacing(link, in: text, with: "$1")
        text = JobText.trimmed(JobText.replacing(whitespace, in: text, with: " "))
        guard !text.isEmpty else { return "" }
        if let match = sentenceEnd.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range, in: text) {
            let first = String(text[..<range.lowerBound])
            if first.count < limit { return first }  // Strictly below, as
        }
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

    public static func removingRoutineSuffix(_ title: String) -> String {
        JobText.replacing(routineSuffix, in: title, with: "")
    }

    public static func strippingListMarker(_ line: String) -> String {
        let stripped = JobText.replacing(listItem, in: line, with: "")
        return JobText.trimmed(JobText.replacing(inlineMarks, in: stripped, with: ""))
    }

    private static func lastLines(_ text: String, count: Int) -> [String] {
        let set = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "*_ "))
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: set) }.filter { !$0.isEmpty }
        return Array(lines.suffix(count))
    }

    private static func isQuestion(_ line: String) -> Bool {
        line.hasSuffix("?") || line.hasSuffix("？") || line.hasSuffix("؟")
    }

    /// The reply's last line asks something.
    public static func endsWithQuestion(_ text: String) -> Bool {
        lastLines(text, count: 1).first.map(isQuestion) ?? false
    }

    /// Up to three questions from the last six lines, else a summary.
    public static func pendingQuestions(_ text: String) -> String {
        let questions = lastLines(text, count: 6).filter(isQuestion).prefix(3).map(strippingListMarker)
        return questions.isEmpty ? summary(text) : questions.joined(separator: "\n")
    }

    /// Keeps alphanumerics plus `-_`, empty becomes `helpii`.
    public static func sanitizedSlug(_ slug: String) -> String {
        let kept = slug.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }
        let value = String(String.UnicodeScalarView(kept))
        return value.isEmpty ? "helpii" : value
    }
}

/// `HelpiiApps/<sanitized slug>/works.json`, loaded on demand, written atomically.
@MainActor
public final class WorkPieceStore: ObservableObject {
    @Published public private(set) var worksBySlug: [String: [HelpiiWorkPiece]] = [:]
    @Published public private(set) var loadedSlugs: Set<String> = []

    private let paths: JobPaths
    private let files: any JobFileAccess

    public init(paths: JobPaths, files: any JobFileAccess) {
        self.paths = paths
        self.files = files
    }

    public func path(forSlug slug: String) -> String {
        JobText.join(JobText.join(paths.helpiiApps, WorkPieceText.sanitizedSlug(slug)), "works.json")
    }

    public func load(slug: String) {
        guard !loadedSlugs.contains(slug) else { return }
        loadedSlugs.insert(slug)
        if let data = try? files.readData(atPath: path(forSlug: slug)),
           let pieces = try? JobJSON.decoder().decode([HelpiiWorkPiece].self, from: data) {
            worksBySlug[slug] = pieces
        }
    }

    /// One piece, recorded and saved.
    public func save(_ piece: HelpiiWorkPiece) throws {
        try record([piece], slug: piece.slug, save: true)
    }

    /// Merged in by id; a new id whose turn key matches a stored piece takes that piece's id and time; a known id
    /// merges; when anything changed the slug's pieces are sorted newest first, the first 60 kept, and saved.
    public static let piecesKept = 60

    public func record(_ incoming: [HelpiiWorkPiece], slug: String, save: Bool) throws {
        load(slug: slug)
        var byID = Dictionary((worksBySlug[slug] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for var piece in incoming {
            if byID[piece.id] == nil, let key = piece.clientTurnKey, let stored = byID.values.first(where: { $0.clientTurnKey == key }) {
                piece.id = stored.id
                piece.finishedAt = stored.finishedAt
            }
            if let stored = byID[piece.id] {
                let merged = piece.merged(over: stored)
                if merged != stored { byID[piece.id] = merged; changed = true }
            } else {
                byID[piece.id] = piece
                changed = true
            }
        }
        guard changed else { return }
        let pieces = Array(byID.values.sorted { $0.finishedAt > $1.finishedAt }.prefix(Self.piecesKept))
        worksBySlug[slug] = pieces
        guard save else { return }
        try files.createDirectory(atPath: JobText.parent(path(forSlug: slug)))
        try files.writeDataAtomically(try JobJSON.encoder().encode(pieces), toPath: path(forSlug: slug))
    }

    /// One Helpii's pieces and folder gone.
    public func clear(slug: String) {
        worksBySlug[slug] = nil
        loadedSlugs.remove(slug)
        try? FileManager.default.removeItem(atPath: JobText.parent(path(forSlug: slug)))
    }
}
