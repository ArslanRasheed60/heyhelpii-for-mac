import Foundation
import Testing
@testable import HelpiiModel

/// Statement end rule.
@Suite struct StatementScannerTests {
    private func ends(_ code: String) -> [Int] {
        var scanner = ProgramStatementScanner()
        return scanner.statementEnds(in: code)
    }

    @Test func aStatementNeedsOneMoreCharacterAfterItsTerminator() {
        #expect(ends("say('a');").isEmpty)
        #expect(ends("say('a');\n") == [9])
        #expect(ends("say('a')\nsay('b')\n") == [9])
        #expect(ends("say('a')\nsay('b')\nx") == [9, 18])
    }

    @Test func blanksAfterTheTerminatorDoNotCount() {
        #expect(ends("a(); \t").isEmpty)
    }

    @Test func nestedDelimitersAndStringsHideTerminators() {
        #expect(ends("f({a:1;\nb:2});\nx").count == 1)
        #expect(ends("say('semi;colon\nmore');\nx") == [23])
        #expect(ends("say(\"esc\\\";\");\nx") == [14])
    }

    @Test func anUnclosedQuoteStopsForGood() {
        #expect(ends("say('a');\nsay('open;\n").count == 1)
    }

    @Test func aContinuationCharacterOnTheNextLineJoinsTheStatement() {
        #expect(ends("a\n.b()\nc").count == 1)
        #expect(ends("x = 1 +\n2;\nz").count == 1)
    }

    @Test func aCommentOnlyLineIsAStatementAndAStatementBeforeACommentWaitsForIt() {
        #expect(ends("// note\nb();\nz") == [8, 12])
        #expect(ends("a()\n// note").isEmpty)
        #expect(ends("a()\n// note\n").isEmpty)
        #expect(ends("a()\n// note\nb") == [12])
    }

    @Test func aBodyEndingInAnOperatorIsNotComplete() {
        #expect(ends("x =\n1;\ny").count == 1)
        #expect(ends("f(a,\nb);\ny").count == 1)
    }

    @Test func aClosingBraceBeforeElseIsNotAnEnd() {
        #expect(ends("if(a){b()} else{c()}\nd") == [20])
        #expect(ends("if(a){b()}\nc()\nd").count == 2)
    }

    @Test func commentsAreSkipped() {
        #expect(ends("/* a;\nb; */ c();\nd").count == 1)
        #expect(ends("/* never closed; \n").isEmpty)
    }
}

@Suite struct ProgramExtractorTests {
    @Test func aClosedFenceEndsWithATerminatorSoItsLastStatementCompletes() {
        let code = ProgramExtractor.program(in: "```js\nstep(1)\nsay('hi')\n```", done: false)
        #expect(code == "step(1)\nsay('hi')\n;")
        var scanner = ProgramStatementScanner()
        #expect(scanner.statementEnds(in: code ?? "").count == 2)
    }

    @Test func theLanguageTagIsIgnored() {
        #expect(ProgramExtractor.program(in: "```javascript\nsay('a')\n```", done: false) == "say('a')\n;")
        #expect(ProgramExtractor.program(in: "```\nsay('a')\n```", done: false) == "say('a')\n;")
    }

    @Test func severalFencesJoinInOrder() {
        #expect(ProgramExtractor.program(in: "```js\nsay('a')\n```\nthen\n```js\nsay('b')\n```", done: false) == "say('a')\n;\nsay('b')\n;")
    }

    @Test func proseOutsideFencesCountsOnlyWithSay() {
        #expect(ProgramExtractor.program(in: "Sure thing!\n```js\nsay('a')\n```", done: false) == "say('a')\n;")
        #expect(ProgramExtractor.program(in: "say('first')\n```js\nsay('a')\n```", done: false) == "say('first')\n;\nsay('a')\n;")
        #expect(ProgramExtractor.program(in: "nothing here", done: false) == nil)
    }

    @Test func anUnclosedFenceStreamsItsBody() {
        #expect(ProgramExtractor.program(in: "```js\nstep(1)\nsay('hi", done: false) == "step(1)\nsay('hi")
    }

    @Test func anIncompleteFenceHeaderYieldsNothingYet() {
        #expect(ProgramExtractor.program(in: "```js", done: false) == nil)
        #expect(ProgramExtractor.program(in: "``", done: false) == nil)
    }

    @Test func aFenceArrivingOneBacktickAtATimeIsStrippedFromProse() {
        #expect(ProgramExtractor.program(in: "say('a')\n``", done: false) == "say('a')")
    }

    @Test func escapedBackticksAreUnescaped() {
        #expect(ProgramExtractor.program(in: "\\`\\`\\`js\nsay('a')\n\\`\\`\\`", done: false) == "say('a')\n;")
    }

    @Test func aDoneReplyWithNoProgramIsTheEmptyString() {
        #expect(ProgramExtractor.program(in: "Just text.", done: true) == "")
    }

    @Test func aDoneReplyWithoutFencesStillRunsPlainCode() {
        #expect(ProgramExtractor.program(in: "  step(1)\n", done: true) == "step(1)")
        #expect(ProgramExtractor.program(in: "say('x') ", done: true) == "say('x')")
    }

    @Test func aDoneFenceWithNoNewlineYieldsItsBodyIfItClosed() {
        #expect(ProgramExtractor.program(in: "```say('x')```", done: true) == "say('x')")
        #expect(ProgramExtractor.program(in: "```js", done: true) == "")
    }

    @Test func emptyFencesAddNothing() {
        #expect(ProgramExtractor.program(in: "```js\n\n```", done: false) == nil)
    }
}

/// First beat starts before the response ends; a partial statement waits.
@Suite struct ProgramStreamParserTests {
    @Test func theFirstBeatStartsBeforeTheResponseEnds() {
        var parser = ProgramStreamParser()
        #expect(parser.append("```js\nstep(1);") == nil)
        // step(1) completes once anything follows it, while the say is still arriving.
        #expect(parser.append(" say('Hel")?.completePrefix == "step(1);")
        let update = parser.append("lo');\nring(1,2,3,4);\n```\n")
        #expect(update?.isDone == false)
        #expect(update?.completePrefix.contains("say('Hello');") == true)
        #expect(update?.completePrefix.contains("ring(1,2,3,4)") == true)
    }

    @Test func aPartialStatementWaits() {
        var parser = ProgramStreamParser()
        var seen: [String] = []
        for chunk in ["```js\nsay('one');\n", "say('tw", "o');\nring(", "1,2,3,4);\n"] {
            if let update = parser.append(chunk) { seen.append(update.completePrefix) }
        }
        #expect(!seen.contains { $0.contains("say('tw") && !$0.contains("say('two')") })
        #expect(seen.last?.contains("say('two');") == true)
        #expect(seen.last?.contains("ring(") == false || seen.last?.contains("ring(1,2,3,4)") == true)
        for prefix in seen {
            var scanner = ProgramStatementScanner()
            let ends = scanner.statementEnds(in: prefix + "\n")
            #expect(!ends.isEmpty)
        }
    }

    // At done everything runs, including a truncated tail.
    @Test func finishRunsEverythingIncludingATruncatedTail() {
        var parser = ProgramStreamParser()
        _ = parser.append("```js\nsay('one');\nsay('tw")
        let update = parser.finish()
        #expect(update.isDone)
        #expect(update.completePrefix == "say('one');\nsay('tw")
        #expect(update.code == update.completePrefix)
    }

    @Test func updatesAreAppendOnlyAsFarAsWhatRan() {
        var parser = ProgramStreamParser()
        var ran = ""
        for chunk in ["```js\nsay('a');\n", "say('b');\n", "say('c');\n```\n", "```js\nsay('d');\n```"] {
            if let update = parser.append(chunk) {
                #expect(update.completePrefix.hasPrefix(ran))
                ran = update.completePrefix
            }
        }
        #expect(ran.contains("say('d');"))
    }

    @Test func aReplyWithNoProgramFinishesEmpty() {
        var parser = ProgramStreamParser()
        #expect(parser.append("I cannot draw that.") == nil)
        #expect(parser.finish().code == "")
    }

    @Test func aDifferentScannerCanBeInjected() {
        struct EverythingScanner: StatementBoundaryScanning {
            mutating func statementEnds(in code: String) -> [Int] { [code.utf16.count] }
        }
        var parser = ProgramStreamParser(scanner: EverythingScanner())
        #expect(parser.append("```js\nsay('par")?.completePrefix == "say('par")
    }

    @Test func nonASCIITextKeepsItsStatementBoundaries() {
        var parser = ProgramStreamParser()
        let update = parser.append("```js\nsay('héllo 👋');\nsay('x")
        #expect(update?.completePrefix == "say('héllo 👋');")
    }
}

@Suite struct ProgramScanTests {
    @Test func spokenLinesReadDoubleQuotedLiterals() {
        let code = #"step(1); say("Hello \"you\""); ring(1,2,3,4); say( "Two" ); say('single');"#
        #expect(ProgramScans.spokenLines(in: code) == [#"Hello "you""#, "Two"])
    }

    @Test func taskLabelsAndWaitForUser() {
        #expect(ProgramScans.taskLabels(in: #"task("Open settings"); task('Two');"#) == ["Open settings", "Two"])
        #expect(ProgramScans.waitsForUser("waitForUser ()"))
        #expect(!ProgramScans.waitsForUser("notwaitForUser()"))
        #expect(ProgramScans.stringArguments(of: "lessonTitle", in: #"lessonTitle("How DNS works")"#) == ["How DNS works"])
        #expect(ProgramScans.stringArguments(of: "noted", in: #"noted("Bakes on Sundays"); noted("Has a dog");"#) == ["Bakes on Sundays", "Has a dog"])
    }

    @Test func firstStatementSkipsBlanksSemicolonsAndComments() {
        #expect(ProgramScans.firstStatementHead(of: "  ;\n// note\n/* more */ onScreen(2);") == "onScreen(2);")
        #expect(ProgramScans.firstStatementHead(of: "/* open").isEmpty)
        #expect(ProgramScans.firstStatementHead(of: "// open").isEmpty)
        #expect(ProgramScans.firstStatementHead(of: "abcdefghijklmnopqrstuvwxyz").count == 24)
        #expect(ProgramScans.firstStatementHead(of: "a(\nb)") == "a( b)")
    }

    @Test func displayChoice() {
        #expect(ProgramScans.display(of: "onScreen(2); say('x')", done: false, displayCount: 2) == .index(1))
        #expect(ProgramScans.display(of: "onScreen(9);", done: false, displayCount: 2) == .index(0))
        #expect(ProgramScans.display(of: "onScreen(", done: false, displayCount: 2) == .undecided)
        #expect(ProgramScans.display(of: "onScreen(", done: true, displayCount: 2) == .index(0))
        #expect(ProgramScans.display(of: "onS", done: false, displayCount: 2) == .undecided)
        #expect(ProgramScans.display(of: "onS", done: true, displayCount: 2) == .index(0))
        #expect(ProgramScans.display(of: "step(1)", done: false, displayCount: 2) == .index(0))
        #expect(ProgramScans.display(of: "onScreen(x);", done: false, displayCount: 2) == .index(0))
    }

    @Test func startOverChoice() {
        #expect(ProgramScans.continuation(of: "startOver(); say('x')", done: false) == .startOver)
        #expect(ProgramScans.continuation(of: "star", done: false) == .undecided)
        #expect(ProgramScans.continuation(of: "star", done: true) == .buildOn)
        #expect(ProgramScans.continuation(of: "step(1)", done: false) == .buildOn)
        #expect(ProgramScans.continuation(of: "", done: false) == .undecided)
    }
}
