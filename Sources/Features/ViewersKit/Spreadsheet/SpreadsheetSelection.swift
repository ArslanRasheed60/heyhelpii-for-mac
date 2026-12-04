import Foundation

public struct SpreadsheetSelection: Equatable, Sendable {
    public var anchor: SpreadsheetCellAddress
    public var extent: SpreadsheetCellAddress
    public var range: SpreadsheetCellRange

    public init(anchor: SpreadsheetCellAddress, extent: SpreadsheetCellAddress, range: SpreadsheetCellRange) {
        self.anchor = anchor
        self.extent = extent
        self.range = range
    }
}

public struct SpreadsheetSelectionSummary: Equatable, Sendable {
    public var nameBoxText: String
    public var formulaBarText: String
    public var hyperlink: String?
    public var statistics: String?

    public init(nameBoxText: String = "", formulaBarText: String = "", hyperlink: String? = nil, statistics: String? = nil) {
        self.nameBoxText = nameBoxText
        self.formulaBarText = formulaBarText
        self.hyperlink = hyperlink
        self.statistics = statistics
    }
}

/// Keyboard and selection rules without a view.
public enum SpreadsheetNavigation {
    public static let statisticsCellLimit = 400_000
    public static let copyCellLimit = 500_000
    public static let pageRowHeightFloor: CGFloat = 12

    /// Grows until every merge it touches is inside.
    public static func expandedForMerges(_ start: SpreadsheetCellRange, sheet: SpreadsheetSheet) -> SpreadsheetCellRange {
        var range = start
        var changed = true
        while changed {
            changed = false
            for merge in sheet.mergedRanges where range.intersects(merge) && !range.contains(merge) {
                range = SpreadsheetCellRange(
                    firstRow: min(range.firstRow, merge.firstRow),
                    firstColumn: min(range.firstColumn, merge.firstColumn),
                    lastRow: max(range.lastRow, merge.lastRow),
                    lastColumn: max(range.lastColumn, merge.lastColumn)
                )
                changed = true
            }
        }
        return range
    }

    public static func selection(
        anchor: SpreadsheetCellAddress,
        extent: SpreadsheetCellAddress,
        sheet: SpreadsheetSheet
    ) -> SpreadsheetSelection {
        SpreadsheetSelection(
            anchor: anchor,
            extent: extent,
            range: expandedForMerges(SpreadsheetCellRange(anchor, extent), sheet: sheet)
        )
    }

    /// A clicked or arrived-at cell inside a merge becomes the merge's first cell.
    public static func normalized(_ address: SpreadsheetCellAddress, sheet: SpreadsheetSheet) -> SpreadsheetCellAddress {
        guard let merge = sheet.mergedRange(containing: address) else { return address }
        return SpreadsheetCellAddress(row: merge.firstRow, column: merge.firstColumn)
    }

    /// `jump` goes to the sheet edge of the data, not the next data boundary.
    public static func move(
        from origin: SpreadsheetCellAddress,
        deltaRow: Int,
        deltaColumn: Int,
        jump: Bool,
        layout: SpreadsheetGridLayout
    ) -> SpreadsheetCellAddress {
        let sheet = layout.sheet
        if jump {
            var row = origin.row
            var column = origin.column
            if deltaRow > 0 { row = max(0, sheet.lastDataRow) } else if deltaRow < 0 { row = 0 }
            if deltaColumn > 0 { column = max(0, sheet.lastDataColumn) } else if deltaColumn < 0 { column = 0 }
            return SpreadsheetCellAddress(row: row, column: column)
        }

        var row = origin.row
        var column = origin.column
        if let merge = sheet.mergedRange(containing: origin) {
            if deltaRow > 0 { row = merge.lastRow } else if deltaRow < 0 { row = merge.firstRow }
            if deltaColumn > 0 { column = merge.lastColumn } else if deltaColumn < 0 { column = merge.firstColumn }
        }
        row = min(max(row + deltaRow, 0), layout.rowCount - 1)
        column = min(max(column + deltaColumn, 0), layout.columnCount - 1)

        let rowStep = deltaRow < 0 ? -1 : 1
        while layout.rowHeights[row] == 0, (0..<layout.rowCount).contains(row + rowStep) { row += rowStep }
        let columnStep = deltaColumn < 0 ? -1 : 1
        while layout.columnWidths[column] == 0, (0..<layout.columnCount).contains(column + columnStep) {
            column += columnStep
        }
        return SpreadsheetCellAddress(row: row, column: column)
    }

    public static func pageRows(clipHeight: CGFloat, defaultRowHeight: CGFloat) -> Int {
        max(1, Int(clipHeight / max(pageRowHeightFloor, defaultRowHeight)) - 1)
    }

    public static func summary(
        selection: SpreadsheetSelection,
        layout: SpreadsheetGridLayout
    ) -> SpreadsheetSelectionSummary {
        let sheet = layout.sheet
        let range = selection.range
        let isAnchorRange = range == sheet.mergedRange(containing: selection.anchor) || range.isSingleCell
        let first = SpreadsheetCellAddress(row: range.firstRow, column: range.firstColumn)
        let last = SpreadsheetCellAddress(row: range.lastRow, column: range.lastColumn)
        let name = isAnchorRange
            ? SpreadsheetAddressText.name(selection.anchor)
            : SpreadsheetAddressText.name(first) + ":" + SpreadsheetAddressText.name(last)
        return SpreadsheetSelectionSummary(
            nameBoxText: name,
            formulaBarText: sheet.cell(at: selection.anchor)?.formulaBarText ?? "",
            hyperlink: sheet.hyperlinks[selection.anchor],
            statistics: range.isSingleCell ? nil : statistics(range: range, sheet: sheet)
        )
    }

    /// `Sum: n   Average: n   Count: n`, or `Count: n` for non-numeric selections.
    static func statistics(range: SpreadsheetCellRange, sheet: SpreadsheetSheet) -> String? {
        var sum = 0.0
        var numericCount = 0
        var count = 0
        var visited = 0
        let lastRow = min(range.lastRow, sheet.lastDataRow)
        let lastColumn = min(range.lastColumn, sheet.lastDataColumn)
        guard lastRow >= range.firstRow, lastColumn >= range.firstColumn else { return nil }
        outer: for row in range.firstRow...lastRow {
            guard let cells = sheet.cellsByRow[row] else {
                visited += lastColumn - range.firstColumn + 1
                if visited >= statisticsCellLimit { break outer }
                continue
            }
            for column in range.firstColumn...lastColumn {
                visited += 1
                if visited > statisticsCellLimit { break outer }
                guard let cell = cells[column], !cell.displayText.isEmpty else { continue }
                count += 1
                if let value = cell.numericValue {
                    sum += value
                    numericCount += 1
                }
            }
        }
        if numericCount > 0 {
            let average = sum / Double(numericCount)
            return "Sum: \(statisticNumber(sum))   Average: \(statisticNumber(average))   Count: \(count)"
        }
        return count > 0 ? "Count: \(count)" : nil
    }

    /// Four fraction digits below 1000, else two.
    static func statisticNumber(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = abs(value) < 1000 ? 4 : 2
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Nil above the cell limit.
    public static func copyText(range: SpreadsheetCellRange, sheet: SpreadsheetSheet) -> String? {
        let lastRow = min(range.lastRow, max(sheet.lastDataRow, range.firstRow))
        let lastColumn = min(range.lastColumn, max(sheet.lastDataColumn, range.firstColumn))
        let clamped = SpreadsheetCellRange(
            firstRow: range.firstRow, firstColumn: range.firstColumn, lastRow: lastRow, lastColumn: lastColumn
        )
        guard clamped.cellCount <= copyCellLimit else { return nil }
        return (clamped.firstRow...clamped.lastRow).map { row in
            (clamped.firstColumn...clamped.lastColumn).map { column in
                let text = sheet.cellsByRow[row]?[column]?.displayText ?? ""
                guard text.contains(where: { $0 == "\t" || $0 == "\"" || $0.isNewline }) else { return text }
                return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: "\t")
        }.joined(separator: "\n")
    }
}
