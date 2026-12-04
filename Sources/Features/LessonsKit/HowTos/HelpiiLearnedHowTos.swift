import Foundation

/// One line a finished job learned about this user's setup. JSON keys are the field names.
public struct HelpiiLearnedHowTo: Codable, Equatable, Sendable {
    public var text: String
    public var learnedAt: Date
    public var jobID: String?

    public init(text: String, learnedAt: Date, jobID: String? = nil) {
        self.text = text
        self.learnedAt = learnedAt
        self.jobID = jobID
    }
}

public final class HelpiiLearnedHowTos: @unchecked Sendable {
    public static let defaultsKey = "helpii.jobs.learnedHowTos.v1"

    public static let maximumLinesPerReply = 3
    public static let maximumCharactersPerLine = 240
    public static let maximumKept = 60
    public static let recentAlwaysIncluded = 10
    public static let maximumOlderMatches = 5
    public static let minimumWordLength = 3

    public static let promptHeader = "\nNotes earlier jobs made about this user's setup (use what applies; some may be stale):\n"

    public static let stopWords: Set<String> = [
        "the", "and", "for", "with", "from", "that", "this", "what", "when", "where", "which", "your", "their",
        "have", "has", "was", "are", "can", "you", "my", "me", "it", "is", "in", "on", "of", "to", "a", "an", "or",
        "at", "by", "use", "used", "search", "find", "get", "next", "latest",
    ]

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let date: @Sendable () -> Date
    private var stored: [HelpiiLearnedHowTo]

    public init(defaults: UserDefaults = .standard, date: @escaping @Sendable () -> Date = { Date() }) {
        self.defaults = defaults
        self.date = date
        stored = Self.load(from: defaults)
    }

    public var howTos: [HelpiiLearnedHowTo] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    /// The body of a `<LEARNED>` block to at most three clean lines. nil gives nothing.
    public static func parse(_ block: String?) -> [String] {
        guard let block else { return [] }
        let lines = block
            .split(whereSeparator: \.isNewline)
            .map(normalizedLine)
            .filter { !$0.isEmpty }
            .prefix(maximumLinesPerReply)
        return lines.map { String($0.prefix(maximumCharactersPerLine)) }
    }

    /// Nothing new means nothing is written.
    public func add(_ lines: [String], jobID: String?) {
        lock.lock()
        defer { lock.unlock() }
        let known = Set(stored.map { Self.duplicateKey($0.text) })
        let fresh = lines.filter { !known.contains(Self.duplicateKey($0)) }
        guard !fresh.isEmpty else { return }
        let learnedAt = date()
        stored.append(contentsOf: fresh.map { HelpiiLearnedHowTo(text: $0, learnedAt: learnedAt, jobID: jobID) })
        if stored.count > Self.maximumKept {
            stored.removeFirst(stored.count - Self.maximumKept)
        }
        persist()
    }

    /// Older matches, then the newest ten.
    public func recall(for request: String) -> [String] {
        Self.recall(from: howTos.map(\.text), request: request)
    }

    /// The text injected into a job prompt, or an empty string when nothing applies.
    public func promptSection(for request: String) -> String {
        Self.promptSection(lines: recall(for: request))
    }

    /// Part of account reset.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        stored = []
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    public static func recall(from texts: [String], request: String) -> [String] {
        let recent = Array(texts.suffix(recentAlwaysIncluded))
        let words = queryWords(request)
        // Newest older line first, then a descending sort by score: among equal scores the newer line comes first,
        // and the final reverse puts the strongest match last, next to the recent lines.
        let scored = texts.dropLast(recentAlwaysIncluded).reversed()
            .map { (text: $0, score: queryWords($0).intersection(words).count) }
            .filter { $0.score > 0 }
        let best = stableSorted(scored) { $0.score > $1.score }.prefix(maximumOlderMatches)
        return best.map(\.text).reversed() + recent
    }

    public static func promptSection(lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        return promptHeader + lines.map { "- \($0)" }.joined(separator: "\n")
    }

    /// Lowercased, split on anything that is not a letter or number, at least three long, no stop words.
    public static func queryWords(_ text: String) -> Set<String> {
        let words = text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= minimumWordLength && !stopWords.contains($0) }
        return Set(words)
    }

    public static func duplicateKey(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Trims spaces and the bullets `-`, `*`, `•` from both ends.
    private static func normalizedLine(_ line: Substring) -> String {
        line.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-*•")))
    }

    private static func stableSorted<Element>(_ elements: [Element], by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        elements.enumerated()
            .sorted { lhs, rhs in
                if areInIncreasingOrder(lhs.element, rhs.element) { return true }
                if areInIncreasingOrder(rhs.element, lhs.element) { return false }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func load(from defaults: UserDefaults) -> [HelpiiLearnedHowTo] {
        guard let data = defaults.data(forKey: defaultsKey) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HelpiiLearnedHowTo].self, from: data)) ?? []
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(stored) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
