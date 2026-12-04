import Combine
import Foundation

/// A step in the "what it's doing" line.
public struct InkWorkStep: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable, CaseIterable {
        case search, read, look, math, note, file, apps, mac

        public var symbol: String {
            switch self {
            case .search: "magnifyingglass"
            case .read: "doc.text"
            case .look: "text.magnifyingglass"
            case .math: "function"
            case .note: "pencil.line"
            case .file: "doc"
            case .apps: "square.grid.2x2"
            case .mac: "cursorarrow"
            }
        }

        private var fallbackObject: String? {
            switch self {
            case .search: "the web"
            case .read: "a page"
            case .file: "a file"
            case .apps: "your apps"
            default: nil
            }
        }

        public func present(_ object: String?) -> String {
            let target = object ?? fallbackObject ?? ""
            switch self {
            case .search: return "searching \(target)"
            case .read: return "reading \(target)"
            case .look: return "looking through the page"
            case .math: return "doing the math"
            case .note: return "writing the note"
            case .file: return "working on \(target)"
            case .apps: return "checking \(target)"
            case .mac: return "using your Mac"
            }
        }

        public func past(_ object: String?) -> String {
            let target = object ?? fallbackObject ?? ""
            switch self {
            case .search: return "searched \(target)"
            case .read: return "read \(target)"
            case .look: return "looked through the page"
            case .math: return "did the math"
            case .note: return "wrote the note"
            case .file: return "worked on \(target)"
            case .apps: return "checked \(target)"
            case .mac: return "used your Mac"
            }
        }
    }

    public var kind: Kind
    public var object: String?
    public var at: Double

    public init(kind: Kind, object: String? = nil, at: Double) {
        self.kind = kind
        self.object = object
        self.at = at
    }

    public var presentText: String { kind.present(object) }
    public var pastText: String { kind.past(object) }
}

/// Maps tool calls and commentary to steps.
public enum InkStepMapper {
    private static let commentaryPrefixes: [(String, InkWorkStep.Kind)] = [
        ("Search:", .search), ("Reading:", .read), ("Finding:", .look), ("Editing:", .file), ("Using:", .apps),
    ]
    private static let appWords = ["gmail", "outlook", "calendar", "drive", "docs", "sheet", "notion", "linear", "github", "slack", "composio", "multi execute", "tool schema"]
    private static let macWords = ["screenshot", "window", "click", "type text", "launch app", "scroll", "hotkey", "press key", "desktop"]
    private static let searchNoise = ["site:", "intitle:", "inurl:", "intext:", "filetype:", "after:", "before:", "|"]
    private static let mathCharacters = CharacterSet(charactersIn: "0123456789.,+-*/x%=()^ $")

    /// A commentary line like `Search: flights to Lisbon`.
    public static func step(commentary line: String, at: Double) -> InkWorkStep? {
        for (prefix, kind) in commentaryPrefixes where line.hasPrefix(prefix) {
            let object = String(line.dropFirst(prefix.count)).inkTrimmedWhitespace
            return InkWorkStep(kind: kind, object: kind == .search ? cleanSearch(object) : (object.isEmpty ? nil : object), at: at)
        }
        return nil
    }

    /// A tool call by name, with its most descriptive argument.
    public static func step(tool name: String, argument: String?, at: Double) -> InkWorkStep {
        let lowered = name.lowercased().replacingOccurrences(of: "_", with: " ")
        let argumentText = argument?.inkTrimmedWhitespace
        if appWords.contains(where: lowered.contains) {
            return InkWorkStep(kind: .apps, object: appName(in: lowered), at: at)
        }
        if macWords.contains(where: lowered.contains) {
            return InkWorkStep(kind: .mac, at: at)
        }
        if lowered.contains("calculator") || lowered.contains("calc:") {
            return InkWorkStep(kind: .math, at: at)
        }
        if let argumentText, !argumentText.isEmpty, argumentText.unicodeScalars.allSatisfy({ mathCharacters.contains($0) }),
           argumentText.rangeOfCharacter(from: .decimalDigits) != nil, lowered.contains("bash") || lowered.contains("shell") {
            return InkWorkStep(kind: .math, at: at)
        }
        if lowered.contains("search") {
            return InkWorkStep(kind: .search, object: argumentText.map(cleanSearch), at: at)
        }
        if lowered.contains("fetch") || lowered.contains("browse") || lowered.contains("read url") {
            return InkWorkStep(kind: .read, object: argumentText.map(displayHost), at: at)
        }
        if lowered.contains("grep") || lowered.contains("find in page") {
            return InkWorkStep(kind: .look, at: at)
        }
        let writes = ["patch", "note", "write", "edit"].contains(where: lowered.contains)
        if writes, argumentText?.contains(InkNotePaths.noteFileName) == true || lowered.hasPrefix("note") {
            return InkWorkStep(kind: .note, at: at)
        }
        return InkWorkStep(kind: .file, object: argumentText.map { ($0 as NSString).lastPathComponent }, at: at)
    }

    private static func appName(in lowered: String) -> String? {
        for word in appWords where lowered.contains(word) && !["composio", "multi execute", "tool schema"].contains(word) {
            return word.capitalized
        }
        return nil
    }

    /// Search text with operators removed.
    public static func cleanSearch(_ text: String) -> String {
        var result = text
        for token in searchNoise {
            result = result.replacingOccurrences(of: token, with: " ")
        }
        result = result.split(separator: " ").filter { $0 != "-" }.joined(separator: " ")
        return displayHost(result)
    }

    private static func displayHost(_ text: String) -> String {
        var result = text
        for prefix in ["https://", "http://", "www."] where result.hasPrefix(prefix) {
            result = String(result.dropFirst(prefix.count))
        }
        if result.hasPrefix("www.") { result = String(result.dropFirst(4)) }
        if let slash = result.firstIndex(of: "/"), !result.contains(" ") { result = String(result[..<slash]) }
        return result
    }
}

/// What the view shows.
public struct InkLiveLine: Sendable, Equatable {
    public enum Icon: Sendable, Equatable {
        case site(host: String)
        case app(toolkit: String, name: String)
    }

    public var kind: InkWorkStep.Kind
    public var text: String
    public var at: Double
    public var shownAt: Double
    public var icons: [Icon]
    public var moreIcons: Int
    public var batchID: String?

    public init(kind: InkWorkStep.Kind, text: String, at: Double, shownAt: Double, icons: [Icon] = [], moreIcons: Int = 0, batchID: String? = nil) {
        self.kind = kind
        self.text = text
        self.at = at
        self.shownAt = shownAt
        self.icons = icons
        self.moreIcons = moreIcons
        self.batchID = batchID
    }

    /// Batches join with `, ` and ` and `, with ` more` past three.
    public static func batchText(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        case 3: return "\(names[0]), \(names[1]) and \(names[2])"
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }
}

@MainActor
public final class InkLiveSteps: ObservableObject {
    public static let lineRateLimit = 2.5

    @Published public private(set) var steps: [String: InkWorkStep] = [:]
    @Published public private(set) var lines: [String: InkLiveLine] = [:]
    @Published public private(set) var plans: [String: [String]] = [:]
    private var lastPlans: [String: [String]] = [:]
    private var waitingLines: [String: InkLiveLine] = [:]
    private let clock: any InkClock
    /// Runs `tick` once a held-back line's wait is over (nothing called `tick`, so a held line never showed).
    private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void

    public init(
        clock: any InkClock = InkSystemClock(),
        schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
                work()
            }
        }
    ) {
        self.clock = clock
        self.schedule = schedule
    }

    private func hold(_ line: InkLiveLine, threadID: String, shownAt: Double, now: Double) {
        waitingLines[threadID] = line
        schedule(Self.lineRateLimit - (now - shownAt)) { [weak self] in self?.tick(threadID: threadID) }
    }

    /// Records a step and offers its line, holding it back while the last line is under 2.5 s old.
    public func record(_ step: InkWorkStep, threadID: String, icons: [InkLiveLine.Icon] = []) {
        steps[threadID] = step
        let now = clock.now()
        let line = InkLiveLine(kind: step.kind, text: step.presentText, at: step.at, shownAt: now, icons: Array(icons.prefix(3)), moreIcons: max(0, icons.count - 3))
        if let shown = lines[threadID], now - shown.shownAt < Self.lineRateLimit {
            hold(line, threadID: threadID, shownAt: shown.shownAt, now: now)
        } else {
            lines[threadID] = line
        }
    }

    /// Live steps for a program batch: the line of the same batch is replaced in place at once; another line
    /// waits out the 2.5 s limit as a step's would. Up to four icons, the rest counted.
    public static let batchIconLimit = 4

    public func recordBatch(kind: InkWorkStep.Kind, text: String, icons: [InkLiveLine.Icon], batchID: String, threadID: String) {
        guard !text.isEmpty else { return }
        let now = clock.now()
        var line = InkLiveLine(
            kind: kind, text: text, at: now, shownAt: now, icons: Array(icons.prefix(Self.batchIconLimit)),
            moreIcons: max(0, icons.count - Self.batchIconLimit), batchID: batchID)
        if let shown = lines[threadID], shown.batchID == batchID {
            line.shownAt = shown.shownAt
            lines[threadID] = line
        } else if let shown = lines[threadID], now - shown.shownAt < Self.lineRateLimit {
            hold(line, threadID: threadID, shownAt: shown.shownAt, now: now)
        } else {
            lines[threadID] = line
        }
    }

    /// Lets a held-back line show once the limit has passed.
    public func tick(threadID: String) {
        guard var waiting = waitingLines[threadID] else { return }
        let now = clock.now()
        if let shown = lines[threadID], now - shown.shownAt < Self.lineRateLimit { return }
        waiting.shownAt = now
        lines[threadID] = waiting
        waitingLines[threadID] = nil
    }

    /// Each step's status (`pending`, `in_progress`, `completed`), in the plan's order; empty when the plan came
    /// without them.
    @Published public private(set) var planStatuses: [String: [String]] = [:]

    public func setPlan(_ plan: [String], statuses: [String] = [], threadID: String) {
        if let old = plans[threadID] { lastPlans[threadID] = old }
        plans[threadID] = plan
        planStatuses[threadID] = statuses
    }

    public func clear(threadID: String) {
        steps[threadID] = nil
        lines[threadID] = nil
        waitingLines[threadID] = nil
        plans[threadID] = nil
        planStatuses[threadID] = nil
        lastPlans[threadID] = nil
    }
}
