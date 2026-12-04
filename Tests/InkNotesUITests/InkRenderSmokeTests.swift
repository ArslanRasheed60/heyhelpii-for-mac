import AppKit
import InkNotesKit
@testable import InkNotesUI
import SwiftUI
import Testing

/// Off-screen renders. They show every object branch builds and paints.
@MainActor
@Suite struct InkRenderSmokeTests {
    private func block(_ kind: InkDocument.Kind, text: String = "Line", attributes: [String: String] = [:], items: [InkDocument.Item] = [], columns: [String] = []) -> InkLiveNote.Block {
        let value = InkDocument.Block(kind: kind, text: text, attributes: attributes, items: items, columns: columns)
        let liveItems = items.enumerated().map { index, item in
            InkLiveNote.Item(id: "i\(index)", stamps: [.init(at: 0, value: item, edit: nil)], words: .plain(item.text), cells: item.cells.map { .plain($0) }, detail: item.detail.map { .plain($0) }, landsAt: 0)
        }
        return InkLiveNote.Block(id: kind.rawValue, stamps: [.init(at: 0, value: value, edit: nil)], words: .plain(text), items: liveItems, landsAt: 0)
    }

    private func paintedSize<V: View>(_ view: V) -> CGSize? {
        let renderer = ImageRenderer(content: view.frame(width: 378).environment(\.inkClock, 1_000))
        return renderer.nsImage?.size
    }

    private static let rows = [InkDocument.Item(text: "One", detail: "more", cells: ["a", "b"]), InkDocument.Item(text: "Two", cells: ["c", "d"], mark: .pick, isChecked: true)]

    @Test(arguments: InkDocument.Kind.allCases)
    func everyKindPaints(kind: InkDocument.Kind) {
        let attributes = ["value": "12", "big": "12", "values": "1,2,3", "goal": "2", "state": "ok", "of": "20", "days": "xx.x", "to": "2030-01-01", "total": "$5", "url": "https://example.com", "from": "SFO", "yes": "go", "go": "x", "app": "gmail", "when": "2030-01-01", "path": "/tmp/a.pdf", "n": "3", "next": "Tue", "since": "Mon"]
        let live = block(kind, attributes: attributes, items: Self.rows, columns: ["A", "B"])
        let size = paintedSize(InkGroupView(group: InkGroup(kind: kind, blocks: [live])))
        #expect(size != nil)
        #expect((size?.width ?? 0) > 0)
    }

    @Test func supportingFilesTilesAndSketchPaint() {
        var file = block(.file, attributes: ["path": "/tmp/a.pdf"])
        file.stamps[0].value.attributes["_supporting_files"] = "1"
        #expect(paintedSize(InkGroupView(group: InkGroup(kind: .file, blocks: [file]))) != nil)
        let tile = block(.figure, attributes: ["value": "1", "_tiles": "1", "look": "tape"])
        #expect(paintedSize(InkGroupView(group: InkGroup(kind: .tiles, blocks: [tile]))) != nil)
        let sketch = block(.drawing, text: "box 10 10 50 40 \"a\" red fill\narrow 0 0 90 90 curved\ncircle 40 40 20 dashed\ntext 5 5 \"hi\" big\nicon 9 9 star 20\ndot 3 3\nbadge 6 6 \"1\"\npath 1,1 2,2 3,9", attributes: ["h": "120"])
        #expect((paintedSize(InkSketchView(block: sketch)) ?? .zero).height >= 119)
    }

    @Test func sheetAndTopOfNotePaintAParsedNote() {
        let text = "# A title\n\n## In short\n\nA line of prose.\n\n- one\n- two\n"
        let note = InkLiveNote.replay([InkLiveNote.Input(at: 0, document: InkParser.parse(text, isPartial: false), isEdit: false, isPartial: false)])
        #expect(!note.pages.isEmpty)
        #expect((paintedSize(InkSheetView(note: note, clock: 1_000)) ?? .zero).height > 40)
        #expect(paintedSize(InkTopOfNote(note: note, clock: 1_000, isScaled: true)) != nil)
        #expect(paintedSize(InkSheetView(note: note, clock: 1_000, isWorking: true, followsPenInHeight: 200)) != nil)
    }
}
