import CoreGraphics
import Foundation

/// Field names are the JSON keys. `answer` and `card` hold `HelpiiAnswer`, a type outside this package: they stay
/// opaque JSON.
public struct HeyHelpiiChatHandOff: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case started, cameBack, drawing, text }
    public enum Outcome: String, Codable, Sendable { case finished, failed, stopped, needsYou }

    public var id: String
    public var kind: Kind
    public var jobID: String?
    public var helpiiSlug: String?
    public var title: String
    public var createdAt: Date
    public var isFollowUp: Bool
    public var outcome: Outcome?
    public var replyText: String?
    public var lessonID: String?
    public var deliveredText: String?
    public var deliveredToApp: String?
    public var wasCopied: Bool?
    public var fullReply: String?
    public var artifactEntries: [String]?
    public var answer: NotchOpaqueJSON?
    public var threadID: String?
    public var card: NotchOpaqueJSON?
    public var isRoutineRun: Bool?
    public var taskTitle: String?
    public var followUps: [String]?
    public var sitesRead: [String]?

    public init(id: String = UUID().uuidString, kind: Kind, jobID: String? = nil, helpiiSlug: String? = nil, title: String,
                createdAt: Date, isFollowUp: Bool = false, outcome: Outcome? = nil, replyText: String? = nil,
                lessonID: String? = nil, deliveredText: String? = nil, deliveredToApp: String? = nil, wasCopied: Bool? = nil,
                fullReply: String? = nil, artifactEntries: [String]? = nil, answer: NotchOpaqueJSON? = nil, threadID: String? = nil,
                card: NotchOpaqueJSON? = nil, isRoutineRun: Bool? = nil, taskTitle: String? = nil, followUps: [String]? = nil,
                sitesRead: [String]? = nil) {
        self.id = id; self.kind = kind; self.jobID = jobID; self.helpiiSlug = helpiiSlug; self.title = title
        self.createdAt = createdAt; self.isFollowUp = isFollowUp; self.outcome = outcome; self.replyText = replyText
        self.lessonID = lessonID; self.deliveredText = deliveredText; self.deliveredToApp = deliveredToApp; self.wasCopied = wasCopied
        self.fullReply = fullReply; self.artifactEntries = artifactEntries; self.answer = answer; self.threadID = threadID
        self.card = card; self.isRoutineRun = isRoutineRun; self.taskTitle = taskTitle; self.followUps = followUps; self.sitesRead = sitesRead
    }

    /// One piece of work: same job or same starter agent.
    public var workKey: String? {
        if let jobID { return "job:\(jobID)" }
        if let helpiiSlug { return "helpii:\(helpiiSlug)" }
        return nil
    }
}

/// Keeps JSON the package does not interpret, so a round trip does not lose it.
public indirect enum NotchOpaqueJSON: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([NotchOpaqueJSON]), object([String: NotchOpaqueJSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([NotchOpaqueJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: NotchOpaqueJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

public enum HandOffTruncation {
    public static func truncate(_ text: String, prefix: Int) -> String {
        text.count <= prefix + 1 ? text : String(text.prefix(prefix)) + "…"
    }

    /// Splits on whitespace and joins with one space before truncating.
    public static func title(_ text: String) -> String {
        truncate(text.split(whereSeparator: \.isWhitespace).joined(separator: " "), prefix: 69)
    }
    public static func reply(_ text: String) -> String { truncate(text, prefix: 599) }
    public static func fullReply(_ text: String) -> String { truncate(text, prefix: 39999) }
    public static func deliveredText(_ text: String) -> String { truncate(text, prefix: 3999) }
}

public protocol HandOffPersisting: Sendable {
    func load(accountID: String) -> [HeyHelpiiChatHandOff]
    func save(_ entries: [HeyHelpiiChatHandOff], accountID: String)
}

public struct HandOffFilePersistence: HandOffPersisting {
    public var root: URL

    public init(root: URL) { self.root = root }

    public static func sanitized(_ accountID: String) -> String {
        String(accountID.map { $0.isLetter || $0.isNumber ? $0 : NotchChatProvisional.sanitizedAccountReplacement })
    }

    public func fileURL(accountID: String) -> URL {
        root.appendingPathComponent("Helpii/HeyHelpiiHistory/\(Self.sanitized(accountID))-handoffs.json")
    }

    public func load(accountID: String) -> [HeyHelpiiChatHandOff] {
        guard let data = try? Data(contentsOf: fileURL(accountID: accountID)) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([HeyHelpiiChatHandOff].self, from: data)) ?? []
    }

    public func save(_ entries: [HeyHelpiiChatHandOff], accountID: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(entries) else { return }
        let url = fileURL(accountID: accountID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Backfill from jobs and threads is not built.
@MainActor
public final class HeyHelpiiChatHandOffs: ObservableObject {
    public static let cap = 200
    public static let cameBackDedupWindow: TimeInterval = 3
    public static let defaultAgentName = "Your Helpii"
    public static let interruptedReply = "This stopped when HeyHelpii restarted."
    public static let recentWorkAge: TimeInterval = 259_200
    public static let dayAge: TimeInterval = 86_400
    public static let backfillAge: TimeInterval = 604_800
    public static let jobActivityMatchAge: TimeInterval = 1_200

    @Published public private(set) var entries: [HeyHelpiiChatHandOff] = []
    public private(set) var accountID: String?

    private let persistence: HandOffPersisting
    private let clock: @Sendable () -> Date

    public init(persistence: HandOffPersisting, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.persistence = persistence
        self.clock = clock
    }

    /// An empty account has no file.
    public func setAccount(_ id: String?) {
        accountID = id?.isEmpty == true ? nil : id
        entries = accountID.map(persistence.load(accountID:)) ?? []
    }

    public func entry(id: String) -> HeyHelpiiChatHandOff? { entries.first { $0.id == id } }

    @discardableResult
    public func recordStarted(jobID: String? = nil, helpiiSlug: String? = nil, title: String, isFollowUp: Bool = false, threadID: String? = nil, taskTitle: String? = nil, isRoutineRun: Bool? = nil) -> HeyHelpiiChatHandOff {
        append(.init(kind: .started, jobID: jobID, helpiiSlug: helpiiSlug, title: HandOffTruncation.title(title), createdAt: clock(),
                     isFollowUp: isFollowUp, threadID: threadID, isRoutineRun: isRoutineRun, taskTitle: taskTitle))
    }

    /// Returns nil when the same work already came back within 3 s.
    @discardableResult
    public func recordCameBack(jobID: String? = nil, helpiiSlug: String? = nil, title: String, outcome: HeyHelpiiChatHandOff.Outcome, reply: String? = nil, fullReply: String? = nil, artifactEntries: [String]? = nil, threadID: String? = nil, followUps: [String]? = nil, sitesRead: [String]? = nil, isRoutineRun: Bool? = nil, taskTitle: String? = nil) -> HeyHelpiiChatHandOff? {
        let now = clock()
        let key = jobID.map { "job:\($0)" } ?? helpiiSlug.map { "helpii:\($0)" }
        if let key, entries.contains(where: { $0.kind == .cameBack && $0.workKey == key && now.timeIntervalSince($0.createdAt) < Self.cameBackDedupWindow }) {
            return nil
        }
        return append(.init(kind: .cameBack, jobID: jobID, helpiiSlug: helpiiSlug, title: HandOffTruncation.title(title), createdAt: now,
                            outcome: outcome, replyText: reply.map(HandOffTruncation.reply), fullReply: fullReply.map(HandOffTruncation.fullReply),
                            artifactEntries: artifactEntries, threadID: threadID, isRoutineRun: isRoutineRun, taskTitle: taskTitle,
                            followUps: followUps, sitesRead: sitesRead))
    }

    @discardableResult
    public func recordDrawing(title: String, lessonID: String, threadID: String? = nil) -> HeyHelpiiChatHandOff {
        append(.init(kind: .drawing, title: HandOffTruncation.title(title), createdAt: clock(), lessonID: lessonID, threadID: threadID))
    }

    @discardableResult
    public func recordText(_ text: String, deliveredToApp: String? = nil, wasCopied: Bool) -> HeyHelpiiChatHandOff {
        append(.init(kind: .text, title: "", createdAt: clock(), deliveredText: HandOffTruncation.deliveredText(text),
                     deliveredToApp: deliveredToApp, wasCopied: wasCopied))
    }

    /// Interrupted work becomes `cameBack(failed)`. The caller names which work was interrupted
    /// (`HelpiiRestartInterruptions`, outside this package).
    public func recordInterrupted(jobID: String? = nil, helpiiSlug: String? = nil, title: String, threadID: String? = nil) {
        recordCameBack(jobID: jobID, helpiiSlug: helpiiSlug, title: title, outcome: .failed, reply: Self.interruptedReply, threadID: threadID)
    }

    /// One-time fill from past work. Entries keep their own dates and land in date order; work that already has an
    /// entry is skipped.
    public func backfill(_ past: [HeyHelpiiChatHandOff]) {
        let known = Set(entries.compactMap(\.workKey))
        let now = clock()
        let fresh = past.filter { $0.workKey.map { !known.contains($0) } ?? false && now.timeIntervalSince($0.createdAt) < Self.backfillAge }
        guard !fresh.isEmpty else { return }
        entries = (entries + fresh).sorted { $0.createdAt < $1.createdAt }
        if entries.count > Self.cap { entries.removeFirst(entries.count - Self.cap) }
        persist()
    }

    public func remove(id: String) {
        entries.removeAll { $0.id == id }
        persist()
    }

    /// Exact control flow: newest first over the entries that came back finished, the first listing the standardized
    /// path among its artifacts; else, with a thread, the first whose thread is it or whose job is the thread's job.
    public func documentEntry(forPath path: String, threadID: String?, jobIDForThread: (String) -> String? = { _ in nil }) -> HeyHelpiiChatHandOff? {
        let standard = (path as NSString).standardizingPath
        let finished = entries.reversed().filter { $0.kind == .cameBack && $0.outcome == .finished }
        if let found = finished.first(where: { $0.artifactEntries?.contains { ($0 as NSString).standardizingPath == standard } == true }) {
            return found
        }
        guard let threadID else { return nil }
        let jobID = jobIDForThread(threadID)
        return finished.first { $0.threadID == threadID || (jobID != nil && $0.jobID == jobID) }
    }

    /// Newest first search for the thread of an artifact.
    public func threadID(forArtifactPath path: String) -> String? {
        let standard = URL(fileURLWithPath: path).standardized.path
        return entries.reversed().first { entry in
            entry.artifactEntries?.contains { URL(fileURLWithPath: $0).standardized.path == standard } == true
        }?.threadID
    }

    /// An entry's suggested follow-ups, only for work that came back finished and only on the last entry of its thread.
    public func followUps(for entry: HeyHelpiiChatHandOff) -> [String] {
        guard entry.kind == .cameBack, entry.outcome == .finished, let followUps = entry.followUps, !followUps.isEmpty else { return [] }
        let last: HeyHelpiiChatHandOff?
        if let thread = entry.threadID {
            last = entries.last { $0.threadID == thread }
        } else if let key = entry.workKey {
            last = entries.last { $0.workKey == key }
        } else {
            last = entry
        }
        return last?.id == entry.id ? followUps : []
    }

    public func isNewestEntryForItsWork(_ entry: HeyHelpiiChatHandOff) -> Bool {
        guard let key = entry.workKey else { return true }
        return entries.last { $0.workKey == key }?.id == entry.id
    }

    @discardableResult
    private func append(_ entry: HeyHelpiiChatHandOff) -> HeyHelpiiChatHandOff {
        entries.append(entry)
        if entries.count > Self.cap { entries.removeFirst(entries.count - Self.cap) }
        persist()
        return entry
    }

    private func persist() {
        guard let accountID else { return }
        let snapshot = entries
        let persistence = persistence
        Task.detached(priority: .utility) { persistence.save(snapshot, accountID: accountID) }
    }
}

public enum HandOffStamp: Equatable, Sendable {
    public enum Status: Hashable, Sendable { case working, ready, needsYou, paused }

    public static func resolve(_ entry: HeyHelpiiChatHandOff) -> (word: String, status: Status)? {
        switch entry.kind {
        case .started: return (entry.isFollowUp ? "sent" : "started", .working)
        case .cameBack:
            switch entry.outcome {
            case .finished: return ("done", .ready)
            case .failed: return ("oops", .needsYou)
            case .stopped: return ("stopped", .paused)
            case .needsYou: return ("you", .needsYou)
            case nil: return nil
            }
        case .drawing, .text: return nil
        }
    }
}

/// `HelpiiPlanFoldIntoAnswer` timing, the same numbers as JobsKit's `PlanMotion`: the rows still to tick go one every
/// 0.09 s, the card holds 0.35 + 0.35 s, springs to the answer line (0.42, 0.82), holds 1.35 s, springs away (0.42,
/// 0.86), and 0.12 s later tells the row it is finished.
public enum PlanFoldTiming {
    public enum Phase: Sendable, Equatable { case ticking, answer, gone }

    public static let rowStagger: TimeInterval = 0.09
    public static let tickingTail: TimeInterval = 0.35 + 0.35
    public static let answerHold: TimeInterval = 1.35
    public static let goneHold: TimeInterval = 0.12
    public static let cascadeSpring = (response: 0.3, damping: 0.62)
    public static let toAnswerSpring = (response: 0.42, damping: 0.82)
    public static let toGoneSpring = (response: 0.42, damping: 0.86)

    public static func tickingHold(remainingRows: Int) -> TimeInterval { Double(max(0, remainingRows)) * rowStagger + tickingTail }

    /// When the row hears the fold is over.
    public static func duration(remainingRows: Int) -> TimeInterval { tickingHold(remainingRows: remainingRows) + answerHold + goneHold }

    public static func doneBefore(_ steps: [NotchLiveWorkStep]) -> Set<Int> {
        Set(steps.indices.filter { steps[$0].isDone })
    }

    /// The cascade's order: the rows not done before, in index order.
    public static func cascadeOrder(stepCount: Int, doneBefore: Set<Int>) -> [Int] {
        (0..<max(0, stepCount)).filter { !doneBefore.contains($0) }
    }

    /// The line the plan folds into: the answer's own line, else the reply's text.
    public static func answerLine(answer: NotchOpaqueJSON?, fallback: String?) -> String {
        if case .object(let object)? = answer, case .string(let line)? = object["line"], !line.isEmpty { return line }
        return fallback ?? ""
    }
}

public enum HandOffRowRules {
    /// The kind a file the work made is logged as when opened.
    public static func artifactKind(_ entry: String) -> String {
        let lower = entry.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return "web_link" }
        switch (entry as NSString).pathExtension.lowercased() {
        case "md", "markdown": return "markdown"
        case "pdf": return "pdf"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": return "image"
        case "csv", "tsv", "xlsx", "xls", "numbers": return "spreadsheet"
        case "pptx", "ppt", "key": return "presentation"
        case "doc", "docx", "rtf", "pages", "txt": return "document"
        case "html", "htm": return "html"
        case "mp4", "mov": return "video"
        case "mp3", "wav": return "audio"
        default: return "other"
        }
    }

    /// Anything else (a folder, a web page, a link, a missing file) opens in its own app, if it can.
    public static func opensInDocumentView(_ entry: String, fileExists: (String, inout Bool) -> Bool) -> Bool {
        let lower = entry.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return false }
        if ["html", "htm", "xhtml"].contains((entry as NSString).pathExtension.lowercased()) { return false }
        var isDirectory = false
        return fileExists(entry, &isDirectory) && !isDirectory
    }

    /// The header's face.
    public static let faceSize: CGFloat = 22

    /// A key's seed, `(acc · 31 + scalar) & 0xFFFF` from 7.
    public static func seed(_ key: String) -> Int {
        key.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) & 0xffff }
    }

    nonisolated(unsafe) private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    /// The time the work was handed off, short style.
    public static func timeText(_ date: Date) -> String { timeFormatter.string(from: date) }

    public static func showsLiveCardBeforeReply(_ entry: HeyHelpiiChatHandOff, isNewest: Bool) -> Bool {
        entry.kind == .started && isNewest
    }

    public static func showsLiveCardAfterReply(_ entry: HeyHelpiiChatHandOff, isNewest: Bool) -> Bool {
        entry.kind == .cameBack && entry.outcome != nil && entry.outcome != .finished && isNewest
    }

    public static let foldWindow: TimeInterval = 6

    public static func shouldFold(_ entry: HeyHelpiiChatHandOff, now: Date, reduceMotion: Bool, alreadyFolded: Set<String>, hasPlan: Bool) -> Bool {
        entry.outcome == .finished && now.timeIntervalSince(entry.createdAt) < foldWindow && !reduceMotion
            && !alreadyFolded.contains(entry.id) && hasPlan
    }

    /// The once-per-launch set is the static `Set` of.
    public static func claimFold(_ entry: HeyHelpiiChatHandOff, now: Date, reduceMotion: Bool, folded: inout Set<String>, hasPlan: Bool) -> Bool {
        guard shouldFold(entry, now: now, reduceMotion: reduceMotion, alreadyFolded: folded, hasPlan: hasPlan) else { return false }
        folded.insert(entry.id)
        return true
    }

    /// Sites read this turn: each host trimmed and lowercased, a leading `www.` dropped, kept when
    /// non-empty, holding a dot and not already listed, while the list has fewer than 60.
    public static let sitesReadCap = 60

    public static func addingSitesRead(_ hosts: [String], to list: [String] = []) -> [String] {
        var result = list
        for raw in hosts {
            var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
            guard !host.isEmpty, host.contains("."), !result.contains(host), result.count < sitesReadCap else { continue }
            result.append(host)
        }
        return result
    }

    public static func sitesTitle(_ hosts: [String]) -> String {
        hosts.count == 1 ? "Read \(hosts[0])" : "Read \(hosts.count) sites"
    }

    public static func textRowTitle(wasCopied: Bool, app: String?) -> String {
        if wasCopied { return "Copied to your clipboard" }
        if let app, !app.isEmpty { return "Typed into \(app)" }
        return "Typed it in"
    }

    /// Stripping `"'“”.` when comparing follow-ups.
    public static func normalizedFollowUp(_ text: String) -> String {
        text.filter { !"\"'“”.".contains($0) }.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// `job:<id>` and `helpii:<slug>`.
    public enum ArtifactTarget: Equatable, Sendable { case job(String), helpii(String) }
    public static func artifactTarget(_ text: String) -> ArtifactTarget? {
        if text.hasPrefix("job:") { return .job(String(text.dropFirst(4))) }
        if text.hasPrefix("helpii:") { return .helpii(String(text.dropFirst(7))) }
        return nil
    }
}
