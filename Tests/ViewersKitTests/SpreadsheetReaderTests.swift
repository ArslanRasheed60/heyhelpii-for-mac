import Compression
import HelpiiDesign
import Foundation
import Testing
@testable import ViewersKit

/// Hand-made zip so tests need no external fixture.
enum ZipFixture {
    static func make(_ files: [(String, String)], deflate: Bool = false) -> Data {
        var output = Data()
        var central = Data()
        func u16(_ value: Int) -> Data { withUnsafeBytes(of: UInt16(value).littleEndian) { Data($0) } }
        func u32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        for (name, text) in files {
            let raw = Data(text.utf8)
            var payload = raw
            var method = 0
            if deflate {
                var buffer = [UInt8](repeating: 0, count: raw.count + 1024)
                let written = raw.withUnsafeBytes { source in
                    compression_encode_buffer(
                        &buffer, buffer.count, source.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB
                    )
                }
                payload = Data(buffer[0..<written])
                method = 8
            }
            let offset = output.count
            let nameData = Data(name.utf8)
            output += u32(0x04034b50) + u16(20) + u16(0) + u16(method) + u16(0) + u16(0) + u32(0)
            output += u32(payload.count) + u32(raw.count) + u16(nameData.count) + u16(0) + nameData + payload
            central += u32(0x02014b50) + u16(20) + u16(20) + u16(0) + u16(method) + u16(0) + u16(0) + u32(0)
            central += u32(payload.count) + u32(raw.count) + u16(nameData.count) + u16(0) + u16(0) + u16(0) + u16(0)
            central += u32(0) + u32(offset) + nameData
        }
        let centralOffset = output.count
        output += central
        output += u32(0x06054b50) + u16(0) + u16(0) + u16(files.count) + u16(files.count)
        output += u32(central.count) + u32(centralOffset) + u16(0)
        return output
    }

    static let workbook = """
    <workbook xmlns="m" xmlns:r="rel">
      <workbookPr date1904="1"/>
      <bookViews><workbookView activeTab="2"/></bookViews>
      <sheets>
        <sheet name="One" sheetId="1" r:id="rId1"/>
        <sheet name="Secret" sheetId="2" state="hidden" r:id="rId2"/>
        <sheet name="Three" sheetId="3" r:id="rId3"/>
      </sheets>
    </workbook>
    """
    static let relationships = """
    <Relationships>
      <Relationship Id="rId1" Target="worksheets/sheet1.xml"/>
      <Relationship Id="rId2" Target="worksheets/sheet1.xml"/>
      <Relationship Id="rId3" Target="/xl/worksheets/sheet3.xml"/>
    </Relationships>
    """
    static let styles = """
    <styleSheet>
      <numFmts><numFmt numFmtId="164" formatCode="0.000"/></numFmts>
      <fonts>
        <font><sz val="11"/></font>
        <font><b/><i val="0"/><u val="none"/><strike/><sz val="20"/><color rgb="FFFF0000"/></font>
      </fonts>
      <fills>
        <fill><patternFill patternType="none"/></fill>
        <fill><patternFill patternType="gray125"/></fill>
        <fill><patternFill patternType="solid"><fgColor theme="4"/></patternFill></fill>
        <fill><gradientFill><stop position="0"><color indexed="2"/></stop></gradientFill></fill>
      </fills>
      <borders>
        <border/>
        <border><left style="medium"><color rgb="FF00FF00"/></left><right style="thick"/><top style="hair"/><bottom style="none"/></border>
      </borders>
      <cellXfs>
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
        <xf numFmtId="164" fontId="1" fillId="2" borderId="1">
          <alignment horizontal="centerContinuous" vertical="justify" wrapText="1" indent="2"/>
        </xf>
        <xf numFmtId="14" fontId="0" fillId="3" borderId="0"><alignment horizontal="fill" vertical="top"/></xf>
        <xf numFmtId="999" fontId="0" fillId="1" borderId="0"/>
      </cellXfs>
    </styleSheet>
    """
    static let shared = """
    <sst><si><t>plain</t></si><si><r><t>rich </t></r><r><t>text</t></r><rPh><t>skip</t></rPh></si><si><t>a_x0041_b</t></si></sst>
    """
    static let sheet1 = """
    <worksheet>
      <sheetViews><sheetView showGridLines="0"><pane xSplit="1" ySplit="2" state="frozen"/></sheetView><sheetView showGridLines="1"/></sheetViews>
      <sheetFormatPr defaultRowHeight="15" baseColWidth="10"/>
      <cols><col min="2" max="3" width="20"/><col min="4" max="4" hidden="1"/></cols>
      <sheetData>
        <row r="1" ht="30" customHeight="1">
          <c r="A1" t="s"><v>0</v></c>
          <c r="B1" t="s"><v>1</v></c>
          <c r="C1" t="s"><v>2</v></c>
        </row>
        <row r="2" hidden="1">
          <c r="A2" t="inlineStr"><is><t>inline</t></is></c>
          <c r="B2" t="b"><v>1</v></c>
          <c r="C2" t="e"><v>#DIV/0!</v></c>
          <c r="D2" t="str"><f>A1&amp;B1</f><v>joined</v></c>
        </row>
        <row r="3">
          <c r="A3" s="1"><f>1+1</f><v>2</v></c>
          <c r="B3" s="2"><v>100</v></c>
          <c r="C3"><v>1.5</v></c>
        </row>
      </sheetData>
      <mergeCells><mergeCell ref="A5:B6"/></mergeCells>
      <hyperlinks><hyperlink ref="A1" r:id="rIdL"/><hyperlink ref="B1" location="Sheet2!A1"/></hyperlinks>
    </worksheet>
    """
    static let sheet3 = "<worksheet><sheetData><row r=\"1\"><c r=\"A1\"><v>7</v></c></row></sheetData></worksheet>"
    static let sheetRels = "<Relationships><Relationship Id=\"rIdL\" Target=\"https://example.com/x\" TargetMode=\"External\"/></Relationships>"

    static var files: [(String, String)] {
        [
            ("xl/workbook.xml", workbook),
            ("xl/_rels/workbook.xml.rels", relationships),
            ("xl/styles.xml", styles),
            ("xl/sharedStrings.xml", shared),
            ("xl/worksheets/sheet1.xml", sheet1),
            ("xl/worksheets/_rels/sheet1.xml.rels", sheetRels),
            ("xl/worksheets/sheet3.xml", sheet3),
        ]
    }
}

private func cell(_ sheet: SpreadsheetSheet, _ name: String) -> SpreadsheetCell? {
    sheet.cell(at: SpreadsheetAddressText.parse(name)!)
}

@Suite struct XLSXReaderTests {
    let workbook: SpreadsheetWorkbook
    var sheet: SpreadsheetSheet { workbook.sheets[0] }

    init() throws {
        workbook = try SpreadsheetXLSXReader.read(data: ZipFixture.make(ZipFixture.files))
    }

    @Test func hiddenSheetsDropAndActiveTabMaps() {
        #expect(workbook.sheets.map(\.name) == ["One", "Three"])
        #expect(workbook.initialSheetIndex == 1)
    }

    @Test func deflatedArchiveReadsTheSame() throws {
        let deflated = try SpreadsheetXLSXReader.read(data: ZipFixture.make(ZipFixture.files, deflate: true))
        #expect(deflated.sheets.count == 2)
        #expect(cell(deflated.sheets[0], "A1")?.displayText == "plain")
    }

    @Test func viewAndPaneOnlyFromFirstSheetView() {
        #expect(sheet.showsGridLines == false)
        #expect(sheet.frozenColumnCount == 1)
        #expect(sheet.frozenRowCount == 2)
    }

    @Test func sheetWithoutFormatPropertiesKeepsTheParsersInitialSizes() throws {
        let files = ZipFixture.files.map { ($0.0, $0.1.replacingOccurrences(of: "<sheetFormatPr defaultRowHeight=\"15\" baseColWidth=\"10\"/>", with: "")) }
        let bare = try SpreadsheetXLSXReader.read(data: ZipFixture.make(files)).sheets[0]
        #expect(bare.defaultColumnWidth == 100)
        #expect(bare.defaultRowHeight == 21)
    }

    @Test func dimensions() {
        #expect(sheet.defaultRowHeight == 15 * 1.3333333)
        #expect(sheet.defaultColumnWidth == ((10 + 0.71) * 7.4 + 5).rounded())
        #expect(sheet.customColumnWidths[1] == (20 * 7.4 + 5).rounded())
        #expect(sheet.customColumnWidths[2] == sheet.customColumnWidths[1])
        #expect(sheet.hiddenColumns == [3])
        #expect(sheet.customRowHeights[0] == 30 * 1.3333333)
        #expect(sheet.hiddenRows == [1])
    }

    @Test func cellTypes() {
        #expect(cell(sheet, "A1")?.displayText == "plain")
        #expect(cell(sheet, "B1")?.displayText == "rich text")
        #expect(cell(sheet, "C1")?.displayText == "aAb")
        #expect(cell(sheet, "A2")?.displayText == "inline")
        #expect(cell(sheet, "B2")?.displayText == "TRUE")
        #expect(cell(sheet, "B2")?.kind == .boolean)
        #expect(cell(sheet, "C2")?.kind == .error)
        #expect(cell(sheet, "D2")?.displayText == "joined")
        #expect(cell(sheet, "D2")?.formulaBarText == "=A1&B1")
    }

    @Test func numbersUseFormatsAnd1904Dates() {
        let a3 = cell(sheet, "A3")
        #expect(a3?.displayText == "2.000")
        #expect(a3?.formulaBarText == "=1+1")
        #expect(a3?.numericValue == 2)
        let date = cell(sheet, "B3")
        #expect(date?.numericValue == Double(1562)) // 1904 system
        #expect(date?.displayText == "4/10/1904")
        #expect(cell(sheet, "C3")?.displayText == "1.5")
    }

    @Test func styles() {
        let style = sheet.styles[1]
        #expect(style.isBold)
        #expect(!style.isItalic)
        #expect(!style.isUnderlined)
        #expect(style.isStruckThrough)
        #expect(abs(style.fontSize - 20 * 1.17) < 1e-9)
        #expect(style.textColor == HelpiiColorValue(red: 1, green: 0, blue: 0))
        #expect(style.fillColor == SpreadsheetColor.hex("4472C4"))
        #expect(style.horizontalAlignment == .center)
        #expect(style.verticalAlignment == .center)
        #expect(style.wrapsText)
        #expect(style.indentLevel == 2)
        #expect(style.numberFormatCode == "0.000")
        #expect(style.leftBorder == SpreadsheetBorderEdge(width: 2, color: HelpiiColorValue(red: 0, green: 1, blue: 0), isDashed: false))
        #expect(style.rightBorder?.width == 3)
        #expect(style.rightBorder?.color == .black)
        #expect(style.topBorder?.isDashed == true)
        #expect(style.bottomBorder == nil)
        let second = sheet.styles[2]
        #expect(second.horizontalAlignment == .left)
        #expect(second.verticalAlignment == .top)
        #expect(second.fillColor == HelpiiColorValue(red: 1, green: 0, blue: 0))
        #expect(sheet.styles[3].fillColor == nil)
        #expect(sheet.styles[3].numberFormatCode == "General")
        #expect(abs(sheet.styles[0].fontSize - 11 * 1.17) < 1e-9)
    }

    @Test func mergesAndLinks() {
        #expect(sheet.mergedRanges == [SpreadsheetCellRange(firstRow: 4, firstColumn: 0, lastRow: 5, lastColumn: 1)])
        #expect(sheet.hyperlinks[SpreadsheetCellAddress(row: 0, column: 0)] == "https://example.com/x")
        #expect(sheet.hyperlinks[SpreadsheetCellAddress(row: 0, column: 1)] == "#Sheet2!A1")
    }

    @Test func errors() {
        #expect(throws: SpreadsheetReadError.notAZipArchive) {
            try SpreadsheetXLSXReader.read(data: Data("not a zip at all, sorry, not at all!".utf8))
        }
        #expect(throws: SpreadsheetReadError.missingPart("xl/workbook.xml")) {
            try SpreadsheetXLSXReader.read(data: ZipFixture.make([("a.txt", "x")]))
        }
        #expect(throws: SpreadsheetReadError.missingPart("worksheets")) {
            try SpreadsheetXLSXReader.read(data: ZipFixture.make([("xl/workbook.xml", "<workbook><sheets/></workbook>")]))
        }
        #expect(throws: SpreadsheetReadError.tooLarge) {
            try SpreadsheetXLSXReader.read(data: Data(count: SpreadsheetLimits.maximumFileBytes + 1))
        }
    }

    @Test func pathResolution() {
        #expect(SpreadsheetXLSXReader.resolvePart("worksheets/a.xml") == "xl/worksheets/a.xml")
        #expect(SpreadsheetXLSXReader.resolvePart("../a.xml") == "a.xml")
        #expect(SpreadsheetXLSXReader.resolvePart("/xl/b.xml") == "xl/b.xml")
    }
}

@Suite struct SpreadsheetColorTests {
    @Test func themeSwapsLightAndDark() {
        let theme = SpreadsheetThemeColors()
        #expect(theme.color(themeIndex: 0) == "FFFFFF")
        #expect(theme.color(themeIndex: 1) == "000000")
        #expect(theme.color(themeIndex: 2) == "E7E6E6")
        #expect(theme.color(themeIndex: 3) == "44546A")
        #expect(theme.color(themeIndex: 4) == "4472C4")
        #expect(theme.color(themeIndex: 12) == nil)
    }

    @Test func themeOverrides() {
        let xml = #"<theme><themeElements><clrScheme><dk1><sysClr lastClr="111111"/></dk1><accent1><srgbClr val="ABCDEF"/></accent1></clrScheme></themeElements></theme>"#
        let theme = SpreadsheetThemeColors(themeXML: Data(xml.utf8))
        #expect(theme.schemeColors[0] == "111111")
        #expect(theme.schemeColors[4] == "ABCDEF")
        #expect(theme.schemeColors[1] == "FFFFFF")
    }

    @Test func hexForms() {
        #expect(SpreadsheetColor.hex("FF102030") == SpreadsheetColor.hex("102030"))
        #expect(SpreadsheetColor.hex("xyz") == nil)
    }

    @Test func tintLightensAndDarkens() {
        let white = SpreadsheetColor.tinted(.black, tint: 1)
        #expect(white.red == 1)
        let half = SpreadsheetColor.tinted(.white, tint: -0.5)
        #expect(half.red == 0.5)
        let blue = HelpiiColorValue(red: 0, green: 0, blue: 1)
        let lighter = SpreadsheetColor.tinted(blue, tint: 0.5)
        #expect(lighter.blue == 1)
        #expect(abs(lighter.red - 0.5) < 1e-9)
        #expect(abs(lighter.green - 0.5) < 1e-9)
    }

    @Test func indexedTableAndSystemColors() {
        #expect(SpreadsheetColor.indexedColors.count == 64)
        let node = SpreadsheetXMLNode(name: "color", attributes: ["indexed": "64"])
        #expect(SpreadsheetColor.resolve(node, theme: .init(), indexedOverride: nil) == nil)
        let auto = SpreadsheetXMLNode(name: "color", attributes: ["auto": "1", "rgb": "FF000000"])
        #expect(SpreadsheetColor.resolve(auto, theme: .init(), indexedOverride: nil) == nil)
    }
}

@Suite struct DelimitedReaderTests {
    private func read(_ text: String, isTab: Bool = false) throws -> SpreadsheetSheet {
        try SpreadsheetDelimitedTextReader.read(data: Data(text.utf8), name: "n", isTab: isTab).sheets[0]
    }

    @Test func numericTestTrimsSpacesButNotNewlines() throws {
        let sheet = try read("\"12\n\", 12 ")
        #expect(sheet.cellsByRow[0]?[0]?.kind == .text)
        #expect(sheet.cellsByRow[0]?[1]?.kind == .number)
    }

    @Test func defaults() throws {
        let sheet = try read("a,b")
        #expect(sheet.name == "n")
        #expect(sheet.defaultColumnWidth == 100)
        #expect(sheet.defaultRowHeight == 21)
        #expect(sheet.showsGridLines)
        #expect(sheet.frozenRowCount == 0)
        #expect(sheet.styles.first?.fontSize == 12.5)
        #expect(sheet.styles.first?.numberFormatCode == "General")
    }

    @Test func delimiterDetection() {
        #expect(SpreadsheetDelimitedTextReader.detectDelimiter("a,b,c") == ",")
        #expect(SpreadsheetDelimitedTextReader.detectDelimiter("a;b;c,d") == ";")
        #expect(SpreadsheetDelimitedTextReader.detectDelimiter("a\tb\tc,d;e") == "\t")
        #expect(SpreadsheetDelimitedTextReader.detectDelimiter("a,b;c") == ",") // tie goes to comma
        #expect(SpreadsheetDelimitedTextReader.detectDelimiter("a,b\n;;;;") == ",") // first line only
    }

    @Test func quotesAndEmbeddedNewlines() throws {
        let sheet = try read("\"a,\"\"b\",\"x\ny\"\r\nnext")
        #expect(sheet.cellsByRow[0]?[0]?.displayText == "a,\"b")
        #expect(sheet.cellsByRow[0]?[1]?.displayText == "x\ny")
        #expect(sheet.cellsByRow[1]?[0]?.displayText == "next")
    }

    @Test func emptyFieldsAreSkipped() throws {
        let sheet = try read("a,,c")
        #expect(sheet.cellsByRow[0]?[1] == nil)
        #expect(sheet.cellsByRow[0]?[2]?.displayText == "c")
        #expect(sheet.lastDataColumn == 2)
    }

    @Test(arguments: [
        ("12", 12.0), ("1,200", 1200), ("$5", 5), ("-€5", -5), ("50%", 0.5), ("₹1,000.5", 1000.5),
    ])
    func numericForms(text: String, expected: Double) {
        #expect(SpreadsheetDelimitedTextReader.numericValue(text) == expected)
    }

    @Test func nonNumeric() {
        #expect(SpreadsheetDelimitedTextReader.numericValue("abc") == nil)
        #expect(SpreadsheetDelimitedTextReader.numericValue("") == nil)
    }

    @Test func widthFormula() throws {
        let sheet = try read("x," + String(repeating: "y", count: 40) + "," + String(repeating: "z", count: 100))
        #expect(sheet.customColumnWidths[0] == 64)
        #expect(sheet.customColumnWidths[1] == 40 * 7.2 + 16)
        #expect(sheet.customColumnWidths[2] == 320)
    }

    @Test func widthSampleStopsAtTwoHundredRows() throws {
        let rows = Array(repeating: "x", count: 200) + [String(repeating: "y", count: 50)]
        let sheet = try read(rows.joined(separator: "\n"))
        #expect(sheet.customColumnWidths[0] == 64)
    }

    @Test func tooLarge() {
        #expect(throws: SpreadsheetReadError.tooLarge) {
            try SpreadsheetDelimitedTextReader.read(data: Data(count: SpreadsheetLimits.maximumFileBytes + 1), name: "n", isTab: false)
        }
    }

    @Test func cellCap() throws {
        let text = String(repeating: "1\n", count: SpreadsheetLimits.maximumCells + 5)
        let sheet = try read(text)
        #expect(sheet.lastDataRow == SpreadsheetLimits.maximumCells - 1)
    }

    @Test func dispatchByExtension() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ViewersKit-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tsv = directory.appendingPathComponent("My Data.TSV")
        try "a,b\tc".write(to: tsv, atomically: true, encoding: .utf8)
        let sheet = try SpreadsheetReader.read(url: tsv).sheets[0]
        #expect(sheet.name == "My Data")
        #expect(sheet.cellsByRow[0]?[0]?.displayText == "a,b")
    }
}
