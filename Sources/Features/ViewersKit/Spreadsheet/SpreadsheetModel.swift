import HelpiiDesign
import Foundation

public enum SpreadsheetReadError: Error, Equatable {
    case unsupportedEntry(String)
    case missingPart(String)
    case notAZipArchive
    case tooLarge
    case unreadable
}

public enum SpreadsheetLimits {
    public static let maximumFileBytes = 0x5000000
    public static let maximumEntryBytes = 0x19000000
    public static let maximumCells = 1_500_000
}

public struct SpreadsheetCellAddress: Hashable, Sendable {
    public var row: Int
    public var column: Int
    public init(row: Int, column: Int) {
        self.row = row
        self.column = column
    }
}

public struct SpreadsheetCellRange: Hashable, Sendable {
    public var firstRow: Int
    public var firstColumn: Int
    public var lastRow: Int
    public var lastColumn: Int

    public init(firstRow: Int, firstColumn: Int, lastRow: Int, lastColumn: Int) {
        self.firstRow = firstRow
        self.firstColumn = firstColumn
        self.lastRow = lastRow
        self.lastColumn = lastColumn
    }

    public init(_ a: SpreadsheetCellAddress, _ b: SpreadsheetCellAddress) {
        self.init(firstRow: min(a.row, b.row), firstColumn: min(a.column, b.column),
                  lastRow: max(a.row, b.row), lastColumn: max(a.column, b.column))
    }

    public func contains(_ address: SpreadsheetCellAddress) -> Bool {
        (firstRow...lastRow).contains(address.row) && (firstColumn...lastColumn).contains(address.column)
    }

    public func intersects(_ other: SpreadsheetCellRange) -> Bool {
        firstRow <= other.lastRow && other.firstRow <= lastRow
            && firstColumn <= other.lastColumn && other.firstColumn <= lastColumn
    }

    public func contains(_ other: SpreadsheetCellRange) -> Bool {
        firstRow <= other.firstRow && lastRow >= other.lastRow
            && firstColumn <= other.firstColumn && lastColumn >= other.lastColumn
    }

    public var isSingleCell: Bool { firstRow == lastRow && firstColumn == lastColumn }
    public var cellCount: Int { (lastRow - firstRow + 1) * (lastColumn - firstColumn + 1) }
}

public struct SpreadsheetCell: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case text, number, boolean, error }

    public var displayText: String
    public var formulaBarText: String
    public var kind: Kind
    public var numericValue: Double?
    public var styleIndex: Int

    public init(
        displayText: String,
        formulaBarText: String? = nil,
        kind: Kind = .text,
        numericValue: Double? = nil,
        styleIndex: Int = 0
    ) {
        self.displayText = displayText
        self.formulaBarText = formulaBarText ?? displayText
        self.kind = kind
        self.numericValue = numericValue
        self.styleIndex = styleIndex
    }
}

public struct SpreadsheetBorderEdge: Hashable, Sendable {
    public var width: Double
    public var color: HelpiiColorValue
    public var isDashed: Bool
    public init(width: Double, color: HelpiiColorValue, isDashed: Bool) {
        self.width = width
        self.color = color
        self.isDashed = isDashed
    }
}

public struct SpreadsheetCellStyle: Hashable, Sendable {
    public enum HorizontalAlignment: Hashable, Sendable { case general, left, center, right }
    public enum VerticalAlignment: Hashable, Sendable { case top, center, bottom }

    public static let defaultFontSize = 12.5

    public var isBold = false
    public var isItalic = false
    public var isUnderlined = false
    public var isStruckThrough = false
    public var fontSize = SpreadsheetCellStyle.defaultFontSize
    public var textColor: HelpiiColorValue?
    public var fillColor: HelpiiColorValue?
    public var horizontalAlignment = HorizontalAlignment.general
    public var verticalAlignment = VerticalAlignment.bottom
    public var wrapsText = false
    public var indentLevel = 0
    public var leftBorder: SpreadsheetBorderEdge?
    public var rightBorder: SpreadsheetBorderEdge?
    public var topBorder: SpreadsheetBorderEdge?
    public var bottomBorder: SpreadsheetBorderEdge?
    public var numberFormatCode = "General"

    public init() {}
}

public struct SpreadsheetSheet: Sendable {
    public var name: String
    public var cellsByRow: [Int: [Int: SpreadsheetCell]] = [:]
    public var lastDataRow = -1
    public var lastDataColumn = -1
    public var customColumnWidths: [Int: Double] = [:]
    public var defaultColumnWidth: Double
    public var customRowHeights: [Int: Double] = [:]
    public var defaultRowHeight: Double
    public var hiddenRows: Set<Int> = []
    public var hiddenColumns: Set<Int> = []
    public var mergedRanges: [SpreadsheetCellRange] = []
    public var frozenRowCount = 0
    public var frozenColumnCount = 0
    public var showsGridLines = true
    public var hyperlinks: [SpreadsheetCellAddress: String] = [:]
    public var styles: [SpreadsheetCellStyle]

    public init(
        name: String,
        defaultColumnWidth: Double = 100,
        defaultRowHeight: Double = 21,
        styles: [SpreadsheetCellStyle] = [SpreadsheetCellStyle()]
    ) {
        self.name = name
        self.defaultColumnWidth = defaultColumnWidth
        self.defaultRowHeight = defaultRowHeight
        self.styles = styles
    }

    public func cell(at address: SpreadsheetCellAddress) -> SpreadsheetCell? {
        cellsByRow[address.row]?[address.column]
    }

    public func style(for cell: SpreadsheetCell) -> SpreadsheetCellStyle {
        styles.indices.contains(cell.styleIndex) ? styles[cell.styleIndex] : (styles.first ?? SpreadsheetCellStyle())
    }

    public func mergedRange(containing address: SpreadsheetCellAddress) -> SpreadsheetCellRange? {
        mergedRanges.first { $0.contains(address) }
    }

    public mutating func setCell(_ cell: SpreadsheetCell, row: Int, column: Int) {
        cellsByRow[row, default: [:]][column] = cell
        lastDataRow = max(lastDataRow, row)
        lastDataColumn = max(lastDataColumn, column)
    }
}

public struct SpreadsheetWorkbook: Sendable {
    public var sheets: [SpreadsheetSheet]
    public var initialSheetIndex: Int
    public init(sheets: [SpreadsheetSheet], initialSheetIndex: Int = 0) {
        self.sheets = sheets
        self.initialSheetIndex = initialSheetIndex
    }
}

public enum SpreadsheetAddressText {
    public static func columnName(_ column: Int) -> String {
        var value = column + 1
        var letters = ""
        while value > 0 {
            let remainder = (value - 1) % 26
            letters = String(UnicodeScalar(UInt8(65 + remainder))) + letters
            value = (value - 1) / 26
        }
        return letters
    }

    public static func name(_ address: SpreadsheetCellAddress) -> String {
        columnName(address.column) + String(address.row + 1)
    }

    public static func parse(_ reference: String) -> SpreadsheetCellAddress? {
        var column = 0
        var digits = ""
        for character in reference where character != "$" {
            if let ascii = character.asciiValue, character.isLetter, digits.isEmpty {
                column = column * 26 + Int(ascii & 0xDF) - 64
            } else if character.isNumber {
                digits.append(character)
            } else {
                return nil
            }
        }
        guard column > 0, let row = Int(digits), row > 0 else { return nil }
        return SpreadsheetCellAddress(row: row - 1, column: column - 1)
    }

    public static func parseRange(_ reference: String) -> SpreadsheetCellRange? {
        let parts = reference.split(separator: ":")
        guard let first = parts.first.flatMap({ parse(String($0)) }) else { return nil }
        let second = parts.count > 1 ? parse(String(parts[1])) : first
        guard let second else { return nil }
        return SpreadsheetCellRange(first, second)
    }
}
