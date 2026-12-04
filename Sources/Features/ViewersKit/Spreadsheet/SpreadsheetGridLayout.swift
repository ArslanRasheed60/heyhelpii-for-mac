import CoreGraphics
import Foundation

/// Measures wrapped text and single-line text for the grid. Injected so layout stays testable without drawing.
public protocol SpreadsheetTextMeasuring {
    func wrappedHeight(of text: String, style: SpreadsheetCellStyle, width: CGFloat, maximumHeight: CGFloat) -> CGFloat
    func singleLineWidth(of text: String, style: SpreadsheetCellStyle) -> CGFloat
}

public struct SpreadsheetGridLayout {
    public static let minimumColumns = 26
    public static let spareColumns = 5
    public static let minimumRows = 100
    public static let spareRows = 61
    public static let columnHeaderHeight: CGFloat = 22
    public static let autoSizedRowLimit = 5000
    public static let minimumResizeColumnWidth: CGFloat = 12
    public static let minimumResizeRowHeight: CGFloat = 10
    public static let autoHeightCap: CGFloat = 420
    public static let autoHeightPad: CGFloat = 7
    public static let autoHeightMeasure: CGFloat = 2000
    public static let autoFitMinimum: CGFloat = 40
    public static let autoFitMaximum: CGFloat = 640
    public static let indentPerLevel: CGFloat = 9
    public static let resizeHitTolerance: CGFloat = 4

    public let sheet: SpreadsheetSheet
    public let columnCount: Int
    public let rowCount: Int
    public let frozenRowCount: Int
    public let frozenColumnCount: Int
    public let columnHeaderHeight: CGFloat
    public let rowHeaderWidth: CGFloat
    public private(set) var columnWidths: [CGFloat]
    public private(set) var rowHeights: [CGFloat]
    public private(set) var columnOffsets: [CGFloat]
    public private(set) var rowOffsets: [CGFloat]

    public init(sheet: SpreadsheetSheet, measure: (any SpreadsheetTextMeasuring)? = nil) {
        self.sheet = sheet
        columnCount = max(sheet.lastDataColumn + Self.spareColumns, Self.minimumColumns)
        rowCount = max(sheet.lastDataRow + Self.spareRows, Self.minimumRows)
        frozenRowCount = min(sheet.frozenRowCount, max(rowCount - 1, 0))
        frozenColumnCount = min(sheet.frozenColumnCount, max(columnCount - 1, 0))
        columnHeaderHeight = Self.columnHeaderHeight
        rowHeaderWidth = max(42, CGFloat(String(rowCount).count) * 8 + 18)

        let widths = (0..<columnCount).map { column -> CGFloat in
            if sheet.hiddenColumns.contains(column) { return 0 }
            return CGFloat(sheet.customColumnWidths[column] ?? sheet.defaultColumnWidth)
        }
        columnWidths = widths
        rowHeights = (0..<rowCount).map { row -> CGFloat in
            if sheet.hiddenRows.contains(row) { return 0 }
            if let custom = sheet.customRowHeights[row] { return CGFloat(custom) }
            let standard = CGFloat(sheet.defaultRowHeight)
            guard row < Self.autoSizedRowLimit, let measure, let cells = sheet.cellsByRow[row] else { return standard }
            var height = standard
            for (column, cell) in cells where column < widths.count {
                let style = sheet.style(for: cell)
                let available = widths[column] - 8
                guard style.wrapsText, available > 4, !cell.displayText.isEmpty else { continue }
                let measured = measure.wrappedHeight(
                    of: cell.displayText, style: style, width: available, maximumHeight: Self.autoHeightMeasure
                )
                height = max(height, min(Self.autoHeightCap, ceil(measured) + Self.autoHeightPad))
            }
            return height
        }
        columnOffsets = Self.prefixSums(widths)
        rowOffsets = Self.prefixSums(rowHeights)
    }

    private static func prefixSums(_ values: [CGFloat]) -> [CGFloat] {
        var output = [CGFloat](repeating: 0, count: values.count + 1)
        for index in values.indices { output[index + 1] = output[index] + values[index] }
        return output
    }

    public var totalWidth: CGFloat { columnOffsets[columnCount] }
    public var totalHeight: CGFloat { rowOffsets[rowCount] }
    public var frozenWidth: CGFloat { columnOffsets[frozenColumnCount] }
    public var frozenHeight: CGFloat { rowOffsets[frozenRowCount] }

    public mutating func setColumnWidth(_ width: CGFloat, column: Int) {
        guard columnWidths.indices.contains(column) else { return }
        columnWidths[column] = max(Self.minimumResizeColumnWidth, width)
        columnOffsets = Self.prefixSums(columnWidths)
    }

    public mutating func setRowHeight(_ height: CGFloat, row: Int) {
        guard rowHeights.indices.contains(row) else { return }
        rowHeights[row] = max(Self.minimumResizeRowHeight, height)
        rowOffsets = Self.prefixSums(rowHeights)
    }

    /// Rows have no equivalent.
    public func autoFitWidth(column: Int, measure: any SpreadsheetTextMeasuring) -> CGFloat {
        var widest: CGFloat = 0
        for cells in sheet.cellsByRow.values {
            guard let cell = cells[column], !cell.displayText.isEmpty else { continue }
            let style = sheet.style(for: cell)
            let width = measure.singleLineWidth(of: cell.displayText, style: style)
                + CGFloat(style.indentLevel) * Self.indentPerLevel
            widest = max(widest, width)
        }
        return min(Self.autoFitMaximum, max(Self.autoFitMinimum, widest + 8 + 6))
    }

    /// Index whose span contains `position`, clamped.
    public static func index(of position: CGFloat, offsets: [CGFloat]) -> Int {
        let count = offsets.count - 1
        guard count > 0, position >= 0 else { return 0 }
        var low = 0
        var high = count
        while low + 1 < high {
            let middle = (low + high) / 2
            if offsets[middle] <= position { low = middle } else { high = middle }
        }
        return min(low, count - 1)
    }

    public func cellRect(row: Int, column: Int) -> CGRect {
        CGRect(x: columnOffsets[column], y: rowOffsets[row], width: columnWidths[column], height: rowHeights[row])
    }

    public func rangeRect(_ range: SpreadsheetCellRange) -> CGRect {
        let lastColumn = min(range.lastColumn, columnCount - 1)
        let lastRow = min(range.lastRow, rowCount - 1)
        return CGRect(
            x: columnOffsets[range.firstColumn],
            y: rowOffsets[range.firstRow],
            width: columnOffsets[lastColumn + 1] - columnOffsets[range.firstColumn],
            height: rowOffsets[lastRow + 1] - rowOffsets[range.firstRow]
        )
    }

    /// Resize target near a column edge; `x` is in content coordinates.
    public func columnResizeTarget(column: Int, contentX x: CGFloat) -> Int? {
        guard columnWidths.indices.contains(column) else { return nil }
        if abs(x - columnOffsets[column + 1]) <= Self.resizeHitTolerance { return column }
        if column > 0, abs(x - columnOffsets[column]) <= Self.resizeHitTolerance {
            return (0..<column).last { columnWidths[$0] != 0 }
        }
        return nil
    }

    /// Mirror of the column rule.
    public func rowResizeTarget(row: Int, contentY y: CGFloat) -> Int? {
        guard rowHeights.indices.contains(row) else { return nil }
        if abs(y - rowOffsets[row + 1]) <= Self.resizeHitTolerance { return row }
        if row > 0, abs(y - rowOffsets[row]) <= Self.resizeHitTolerance {
            return (0..<row).last { rowHeights[$0] != 0 }
        }
        return nil
    }

    public enum Hit: Equatable, Sendable {
        case columnHeader(column: Int, contentX: CGFloat)
        case rowHeader(row: Int, contentY: CGFloat)
        case cell(SpreadsheetCellAddress)
        case corner
    }

    /// `point` is in grid-view coordinates; `scroll` is the scroll offset of the unfrozen area.
    public func hit(_ point: CGPoint, scroll: CGPoint) -> Hit {
        let inColumnHeader = point.y < columnHeaderHeight
        let inRowHeader = point.x < rowHeaderWidth
        if inColumnHeader, inRowHeader { return .corner }

        let localX = point.x - rowHeaderWidth
        let contentX = localX < frozenWidth ? localX : localX + scroll.x
        let localY = point.y - columnHeaderHeight
        let contentY = localY < frozenHeight ? localY : localY + scroll.y

        if inColumnHeader {
            return .columnHeader(column: Self.index(of: contentX, offsets: columnOffsets), contentX: contentX)
        }
        if inRowHeader {
            return .rowHeader(row: Self.index(of: contentY, offsets: rowOffsets), contentY: contentY)
        }
        return .cell(SpreadsheetCellAddress(
            row: Self.index(of: contentY, offsets: rowOffsets),
            column: Self.index(of: contentX, offsets: columnOffsets)
        ))
    }
}

/// What one of the four panes shows.
public struct SpreadsheetPaneGeometry: Equatable, Sendable {
    public enum Pane: CaseIterable, Sendable { case corner, top, left, body }

    public var frame: CGRect
    public var rowDomain: Range<Int>
    public var columnDomain: Range<Int>
    /// Add to a cell's content coordinates to get pane coordinates.
    public var cellOffset: CGPoint
    public var columnHeaderHeight: CGFloat
    public var rowHeaderWidth: CGFloat

    public static func make(
        _ pane: Pane,
        layout: SpreadsheetGridLayout,
        scroll: CGPoint,
        viewSize: CGSize
    ) -> SpreadsheetPaneGeometry {
        let header = layout.columnHeaderHeight
        let rowHeader = layout.rowHeaderWidth
        let frozenWidth = layout.frozenWidth
        let frozenHeight = layout.frozenHeight
        let frozenColumns = 0..<layout.frozenColumnCount
        let frozenRows = 0..<layout.frozenRowCount
        let openColumns = layout.frozenColumnCount..<layout.columnCount
        let openRows = layout.frozenRowCount..<layout.rowCount
        let rightWidth = max(0, viewSize.width - rowHeader - frozenWidth)
        let lowerHeight = max(0, viewSize.height - header - frozenHeight)
        switch pane {
        case .corner:
            return .init(
                frame: CGRect(x: 0, y: 0, width: rowHeader + frozenWidth, height: header + frozenHeight),
                rowDomain: frozenRows, columnDomain: frozenColumns,
                cellOffset: CGPoint(x: rowHeader, y: header),
                columnHeaderHeight: header, rowHeaderWidth: rowHeader
            )
        case .top:
            return .init(
                frame: CGRect(x: rowHeader + frozenWidth, y: 0, width: rightWidth, height: header + frozenHeight),
                rowDomain: frozenRows, columnDomain: openColumns,
                cellOffset: CGPoint(x: -frozenWidth - scroll.x, y: header),
                columnHeaderHeight: header, rowHeaderWidth: 0
            )
        case .left:
            return .init(
                frame: CGRect(x: 0, y: header + frozenHeight, width: rowHeader + frozenWidth, height: lowerHeight),
                rowDomain: openRows, columnDomain: frozenColumns,
                cellOffset: CGPoint(x: rowHeader, y: -frozenHeight - scroll.y),
                columnHeaderHeight: 0, rowHeaderWidth: rowHeader
            )
        case .body:
            return .init(
                frame: CGRect(x: rowHeader + frozenWidth, y: header + frozenHeight, width: rightWidth, height: lowerHeight),
                rowDomain: openRows, columnDomain: openColumns,
                cellOffset: CGPoint(x: -frozenWidth - scroll.x, y: -frozenHeight - scroll.y),
                columnHeaderHeight: 0, rowHeaderWidth: 0
            )
        }
    }
}
