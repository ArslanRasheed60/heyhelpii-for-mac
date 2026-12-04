import Foundation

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

/// Oldest go past 60.
public final class LearnedHowToStore: @unchecked Sendable {
    public static let cap = 60

    private let lock = NSLock()
    private let documents: JobDocumentStore
    private var entries: [HelpiiLearnedHowTo]

    public init(documents: JobDocumentStore) {
        self.documents = documents
        if let data = documents.data(forKey: JobKeys.learnedHowTos),
           let decoded = try? JobJSON.decoder().decode([HelpiiLearnedHowTo].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }
    }

    public var all: [HelpiiLearnedHowTo] {
        lock.withLock { entries }
    }

    public static let maximumCharactersPerLine = 240

    public static func duplicateKey(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    public func add(_ lines: [String], jobID: String?, now: Date) {
        lock.withLock {
            let known = Set(entries.map { Self.duplicateKey($0.text) })
            let fresh = lines.compactMap { JobText.nonEmpty($0).map { String($0.prefix(Self.maximumCharactersPerLine)) } }
                .filter { !known.contains(Self.duplicateKey($0)) }
            guard !fresh.isEmpty else { return }
            entries.append(contentsOf: fresh.map { HelpiiLearnedHowTo(text: $0, learnedAt: now, jobID: jobID) })
            if entries.count > Self.cap { entries.removeFirst(entries.count - Self.cap) }
            if let data = try? JobJSON.encoder().encode(entries) {
                try? documents.set(data, forKey: JobKeys.learnedHowTos)
            }
        }
    }

    /// The section a turn carries when the ledger says so.
    public func promptSection() -> String? {
        let current = all
        guard !current.isEmpty else { return nil }
        return "Things earlier jobs learned about this user's setup. Use what fits; any of it may be out of date:\n" + current.map { "- \($0.text)" }.joined(separator: "\n")
    }
}
