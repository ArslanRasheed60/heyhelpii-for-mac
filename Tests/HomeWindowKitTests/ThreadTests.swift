import Foundation
import Testing
@testable import HomeWindowKit

private let t0 = Date(timeIntervalSince1970: 1_000_000)

@Test func turnRowOrderAndSuffixes() {
    let turn = HeyHelpiiWindowTurn(id: "t", date: t0, prompt: "ask", attachedFiles: ["/a"], replySegments: ["one", "two"], files: ["/f"], threadID: "x", ending: .finished, duration: 3, finishedAt: t0)
    let rows = HeyHelpiiWindowThreadRows.build(stored: [turn])
    #expect(rows.map(\.id) == ["t-date", "t-attached", "t-ask", "t-reply", "t-files", "t-footer"])
    #expect(rows[3].kind == .reply("one\n\ntwo"))
    #expect(rows[4].kind == .files(["/f"], threadID: "x"))
    #expect(rows[5].kind == .footer(duration: 3, finishedAt: t0, copyText: "one\n\ntwo"))
}

@Test func failedAndStoppedNotes() {
    let rows = HeyHelpiiWindowThreadRows.build(stored: [
        HeyHelpiiWindowTurn(id: "a", date: t0, prompt: "x", ending: .failed),
        HeyHelpiiWindowTurn(id: "b", date: t0, prompt: "y", ending: .stopped),
    ])
    #expect(rows.first { $0.id == "a-failed" }?.kind == .note("This turn didn't finish."))
    #expect(rows.first { $0.id == "b-stopped" }?.kind == .note("Stopped."))
}

@Test func dateSeparatorAtHourGapBetweenConsecutiveTurns() {
    let rows = HeyHelpiiWindowThreadRows.build(stored: [
        HeyHelpiiWindowTurn(id: "a", date: t0, prompt: "x", ending: .stopped),
        HeyHelpiiWindowTurn(id: "b", date: t0.addingTimeInterval(3599), prompt: "x", ending: .stopped),
        HeyHelpiiWindowTurn(id: "c", date: t0.addingTimeInterval(3599 + 3600), prompt: "x", ending: .stopped),
    ])
    #expect(rows.filter { if case .dateSeparator = $0.kind { true } else { false } }.map(\.id) == ["a-date", "c-date"])
}

@Test func livePrefixAndTyping() {
    let id = UUID()
    let rows = HeyHelpiiWindowThreadRows.build(stored: [], live: (id, HeyHelpiiWindowTurn(id: "ignored", date: t0, prompt: "ask", ending: .running)))
    #expect(rows.map(\.id) == ["live-\(id.uuidString)-date", "live-\(id.uuidString)-ask", "live-\(id.uuidString)-typing"])
    #expect(rows.last?.kind == .typing)
}

@Test func pendingDedupeWindowAndNormalization() {
    let pending = HeyHelpiiWindowPendingSent(text: "Hello   There", sentAt: t0)
    let matching = HeyHelpiiWindowTurn(id: "s", date: t0.addingTimeInterval(-5), prompt: "well hello\nthere friend")
    let tooOld = HeyHelpiiWindowTurn(id: "s", date: t0.addingTimeInterval(-5.1), prompt: "hello there")
    #expect(HeyHelpiiWindowThreadRows.normalizedPrompt(" A\n  b\tC ") == "a b c")
    #expect(HeyHelpiiWindowThreadRows.isAbsorbed(pending, by: [matching]))
    #expect(!HeyHelpiiWindowThreadRows.isAbsorbed(pending, by: [tooOld]))
    let rows = HeyHelpiiWindowThreadRows.build(stored: [tooOld], pending: [pending])
    #expect(rows.contains { $0.id == "pending-\(pending.id.uuidString)-ask" })
    #expect(!HeyHelpiiWindowThreadRows.build(stored: [matching], pending: [pending]).contains { $0.id.hasPrefix("pending-") })
}

@Test func shownRowWindow() {
    #expect(HeyHelpiiWindowThreadRows.initialShownRowCount == 40)
    #expect(HeyHelpiiWindowThreadRows.earlierStep == 40)
    let rows = (0..<45).map { HeyHelpiiWindowRow(id: "\($0)", kind: .note("")) }
    let visible = HeyHelpiiWindowThreadRows.visibleRows(rows, shownRowCount: 40)
    #expect(visible.count == 40 && visible.first?.id == "5")
    #expect(HeyHelpiiWindowThreadRows.hasEarlierRows(rows, shownRowCount: 40))
    #expect(!HeyHelpiiWindowThreadRows.hasEarlierRows(rows, shownRowCount: 80))
}

@Test func envelopesStripped() {
    let handoff = "<AGENT_HANDOFF>\nUser request (typed or spoken):\nmake a report\nHeyHelpii's brief:\nsecret\nHow to read this:\nzzz\n</AGENT_HANDOFF>"
    #expect(HeyHelpiiWindowPromptDisplay.strip(handoff) == "make a report")
    let realtime = "<REALTIME_AGENT_HANDOFF>Realtime-inferred task: book it\nHow to read this (a)\nRecent voice conversation, trimmed\nold</REALTIME_AGENT_HANDOFF>"
    #expect(HeyHelpiiWindowPromptDisplay.strip(realtime) == "book it")
    let lease = "<helpii_agent_turn_lease_metadata>id=1</helpii_agent_turn_lease_metadata>\nUser transcript: hi there"
    #expect(HeyHelpiiWindowPromptDisplay.strip(lease) == "hi there")
    #expect(HeyHelpiiWindowPromptDisplay.displayText("plain") == "plain")
}

@Test func markdownBlocks() {
    let text = """
    # Title
    para one
    line two

    - a
    * b
    • c
    + d

    1. x
    2) y

    > quoted
    > more

    ---
    ```swift
    let a = 1
    ```
    | H1 | H2 | H3 |
    | --- | :---: | ---: |
    | 1 | 2 | 3 |
    after
    """
    let blocks = HeyHelpiiMarkdownParser.parse(text)
    #expect(blocks == [
        .heading(level: 1, text: "Title"),
        .paragraph("para one\nline two"),
        .bullets(["a", "b", "c", "d"]),
        .numbered(["x", "y"]),
        .quote("quoted\nmore"),
        .rule,
        .code(language: "swift", lines: ["let a = 1"]),
        .table(headers: ["H1", "H2", "H3"], alignments: [.leading, .center, .trailing], rows: [["1", "2", "3"]]),
        .paragraph("after"),
    ])
}

@Test func blockIDPrefixes() {
    #expect(HeyHelpiiMarkdownBlock.heading(level: 2, text: "t").id.hasPrefix("h2-"))
    #expect(HeyHelpiiMarkdownBlock.paragraph("t").id.hasPrefix("p-"))
    #expect(HeyHelpiiMarkdownBlock.bullets([]).id.hasPrefix("ul-"))
    #expect(HeyHelpiiMarkdownBlock.numbered([]).id.hasPrefix("ol-"))
    #expect(HeyHelpiiMarkdownBlock.code(language: nil, lines: []).id.hasPrefix("code-"))
    #expect(HeyHelpiiMarkdownBlock.quote("").id.hasPrefix("q-"))
    #expect(HeyHelpiiMarkdownBlock.rule.id == "hr")
    #expect(HeyHelpiiMarkdownBlock.table(headers: [], alignments: [], rows: []).id.hasPrefix("table-"))
    #expect(HeyHelpiiMarkdownBlock.callout(kind: .note, text: "").id.hasPrefix("callout-"))
    #expect(HeyHelpiiMarkdownBlock.checklist([]).id.hasPrefix("check-"))
    #expect(HeyHelpiiMarkdownBlock.chart(HeyHelpiiReplyChart(points: [])).id.hasPrefix("chart-"))
    #expect(HeyHelpiiMarkdownBlock.sources([]).id.hasPrefix("sources-"))
}

@Suite struct LongPendingMessageTests {
    @Test func aLongMessageMatchesByItsOpening() {
        let typed = String(repeating: "word ", count: 80) + "the end as typed"
        let sent = Date()
        let pending = HeyHelpiiWindowPendingSent(text: typed, sentAt: sent)
        let stored = HeyHelpiiWindowTurn(id: "t1", date: sent, prompt: String(repeating: "word ", count: 80) + "the end, cleaned up")
        #expect(HeyHelpiiWindowThreadRows.isAbsorbed(pending, by: [stored]))
        let short = HeyHelpiiWindowPendingSent(text: "hello there", sentAt: sent)
        #expect(!HeyHelpiiWindowThreadRows.isAbsorbed(short, by: [HeyHelpiiWindowTurn(id: "t2", date: sent, prompt: "hello")]))
    }
}


@Test func anAcknowledgedSteerGetsAThumbsUpRow() {
    let steer = HeyHelpiiWindowPendingSent(text: "  use blue please ", sentAt: t0)
    let other = HeyHelpiiWindowPendingSent(text: "and bigger", sentAt: t0.addingTimeInterval(5))
    let rows = HeyHelpiiWindowThreadRows.build(stored: [], pending: [steer, other], acknowledgedSteers: ["use blue please"])
    let kinds = rows.map(\.kind).filter { $0 != .dateSeparator(t0) && $0 != .dateSeparator(t0.addingTimeInterval(5)) }
    #expect(kinds == [.sent("use blue please"), .tapback, .sent("and bigger")] || kinds == [.sent("  use blue please "), .tapback, .sent("and bigger")])
    #expect(HeyHelpiiWindowThreadRows.build(stored: [], pending: [steer]).allSatisfy { $0.kind != .tapback })
}

@Test func theLatestTurnsFileChangesShowUnderIt() {
    let changes = [HeyHelpiiWindowFileChange(path: "/w/report.md", label: "Created", isDeleted: false), HeyHelpiiWindowFileChange(path: "/w/old.txt", label: "Deleted", isDeleted: true)]
    let done = HeyHelpiiWindowTurn(id: "t", date: t0, prompt: "ask", replySegments: ["ok"], ending: .finished)
    let finished = HeyHelpiiWindowThreadRows.build(stored: [done], fileChanges: changes).map(\.id)
    #expect(finished == ["t-date", "t-ask", "t-reply", "t-changes", "t-footer"])
    let running = HeyHelpiiWindowTurn(id: "r", date: t0, prompt: "go", ending: .running)
    let id = UUID()
    let live = HeyHelpiiWindowThreadRows.build(stored: [], live: (id, running), fileChanges: changes).map(\.kind)
    #expect(live.suffix(2) == [.fileChanges(changes), .typing])
    #expect(HeyHelpiiWindowThreadRows.build(stored: [done]).allSatisfy { if case .fileChanges = $0.kind { return false } else { return true } })
}

@Test func anApprovedSuggestionShowsAsItsDescription() {
    let text = "[Suggested task \"Sort receipts\" approved]\nSix receipts in Downloads need a folder.\n\nBrief: file them by month."
    #expect(HeyHelpiiWindowPromptDisplay.displayText(text) == "Six receipts in Downloads need a folder.")
    #expect(HeyHelpiiWindowPromptDisplay.displayText("[Suggested task \"Sort receipts\" approved]\n\n\nBrief") == "Sort receipts")
    #expect(HeyHelpiiChatMarkers.approval("Sort receipts please") == nil)
}

@Test func aFoundedHelpiiSaysHelloInItsChat() {
    let text = HeyHelpiiChatMarkers.foundingLines(name: "PDF \"Buddy\"", firstMessage: "Hey! I read PDFs.\n  Send me one.", rest: "Read the lease and list the dates.")
    #expect(text == "[New Helpii \"PDF 'Buddy'\" founded]\nHey! I read PDFs. Send me one.\n\nRead the lease and list the dates.")
    let parsed = HeyHelpiiChatMarkers.founding(text)
    #expect(parsed == .init(helpiiName: "PDF 'Buddy'", firstMessage: "Hey! I read PDFs. Send me one.", remainder: "Read the lease and list the dates."))
    #expect(HeyHelpiiWindowPromptDisplay.displayText(text) == "Hey! I read PDFs. Send me one.")
    let plain = HeyHelpiiChatMarkers.foundingLines(name: "Scout", firstMessage: "", rest: "Watch prices.")
    #expect(HeyHelpiiWindowPromptDisplay.displayText(plain) == "Hi, I'm Scout.")
    let approved = HeyHelpiiChatMarkers.foundingLines(name: "Scout", firstMessage: "", rest: "[Suggested task \"Watch\" approved]\nWatch flight prices.\n\nBrief")
    #expect(HeyHelpiiWindowPromptDisplay.displayText(approved) == "Watch flight prices.")
}
