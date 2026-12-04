import AppKit
import Testing
@testable import ViewersKit

private struct FixedMeasure: SpreadsheetTextMeasuring {
    var height: CGFloat = 50
    var width: CGFloat = 100
    func wrappedHeight(of text: String, style: SpreadsheetCellStyle, width: CGFloat, maximumHeight: CGFloat) -> CGFloat { height }
    func singleLineWidth(of text: String, style: SpreadsheetCellStyle) -> CGFloat { width }
}

private func address(_ name: String) -> SpreadsheetCellAddress { SpreadsheetAddressText.parse(name)! }

private func sheet(_ cells: [String: String] = [:]) -> SpreadsheetSheet {
    var sheet = SpreadsheetSheet(name: "s")
    for (name, text) in cells {
        let target = address(name)
        sheet.setCell(SpreadsheetCell(displayText: text, kind: Double(text) == nil ? .text : .number,
                                      numericValue: Double(text)),
                      row: target.row, column: target.column)
    }
    return sheet
}

@Suite struct SpreadsheetLayoutTests {
    @Test func emptySheetMinimums() {
        let layout = SpreadsheetGridLayout(sheet: sheet())
        #expect(layout.columnCount == 26)
        #expect(layout.rowCount == 100)
        #expect(layout.columnHeaderHeight == 22)
        #expect(layout.rowHeaderWidth == 42)
        #expect(layout.columnOffsets.count == 27)
        #expect(layout.totalWidth == 2600)
        #expect(layout.totalHeight == 2100)
    }

    @Test func spareRowsColumnsAndHeaderWidth() {
        var model = sheet()
        model.setCell(SpreadsheetCell(displayText: "x"), row: 998, column: 40)
        let layout = SpreadsheetGridLayout(sheet: model)
        #expect(layout.columnCount == 45)
        #expect(layout.rowCount == 1059)
        #expect(layout.rowHeaderWidth == 50)
    }

    @Test func frozenClamps() {
        var model = sheet()
        model.frozenRowCount = 500
        model.frozenColumnCount = 2
        let layout = SpreadsheetGridLayout(sheet: model)
        #expect(layout.frozenRowCount == 99)
        #expect(layout.frozenColumnCount == 2)
        #expect(layout.frozenWidth == 200)
    }

    @Test func hiddenAndCustomSizes() {
        var model = sheet()
        model.hiddenColumns = [1]
        model.customColumnWidths = [0: 55, 1: 500]
        model.hiddenRows = [2]
        model.customRowHeights = [0: 33, 2: 80]
        let layout = SpreadsheetGridLayout(sheet: model)
        #expect(layout.columnWidths[0] == 55)
        #expect(layout.columnWidths[1] == 0)
        #expect(layout.columnOffsets[2] == 55)
        #expect(layout.rowHeights[0] == 33)
        #expect(layout.rowHeights[2] == 0)
    }

    @Test func autoRowHeightRules() {
        var model = sheet()
        var wrap = SpreadsheetCellStyle()
        wrap.wrapsText = true
        model.styles = [SpreadsheetCellStyle(), wrap]
        model.setCell(SpreadsheetCell(displayText: "x", styleIndex: 1), row: 0, column: 0)
        model.setCell(SpreadsheetCell(displayText: "x", styleIndex: 1), row: 5000, column: 0)
        model.customColumnWidths[1] = 11 // leaves 3 pt, not above 4
        model.setCell(SpreadsheetCell(displayText: "x", styleIndex: 1), row: 1, column: 1)
        #expect(SpreadsheetGridLayout(sheet: model, measure: FixedMeasure(height: 49.2)).rowHeights[0] == 57)
        let layout = SpreadsheetGridLayout(sheet: model, measure: FixedMeasure(height: 9000))
        #expect(layout.rowHeights[0] == 420)
        #expect(layout.rowHeights[5000] == 21) // past the limit
        #expect(layout.rowHeights[1] == 21) // too narrow
        #expect(SpreadsheetGridLayout(sheet: model, measure: FixedMeasure(height: 1)).rowHeights[0] == 21)
    }

    @Test func resizeFloors() {
        var layout = SpreadsheetGridLayout(sheet: sheet())
        layout.setColumnWidth(1, column: 0)
        layout.setRowHeight(1, row: 0)
        #expect(layout.columnWidths[0] == 12)
        #expect(layout.rowHeights[0] == 10)
        #expect(layout.columnOffsets[1] == 12)
        #expect(layout.rowOffsets[1] == 10)
    }

    @Test func autoFitBounds() {
        var style = SpreadsheetCellStyle()
        style.indentLevel = 2
        var model = sheet()
        model.styles = [style]
        model.setCell(SpreadsheetCell(displayText: "x"), row: 0, column: 0)
        let layout = SpreadsheetGridLayout(sheet: model)
        #expect(layout.autoFitWidth(column: 0, measure: FixedMeasure(width: 100)) == CGFloat(132))
        #expect(layout.autoFitWidth(column: 0, measure: FixedMeasure(width: 1000)) == 640)
        #expect(layout.autoFitWidth(column: 1, measure: FixedMeasure()) == 40)
    }

    @Test func resizeHitTolerance() {
        var model = sheet()
        model.hiddenColumns = [1]
        let layout = SpreadsheetGridLayout(sheet: model)
        #expect(layout.columnResizeTarget(column: 0, contentX: 97) == 0)
        #expect(layout.columnResizeTarget(column: 0, contentX: 50) == nil)
        #expect(layout.columnResizeTarget(column: 2, contentX: 101) == 0) // skips the hidden column
        #expect(layout.rowResizeTarget(row: 0, contentY: 20) == 0)
        #expect(layout.rowResizeTarget(row: 1, contentY: 22) == 0)
    }

    @Test func hitZones() {
        var model = sheet()
        model.frozenColumnCount = 1
        model.frozenRowCount = 1
        let layout = SpreadsheetGridLayout(sheet: model)
        let scroll = CGPoint(x: 300, y: 42)
        #expect(layout.hit(CGPoint(x: 5, y: 5), scroll: scroll) == .corner)
        #expect(layout.hit(CGPoint(x: 42 + 50, y: 5), scroll: scroll) == .columnHeader(column: 0, contentX: 50))
        #expect(layout.hit(CGPoint(x: 42 + 150, y: 5), scroll: scroll) == .columnHeader(column: 4, contentX: 450))
        #expect(layout.hit(CGPoint(x: 5, y: 22 + 10), scroll: scroll) == .rowHeader(row: 0, contentY: 10))
        #expect(layout.hit(CGPoint(x: 42 + 150, y: 22 + 30), scroll: scroll) == .cell(address("E4")))
        #expect(layout.hit(CGPoint(x: 42 + 50, y: 22 + 10), scroll: scroll) == .cell(address("A1")))
    }

    @Test func paneGeometry() {
        var model = sheet()
        model.frozenColumnCount = 1
        model.frozenRowCount = 1
        let layout = SpreadsheetGridLayout(sheet: model)
        let size = CGSize(width: 800, height: 600)
        let scroll = CGPoint(x: 10, y: 20)
        let body = SpreadsheetPaneGeometry.make(.body, layout: layout, scroll: scroll, viewSize: size)
        #expect(body.frame == CGRect(x: 142, y: 43, width: 658, height: 557))
        #expect(body.cellOffset == CGPoint(x: -110, y: -41))
        #expect(body.rowDomain == 1..<100)
        #expect(body.columnDomain == 1..<26)
        let corner = SpreadsheetPaneGeometry.make(.corner, layout: layout, scroll: scroll, viewSize: size)
        #expect(corner.frame == CGRect(x: 0, y: 0, width: 142, height: 43))
        #expect(corner.rowDomain == 0..<1)
        let top = SpreadsheetPaneGeometry.make(.top, layout: layout, scroll: scroll, viewSize: size)
        #expect(top.rowHeaderWidth == 0)
        #expect(top.columnHeaderHeight == 22)
        let left = SpreadsheetPaneGeometry.make(.left, layout: layout, scroll: scroll, viewSize: size)
        #expect(left.rowHeaderWidth == 42)
        #expect(left.columnHeaderHeight == 0)
    }

    @Test func textPlacement() {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 30)
        func origin(_ h: SpreadsheetCellStyle.HorizontalAlignment, _ v: SpreadsheetCellStyle.VerticalAlignment) -> CGPoint {
            SpreadsheetTextPlacement.singleLineOrigin(rect: rect, textWidth: 40, lineHeight: 15, indent: 9, horizontal: h, vertical: v)
        }
        #expect(origin(.left, .top) == CGPoint(x: 23, y: 23))
        #expect(origin(.center, .center) == CGPoint(x: 40, y: 28)) // 27.5 rounds
        #expect(origin(.right, .bottom) == CGPoint(x: 57, y: 31))
        #expect(SpreadsheetTextPlacement.wrappedOrigin(rect: rect, measuredHeight: 100, indent: 0, vertical: .bottom).y == 22)
        #expect(SpreadsheetTextPlacement.wrappedOrigin(rect: rect, measuredHeight: 10, indent: 0, vertical: .center).y == 30)
        #expect(SpreadsheetTextPlacement.wrappedOrigin(rect: rect, measuredHeight: 10, indent: 9, vertical: .top) == CGPoint(x: 23, y: 22))
        #expect(SpreadsheetTextPlacement.fillHandle(rangeRect: rect) == CGRect(x: 106, y: 46, width: 6, height: 6))
    }

    @Test func generalAlignmentByKind() {
        let align = SpreadsheetTextPlacement.effectiveAlignment
        #expect(align(.general, .text) == .left)
        #expect(align(.general, .number) == .right)
        #expect(align(.general, .boolean) == .center)
        #expect(align(.general, .error) == .center)
        #expect(align(.right, .text) == .right)
    }
}

@Suite struct SpreadsheetNavigationTests {
    @Test func addressText() {
        #expect(SpreadsheetAddressText.columnName(0) == "A")
        #expect(SpreadsheetAddressText.columnName(25) == "Z")
        #expect(SpreadsheetAddressText.columnName(26) == "AA")
        #expect(SpreadsheetAddressText.parse("$B$3") == SpreadsheetCellAddress(row: 2, column: 1))
        #expect(SpreadsheetAddressText.parse("3B") == nil)
    }

    @Test func moveClampsAndSkipsHidden() {
        var model = sheet()
        model.hiddenRows = [1, 2]
        model.hiddenColumns = [1]
        let layout = SpreadsheetGridLayout(sheet: model)
        let move = SpreadsheetNavigation.move
        #expect(move(address("A1"), 1, 0, false, layout) == address("A4"))
        #expect(move(address("A4"), -1, 0, false, layout) == address("A1"))
        #expect(move(address("A1"), 0, 1, false, layout) == address("C1"))
        #expect(move(address("A1"), -1, -1, false, layout) == address("A1"))
    }

    @Test func moveLeavesAMergeFromItsFarEdge() {
        var model = sheet()
        model.mergedRanges = [SpreadsheetCellRange(address("B2"), address("C3"))]
        let layout = SpreadsheetGridLayout(sheet: model)
        #expect(SpreadsheetNavigation.move(from: address("B2"), deltaRow: 0, deltaColumn: 1, jump: false, layout: layout) == address("D2"))
        #expect(SpreadsheetNavigation.move(from: address("B2"), deltaRow: 1, deltaColumn: 0, jump: false, layout: layout) == address("B4"))
        #expect(SpreadsheetNavigation.move(from: address("C3"), deltaRow: 0, deltaColumn: -1, jump: false, layout: layout) == address("A3"))
    }

    @Test func jumpGoesToDataEdge() {
        let layout = SpreadsheetGridLayout(sheet: sheet(["D9": "x"]))
        let move = SpreadsheetNavigation.move
        #expect(move(address("B2"), 1, 0, true, layout) == address("B9"))
        #expect(move(address("B2"), -1, 0, true, layout) == address("B1"))
        #expect(move(address("B2"), 0, 1, true, layout) == address("D2"))
        #expect(move(address("B2"), 0, -1, true, layout) == address("A2"))
    }

    @Test func pageRows() {
        #expect(SpreadsheetNavigation.pageRows(clipHeight: 210, defaultRowHeight: 21) == 9)
        #expect(SpreadsheetNavigation.pageRows(clipHeight: 10, defaultRowHeight: 21) == 1)
        #expect(SpreadsheetNavigation.pageRows(clipHeight: 120, defaultRowHeight: 4) == 9) // 12 pt floor
    }

    @Test func rangeGrowsThroughChainedMerges() {
        var model = sheet()
        model.mergedRanges = [
            SpreadsheetCellRange(address("B1"), address("B3")),
            SpreadsheetCellRange(address("B3"), address("D3")),
        ]
        let grown = SpreadsheetNavigation.expandedForMerges(SpreadsheetCellRange(address("A1"), address("B1")), sheet: model)
        #expect(grown == SpreadsheetCellRange(address("A1"), address("D3")))
    }

    @Test func normalizeToMergeStart() {
        var model = sheet()
        model.mergedRanges = [SpreadsheetCellRange(address("B2"), address("C3"))]
        #expect(SpreadsheetNavigation.normalized(address("C3"), sheet: model) == address("B2"))
        #expect(SpreadsheetNavigation.normalized(address("A1"), sheet: model) == address("A1"))
    }

    @Test func summaryNamesAndStatistics() {
        let model = sheet(["A1": "1", "A2": "2.5", "A3": "note"])
        let layout = SpreadsheetGridLayout(sheet: model)
        let single = SpreadsheetNavigation.summary(
            selection: SpreadsheetNavigation.selection(anchor: address("A1"), extent: address("A1"), sheet: model),
            layout: layout
        )
        #expect(single.nameBoxText == "A1")
        #expect(single.formulaBarText == "1")
        #expect(single.statistics == nil)
        let range = SpreadsheetNavigation.summary(
            selection: SpreadsheetNavigation.selection(anchor: address("A1"), extent: address("B3"), sheet: model),
            layout: layout
        )
        #expect(range.nameBoxText == "A1:B3")
        #expect(range.statistics == "Sum: 3.5   Average: 1.75   Count: 3")
        let textOnly = SpreadsheetNavigation.summary(
            selection: SpreadsheetNavigation.selection(anchor: address("A3"), extent: address("A4"), sheet: model),
            layout: layout
        )
        #expect(textOnly.statistics == "Count: 1")
    }

    @Test func statisticDigits() {
        #expect(SpreadsheetNavigation.statisticNumber(1.23456) == "1.2346")
        #expect(SpreadsheetNavigation.statisticNumber(1234.5678).hasSuffix(".57"))
    }

    @Test func copyEscaping() {
        let model = sheet(["A1": "a\tb", "B1": "say \"hi\"", "A2": "x\ny", "B2": "plain"])
        let text = SpreadsheetNavigation.copyText(range: SpreadsheetCellRange(address("A1"), address("Z99")), sheet: model)
        #expect(text == "\"a\tb\"\t\"say \"\"hi\"\"\"\n\"x\ny\"\tplain")
    }

    @Test func copyRefusesAboveLimit() {
        var model = sheet()
        model.lastDataRow = 1000
        model.lastDataColumn = 500
        let range = SpreadsheetCellRange(firstRow: 0, firstColumn: 0, lastRow: 1000, lastColumn: 500)
        #expect(SpreadsheetNavigation.copyText(range: range, sheet: model) == nil)
    }
}

@Suite @MainActor struct SpreadsheetGridViewTests {
    private func grid(_ model: SpreadsheetSheet) -> SpreadsheetGridView {
        let view = SpreadsheetGridView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.load(sheet: model, identity: UUID().uuidString)
        view.layout()
        return view
    }

    private func key(_ view: SpreadsheetGridView, _ code: Int, shift: Bool = false, command: Bool = false) -> Bool {
        view.handleKey(code: code, characters: "", shift: shift, command: command, clipHeight: 210)
    }

    @Test func startsAtFirstUnfrozenCell() {
        var model = sheet()
        model.frozenRowCount = 2
        model.frozenColumnCount = 1
        let view = grid(model)
        #expect(view.anchor == address("B3"))
    }

    @Test func arrowsAndShiftExtend() {
        let view = grid(sheet())
        #expect(key(view, 124))
        #expect(view.anchor == address("B1"))
        #expect(key(view, 125, shift: true))
        #expect(view.anchor == address("B1"))
        #expect(view.extent == address("B2"))
        #expect(view.currentSelection?.range == SpreadsheetCellRange(address("B1"), address("B2")))
    }

    @Test func tabAndReturnNeverExtend() {
        let view = grid(sheet())
        #expect(key(view, 48))
        #expect(view.anchor == address("B1"))
        #expect(key(view, 48, shift: true))
        #expect(view.anchor == address("A1"))
        #expect(key(view, 36))
        #expect(view.anchor == address("A2"))
        #expect(key(view, 76, shift: true))
        #expect(view.anchor == address("A1"))
        #expect(view.extent == address("A1"))
    }

    @Test func pageHomeEnd() {
        let view = grid(sheet(["C40": "x"]))
        #expect(key(view, 121))
        #expect(view.anchor == address("A10")) // 9 rows at clip 210
        #expect(key(view, 116))
        #expect(view.anchor == address("A1"))
        #expect(key(view, 119))
        #expect(view.anchor == address("C1"))
        #expect(key(view, 119, command: true))
        #expect(view.anchor == address("C40"))
        #expect(key(view, 115))
        #expect(view.anchor == address("A40"))
        #expect(key(view, 115, command: true))
        #expect(view.anchor == address("A1"))
        #expect(!key(view, 0))
    }

    @Test func revealScrollsToTheExtent() {
        let view = grid(sheet())
        for _ in 0..<50 { _ = key(view, 125) }
        #expect(view.scrollOffset.y > 0)
    }

    @Test func summaryFiresOnlyOnChange() {
        let view = SpreadsheetGridView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        var summaries: [String] = []
        view.onSelectionChange = { summaries.append($0.nameBoxText) }
        view.load(sheet: sheet(), identity: "one")
        _ = view.handleKey(code: 124, characters: "", shift: false, command: false, clipHeight: 100)
        _ = view.handleKey(code: 123, characters: "", shift: false, command: false, clipHeight: 100)
        _ = view.handleKey(code: 123, characters: "", shift: false, command: false, clipHeight: 100)
        #expect(summaries == ["A1", "B1", "A1"])
    }

    @Test func selectAllCoversTheGrid() {
        let view = grid(sheet())
        view.selectAll()
        #expect(view.currentSelection?.range == SpreadsheetCellRange(firstRow: 0, firstColumn: 0, lastRow: 99, lastColumn: 25))
    }

    @Test func drawingOffscreenPutsColorsWhereTheContractSays() throws {
        var model = sheet(["A1": "hello"])
        var fill = SpreadsheetCellStyle()
        fill.fillColor = .init(red: 1, green: 0, blue: 0)
        model.styles.append(fill)
        model.setCell(SpreadsheetCell(displayText: "", styleIndex: 1), row: 2, column: 2)
        let view = grid(model)
        let pane = view.subviews.compactMap { $0 as? SpreadsheetPaneView }.first { $0.pane == .body }!
        let header = view.subviews.compactMap { $0 as? SpreadsheetPaneView }.first { $0.pane == .top }!

        func pixel(_ target: NSView, at point: NSPoint) throws -> NSColor {
            let rep = try #require(target.bitmapImageRepForCachingDisplay(in: target.bounds))
            target.cacheDisplay(in: target.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / target.bounds.width
            let color = try #require(rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale)))
            return try #require(color.usingColorSpace(.sRGB))
        }

        // C3 occupies x 200-300, y 42-63 in the body pane.
        let filled = try pixel(pane, at: NSPoint(x: 250, y: 50))
        // The cached bitmap's color space shifts pure red slightly.
        #expect(filled.redComponent > 0.95 && filled.greenComponent < 0.2 && filled.blueComponent < 0.1)
        // Grid line at the bottom of row 3, y = 63 - 0.5.
        let line = try pixel(pane, at: NSPoint(x: 350, y: 62))
        #expect(abs(line.redComponent - 0.886) < 0.02)
        let blank = try pixel(pane, at: NSPoint(x: 450, y: 150))
        #expect(blank.redComponent > 0.99 && blank.blueComponent > 0.99)
        // Column A's header is inside the selection.
        let selected = try pixel(header, at: NSPoint(x: 5, y: 5))
        #expect(abs(selected.redComponent - 0.827) < 0.02)
        #expect(abs(selected.blueComponent - 0.992) < 0.02)
        // Column B's is not.
        let plain = try pixel(header, at: NSPoint(x: 150, y: 5))
        #expect(abs(plain.redComponent - 0.973) < 0.02)
    }

    @Test func viewerStateClampsInitialSheet() {
        let workbook = SpreadsheetWorkbook(sheets: [SpreadsheetSheet(name: "a")], initialSheetIndex: 5)
        #expect(SpreadsheetViewerState(workbook: workbook).selectedSheetIndex == 0)
    }

    @Test func linkLabel() {
        #expect(SpreadsheetLinkButton.label(for: "https://example.com/a") == "example.com")
        #expect(SpreadsheetLinkButton.label(for: "mailto:a") == "Open link")
    }
}
