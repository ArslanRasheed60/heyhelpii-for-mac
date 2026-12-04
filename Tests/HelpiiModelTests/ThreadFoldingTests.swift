import Foundation
import Testing
@testable import HelpiiModel

@Suite struct ThreadFoldingTests {
    @Test func theFoldThresholds() {
        #expect(!ThreadFolding.shouldFold(inputTokens: 74_999, lastFoldAt: 0))
        #expect(ThreadFolding.shouldFold(inputTokens: 75_000, lastFoldAt: 0))
        #expect(!ThreadFolding.shouldFold(inputTokens: 120_000, lastFoldAt: 80_000))
        #expect(ThreadFolding.shouldFold(inputTokens: 125_000, lastFoldAt: 80_000))
        #expect(!ThreadFolding.shouldFold(inputTokens: 90_000, lastFoldAt: 0, floor: 100_000))
    }

    private func turn(_ n: Int) -> [ConversationThread.Item] {
        [.user([ContentBlock.text("ask \(n)")]), .assistant([.object(["type": "tool_use", "id": .string("t\(n)"), "name": "x", "input": .object([:])])]),
         .user([ContentBlock.toolResult(id: "t\(n)", content: "ok")]), .assistant([ContentBlock.text("reply \(n)")])]
    }

    @Test func foldingKeepsTheLastTurnsWholeAndReplacesTheRestWithOneNote() throws {
        let items = (0..<6).flatMap(turn)
        var thread = ConversationThread(items: items)
        let keep = try #require(ThreadFolding.keepFromIndex(items))
        #expect(keep == 8)  // turns 2...5 stay
        let folded = thread.fold(keepingFrom: keep, summarized: Array(items[..<keep]), summary: "S")
        #expect(folded)
        #expect(thread.items.count == items.count - keep + 1)
        guard case .note(let note) = thread.items.first else { Issue.record("no note"); return }
        #expect(note.hasPrefix(ThreadFolding.notePrefix))
        #expect(thread.unresolvedToolUseIDs.isEmpty)
    }

    @Test func aFoldThatCameBackAfterTheThreadMovedOnIsDropped() {
        let items = (0..<6).flatMap(turn)
        var thread = ConversationThread(items: Array(items.dropFirst()))
        let folded = thread.fold(keepingFrom: 8, summarized: Array(items[..<8]), summary: "S")
        #expect(!folded)
    }

    @Test func aShortThreadIsNotFolded() {
        #expect(ThreadFolding.keepFromIndex((0..<3).flatMap(turn)) == nil)
    }
}
