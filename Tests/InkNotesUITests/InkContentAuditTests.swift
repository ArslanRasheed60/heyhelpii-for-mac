import AppKit
import InkNotesKit
@testable import InkNotesUI
import SwiftUI
import Testing

/// Values below come from the addresses in the sources.
@MainActor
@Suite struct InkContentAuditTests {
    private func link(_ id: String, _ label: String, _ url: String) -> (id: String, value: InkDocument.Block) {
        (id, InkDocument.Block(kind: .link, text: label, attributes: ["url": url], items: [], columns: []))
    }
    private func plain(_ id: String, _ kind: InkDocument.Kind) -> (id: String, value: InkDocument.Block) {
        (id, InkDocument.Block(kind: kind, text: "x", attributes: [:], items: [], columns: []))
    }

    @Test func actionLabelMakesACardOnAnyHost() {
        let blocks = [plain("p", .paragraph), link("a", "open the page", "https://example.com/x")]
        #expect(InkGrouping.madeLinkIDs(blocks: blocks) == ["a"])
        #expect(InkMadeLinks.match(url: "https://example.com/x").name == "example.com")
        #expect(InkMadeLinks.match(url: "https://example.com/x").symbol == "link")
    }

    @Test func madeHostInARunStaysASource() {
        let blocks = [link("a", "Plan", "https://docs.google.com/document/d/1"), link("b", "Other", "https://docs.google.com/document/d/2")]
        #expect(InkGrouping.madeLinkIDs(blocks: blocks).isEmpty)
    }

    @Test func loneLinkOnAMadeHostNeedsAPageWithoutFiles() {
        let lone = link("a", "Plan", "https://docs.google.com/document/d/1")
        #expect(InkGrouping.madeLinkIDs(blocks: [plain("p", .paragraph), lone]) == ["a"])
        #expect(InkGrouping.madeLinkIDs(blocks: [plain("f", .file), plain("p", .paragraph), lone]).isEmpty)
    }

    @Test func loneLinkAfterTheAnswerIsMadeOnAnyHost() {
        #expect(InkGrouping.madeLinkIDs(blocks: [plain("x", .answer), link("a", "Report", "https://example.com")]) == ["a"])
    }

    @Test func aSourcesLabelIsNeverMadeAndThreeIsTheCap() {
        #expect(InkGrouping.madeLinkIDs(blocks: [link("a", "open source link", "https://docs.google.com/x")]).isEmpty)
        let many = (0..<5).map { link("\($0)", "open \($0)", "https://example.com") }
        #expect(InkGrouping.madeLinkIDs(blocks: many).count == 3)
    }

    @Test func madeLinkTable() {
        #expect(InkMadeLinks.match(url: "https://mail.google.com/mail/u/0/#inbox/abc") == .init(name: "Gmail", symbol: "envelope.fill", tintHex: 0xD93025))
        #expect(InkMadeLinks.match(url: "https://mail.google.com/mail/u/0/#drafts/abc").name == "Gmail draft")
        #expect(InkMadeLinks.match(url: "https://docs.google.com/document/d/1") == .init(name: "Google Doc", symbol: "doc.text.fill", tintHex: 0x1A73E8))
        #expect(InkMadeLinks.match(url: "https://drive.google.com/a").name == "Google Drive")
        #expect(InkMadeLinks.match(url: "https://x.notion.site/a").name == "Notion page")
        #expect(InkMadeLinks.match(url: "https://example.com/figma.com").name == "example.com")
        #expect(InkMadeLinks.match(url: "https://www.canva.com/a").tintHex == 0x00A3AD)
        #expect(InkMadeLinks.match(url: "https://a.vercel.app").tintHex == 0x2F6FDB)
    }

    @Test func ticketSymbol() {
        #expect(InkTicketView.symbol(kind: "show", from: "A") == "ticket.fill")
        #expect(InkTicketView.symbol(kind: nil, from: nil) == "ticket.fill")
        #expect(InkTicketView.symbol(kind: nil, from: "SFO") == "airplane")
        #expect(InkTicketView.symbol(kind: "train", from: nil) == "tram.fill")
    }

    @Test func tableRigidAndFlexibleColumns() {
        #expect(!InkTableMetrics.isRigid(column: 0, rows: [["a", "b"]]))
        #expect(InkTableMetrics.isRigid(column: 1, rows: [["a", "12"], ["b", "1,234,567.89"]]))
        #expect(!InkTableMetrics.isRigid(column: 1, rows: [["a", "a longer plain cell here"]]))
        let columns = ["what", "cost"]
        let wide = InkTableMetrics(columns: columns, rows: [["Rent", "12"]], available: 378)
        #expect(wide.scale == 1)
        #expect(abs(wide.widths.reduce(0, +) - 378) < 0.5)
        #expect(wide.widths.count == 2)
        let long = String(repeating: "word ", count: 40)
        let tight = InkTableMetrics(columns: ["a", "b", "c"], rows: [[long, long, long]], available: 300)
        #expect(tight.scale == 1 || tight.scale < 1)
        #expect(abs(tight.widths.reduce(0, +) - 300) < 0.5)
        #expect(tight.widths.allSatisfy { $0 >= 0 })
    }

    @Test func tablePaintsWithAPickedRow() {
        let item = InkDocument.Item(text: "One", cells: ["a", "b"], mark: .pick)
        let value = InkDocument.Block(kind: .table, text: "", attributes: [:], items: [item], columns: ["A", "B"])
        let live = InkLiveNote.Item(id: "i", stamps: [.init(at: 0, value: item, edit: nil)], words: .plain("One"), cells: [.plain("a"), .plain("b")], detail: nil, landsAt: 0)
        let block = InkLiveNote.Block(id: "t", stamps: [.init(at: 0, value: value, edit: nil)], words: .plain(""), items: [live], landsAt: 0)
        let renderer = ImageRenderer(content: InkTableView(block: block).frame(width: 378).environment(\.inkClock, 1_000))
        #expect(renderer.nsImage != nil)
    }

    @Test func gelButtonsPaint() {
        var ran = false
        let view = InkPillButton(title: "Go", filled: true) { ran = true }
        #expect(ImageRenderer(content: view).nsImage != nil)
        #expect(!ran)
    }
}
