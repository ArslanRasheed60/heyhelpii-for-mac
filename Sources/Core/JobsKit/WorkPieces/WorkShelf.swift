import Foundation


/// `HelpiiWorkReplyParts`: a reply split into its visible body and its tagged parts.
public enum HelpiiWorkReplyParts {
    public struct Parts: Equatable, Sendable {
        public var body: String
        public var doneTitle: String?
        public var summary: String?
        public var artifacts: [String]
    }

    static let tags = ["NEXT_ACTIONS", "DONE_TITLE", "ARTIFACTS", "SUMMARY", "ROUTINE", "COMPUTER_USE_REQUEST", "WAIT_FOR", "LEARNED", "ANSWER"]

    /// The text between `<TAG>` and the next `</TAG>`.
    static func content(_ tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"), let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else { return nil }
        return String(text[open.upperBound..<close.lowerBound])
    }

    public static func split(_ reply: String, home: String = NSHomeDirectory()) -> Parts {
        func nonEmpty(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        let doneTitle = nonEmpty(content("DONE_TITLE", in: reply))
        let summary = nonEmpty(content("SUMMARY", in: reply)) ?? nonEmpty(content("ANSWER", in: reply).flatMap { HelpiiAnswerParser.parse($0)?.line })
        let artifacts = (content("ARTIFACTS", in: reply) ?? "").split(whereSeparator: \.isNewline).compactMap { raw -> String? in
            let line = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-*•")))
            guard line.hasPrefix("/") || line.hasPrefix("~") || line.hasPrefix("http") else { return nil }
            return line.hasPrefix("~") ? home + line.dropFirst() : line
        }
        var body = reply
        for tag in tags {
            body = JobText.replacing(JobText.regex("(?s)<\(tag)>.*?</\(tag)>"), in: body, with: "")
        }
        return Parts(body: body.trimmingCharacters(in: .whitespacesAndNewlines), doneTitle: doneTitle, summary: summary, artifacts: artifacts)
    }
}

extension HelpiiWorkPiece {
    /// The piece a Helpii's finished turn leaves; nil when the reply has no body and no files.
    public static func finishedTurn(
        slug: String, threadID: String?, turnID: String, ask: String, reply rawReply: String, completedName: String?, finalSummary: String?,
        artifactPaths: [String], isRoutineRun: Bool, finishedAt: Date, home: String = NSHomeDirectory()
    ) -> HelpiiWorkPiece? {
        let parts = HelpiiWorkReplyParts.split(rawReply, home: home)
        let artifacts = artifactPaths.isEmpty ? parts.artifacts : artifactPaths
        guard !parts.body.isEmpty || !artifacts.isEmpty else { return nil }
        func nonEmpty(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        return HelpiiWorkPiece(
            id: "\(threadID ?? "task-\(turnID)")#\(turnID)", slug: slug, threadID: threadID, clientTurnKey: turnID,
            ask: ask.trimmingCharacters(in: .whitespacesAndNewlines),
            title: nonEmpty(completedName) ?? parts.doneTitle ?? "",
            summary: nonEmpty(finalSummary) ?? parts.summary ?? WorkPieceText.summary(parts.body),
            reply: String(parts.body.prefix(20_000)), artifactPaths: artifacts, finishedAt: finishedAt, failed: false, isRoutineRun: isRoutineRun)
    }

    /// The incoming piece, keeping the stored reply when longer and the stored files, summary and title where it has
    /// none.
    func merged(over stored: HelpiiWorkPiece) -> HelpiiWorkPiece {
        var piece = self
        if stored.reply.count > piece.reply.count { piece.reply = stored.reply }
        if piece.artifactPaths.isEmpty { piece.artifactPaths = stored.artifactPaths }
        if piece.summary.isEmpty { piece.summary = stored.summary }
        if piece.title.isEmpty { piece.title = stored.title }
        return piece
    }
}

public struct HelpiiWorkShelf: Equatable, Sendable {
    public var openQuestion: HelpiiWorkPiece?
    public var made: [HelpiiWorkPiece] = []
    public var quickAnswers: [HelpiiWorkPiece] = []
    /// Keyed by the first piece's id; only counts above 1.
    public var routineRunCounts: [String: Int] = [:]

    public enum Kind: Equatable, Sendable { case made, quickAnswer, question }

    public static let quickAnswerLimit = 160
    public static let followUpQuickAnswerLimit = 1600
    public static let questionReplyLimit = 700

    /// Lines trimmed of whitespace then `*_ `, empties dropped.
    static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "*_ ")) }
            .filter { !$0.isEmpty }
    }

    static func isQuestion(_ line: String) -> Bool { line.hasSuffix("?") || line.hasSuffix("？") || line.hasSuffix("؟") }

    public static func kind(of piece: HelpiiWorkPiece, isFollowUp: Bool) -> Kind {
        if piece.failed { return .quickAnswer }
        if !piece.artifactPaths.isEmpty || piece.isRoutineRun { return .made }
        let all = lines(piece.reply)
        if let last = all.last, isQuestion(last), piece.reply.count < questionReplyLimit || all.suffix(6).filter(isQuestion).count >= 2 {
            return .question
        }
        if piece.reply.count < (isFollowUp ? followUpQuickAnswerLimit : quickAnswerLimit) { return .quickAnswer }
        return .made
    }

    /// Reads the ask: ` · run N` removed, lowercased.
    static func routineKey(_ piece: HelpiiWorkPiece) -> String {
        WorkPieceText.removingRoutineSuffix(piece.ask).lowercased()
    }

    /// From the pieces newest first, as stored.
    public static func build(_ pieces: [HelpiiWorkPiece]) -> HelpiiWorkShelf {
        var followUps = Set<String>()
        var seen = Set<String>()
        for piece in pieces.reversed() {
            let key = piece.threadID ?? piece.id
            if seen.contains(key) { followUps.insert(piece.id) } else { seen.insert(key) }
        }
        var shelf = HelpiiWorkShelf()
        var routineFirst: [String: String] = [:]
        var counts: [String: Int] = [:]
        for (index, piece) in pieces.enumerated() {
            switch kind(of: piece, isFollowUp: followUps.contains(piece.id)) {
            case .quickAnswer:
                shelf.quickAnswers.append(piece)
            case .question:
                if index == 0 { shelf.openQuestion = piece }
            case .made:
                if piece.isRoutineRun {
                    let key = routineKey(piece)
                    if let first = routineFirst[key] {
                        counts[first, default: 1] += 1
                    } else {
                        routineFirst[key] = piece.id
                        counts[piece.id] = 1
                        shelf.made.append(piece)
                    }
                } else {
                    shelf.made.append(piece)
                }
            }
        }
        shelf.routineRunCounts = counts.filter { $0.value > 1 }
        return shelf
    }
}

/// `HelpiiCardLatest` for a resting Helpii: an open question waits on them; else the newest piece.
public struct HelpiiCardLatest: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case needsYou, finished, failed }

    public var kind: Kind
    public var label: String
    public var text: String
    public var artifactEntries: [String]
    public var threadID: String?

    public static let waitingLabel = "Waiting for your answer"
    public static let latestLabel = "Latest"
    public static let didntFinishLabel = "Didn't finish"

    /// "just now" under a minute, else the system's relative wording.
    public static func relative(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    public static func resting(shelf: HelpiiWorkShelf, pieces: [HelpiiWorkPiece], now: Date) -> HelpiiCardLatest? {
        if let question = shelf.openQuestion {
            return HelpiiCardLatest(
                kind: .needsYou, label: waitingLabel, text: question.summary.isEmpty ? question.title : question.summary, artifactEntries: [],
                threadID: question.threadID)
        }
        guard let newest = pieces.max(by: { $0.finishedAt < $1.finishedAt }) else { return nil }
        let when = relative(newest.finishedAt, now: now)
        return HelpiiCardLatest(
            kind: newest.failed ? .failed : .finished, label: "\(newest.failed ? didntFinishLabel : latestLabel) · \(when)",
            text: newest.summary.isEmpty ? newest.title : newest.summary, artifactEntries: newest.failed ? [] : newest.artifactPaths,
            threadID: newest.threadID)
    }
}
