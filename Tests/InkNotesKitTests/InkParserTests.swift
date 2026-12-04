import Testing
@testable import InkNotesKit

@Suite("Parser: lexing")
struct InkLexingTests {
    @Test func crlfBecomesNewline() {
        let document = InkParser.parse("# Title\r\n\r\nFirst line\r\n")
        #expect(document.title == "Title")
        #expect(document.pages[0].blocks[0].text == "First line")
    }

    @Test func packedDirectivesSplitAndRegainPrefixAndBrace() {
        let document = InkParser.parse(#"::figure[a]{value=1} ::figure[b]{value=2} ::sticky[c]{color=pink}"#)
        let blocks = document.pages[0].blocks
        #expect(blocks.map(\.kind) == [.figure, .figure, .sticky])
        #expect(blocks[0].attributes["value"] == "1")
        #expect(blocks[1].text == "b")
        #expect(blocks[2].attributes["color"] == "pink")
    }

    @Test func tripleColonLineIsNeverSplit() {
        let lines = InkParser.lex(#":::tiles{a=1} ::figure[b]{value=2}"#)
        #expect(lines.count == 1)
    }

    @Test func partialInputHoldsBackDirectiveTail() {
        let document = InkParser.parse("# T\nfirst whole line\n::figure[half]{value=", isPartial: true)
        #expect(document.pages[0].blocks.map(\.kind) == [.paragraph])
    }

    @Test func partialInputHoldsBackBarAndFenceAndHeadingAndBracketTails() {
        for tail in ["| a | b", "``` swift", "## Next", "[link](http", "word{x"] {
            let document = InkParser.parse("kept line\n\(tail)", isPartial: true)
            #expect(document.pages[0].blocks.count == 1, "tail \(tail)")
            #expect(document.pages[0].blocks[0].text == "kept line", "tail \(tail)")
        }
    }

    @Test func partialInputCutsAtLastSpaceSoOnlyWholeWordsShow() {
        let document = InkParser.parse("A sentence still being wri", isPartial: true)
        #expect(document.pages[0].blocks[0].text == "A sentence still being")
    }

    @Test func partialTailWithNoSpaceIsRemoved() {
        let document = InkParser.parse("A line\nunfinishe", isPartial: true)
        #expect(document.pages[0].blocks.map(\.text) == ["A line"])
    }

    @Test func partialInputWithFinalNewlineKeepsLastLine() {
        let document = InkParser.parse("whole line\n", isPartial: true)
        #expect(document.pages[0].blocks[0].text == "whole line")
    }

    @Test func partialListItemThatDoesNotParseAfterCutStaysRemoved() {
        // Cutting "- abc" at its only space leaves "-", which isn't a list item.
        let document = InkParser.parse("kept\n\n- abc", isPartial: true)
        #expect(document.pages[0].blocks.map(\.kind) == [.paragraph])
    }
}

@Suite("Parser: block grammar")
struct InkBlockGrammarTests {
    @Test func fencedDrawBecomesDrawingWithSketchLang() {
        let document = InkParser.parse("```draw\nbox 1 2 3 4\n```\n")
        let block = document.pages[0].blocks[0]
        #expect(block.kind == .drawing)
        #expect(block.text == "box 1 2 3 4")
        #expect(block.attributes["lang"] == "sketch")
    }

    @Test func fencedCodeKeepsLowercasedLangAndRawLines() {
        let document = InkParser.parse("```Swift\n  let x = 1\n\nlet y = 2\n```\n")
        let block = document.pages[0].blocks[0]
        #expect(block.kind == .code)
        #expect(block.attributes["lang"] == "swift")
        #expect(block.text == "  let x = 1\n\nlet y = 2")
    }

    @Test func fencedCodeWithNoLangHasNoAttribute() {
        #expect(InkParser.parse("```\nx\n```\n").pages[0].blocks[0].attributes.isEmpty)
    }

    @Test func listPrefixedDirectiveParsesAsDirective() {
        let document = InkParser.parse("- ::figure[a]{value=1}\n* ::sticky[b]\n")
        #expect(document.pages[0].blocks.map(\.kind) == [.figure, .sticky])
    }

    @Test func titleThenSecondHashIsHeading() {
        let document = InkParser.parse("# One\n# Two\n")
        #expect(document.title == "One")
        #expect(document.pages[0].blocks[0].kind == .heading)
        #expect(document.pages[0].blocks[0].text == "Two")
    }

    @Test func titleDropsAttributes() {
        #expect(InkParser.parse("# Lisbon in May {x=1}\n").title == "Lisbon in May")
    }

    @Test func pageAttributesAndBoard() {
        let document = InkParser.parse("## Today {board}\nx\n## Next {layout=board}\ny\n## Plain\nz\n")
        #expect(document.pages.map(\.name) == ["Today", "Next", "Plain"])
        #expect(document.pages.map(\.isBoard) == [true, true, false])
    }

    @Test func emptyPageNameBecomesPageN() {
        let document = InkParser.parse("first\n## {x=1}\nsecond\n")
        #expect(document.pages.map(\.name) == ["In short", "Page 2"])
    }

    @Test func defaultFirstPageIsInShort() {
        #expect(InkParser.parse("hello\n").pages[0].name == "In short")
    }

    @Test func smallHeadings() {
        let blocks = InkParser.parse("### Three\n#### Four\n").pages[0].blocks
        #expect(blocks.map(\.kind) == [.heading, .heading])
        #expect(blocks.map(\.text) == ["Three", "Four"])
    }

    @Test(arguments: ["---", "***", "___"])
    func rules(line: String) {
        #expect(InkParser.parse(line + "\n").pages[0].blocks[0].kind == .rule)
    }

    @Test func firstQuoteOnFirstPageIsAnswer() {
        let block = InkParser.parse("> The pick. {big=\"$599\" note=\"steady\"}\n").pages[0].blocks[0]
        #expect(block.kind == .answer)
        #expect(block.text == "The pick.")
        #expect(block.attributes["big"] == "$599")
        #expect(block.attributes["note"] == "steady")
    }

    @Test func laterQuoteIsQuoteUnlessItCarriesBig() {
        let blocks = InkParser.parse("words\n\n> a quote\n\n> big one {big=9}\n").pages[0].blocks
        #expect(blocks.map(\.kind) == [.paragraph, .quote, .answer])
    }

    @Test func quoteOnSecondPageIsQuote() {
        let document = InkParser.parse("x\n## B\n> quote\n")
        #expect(document.pages[1].blocks[0].kind == .quote)
    }

    @Test func consecutiveQuoteLinesJoinWithSpace() {
        let block = InkParser.parse("> one\n> two\n").pages[0].blocks[0]
        #expect(block.text == "one two")
    }

    @Test func longWrappedParagraphLinesJoinWithSpace() {
        let long = String(repeating: "word ", count: 14).inkTrimmedWhitespace
        let block = InkParser.parse("\(long)\nend\n").pages[0].blocks[0]
        #expect(block.text == long + " end")
    }

    @Test func shortParagraphLinesKeepTheirNewline() {
        // Lines of 63 characters or fewer are not wrapped prose.
        let block = InkParser.parse("short one\nshort two\n").pages[0].blocks[0]
        #expect(block.text == "short one\nshort two")
    }

    @Test func blankLineSplitsParagraphs() {
        #expect(InkParser.parse("a\n\nb\n").pages[0].blocks.map(\.text) == ["a", "b"])
    }

    @Test func linkOnlyLineBecomesLinkBlock() {
        let blocks = InkParser.parse("before\n[Docs](https://example.com/docs)\nafter\n").pages[0].blocks
        #expect(blocks.map(\.kind) == [.paragraph, .link, .paragraph])
        #expect(blocks[1].text == "Docs")
        #expect(blocks[1].attributes["url"] == "https://example.com/docs")
    }

    @Test func pageCapIsTen() {
        let text = (1...14).map { "## P\($0)\nx" }.joined(separator: "\n")
        let document = InkParser.parse(text)
        #expect(document.pages.count == InkDocumentLimits.maxPages)
        #expect(InkDocumentLimits.maxPages == 10)
    }

    @Test func blocksPerPageCapIsThirty() {
        let text = (1...40).map { "para \($0)" }.joined(separator: "\n\n")
        #expect(InkParser.parse(text).pages[0].blocks.count == 30)
    }

    @Test func listItemsCapIsForty() {
        let text = (1...55).map { "- item \($0)" }.joined(separator: "\n")
        #expect(InkParser.parse(text).pages[0].blocks[0].items.count == 40)
    }

    @Test func tableRowsCapIsForty() {
        let rows = (1...55).map { "| r\($0) | v |" }.joined(separator: "\n")
        let block = InkParser.parse("| A | B |\n|---|---|\n\(rows)\n").pages[0].blocks[0]
        #expect(block.items.count == 40)
    }
}

@Suite("Parser: directives and attributes")
struct InkDirectiveTests {
    @Test func nameIsLowercasedLeadingLetters() {
        let header = InkDirectiveHeader(line: "FiGuRe[x]{a=1}")
        #expect(header.name == "figure")
        #expect(header.label == "x")
    }

    @Test func balancedBrackets() {
        #expect(InkDirectiveHeader(line: "sticky[a [nested] one]").label == "a [nested] one")
    }

    @Test func noBracketLabelIsTextBeforeBrace() {
        let header = InkDirectiveHeader(line: "sticky Just text {color=pink}")
        #expect(header.label == "Just text")
        #expect(header.attributes["color"] == "pink")
    }

    @Test func hashAndDotKeysMeanTheBareKey() {
        #expect(InkAttributes.parsePairs("#pick") == ["pick": ""])
        #expect(InkAttributes.parsePairs(".pick") == ["pick": ""])
    }

    @Test func keysLowercaseAndSeparatorsVary() {
        let pairs = InkAttributes.parsePairs(#"Big="$1"; note:'two words', x=3"#)
        #expect(pairs["big"] == "$1")
        #expect(pairs["note"] == "two words")
        #expect(pairs["x"] == "3")
    }

    @Test func curlyQuotesCloseOnCurly() {
        #expect(InkAttributes.parsePairs("a=\u{201C}x \"y\" z\u{201D}")["a"] == "x \"y\" z")
    }

    @Test func unquotedValueRunsUntilANewKey() {
        let pairs = InkAttributes.parsePairs("note=went up a lot unit=/mo good=down")
        #expect(pairs["note"] == "went up a lot")
        #expect(pairs["unit"] == "/mo")
        #expect(pairs["good"] == "down")
    }

    @Test func unquotedValueKeepsCommaWithNoKeyAfterIt() {
        #expect(InkAttributes.parsePairs("values=1, 2, 3")["values"] == "1, 2, 3")
    }

    @Test func attributesReadFromLastBrace() {
        let result = InkAttributes.parseLastGroup("text {not} more {a=1}")
        #expect(result.attributes == ["a": "1"])
        #expect(result.text == "text {not} more")
    }

    @Test func noAttributesReturnsTrimmedOriginal() {
        let result = InkAttributes.strip("  plain words  ")
        #expect(result.text == "plain words")
        #expect(result.attributes.isEmpty)
    }

    // The whole alias table.
    @Test(arguments: [
        ("answer", InkDocument.Kind.answer),
        ("figure", .figure), ("stat", .figure), ("number", .figure), ("delta", .figure), ("kpi", .figure), ("metric", .figure), ("change", .figure),
        ("sticky", .sticky), ("postit", .sticky),
        ("ticket", .ticket), ("pass", .ticket), ("flight", .ticket),
        ("photo", .photo), ("polaroid", .photo), ("image", .photo),
        ("place", .place), ("pin", .place), ("map", .place),
        ("clip", .clip), ("quote", .clip), ("clipping", .clip),
        ("file", .file), ("preview", .file),
        ("link", .link), ("source", .link),
        ("ask", .ask), ("button", .ask), ("action", .ask),
        ("question", .question),
        ("callout", .note), ("note", .note), ("aside", .note), ("margin", .note),
        ("spark", .spark), ("sparkline", .spark), ("trend", .spark),
        ("status", .status), ("light", .status), ("health", .status), ("signal", .status),
        ("progress", .progress), ("bar", .progress), ("meter", .progress), ("goal", .progress),
        ("tally", .tally), ("count", .tally), ("counter", .tally),
        ("streak", .streak), ("habit", .streak), ("habits", .streak),
        ("countdown", .countdown), ("deadline", .countdown), ("until", .countdown), ("due", .countdown),
        ("pipeline", .pipeline), ("funnel", .pipeline), ("stages", .pipeline),
        ("run", .run), ("runline", .run), ("edition", .run),
        ("quiet", .quiet), ("allquiet", .quiet), ("nochange", .quiet), ("unchanged", .quiet), ("nothing", .quiet),
        ("connect", .connect), ("integration", .connect), ("connectapp", .connect),
        ("event", .event), ("calendar", .event), ("meeting", .event), ("appointment", .event),
    ])
    func singleAlias(name: String, kind: InkDocument.Kind) {
        let block = InkParser.parse("::\(name)[label]{a=1}\n").pages[0].blocks[0]
        #expect(block.kind == kind)
        #expect(block.text == "label")
        #expect(block.attributes["a"] == "1")
    }

    @Test func kindIndicesMatchTheContract() {
        #expect(InkDocument.Kind.figure.index == 10)
        #expect(InkDocument.Kind.link.index == 20)
        #expect(InkDocument.Kind.quiet.index == 33)
        #expect(InkDocument.Kind.connect.index == 37)
        #expect(InkDocument.Kind.event.index == 42)
        #expect(InkDocument.Kind.unknown.index == 45)
        #expect(InkDocument.Kind.allCases.count == 46)
    }

    @Test func unknownDirectiveBecomesParagraphWithWas() {
        let block = InkParser.parse("::wibble[Some words]{a=1}\n").pages[0].blocks[0]
        #expect(block.kind == .paragraph)
        #expect(block.text == "Some words")
        #expect(block.attributes["was"] == "wibble")
        #expect(block.attributes["a"] == "1")
    }
}

@Suite("Parser: containers")
struct InkContainerTests {
    private func only(_ text: String) -> InkDocument.Block {
        InkParser.parse(text).pages[0].blocks[0]
    }

    @Test(arguments: ["receipt", "budget", "bill"])
    func receiptAliases(name: String) {
        #expect(only(":::\(name)[Trip]\nA: $1\n:::\n").kind == .receipt)
    }

    @Test(arguments: ["A | $1", "A: $1", "A … $1", "A...$1", "A — $1", "A - $1", "A\t$1"])
    func receiptSeparators(line: String) {
        let item = only(":::receipt[T]\n\(line)\n:::\n").items[0]
        #expect(item.text == "A")
        #expect(item.detail == "$1")
    }

    @Test func receiptAcceptsListLinesAndMarks() {
        let item = only(":::receipt\n- Flights: $1,684 {pick}\n:::\n").items[0]
        #expect(item.text == "Flights")
        #expect(item.detail == "$1,684")
        #expect(item.mark == .pick)
    }

    @Test(arguments: [("9 Breakfast", "9", "Breakfast"), ("9:30 Walk", "9:30", "Walk"), ("9am Walk", "9am", "Walk"), ("9-10 Walk", "9-10", "Walk"), ("9:30am–10pm Walk", "9:30am–10pm", "Walk"), ("Morning: Walk", "Morning", "Walk"), ("Lunch – Fish", "Lunch", "Fish")])
    func dayTimes(line: String, time: String, what: String) {
        let item = only(":::day[Sat]\n\(line)\n:::\n").items[0]
        #expect(item.text == what)
        #expect(item.detail == time)
    }

    @Test(arguments: ["day", "schedule", "agenda"])
    func dayAliases(name: String) {
        #expect(only(":::\(name)[Sat]\n9 Go\n:::\n").kind == .day)
    }

    @Test func dayLineWithNoTimeKeepsText() {
        let item = only(":::day[Sat]\nGo somewhere\n:::\n").items[0]
        #expect(item.text == "Go somewhere")
        #expect(item.detail == nil)
    }

    @Test(arguments: ["letter", "draft", "email", "message"])
    func letterBodyIsTextAndSubjectKept(name: String) {
        let block = only(":::\(name){to=\"Dana\" subject=\"Re: x\"}\nHello there,\nThanks.\n:::\n")
        #expect(block.kind == .letter)
        #expect(block.text == "Hello there,\nThanks.")
        #expect(block.attributes["subject"] == "Re: x")
    }

    @Test(arguments: ["sketch", "draw", "drawing", "diagram"])
    func drawingContainer(name: String) {
        let block = only(":::\(name)[Flow]{h=100}\nbox 1 2 3 4\n:::\n")
        #expect(block.kind == .drawing)
        #expect(block.text == "box 1 2 3 4")
        #expect(block.attributes["lang"] == "sketch")
        #expect(block.attributes["caption"] == "Flow")
        #expect(block.attributes["h"] == "100")
    }

    @Test func chartItems() {
        let block = only(":::chart[Price]{unit=$}\nSquare: 49\nVagaro: 30 {pick}\n:::\n")
        #expect(block.kind == .chart)
        #expect(block.attributes["unit"] == "$")
        #expect(block.items.map(\.text) == ["Square", "Vagaro"])
        #expect(block.items.map(\.detail) == ["49", "30"])
        #expect(block.items[1].mark == .pick)
    }

    @Test func stickyBodyJoinsWithSpaces() {
        #expect(only(":::sticky\none\ntwo\n:::\n").text == "one two")
    }

    @Test func questionBody() {
        let block = only(":::question{yes=\"a\" no=\"b\"}\nIs it?\n:::\n")
        #expect(block.kind == .question)
        #expect(block.text == "Is it?")
        #expect(block.attributes["yes"] == "a")
    }

    @Test func tilesTagTheirChildrenWithAStripNumber() {
        let blocks = InkParser.parse(":::tiles\n::figure[A]{value=1}\n::status[B]{state=ok}\n:::\n:::kpis\n::tally[C]{value=2}\n:::\n").pages[0].blocks
        #expect(blocks.map(\.kind) == [.figure, .status, .tally])
        #expect(blocks[0].attributes["_tiles"] == "1")
        #expect(blocks[1].attributes["_tiles"] == "1")
        #expect(blocks[2].attributes["_tiles"] == "2")
    }

    @Test(arguments: ["tiles", "stats", "strip", "grid", "kpis", "metrics", "dashboard"])
    func tileNames(name: String) {
        #expect(only(":::\(name)\n::figure[A]{value=1}\n:::\n").attributes["_tiles"] != nil)
    }

    @Test func tilesLeaveOtherKindsUntagged() {
        let block = only(":::tiles\n::sticky[A]\n:::\n")
        #expect(block.kind == .sticky)
        #expect(block.attributes["_tiles"] == nil)
    }

    @Test(arguments: ["review", "approve", "proposed", "confirm", "approval"])
    func reviewItems(name: String) {
        let block = only(":::\(name)[Unfollow?]{go=\"Do it\"}\n- [x] First\n  a bot\n- [ ] Second\nThird\n:::\n")
        #expect(block.kind == .review)
        #expect(block.items.map(\.text) == ["First", "Second", "Third"])
        #expect(block.items[0].detail == "a bot")
        #expect(block.items.map(\.isChecked) == [true, false, false])
    }

    @Test(arguments: ["form", "fields", "inputs"])
    func formFields(name: String) {
        let block = only(":::\(name)[Details]{submit=\"Send\"}\nTown\nAge: e.g. 17\nFormat: PDF | Word\nCV: file\n:::\n")
        #expect(block.kind == .form)
        #expect(block.items.map(\.text) == ["Town", "Age", "Format", "CV"])
        #expect(block.items.map(\.detail) == [nil, "e.g. 17", "PDF | Word", "file"])
    }

    @Test(arguments: ["items", "rows", "leads"])
    func itemsRows(name: String) {
        let block = only(":::\(name)[Dentists]{actions=\"Pitch | Skip\"}\n- [Smile](https://x.example/a) 4.9\nPlain row\n:::\n")
        #expect(block.kind == .items)
        #expect(block.items.count == 2)
        #expect(block.items[0].url == "https://x.example/a")
        #expect(InkInlineMarker.strip(block.items[0].text) == "Smile 4.9")
        #expect(block.items[1].text == "Plain row")
        #expect(block.items[1].isChecked == nil)
    }

    @Test(arguments: ["todo", "tracker"])
    func todoLinesAreCheckboxes(name: String) {
        let block = only(":::\(name)[Plan]\n- [ ] Day 1\nDay 2\n:::\n")
        #expect(block.kind == .todo)
        #expect(block.items.map(\.isChecked) == [false, false])
    }

    @Test(arguments: ["quiz", "flashcards", "cards", "drill"])
    func quizCards(name: String) {
        let block = only(":::\(name)[Drill]\nQ: One?\nA: Yes\nquestion: Two?\nanswer: No\nq: Three? | a: Maybe\n:::\n")
        #expect(block.kind == .quiz)
        #expect(block.items.map(\.text) == ["One?", "Two?", "Three?"])
        #expect(block.items.map(\.detail) == ["Yes", "No", "Maybe"])
    }

    @Test(arguments: ["gallery", "variants"])
    func galleryLines(name: String) {
        let block = only(":::\(name)[Logos]{pick=\"Use\"}\noutput/a.png — bold and round\nhttps://x.example/b.png - thin\nc.png\n:::\n")
        #expect(block.kind == .gallery)
        #expect(block.items.map(\.url) == ["output/a.png", "https://x.example/b.png", "c.png"])
        #expect(block.items.map(\.text) == ["bold and round", "thin", "c.png"])
    }

    @Test(arguments: ["criteria", "filters"])
    func criteriaLines(name: String) {
        let block = only(":::\(name)[Looks]\nRoles: editor\nPay: over $40/h\n:::\n")
        #expect(block.kind == .criteria)
        #expect(block.items.map(\.text) == ["Roles", "Pay"])
        #expect(block.items.map(\.detail) == ["editor", "over $40/h"])
    }

    @Test(arguments: ["pipeline", "funnel", "stages", "steps"])
    func pipelineLines(name: String) {
        let block = only(":::\(name)[Leads]\nFound: 23\nWon: 0\n:::\n")
        #expect(block.kind == .pipeline)
        #expect(block.items.map(\.text) == ["Found", "Won"])
    }

    @Test func sparkBodyBecomesValuesAndLabels() {
        let block = only(":::spark[Signups]\nMon: 1\nTue: 2\n:::\n")
        #expect(block.kind == .spark)
        #expect(block.attributes["values"] == "1, 2")
        #expect(block.attributes["labels"] == "Mon, Tue")
    }

    @Test func singleDirectivesInAClosedContainerComeAfterIt() {
        let blocks = InkParser.parse(":::receipt[T]\nA: 1\n::sticky[out]\nB: 2\n:::\n").pages[0].blocks
        #expect(blocks.map(\.kind) == [.receipt, .sticky])
        #expect(blocks[0].items.count == 2)
    }

    @Test func unclosedContainerStopsAtTheNextSection() {
        let document = InkParser.parse(":::receipt[T]\nA: 1\n## Next\nwords\n")
        #expect(document.pages[0].blocks[0].items.count == 1)
        #expect(document.pages[1].name == "Next")
    }

    @Test func unclosedContainerStopsAtSingleDirective() {
        let blocks = InkParser.parse(":::receipt[T]\nA: 1\n::sticky[s]\n").pages[0].blocks
        #expect(blocks.map(\.kind) == [.receipt, .sticky])
        #expect(blocks[0].items.count == 1)
    }

    @Test func unknownContainerBecomesParagraphWithWas() {
        let block = only(":::wibble[Label]\nbody here\n:::\n")
        #expect(block.kind == .paragraph)
        #expect(block.attributes["was"] == "wibble")
        #expect(block.text == "Label body here")
    }

    @Test func emptyTripleColonIsSkipped() {
        #expect(InkParser.parse(":::\nwords\n").pages[0].blocks.map(\.kind) == [.paragraph])
    }
}

@Suite("Parser: list items")
struct InkListItemTests {
    private func items(_ text: String) -> [InkDocument.Item] {
        InkParser.parse(text).pages[0].blocks[0].items
    }

    @Test(arguments: ["- x", "* x", "• x", "+ x"])
    func bullets(line: String) {
        let block = InkParser.parse(line + "\n").pages[0].blocks[0]
        #expect(block.kind == .list)
        #expect(block.items[0].text == "x")
    }

    @Test(arguments: ["1. x", "12) x", "3. x"])
    func numbered(line: String) {
        let block = InkParser.parse(line + "\n").pages[0].blocks[0]
        #expect(block.kind == .numbered)
        #expect(block.items[0].text == "x")
    }

    @Test func numberIsKept() {
        #expect(items("7. x\n")[0].number == 7)
    }

    @Test(arguments: [("- [ ] x", false), ("- [ ]x", false), ("- [x] x", true), ("- [X] x", true)])
    func checkboxes(line: String, checked: Bool) {
        let block = InkParser.parse(line + "\n").pages[0].blocks[0]
        #expect(block.kind == .checklist)
        #expect(block.items[0].isChecked == checked)
        #expect(block.items[0].text == "x")
    }

    @Test(arguments: [("new", InkDocument.Mark.new), ("needs", .needs), ("done", .done), ("pick", .pick), ("now", .now), ("gone", .gone), ("out", .gone), ("ruled-out", .gone), ("ruledout", .gone), ("no", .gone), ("skip", .gone)])
    func trailingMarks(word: String, mark: InkDocument.Mark) {
        let item = items("- thing {\(word)}\n")[0]
        #expect(item.mark == mark)
        #expect(item.text == "thing")
    }

    @Test func markOnlyPrefix() {
        let item = items("- {new} text here\n")[0]
        #expect(item.mark == .new)
        #expect(item.text == "text here")
    }

    @Test func firstTokenLinkBecomesTextAndURL() {
        let item = items("- [Smile](https://x.example/a) rest\n")[0]
        #expect(item.url == "https://x.example/a")
        #expect(InkInlineMarker.strip(item.text) == "Smile rest")
    }

    @Test func urlAttributeAccepted() {
        #expect(items("- thing {url=https://x.example/b}\n")[0].url == "https://x.example/b")
    }

    @Test func adjacentInlineLinksGetASeparator() {
        let cleaned = InkInline.clean("[One](https://a.example) [Two](https://b.example)")
        #expect(InkInlineMarker.strip(cleaned) == "One · Two")
    }

    @Test func indentedLinesBecomeDetail() {
        let item = items("- thing\n  why one\n\twhy two\n- next\n")[0]
        #expect(item.detail == "why one why two")
    }

    @Test func blankLineContinuesOnlySameKindList() {
        let blocks = InkParser.parse("- a\n\n- b\n\n1. c\n").pages[0].blocks
        #expect(blocks.map(\.kind) == [.list, .numbered])
        #expect(blocks[0].items.map(\.text) == ["a", "b"])
    }

    @Test func nonListLineEndsTheList() {
        let blocks = InkParser.parse("- a\nwords\n").pages[0].blocks
        #expect(blocks.map(\.kind) == [.list, .paragraph])
    }
}

@Suite("Parser: tables and inline")
struct InkTableInlineTests {
    @Test func tableColumnsAndCells() {
        let block = InkParser.parse("| Machine | Price |\n|---|:--:|\n| Bambino | $399 |\n").pages[0].blocks[0]
        #expect(block.kind == .table)
        #expect(block.columns == ["Machine", "Price"])
        #expect(block.items.count == 1)
        #expect(block.items[0].cells == ["Bambino", "$399"])
        #expect(block.items[0].text == "Bambino · $399")
    }

    @Test func boldFirstCellOrStarFlagsThePick() {
        let block = InkParser.parse("| A | B |\n|---|---|\n| **X** | 1 |\n| ★ Y | 2 |\n| Z | 3 |\n").pages[0].blocks[0]
        #expect(block.items.map(\.mark) == [.pick, .pick, nil])
    }

    @Test func strikeCellMeansGone() {
        let block = InkParser.parse("| A | B |\n|---|---|\n| ~~X~~ | 1 |\n").pages[0].blocks[0]
        #expect(block.items[0].mark == .gone)
        #expect(block.items[0].cells[0] == "X")
    }

    @Test func rowMarkStrips() {
        let block = InkParser.parse("| A | B |\n|---|---|\n| X | 1 {new} |\n").pages[0].blocks[0]
        #expect(block.items[0].mark == .new)
        #expect(block.items[0].cells == ["X", "1"])
    }

    @Test func boldAndHighlightBecomeMarkers() {
        let text = InkInline.clean("a **b** ==c==")
        #expect(text == "a \u{E001}b\u{E002} \u{E003}c\u{E004}")
    }

    @Test func leftoverTokensAreDropped() {
        #expect(InkInline.clean("`code` ~~x~~ __y__") == "code x y")
    }

    @Test func linkRunUsesPrivateMarkers() {
        let text = InkInline.clean("see [Docs](https://x.example) now")
        #expect(text == "see \u{E005}Docs\u{E006} now")
    }

    @Test func runsDecodeMarkers() {
        let runs = InkInline.runs(in: "a\u{E001}b\u{E002}\u{E003}c\u{E004}\u{E005}d\u{E006}")
        #expect(runs.map(\.text) == ["a", "b", "c", "d"])
        #expect(runs[1].isBold)
        #expect(runs[2].isHighlighted)
        #expect(runs[3].isLink)
    }
}

@Suite("Parser: a whole note")
struct InkWholeNoteTests {
    @Test func aFinishedNoteParsesToItsShape() {
        let text = """
        # Desk pick

        ## In short
        > The tall one, measure first {big="$599" note="steadiest under $700"}
        :::tiles
        ::figure[Height]{value="48in"}
        ::progress[Reviews read]{value="9/12"}
        :::
        - Sturdy at full height
        - Ten year warranty
        ::sticky[Measure your desk depth]{color=pink}

        ## Compare
        | Desk | Price |
        |---|---|
        | **Tall** | $599 |
        | Wide | $729 |

        - Budget desk {out}
          wobbles at standing height
        :::chart[Scores]{unit=/10}
        Tall: 9.1 {pick}
        Wide: 8.4
        :::
        ::ask[Find cheaper]{say="Find an equally steady desk for less"}
        """
        let document = InkParser.parse(text)
        #expect(document.title == "Desk pick")
        #expect(document.pages.map(\.name) == ["In short", "Compare"])
        #expect(document.pages[0].blocks.map(\.kind) == [.answer, .figure, .progress, .list, .sticky])
        #expect(document.pages[1].blocks.map(\.kind) == [.table, .list, .chart, .ask])
        #expect(document.pages[1].blocks[1].items[0].mark == .gone)
        #expect(document.pages[1].blocks[1].items[0].detail == "wobbles at standing height")
    }
}

@Suite struct InkLintTableCellTests {
    private func problems(_ cell: String) -> [String] {
        InkLint.problems(in: InkParser.parse("# Trip\n\n## One\n\n| A | B |\n|---|---|\n| \(cell) | \(cell) |\n", isPartial: false))
            .filter { $0.contains("table cell") }
    }

    /// `0x22 < count`, and `first(where:)` names one cell per table.
    @Test func aCellOverThirtyFourCharactersIsNamedOnce() {
        #expect(problems(String(repeating: "x", count: 34)).isEmpty)
        let long = String(repeating: "x", count: 35)
        #expect(problems(long) == ["The table cell \u{201C}\(long)\u{201D} is too long: a number or two or three words; the why goes under the table."])
        #expect(problems("one two three four five six").isEmpty, "there is no word rule")
    }
}
