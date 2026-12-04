import Foundation

public enum SpreadsheetReader {
    /// The extension must be one of `xlsx xlsm csv tsv`.
    public static func read(url: URL) throws -> SpreadsheetWorkbook {
        switch url.pathExtension.lowercased() {
        case "xlsx", "xlsm": return try SpreadsheetXLSXReader.read(url: url)
        case "csv": return try SpreadsheetDelimitedTextReader.read(url: url, isTab: false)
        case "tsv": return try SpreadsheetDelimitedTextReader.read(url: url, isTab: true)
        default: throw SpreadsheetReadError.unreadable
        }
    }
}

public enum SpreadsheetXLSXReader {
    public static func read(url: URL) throws -> SpreadsheetWorkbook {
        try read(archive: SpreadsheetZipArchive(url: url))
    }

    public static func read(data: Data) throws -> SpreadsheetWorkbook {
        try read(archive: SpreadsheetZipArchive(data: data))
    }

    struct Relationship {
        var target: String
        var isExternal: Bool
    }

    static func relationships(_ data: Data?) -> [String: Relationship] {
        guard let data, let root = SpreadsheetXMLNode.parse(data) else { return [:] }
        var output: [String: Relationship] = [:]
        for node in root.all("Relationship") {
            guard let id = node.attribute("Id"), let target = node.attribute("Target") else { continue }
            output[id] = Relationship(target: target, isExternal: node.attribute("TargetMode") == "External")
        }
        return output
    }

    /// Resolves a relationship target against `xl/`, with `..` handling.
    static func resolvePart(_ target: String, relativeTo base: String = "xl") -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var components = base.split(separator: "/").map(String.init)
        for part in target.split(separator: "/") {
            if part == ".." {
                if !components.isEmpty { components.removeLast() }
            } else if part != "." {
                components.append(String(part))
            }
        }
        return components.joined(separator: "/")
    }

    private static func optionalPart(_ archive: SpreadsheetZipArchive, _ name: String) throws -> Data? {
        archive.contains(name) ? try archive.read(name) : nil
    }

    private static func read(archive: SpreadsheetZipArchive) throws -> SpreadsheetWorkbook {
        guard archive.contains("xl/workbook.xml") else { throw SpreadsheetReadError.missingPart("xl/workbook.xml") }
        guard let workbook = SpreadsheetXMLNode.parse(try archive.read("xl/workbook.xml")) else {
            throw SpreadsheetReadError.missingPart("xl/workbook.xml")
        }
        let workbookRelationships = relationships(try optionalPart(archive, "xl/_rels/workbook.xml.rels"))
        let theme = try optionalPart(archive, "xl/theme/theme1.xml").map(SpreadsheetThemeColors.init(themeXML:))
            ?? SpreadsheetThemeColors()
        let styles = SpreadsheetStylesReader.read(try optionalPart(archive, "xl/styles.xml"), theme: theme)
        let sharedStrings = try optionalPart(archive, "xl/sharedStrings.xml")
            .map(SpreadsheetSharedStringsParser.parse) ?? []
        let usesDate1904 = spreadsheetXMLIsTrue(workbook.child("workbookPr")?.attribute("date1904"))
        let activeTab = workbook.child("bookViews")?.child("workbookView")?
            .attribute("activeTab").flatMap(Int.init) ?? 0

        var sheets: [SpreadsheetSheet] = []
        var initialSheetIndex = 0
        for (declaredIndex, node) in (workbook.child("sheets")?.all("sheet") ?? []).enumerated() {
            if let state = node.attribute("state"), state != "visible" { continue }
            guard let id = node.attribute("id"), let target = workbookRelationships[id]?.target else { continue }
            let part = resolvePart(target)
            guard archive.contains(part) else { continue }
            let name = part.split(separator: "/").last.map(String.init) ?? part
            let directory = part.split(separator: "/").dropLast().joined(separator: "/")
            let sheetRelationships = relationships(try optionalPart(archive, "\(directory)/_rels/\(name).rels"))
            let parsed = SpreadsheetSheetParser.parse(
                try archive.read(part),
                name: node.attribute("name") ?? "Sheet",
                sharedStrings: sharedStrings,
                styles: styles,
                usesDate1904: usesDate1904,
                relationships: sheetRelationships
            )
            if declaredIndex == activeTab { initialSheetIndex = sheets.count }
            sheets.append(parsed)
        }
        guard !sheets.isEmpty else { throw SpreadsheetReadError.missingPart("worksheets") }
        return SpreadsheetWorkbook(sheets: sheets, initialSheetIndex: initialSheetIndex)
    }
}

/// One worksheet, read with SAX.
final class SpreadsheetSheetParser: NSObject, XMLParserDelegate {
    static let rowPointsToPixels = 1.3333333
    static let minimumRowHeight = 4.0
    static let baseColumnPadding = 0.71
    static let dateSystemOffset = 1462.0

    // The result starts at these pixel sizes, for a sheet whose `sheetFormatPr` gives none.
    static let initialColumnWidth = 100.0
    static let initialRowHeight = 21.0

    /// Characters to pixels.
    static func pixelWidth(characters: Double) -> Double {
        characters <= 0 ? 0 : (characters * 7.4 + 5).rounded()
    }

    private let sharedStrings: [String]
    private let usesDate1904: Bool
    private let relationships: [String: SpreadsheetXLSXReader.Relationship]
    private var result: SpreadsheetSheet
    private var cellCount = 0
    private var currentRow = 0
    private var currentColumn = 0
    private var nextRow = 0
    private var nextColumn = 0
    private var currentCellType = "n"
    private var currentCellStyleIndex = 0
    private var currentValue = ""
    private var currentFormula = ""
    private var currentInlineText = ""
    private enum TextTarget { case none, value, formula, inlineText }
    private var textTarget = TextTarget.none
    private var isInsideInlineString = false
    private var isInsidePhonetic = false
    private var didSeeFirstSheetView = false
    private var hasExplicitDefaultWidth = false

    static func parse(
        _ data: Data,
        name: String,
        sharedStrings: [String],
        styles: [SpreadsheetCellStyle],
        usesDate1904: Bool,
        relationships: [String: SpreadsheetXLSXReader.Relationship]
    ) -> SpreadsheetSheet {
        let handler = SpreadsheetSheetParser(
            name: name, sharedStrings: sharedStrings, styles: styles,
            usesDate1904: usesDate1904, relationships: relationships
        )
        let parser = XMLParser(data: data)
        parser.delegate = handler
        parser.parse()
        return handler.result
    }

    private init(
        name: String,
        sharedStrings: [String],
        styles: [SpreadsheetCellStyle],
        usesDate1904: Bool,
        relationships: [String: SpreadsheetXLSXReader.Relationship]
    ) {
        self.sharedStrings = sharedStrings
        self.usesDate1904 = usesDate1904
        self.relationships = relationships
        result = SpreadsheetSheet(
            name: name,
            defaultColumnWidth: Self.initialColumnWidth,
            defaultRowHeight: Self.initialRowHeight,
            styles: styles
        )
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        func attribute(_ name: String) -> String? {
            attributes[name] ?? attributes.first { SpreadsheetXMLNode.localName($0.key) == name }?.value
        }
        switch SpreadsheetXMLNode.localName(elementName) {
        case "sheetView":
            guard !didSeeFirstSheetView else { return }
            didSeeFirstSheetView = true
            if let value = attribute("showGridLines"), value == "0" || value == "false" {
                result.showsGridLines = false
            }
        case "pane":
            guard let state = attribute("state"), state == "frozen" || state == "frozenSplit" else { return }
            result.frozenColumnCount = attribute("xSplit").flatMap(Double.init).map { Int($0) } ?? 0
            result.frozenRowCount = attribute("ySplit").flatMap(Double.init).map { Int($0) } ?? 0
        case "sheetFormatPr":
            if let height = attribute("defaultRowHeight").flatMap(Double.init) {
                result.defaultRowHeight = max(Self.minimumRowHeight, height * Self.rowPointsToPixels)
            }
            if let width = attribute("defaultColWidth").flatMap(Double.init) {
                result.defaultColumnWidth = Self.pixelWidth(characters: width)
            } else if let base = attribute("baseColWidth").flatMap(Double.init) {
                result.defaultColumnWidth = Self.pixelWidth(characters: base + Self.baseColumnPadding)
            }
        case "col":
            guard let minimum = attribute("min").flatMap(Int.init), let maximum = attribute("max").flatMap(Int.init),
                  minimum >= 1, maximum >= minimum
            else { return }
            let isHidden = spreadsheetXMLIsTrue(attribute("hidden"))
            let width = attribute("width").flatMap(Double.init).map(Self.pixelWidth(characters:))
            // A trailing "rest of the sheet" col element would otherwise cost one dictionary entry per column.
            for column in (minimum - 1)...min(maximum - 1, 16383) {
                if isHidden { result.hiddenColumns.insert(column) }
                if let width { result.customColumnWidths[column] = width }
            }
        case "row":
            let row = (attribute("r").flatMap(Int.init) ?? (nextRow + 1)) - 1
            currentRow = row
            nextRow = row + 1
            nextColumn = 0
            if spreadsheetXMLIsTrue(attribute("hidden")) { result.hiddenRows.insert(row) }
            if spreadsheetXMLIsTrue(attribute("customHeight")), let height = attribute("ht").flatMap(Double.init) {
                result.customRowHeights[row] = max(Self.minimumRowHeight, height * Self.rowPointsToPixels)
            }
        case "c":
            let address = attribute("r").flatMap(SpreadsheetAddressText.parse)
            currentRow = address?.row ?? currentRow
            currentColumn = address?.column ?? nextColumn
            nextColumn = currentColumn + 1
            currentCellType = attribute("t") ?? "n"
            currentCellStyleIndex = attribute("s").flatMap(Int.init) ?? 0
            currentValue = ""
            currentFormula = ""
            currentInlineText = ""
            isInsideInlineString = false
        case "v": textTarget = .value
        case "f": textTarget = .formula
        case "is": isInsideInlineString = true
        case "rPh": isInsidePhonetic = true
        case "t":
            if isInsideInlineString, !isInsidePhonetic { textTarget = .inlineText }
        case "mergeCell":
            if let range = attribute("ref").flatMap(SpreadsheetAddressText.parseRange) {
                result.mergedRanges.append(range)
            }
        case "hyperlink":
            guard let range = attribute("ref").flatMap(SpreadsheetAddressText.parseRange) else { return }
            let address = SpreadsheetCellAddress(row: range.firstRow, column: range.firstColumn)
            if let id = attribute("id"), let target = relationships[id]?.target {
                result.hyperlinks[address] = target
            } else if let location = attribute("location") {
                result.hyperlinks[address] = "#" + location
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        switch textTarget {
        case .value: currentValue += string
        case .formula: currentFormula += string
        case .inlineText: currentInlineText += string
        case .none: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        switch SpreadsheetXMLNode.localName(elementName) {
        case "v", "f", "t": textTarget = .none
        case "is": isInsideInlineString = false
        case "rPh": isInsidePhonetic = false
        case "c": finishCell()
        default: break
        }
    }

    private func finishCell() {
        guard cellCount < SpreadsheetLimits.maximumCells else { return }
        let hasFormula = !currentFormula.isEmpty
        var display: String
        var kind = SpreadsheetCell.Kind.text
        var numeric: Double?

        switch currentCellType {
        case "s":
            guard let index = Int(currentValue), sharedStrings.indices.contains(index) else { return }
            display = sharedStrings[index]
        case "inlineStr":
            display = decodeExcelEscapes(currentInlineText)
        case "str":
            display = currentValue
        case "b":
            display = currentValue == "1" || currentValue == "true" ? "TRUE" : "FALSE"
            kind = .boolean
        case "e":
            display = currentValue
            kind = .error
        case "d":
            display = currentValue
        default:
            guard let value = Double(currentValue) else {
                guard hasFormula else { return }
                display = ""
                break
            }
            let style = result.styles.indices.contains(currentCellStyleIndex)
                ? result.styles[currentCellStyleIndex] : result.styles.first
            let code = style?.numberFormatCode ?? "General"
            let adjusted = usesDate1904 && SpreadsheetNumberFormat.isDateFormat(code)
                ? value + Self.dateSystemOffset : value
            display = SpreadsheetNumberFormat.format(adjusted, code: code)
            kind = .number
            numeric = adjusted
        }

        result.setCell(
            SpreadsheetCell(
                displayText: display,
                formulaBarText: hasFormula ? "=" + currentFormula : display,
                kind: kind,
                numericValue: numeric,
                styleIndex: currentCellStyleIndex
            ),
            row: currentRow,
            column: currentColumn
        )
        cellCount += 1
    }
}
