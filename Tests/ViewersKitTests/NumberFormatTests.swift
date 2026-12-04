import Foundation
import Testing
@testable import ViewersKit

private let january2023 = 44927.0

@Suite struct NumberFormatTests {
    @Test(arguments: [
        (3.0, "3"), (-3.0, "-3"), (0.5, "0.5"), (1e15, "1E+15"),
        (123456789012.5, "1.23457E+11"), (1e-10, "1E-10"),
        (1.23456789012, "1.23456789"), (100000000000.0, "100000000000"),
        (0.0, "0"),
    ])
    func general(value: Double, expected: String) {
        #expect(SpreadsheetNumberFormat.general(value) == expected)
    }

    @Test func nonFinite() {
        #expect(SpreadsheetNumberFormat.format(.infinity, code: "0") == "#NUM!")
        #expect(SpreadsheetNumberFormat.format(.nan, code: "General") == "#NUM!")
    }

    @Test(arguments: [
        (1234.5, "#,##0.00", "1,234.50"),
        (0.125, "0.00%", "12.50%"),
        (0.5, "0%", "50%"),
        (-5, "$#,##0;($#,##0)", "($5)"),
        (5, "$#,##0;($#,##0)", "$5"),
        (-5, "0", "-5"),
        (-5, "$0.00", "-$-5.00"),  // Passes the signed value and prefixes `-` only when the text lacks it
        (-5, "x", "-x-5"),
        (1234, "0.00E+00", "1.23E+03"),
        (1500000, "0.0,,", "1.5"),
        (2.5, "0", "3"), // half up
        (3.5, "#", "4"),
        (5, "0.0#", "5.0"),
        (5.125, "0.0#", "5.13"),
        (7, "000", "007"),
        (5, "[$€-407]0.00", "€5.00"),
        (5, "_(0_)", "5"),
        (5, "0\" kg\"", "5 kg"),
        (5, "0\\x", "5x"),
        (5, "[Red]0", "5"),
    ])
    func numbers(value: Double, code: String, expected: String) {
        #expect(SpreadsheetNumberFormat.format(value, code: code) == expected)
    }

    @Test func sectionSelection() {
        #expect(SpreadsheetNumberFormat.format(0, code: "0;-0;\"zero\"") == "zero0") // literal-only still prints
        #expect(SpreadsheetNumberFormat.format(0, code: "0.0;-0") == "0.0")
    }

    @Test func splitRespectsQuotesAndEscapes() {
        let sections = SpreadsheetNumberFormat.splitSections(#""a;b";c\;d;e"#)
        let expected = [#""a;b""#, #"c\;d"#, "e"]
        #expect(sections == expected)
    }

    @Test func literalOnlyAppendsGeneral() {
        #expect(SpreadsheetNumberFormat.format(12, code: "\"n=\"") == "n=12")
    }

    @Test func generalCodes() {
        #expect(SpreadsheetNumberFormat.format(1.5, code: "GENERAL") == "1.5")
        #expect(SpreadsheetNumberFormat.format(1.5, code: "@") == "1.5")
        #expect(SpreadsheetNumberFormat.format(1.5, code: "") == "1.5")
    }

    @Test(arguments: [
        (january2023, "m/d/yyyy", "1/1/2023"),
        (january2023, "d-mmm-yy", "1-Jan-23"),
        (january2023, "d-mmm", "1-Jan"),
        (january2023, "mmm-yy", "Jan-23"),
        (january2023, "mmmm", "January"),
        (january2023, "mmmmm", "J"),
        (january2023, "ddd", "Sun"),
        (january2023, "dddd", "Sunday"),
        (0.75, "h:mm AM/PM", "6:00 PM"),
        (0.5, "h:mm:ss", "12:00:00"),
        (0.5, "hh:mm", "12:00"),
        (0.0416666666, "mm:ss", "00:00"),
        (january2023 + 0.75, "m/d/yyyy h:mm", "1/1/2023 18:00"),
    ])
    func dates(value: Double, code: String, expected: String) {
        #expect(SpreadsheetNumberFormat.format(value, code: code) == expected)
    }

    @Test func elapsedTokens() {
        #expect(SpreadsheetNumberFormat.format(1.5, code: "[h]:mm:ss") == "36:00:00")
        #expect(SpreadsheetNumberFormat.format(-1.5, code: "[h]:mm:ss") == "-36:00:00")
        #expect(SpreadsheetNumberFormat.format(1.0 / 86400, code: "[mm]") == "00")
        #expect(SpreadsheetNumberFormat.format(0.0034722222, code: "[s]") == "300")
    }

    @Test func dateCodeTest() {
        #expect(SpreadsheetNumberFormat.isDateFormat("yyyy-mm-dd"))
        #expect(SpreadsheetNumberFormat.isDateFormat("[h]:mm"))
        #expect(!SpreadsheetNumberFormat.isDateFormat("General"))
        #expect(!SpreadsheetNumberFormat.isDateFormat("0.00"))
        #expect(!SpreadsheetNumberFormat.isDateFormat("\"day\"0"))
        #expect(!SpreadsheetNumberFormat.isDateFormat("[Red]#"))
    }

    @Test func builtInTableIsComplete() {
        #expect(SpreadsheetNumberFormat.builtInCode(14) == "m/d/yyyy")
        #expect(SpreadsheetNumberFormat.builtInCode(46) == "[h]:mm:ss")
        #expect(SpreadsheetNumberFormat.builtInCode(23) == nil)
        #expect(SpreadsheetNumberFormat.builtInCode(50) == nil)
        let ids = Array(0...22) + Array(37...40) + Array(44...49)
        #expect(ids.allSatisfy { SpreadsheetNumberFormat.builtInCode($0) != nil })
    }
}
