import Foundation
import CryptoKit

/// Per-thread fingerprints of standing context, so each section goes out only when it changed. Pure value; the store
/// below saves it.
public struct StandingContextLedger: Codable, Equatable, Sendable {
    public enum Section: String, Codable, CaseIterable, Sendable {
        case userMemory, agentInstructions, activeSkills, learnedHowTos
    }

    public static let threadCap = 2000

    public private(set) var fingerprintsByThreadID: [String: [String: String]] = [:]
    public private(set) var threadOrder: [String] = []

    public init() {}

    public static func fingerprint(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func shouldSend(_ section: Section, text: String?, thread: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        guard let thread else { return true }
        return fingerprintsByThreadID[thread]?[section.rawValue] != Self.fingerprint(text)
    }

    /// After a turn. The thread moves to the end; the oldest go past 2000.
    public mutating func record(_ sections: [Section: String], thread: String) {
        var stored = fingerprintsByThreadID[thread] ?? [:]
        for (section, text) in sections where !text.isEmpty {
            stored[section.rawValue] = Self.fingerprint(text)
        }
        fingerprintsByThreadID[thread] = stored
        threadOrder.removeAll { $0 == thread }
        threadOrder.append(thread)
        while threadOrder.count > Self.threadCap {
            fingerprintsByThreadID[threadOrder.removeFirst()] = nil
        }
    }

    /// A failed launch does not count as delivered.
    public mutating func forget(thread: String) {
        fingerprintsByThreadID[thread] = nil
        threadOrder.removeAll { $0 == thread }
    }
}

/// `threadsStartedWithInstructions`: decides whether a thread's system prompt already covers the standing
/// instructions.
public struct ThreadInstructionsMarker: Codable, Equatable, Sendable {
    public private(set) var fingerprintByThreadID: [String: String] = [:]
    public private(set) var threadOrder: [String] = []

    public init() {}

    public func isCovered(thread: String, instructions: String) -> Bool {
        fingerprintByThreadID[thread] == StandingContextLedger.fingerprint(instructions)
    }

    public mutating func mark(thread: String, instructions: String) {
        fingerprintByThreadID[thread] = StandingContextLedger.fingerprint(instructions)
        threadOrder.removeAll { $0 == thread }
        threadOrder.append(thread)
        while threadOrder.count > StandingContextLedger.threadCap {
            fingerprintByThreadID[threadOrder.removeFirst()] = nil
        }
    }

    public mutating func forget(thread: String) {
        fingerprintByThreadID[thread] = nil
        threadOrder.removeAll { $0 == thread }
    }
}

public struct StandingContextStore: Sendable {
    public let documents: JobDocumentStore

    public init(documents: JobDocumentStore) {
        self.documents = documents
    }

    public func loadLedger() -> StandingContextLedger {
        guard let data = documents.data(forKey: JobKeys.standingContext) else { return StandingContextLedger() }
        return (try? JSONDecoder().decode(StandingContextLedger.self, from: data)) ?? StandingContextLedger()
    }

    public func save(_ ledger: StandingContextLedger) throws {
        try documents.set(try JSONEncoder().encode(ledger), forKey: JobKeys.standingContext)
    }

    public func loadMarker() -> ThreadInstructionsMarker {
        guard let data = documents.data(forKey: JobKeys.threadsStartedWithInstructions) else { return ThreadInstructionsMarker() }
        return (try? JSONDecoder().decode(ThreadInstructionsMarker.self, from: data)) ?? ThreadInstructionsMarker()
    }

    public func save(_ marker: ThreadInstructionsMarker) throws {
        try documents.set(try JSONEncoder().encode(marker), forKey: JobKeys.threadsStartedWithInstructions)
    }
}
