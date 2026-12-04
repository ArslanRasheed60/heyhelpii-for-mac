import Foundation
import Testing
@testable import JobsKit

@MainActor @Suite struct WorkShelfTests {
    private func piece(_ id: String, thread: String? = nil, reply: String = "Done.", files: [String] = [], routine: Bool = false, ask: String = "do it",
                       at seconds: Double, summary: String = "s", key: String? = nil) -> HelpiiWorkPiece {
        HelpiiWorkPiece(id: id, slug: "ada", threadID: thread, clientTurnKey: key, ask: ask, title: "T", summary: summary, reply: reply,
                        artifactPaths: files, finishedAt: Date(timeIntervalSince1970: seconds), isRoutineRun: routine)
    }

    @Test func aReplyIsSplitIntoItsParts() {
        let reply = "Here it is.\n<DONE_TITLE> Trip Plan </DONE_TITLE>\n<ARTIFACTS>\n- ~/plan.md\n* /tmp/x.pdf\nnotes.txt\n</ARTIFACTS>\n<ANSWER>{\"outcome\":\"Three days\"}</ANSWER>"
        let parts = HelpiiWorkReplyParts.split(reply, home: "/Users/me")
        #expect(parts.body == "Here it is.")
        #expect(parts.doneTitle == "Trip Plan")
        #expect(parts.summary == "Three days")
        #expect(parts.artifacts == ["/Users/me/plan.md", "/tmp/x.pdf"])
        #expect(HelpiiWorkReplyParts.split("<SUMMARY>Short.</SUMMARY>ok").summary == "Short.")
    }

    @Test func aFinishedTurnLeavesAPiece() throws {
        let made = try #require(HelpiiWorkPiece.finishedTurn(
            slug: "ada", threadID: "t1", turnID: "u1", ask: "  plan a trip ", reply: "All set.\n<SUMMARY>Planned.</SUMMARY>", completedName: nil,
            finalSummary: nil, artifactPaths: [], isRoutineRun: false, finishedAt: Date(timeIntervalSince1970: 5)))
        #expect(made.id == "t1#u1" && made.clientTurnKey == "u1" && made.ask == "plan a trip")
        #expect(made.summary == "Planned." && made.reply == "All set." && !made.failed)
        #expect(HelpiiWorkPiece.finishedTurn(slug: "ada", threadID: nil, turnID: "u2", ask: "a", reply: "<SUMMARY>x</SUMMARY>", completedName: nil,
                                             finalSummary: nil, artifactPaths: [], isRoutineRun: false, finishedAt: Date()) == nil)
    }

    @Test func recordingMergesRekeysSortsAndKeepsSixty() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = WorkPieceStore(paths: JobPaths(support: root), files: LocalJobFileAccess())
        try store.record([piece("a", reply: "a long first reply", at: 10, key: "k1")], slug: "ada", save: true)
        // Same turn key, new id: it takes the stored id and time; the stored longer reply stays, its empty summary is filled.
        try store.record([piece("b", reply: "short", at: 99, summary: "", key: "k1")], slug: "ada", save: true)
        let kept = try #require(store.worksBySlug["ada"])
        #expect(kept.count == 1 && kept[0].id == "a" && kept[0].reply == "a long first reply" && kept[0].summary == "s")
        try store.record((0..<70).map { piece("p\($0)", at: Double(100 + $0)) }, slug: "ada", save: true)
        let all = try #require(store.worksBySlug["ada"])
        #expect(all.count == 60 && all.first?.id == "p69")
        let reloaded = WorkPieceStore(paths: JobPaths(support: root), files: LocalJobFileAccess())
        reloaded.load(slug: "ada")
        #expect(reloaded.worksBySlug["ada"]?.count == 60)
    }

    @Test func piecesAreSortedOntoTheShelf() {
        let longReply = String(repeating: "word ", count: 50)
        #expect(HelpiiWorkShelf.kind(of: piece("f", files: ["/a.pdf"], at: 1), isFollowUp: false) == .made)
        #expect(HelpiiWorkShelf.kind(of: piece("q", reply: "Which day suits you?", at: 1), isFollowUp: false) == .question)
        #expect(HelpiiWorkShelf.kind(of: piece("s", reply: "Yes, it is open.", at: 1), isFollowUp: false) == .quickAnswer)
        #expect(HelpiiWorkShelf.kind(of: piece("l", reply: longReply, at: 1), isFollowUp: false) == .made)
        #expect(HelpiiWorkShelf.kind(of: piece("l", reply: longReply, at: 1), isFollowUp: true) == .quickAnswer)
        let pieces = [
            piece("q", thread: "t2", reply: "Which day suits you?", at: 50),
            piece("r2", reply: longReply, routine: true, ask: "Morning news · run 3", at: 40),
            piece("r1", reply: longReply, routine: true, ask: "morning news · run 2", at: 30),
            piece("x", thread: "t1", reply: "Yes.", at: 20), piece("m", thread: "t1", reply: longReply, at: 10),
        ]
        let shelf = HelpiiWorkShelf.build(pieces)
        #expect(shelf.openQuestion?.id == "q")
        #expect(shelf.made.map(\.id) == ["r2", "m"])
        #expect(shelf.quickAnswers.map(\.id) == ["x"])
        #expect(shelf.routineRunCounts == ["r2": 2])
        // A question that is not the newest piece is dropped.
        #expect(HelpiiWorkShelf.build(Array(pieces.dropFirst()) + [piece("q2", reply: "Ok?", at: 5)]).openQuestion == nil)
    }

    @Test func theCardShowsAnOpenQuestionElseTheLatestPiece() {
        let now = Date(timeIntervalSince1970: 1000)
        let question = piece("q", thread: "t", reply: "Which?", at: 990, summary: "Which one?")
        let waiting = HelpiiCardLatest.resting(shelf: HelpiiWorkShelf.build([question]), pieces: [question], now: now)
        #expect(waiting == HelpiiCardLatest(kind: .needsYou, label: "Waiting for your answer", text: "Which one?", artifactEntries: [], threadID: "t"))
        let made = piece("m", files: ["/a.pdf"], at: 990, summary: "Report ready")
        let latest = HelpiiCardLatest.resting(shelf: HelpiiWorkShelf.build([made]), pieces: [made], now: now)
        #expect(latest?.label == "Latest · just now" && latest?.text == "Report ready" && latest?.artifactEntries == ["/a.pdf"])
        #expect(HelpiiCardLatest.resting(shelf: HelpiiWorkShelf(), pieces: [], now: now) == nil)
        // The first sentence only when strictly below 220 characters.
        #expect(WorkPieceText.summary(String(repeating: "a", count: 218) + ". Next.") == String(repeating: "a", count: 218) + ".")
        #expect(WorkPieceText.summary(String(repeating: "a", count: 219) + ". Next.").hasSuffix("…"))
    }
}
