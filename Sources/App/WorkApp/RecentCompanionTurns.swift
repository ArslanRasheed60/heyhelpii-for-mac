import Foundation
import AppCore

public enum RecentCompanionTurns {
    public enum Selection: Equatable, Sendable {
        /// A new job or thread.
        case newJob
        /// A message from the person to a running or earlier job or a Helpii.
        case followUp
        /// A retry, a routine run, a suggestion, a step continuing: nothing.
        case none
    }

    public struct Turn: Equatable, Sendable {
        public var id: UUID
        public var user: String
        public var reply: String
        public var createdAt: Date
    }

    /// At most 10 kept, the person's words cut at 250, the reply at 450; a turn with no words of theirs is not kept.
    static let kept = 10
    static let userCharacters = 250
    static let replyCharacters = 450
    /// A new job reads turns at most this old.
    static let newJobSeconds: TimeInterval = 180
    /// A follow-up reads turns since the thread last heard, at most this far back.
    static let followUpSeconds: TimeInterval = 1_800
    /// A new job's ask that refers back to the conversation.
    static let phrases = ["do it", "do that", "do this", "do them", "go ahead", "let's do it", "lets do it", "now do", "now that", "what about", "and that", "and this"]
    static let words: Set<String> = ["it", "that", "this", "them", "those", "these"]

    /// The conversation's exchanges: each of their messages with the reply that followed, oldest first, the last 10.
    public static func turns(_ messages: [ConversationMessage]) -> [Turn] {
        var turns: [Turn] = []
        var asked: ConversationMessage?
        var replies: [String] = []
        func close() {
            guard let asked else { return }
            let user = asked.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !user.isEmpty {
                let reply = replies.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                turns.append(Turn(id: asked.id, user: String(user.prefix(userCharacters)), reply: String(reply.prefix(replyCharacters)), createdAt: asked.date))
            }
        }
        for message in messages {
            switch message.role {
            case .user:
                close()
                asked = message
                replies = []
            case .assistant:
                if asked != nil { replies.append(message.text) }
            case .tool, .system:
                continue
            }
        }
        close()
        return Array(turns.suffix(kept))
    }

    static func refersBack(_ ask: String) -> Bool {
        let lowered = ask.lowercased()
        if phrases.contains(where: lowered.contains) { return true }
        let tokens = lowered.split { !$0.isLetter && $0 != "'" }.map(String.init)
        return tokens.contains(where: words.contains)
    }

    /// A new job: only when its ask refers back; turns no new job took yet, at most 180 s old, the last 10.
    static func forNewJob(_ turns: [Turn], ask: String, consumed: Set<UUID>, now: Date) -> [Turn] {
        guard refersBack(ask) else { return [] }
        return Array(turns.filter { !consumed.contains($0.id) && now.timeIntervalSince($0.createdAt) <= newJobSeconds }.suffix(kept))
    }

    /// A follow-up: turns since the thread last heard, at most 30 minutes back; the first time, only turns no new job took; the last 10.
    static func forFollowUp(_ turns: [Turn], lastHeard: Date?, consumed: Set<UUID>, now: Date) -> [Turn] {
        let since = max(lastHeard ?? .distantPast, now.addingTimeInterval(-followUpSeconds))
        return Array(turns.filter { $0.createdAt > since && (lastHeard != nil || !consumed.contains($0.id)) }.suffix(kept))
    }
}
