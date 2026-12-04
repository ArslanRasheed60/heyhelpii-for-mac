import CoreGraphics
import Testing
@testable import DrawingMarks

@Suite("JavaScript semantics")
struct JavaScriptSemanticsTests {
    @Test func roundSendsHalvesTowardPositiveInfinity() {
        #expect(JS.round(2.5) == 3)
        #expect(JS.round(-2.5) == -2)
        #expect(JS.round(4.5) == 5)
        #expect(JS.round(0.49999999999999994) == 0)
    }

    @Test func toFixedRoundsTheExactDoubleValue() {
        #expect(JS.fixedString(0.125, 2) == "0.13")
        #expect(JS.fixedString(1.15, 1) == "1.1")
        #expect(JS.fixedString(1.005, 2) == "1.00")
        #expect(JS.fixedString(0.25, 1) == "0.3")
        #expect(JS.fixedString(-0.25, 1) == "-0.3")
        #expect(JS.fixedString(2.5, 0) == "3")
        #expect(JS.fixedString(10, 2) == "10.00")
        #expect(JS.fixedString(0.05, 2) == "0.05")
        #expect(JS.fixed(1.15, 1) == 1.1)
    }

    @Test func numberStringFollowsECMAScript() {
        #expect(JS.string(1280) == "1280")
        #expect(JS.string(1.5) == "1.5")
        #expect(JS.string(-0.25) == "-0.25")
        #expect(JS.string(0) == "0")
        #expect(JS.string(1e21) == "1e+21")
        #expect(JS.string(1e20) == "100000000000000000000")
        #expect(JS.string(0.000001) == "0.000001")
        #expect(JS.string(1e-7) == "1e-7")
        #expect(JS.string(1.5e-7) == "1.5e-7")
    }

    @Test func lengthCountsUTF16Units() {
        #expect(JS.length("abc") == 3)
        #expect(JS.length("🙂") == 2)
    }

    /// A clip counts UTF-16 units. JavaScript would keep half of a surrogate pair; a Swift string holds U+FFFD there instead.
    @Test func aClipCanSplitAPair() {
        #expect(JS.prefix("a🙂", 3) == "a🙂")
        #expect(JS.prefix("a🙂", 2) == "a\u{FFFD}")
        #expect(JS.clip("ab🙂cd", 4) == "ab\u{FFFD}…")
        #expect(JS.clip("a  b", 3) == "a b")
    }

    @Test func numbersFollowTheScanPattern() {
        #expect(JS.numbers(in: "M10 20 L-3.5,.5 12.") == [10, 20, -3.5, 0.5, 12])
        #expect(JS.hasLowercaseCommands("M0 0 l1 1"))
        #expect(!JS.hasLowercaseCommands("M1e-5 0 L1 1"))
    }

    @Test func clipCollapsesAndEllipsizes() {
        #expect(JS.clip("  a   b  ", 10) == "a b")
        #expect(JS.clip("abcdefghij", 5) == "abcd…")
    }
}

/// Vectors computed separately from the recurrence in.
@Suite("Seeded noise")
struct SeededNoiseTests {
    private func draws(_ seed: String) -> [Double] {
        var noise = SeededNoise(seed: seed)
        return [noise.next(), noise.next(), noise.next()]
    }

    @Test func unnamedMarkSevenHasSeedSeven() {
        var noise = SeededNoise.forMark(id: nil, index: 7)
        #expect(noise.next() == 0.2573833563365042)
        #expect(draws("7") == [0.2573833563365042, 0.2672739925328642, 0.4784887386485934])
    }

    @Test func emptySeedStartsAtZero() {
        #expect(draws("") == [0.23606797284446657, 0.278566908556968, 0.8195337599609047])
    }

    @Test func ellipseWashSeedIsSeparate() {
        var noise = SeededNoise.forEllipseWash(index: 12)
        #expect(noise.next() == 0.8328017429448664)
    }

    @Test func namedMarksPrefixTheIndex() {
        var noise = SeededNoise.forMark(id: "st1p", index: 35)
        #expect(noise.next() == 0.35091738984920084)
    }

    @Test func aCodePointAboveTheBMPHashesItsLeadSurrogate() {
        #expect(draws("🙂x") == [0.348505228292197, 0.9011910420376807, 0.25531574338674545])
    }

    @Test func programRandomStartsFromItsOwnState() {
        var canvas = makeCanvas()
        #expect(canvas.random() == 0.40672758035361767)
        #expect(canvas.random() == 0.46175607829354703)
        #expect(canvas.random() == 0.7722895392216742)
    }

    @Test func aMarkOwnsItsGenerator() {
        var a = makeCanvas()
        try! a.line(pts([[0, 0], [100, 0]]), ["smooth": false])
        var b = makeCanvas()
        try! b.line(pts([[0, 0], [100, 0]]), ["smooth": false])
        try! b.circle(500, 500, 40)
        let first = drawn(a).masks(of: 0).first?.centreline
        let second = drawn(b).masks(of: 0).first?.centreline
        #expect(first == second)
    }
}
