import HelpiiDesign
import Foundation

/// One stored or live turn, as the app's history gives it.
public struct HeyHelpiiWindowTurn: Equatable, Sendable {
    public enum Ending: Equatable, Sendable {
        case running, finished, failed, stopped
    }

    public var id: String
    public var date: Date
    public var prompt: String
    public var attachedFiles: [String]
    public var replySegments: [String]
    public var files: [String]
    public var threadID: String?
    public var ending: Ending
    public var duration: TimeInterval?
    public var finishedAt: Date?

    public init(
        id: String,
        date: Date,
        prompt: String,
        attachedFiles: [String] = [],
        replySegments: [String] = [],
        files: [String] = [],
        threadID: String? = nil,
        ending: Ending = .finished,
        duration: TimeInterval? = nil,
        finishedAt: Date? = nil
    ) {
        self.id = id
        self.date = date
        self.prompt = prompt
        self.attachedFiles = attachedFiles
        self.replySegments = replySegments
        self.files = files
        self.threadID = threadID
        self.ending = ending
        self.duration = duration
        self.finishedAt = finishedAt
    }

    /// Multiple reply segments joined with a blank line.
    public var replyText: String { replySegments.joined(separator: "\n\n") }
}

/// A background job or Helpii's hand-off in the main thread, as the notch chat shows it.
public struct HeyHelpiiWindowHandOff: Equatable, Sendable {
    public var id: String
    public var date: Date
    /// `job:<id>` or `helpii:<slug>`: the chat a tap opens.
    public var workKey: String?
    public var name: String
    /// started, sent, done, oops, stopped, you.
    public var stamp: String?
    public var isWorking: Bool
    public var task: String?
    public var reply: String?

    public init(id: String, date: Date, workKey: String?, name: String, stamp: String?, isWorking: Bool, task: String?, reply: String?) {
        self.id = id; self.date = date; self.workKey = workKey; self.name = name; self.stamp = stamp
        self.isWorking = isWorking; self.task = task; self.reply = reply
    }
}

public struct HeyHelpiiWindowFileChange: Equatable, Sendable, Identifiable {
    public var path: String
    public var label: String
    public var isDeleted: Bool
    public var id: String { path }

    public init(path: String, label: String, isDeleted: Bool) {
        self.path = path
        self.label = label
        self.isDeleted = isDeleted
    }
}

public struct HeyHelpiiWindowRow: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case dateSeparator(Date)
        case sent(String)
        case sentFiles([String])
        case reply(String)
        case files([String], threadID: String?)
        case footer(duration: TimeInterval?, finishedAt: Date?, copyText: String)
        case note(String)
        case typing
        case handOff(HeyHelpiiWindowHandOff)
        case tapback
        case fileChanges([HeyHelpiiWindowFileChange])
    }

    public var id: String
    public var kind: Kind

    public init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

public enum HeyHelpiiWindowThreadRows {
    public static let failedNote = "This turn didn't finish."
    public static let stoppedNote = "Stopped."
    public static let initialShownRowCount = 40
    public static let earlierStep = 40
    /// Read for this package: a separator when the gap to the previous turn is at least an hour.
    public static let dateSeparatorGap: TimeInterval = 3600
    /// A stored turn newer than `sentAt - 5` can absorb a pending bubble.
    public static let pendingMatchLookback: TimeInterval = 5

    public static let liveRowPrefix = "live-"
    /// A row of the turn that is still being answered.
    public static func isLiveRow(id: String) -> Bool { id.hasPrefix(liveRowPrefix) }

    public static func build(
        stored: [HeyHelpiiWindowTurn],
        live: (id: UUID, turn: HeyHelpiiWindowTurn)? = nil,
        pending: [HeyHelpiiWindowPendingSent] = [],
        handOffs: [HeyHelpiiWindowHandOff] = [],
        acknowledgedSteers: [String] = [],
        fileChanges: [HeyHelpiiWindowFileChange] = []
    ) -> [HeyHelpiiWindowRow] {
        var rows: [HeyHelpiiWindowRow] = []
        var lastDate: Date?

        func appendDate(_ date: Date, prefix: String) {
            if let lastDate, date.timeIntervalSince(lastDate) < dateSeparatorGap {
            } else {
                rows.append(HeyHelpiiWindowRow(id: prefix + "-date", kind: .dateSeparator(date)))
            }
            lastDate = date
        }

        // Hand-offs join by date: each lands after the turns that came before it.
        var waiting = handOffs.sorted { $0.date < $1.date }[...]
        func appendHandOffs(before date: Date?) {
            while let next = waiting.first, date.map({ next.date < $0 }) ?? true {
                waiting = waiting.dropFirst()
                appendDate(next.date, prefix: "handoff-\(next.id)")
                rows.append(HeyHelpiiWindowRow(id: "handoff-\(next.id)", kind: .handOff(next)))
            }
        }
        for turn in stored {
            appendHandOffs(before: turn.date)
            appendDate(turn.date, prefix: turn.id)
            rows += turnRows(turn, prefix: turn.id, isLive: false)
        }
        appendHandOffs(before: live?.turn.date)
        if let live {
            let prefix = liveRowPrefix + live.id.uuidString
            appendDate(live.turn.date, prefix: prefix)
            var liveRows = turnRows(live.turn, prefix: prefix, isLive: true)
            if !fileChanges.isEmpty {
                let at = liveRows.lastIndex { $0.kind == .typing } ?? liveRows.endIndex
                liveRows.insert(HeyHelpiiWindowRow(id: prefix + "-changes", kind: .fileChanges(fileChanges)), at: at)
            }
            rows += liveRows
        } else if !fileChanges.isEmpty, let last = stored.last {
            // The finished turn's list sits above its footer.
            let at = rows.lastIndex { $0.id == last.id + "-footer" } ?? rows.endIndex
            rows.insert(HeyHelpiiWindowRow(id: last.id + "-changes", kind: .fileChanges(fileChanges)), at: at)
        }
        appendHandOffs(before: nil)
        for sent in pending where !isAbsorbed(sent, by: stored + (live.map { [$0.turn] } ?? [])) {
            let prefix = "pending-\(sent.id.uuidString)"
            appendDate(sent.sentAt, prefix: prefix)
            if !sent.files.isEmpty {
                rows.append(HeyHelpiiWindowRow(id: prefix + "-attached", kind: .sentFiles(sent.files)))
            }
            if !sent.text.isEmpty {
                rows.append(HeyHelpiiWindowRow(id: prefix + "-ask", kind: .sent(ConsentReplyLabel.shown(sent.text))))
                let trimmed = sent.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if acknowledgedSteers.contains(trimmed) { rows.append(HeyHelpiiWindowRow(id: prefix + "-tapback", kind: .tapback)) }
            }
        }
        return rows
    }

    private static func turnRows(_ turn: HeyHelpiiWindowTurn, prefix: String, isLive: Bool) -> [HeyHelpiiWindowRow] {
        var rows: [HeyHelpiiWindowRow] = []
        if !turn.attachedFiles.isEmpty {
            rows.append(HeyHelpiiWindowRow(id: prefix + "-attached", kind: .sentFiles(turn.attachedFiles)))
        }
        // A consent message shows as its short label.
        let prompt = ConsentReplyLabel.label(for: turn.prompt) ?? HeyHelpiiWindowPromptDisplay.displayText(turn.prompt)
        if !prompt.isEmpty {
            rows.append(HeyHelpiiWindowRow(id: prefix + "-ask", kind: .sent(prompt)))
        }
        let reply = turn.replyText
        if !reply.isEmpty {
            rows.append(HeyHelpiiWindowRow(id: prefix + "-reply", kind: .reply(reply)))
        }
        if !turn.files.isEmpty {
            rows.append(HeyHelpiiWindowRow(id: prefix + "-files", kind: .files(turn.files, threadID: turn.threadID)))
        }
        switch turn.ending {
        case .failed:
            rows.append(HeyHelpiiWindowRow(id: prefix + "-failed", kind: .note(failedNote)))
        case .stopped:
            rows.append(HeyHelpiiWindowRow(id: prefix + "-stopped", kind: .note(stoppedNote)))
        case .finished:
            rows.append(HeyHelpiiWindowRow(
                id: prefix + "-footer",
                kind: .footer(duration: turn.duration, finishedAt: turn.finishedAt, copyText: reply)
            ))
        case .running:
            // `typing` is the row kind a running turn ends on.
            if isLive { rows.append(HeyHelpiiWindowRow(id: prefix + "-typing", kind: .typing)) }
        }
        return rows
    }

    /// Split on whitespace, joined by one space, lowercased.
    public static func normalizedPrompt(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    public static let longMessageMatchPrefix = 200

    public static func isAbsorbed(_ pending: HeyHelpiiWindowPendingSent, by turns: [HeyHelpiiWindowTurn]) -> Bool {
        let full = normalizedPrompt(pending.text)
        let wanted = full.count > longMessageMatchPrefix ? String(full.prefix(longMessageMatchPrefix)) : full
        let earliest = pending.sentAt.addingTimeInterval(-pendingMatchLookback)
        return turns.contains { turn in
            guard turn.date >= earliest else { return false }
            let stored = normalizedPrompt(turn.prompt)
            if wanted.isEmpty { return !pending.files.isEmpty && turn.attachedFiles == pending.files }
            return stored.contains(wanted)
        }
    }

    /// The newest row the person sent (a stored or pending ask), so the transcript can jump to it when it appears.
    public static func lastSentRowID(_ rows: [HeyHelpiiWindowRow]) -> String? {
        rows.last { row in
            switch row.kind {
            case .sent, .sentFiles: return true
            default: return false
            }
        }?.id
    }

    public static func visibleRows(_ rows: [HeyHelpiiWindowRow], shownRowCount: Int) -> [HeyHelpiiWindowRow] {
        Array(rows.suffix(max(0, shownRowCount)))
    }

    public static func hasEarlierRows(_ rows: [HeyHelpiiWindowRow], shownRowCount: Int) -> Bool {
        rows.count > shownRowCount
    }
}

/// Envelopes stripped from displayed user bubbles. The tags are exact.
public enum HeyHelpiiWindowPromptDisplay {
    private static let memo: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 400
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    public static func displayText(_ prompt: String) -> String {
        let key = prompt as NSString
        if let cached = memo.object(forKey: key) { return cached as String }
        let result = HeyHelpiiChatMarkers.shown(prompt) ?? strip(prompt)
        memo.setObject(result as NSString, forKey: key, cost: result.utf8.count)
        return result
    }

    static func strip(_ prompt: String) -> String {
        var text = prompt
        if let body = envelope(text, tag: "AGENT_HANDOFF") {
            text = between(body, start: "User request (typed or spoken):", ends: ["HeyHelpii's brief:", "How to read this:"]) ?? ""
        } else if let body = envelope(text, tag: "REALTIME_AGENT_HANDOFF") {
            text = between(body, start: "Realtime-inferred task:", ends: ["How to read this (", "Recent voice conversation, trimmed"]) ?? ""
        }
        if let range = text.range(of: "<helpii_agent_turn_lease_metadata>") {
            let tail = text[range.upperBound...]
            let remainder: Substring
            if let close = tail.range(of: "</helpii_agent_turn_lease_metadata>") {
                remainder = tail[close.upperBound...]
            } else {
                remainder = ""
            }
            text = String(text[..<range.lowerBound]) + remainder
        }
        if let range = text.range(of: "User transcript:") {
            text = String(text[range.upperBound...])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func envelope(_ text: String, tag: String) -> String? {
        guard let open = text.range(of: "<\(tag)>") else { return nil }
        let tail = text[open.upperBound...]
        if let close = tail.range(of: "</\(tag)>") { return String(tail[..<close.lowerBound]) }
        return String(tail)
    }

    private static func between(_ text: String, start: String, ends: [String]) -> String? {
        guard let begin = text.range(of: start) else { return nil }
        var tail = text[begin.upperBound...]
        for end in ends {
            if let stop = tail.range(of: end) { tail = tail[..<stop.lowerBound] }
        }
        return tail.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum HeyHelpiiChatMarkers {
    static let approvalPrefix = "[Suggested task \""
    static let approvalSuffix = "\" approved]"

    public struct Approval: Equatable {
        public var title: String
        public var description: String
    }

    public static func approval(_ text: String) -> Approval? {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        guard let first = lines.first, first.hasPrefix(approvalPrefix), first.hasSuffix(approvalSuffix),
              first.count >= approvalPrefix.count + approvalSuffix.count else { return nil }
        let title = String(first.dropFirst(approvalPrefix.count).dropLast(approvalSuffix.count))
        return Approval(title: title, description: lines.count > 1 ? lines[1].trimmingCharacters(in: .whitespaces) : "")
    }

    /// The card's description, or its title when it has none; the brief is never shown.
    static func shown(_ approval: Approval) -> String { approval.description.isEmpty ? approval.title : approval.description }

    static let foundingPrefix = "[New Helpii \""
    static let foundingSuffix = "\" founded]"

    /// The header with the name (new lines as spaces, `"` as `'`), the first message's lines trimmed and joined by
    /// spaces, a blank line, then the rest unchanged.
    public static func foundingLines(name: String, firstMessage: String, rest: String) -> String {
        let cleanName = name.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'")
        let first = firstMessage.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return [foundingPrefix + cleanName + foundingSuffix, first, "", rest].joined(separator: "\n")
    }

    public struct Founding: Equatable {
        public var helpiiName: String
        public var firstMessage: String
        public var remainder: String
    }

    /// The name from the header; the lines after it up to the first blank one, trimmed and joined, as the first
    /// message; the rest, trimmed, as the remainder.
    public static func founding(_ text: String) -> Founding? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(foundingPrefix) else { return nil }
        let lines = trimmed.components(separatedBy: "\n")
        guard let header = lines.first, header.hasSuffix(foundingSuffix), header.count >= foundingPrefix.count + foundingSuffix.count else { return nil }
        let name = String(header.dropFirst(foundingPrefix.count).dropLast(foundingSuffix.count))
        var first: [String] = []
        var index = 1
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            if line.isEmpty { break }
            first.append(line)
        }
        let remainder = index < lines.count ? lines[index...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return Founding(helpiiName: name, firstMessage: first.joined(separator: " "), remainder: remainder)
    }

    public static func hello(name: String) -> String { "Hi, I'm \(name)." }

    /// What the chat shows for a message carrying a marker; nil for any other message. A founding shows its first
    /// message, or an approved card's words when it carries one and no first message, else the hello.
    public static func shown(_ text: String) -> String? {
        if let founding = founding(text) {
            if founding.firstMessage.isEmpty, let approval = approval(founding.remainder) { return shown(approval) }
            return founding.firstMessage.isEmpty ? hello(name: founding.helpiiName) : founding.firstMessage
        }
        if let approval = approval(text) { return shown(approval) }
        return nil
    }
}
