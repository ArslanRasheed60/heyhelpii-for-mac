import Foundation
import Testing
@testable import HelpiiModel

@Suite struct FinalMessageTests {
    private let full = """
        **Done.** Your report is ready.

        <SUMMARY>The report is ready and saved.</SUMMARY>
        <DONE_TITLE>Quarterly Report Ready</DONE_TITLE>
        <ARTIFACTS>
        /tmp/a.pdf
        - /tmp/b.pdf
        </ARTIFACTS>
        <NEXT_ACTIONS>
        Draft the cover email
        Make a one page summary
        </NEXT_ACTIONS>
        <LEARNED>
        Exports: use the CSV button
        </LEARNED>
        """

    @Test func everyBlockIsParsedAndStrippedFromDisplay() {
        let message = FinalMessage(parsing: full)
        #expect(message.body == "**Done.** Your report is ready.")
        #expect(message.summary == "The report is ready and saved.")
        #expect(message.doneTitle == "Quarterly Report Ready")
        #expect(message.artifacts == ["/tmp/a.pdf", "/tmp/b.pdf"])
        #expect(message.nextActions == ["Draft the cover email", "Make a one page summary"])
        #expect(message.learned == ["Exports: use the CSV button"])
    }

    @Test func tagsWithInnerSpacesAreNormalized() {
        let message = FinalMessage(parsing: "Body < SUMMARY >x</ SUMMARY >")
        #expect(message.summary == "x")
        #expect(message.body == "Body")
    }

    @Test func aMessageWithNoBlocksIsAllBody() {
        let message = FinalMessage(parsing: "Just words.")
        #expect(message.body == "Just words.")
        #expect(message.summary == nil)
        #expect(message.answer == nil)
        #expect(message.artifacts.isEmpty)
    }

    @Test func limits() {
        let artifacts = (1...12).map { "/tmp/\($0).pdf" }.joined(separator: "\n")
        let learned = (1...5).map { "T\($0): x" }.joined(separator: "\n")
        let actions = ["Short one", String(repeating: "x", count: 45), "Another", "Fourth"].joined(separator: "\n")
        let message = FinalMessage(parsing: "<ARTIFACTS>\(artifacts)</ARTIFACTS><LEARNED>\(learned)</LEARNED><NEXT_ACTIONS>\(actions)</NEXT_ACTIONS>")
        #expect(message.artifacts.count == 8)
        #expect(message.learned.count == 3)
        // Three lines are considered, and anything of 45 characters or more is dropped: "under 45".
        #expect(message.nextActions == ["Short one", "Another"])
    }

    @Test func answerLineBecomesTheSummaryWhenSummaryIsMissing() {
        let message = FinalMessage(parsing: #"Body <ANSWER>{"outcome":"Booked for Tuesday"}</ANSWER>"#)
        #expect(message.answer?.line == "Booked for Tuesday")
        #expect(message.summary == "Booked for Tuesday")
        #expect(message.body == "Body")
    }

    // JSON with caps, or the text becomes the step alone.
    @Test func waitForParsesJSONOrFallsBackToTheStep() {
        let parsed = FinalMessage(parsing: #"<WAIT_FOR>{"step":"Sign in","page":"https://a.example","done_when_url_contains":"/home"}</WAIT_FOR>"#).waitFor
        #expect(parsed?.step == "Sign in")
        #expect(parsed?.page == "https://a.example")
        #expect(parsed?.doneWhenURLContains == "/home")

        #expect(FinalMessage(parsing: "<WAIT_FOR>Sign in please</WAIT_FOR>").waitFor?.step == "Sign in please")
        #expect(FinalMessage(parsing: "<WAIT_FOR>{bad json</WAIT_FOR>").waitFor?.step == "{bad json")

        let long = String(repeating: "x", count: 700)
        let capped = FinalMessage(parsing: #"<WAIT_FOR>{"step":"\#(long)","page":"\#(long)","done_when_url_contains":"\#(long)"}</WAIT_FOR>"#).waitFor
        #expect(capped?.step.count == 160)
        #expect(capped?.page?.count == 600)
        #expect(capped?.doneWhenURLContains?.count == 200)
    }

    @Test func routineAndComputerUseBlocks() {
        let message = FinalMessage(parsing: #"<ROUTINE>{"title":"Inbox","every_minutes":60}</ROUTINE><COMPUTER_USE_REQUEST>Export from Keynote</COMPUTER_USE_REQUEST>"#)
        #expect(message.routine?["every_minutes"]?.intValue == 60)
        #expect(message.computerUseRequest == "Export from Keynote")
        #expect(FinalMessage(parsing: "<ROUTINE>not json</ROUTINE>").routine == nil)
    }

    @Test func multilineBlocksDoNotLeakIntoTheBody() {
        let message = FinalMessage(parsing: "Start\n<ANSWER>\n{\"outcome\":\"x\"}\n</ANSWER>\nEnd")
        #expect(message.body == "Start\n\nEnd")
        #expect(message.answer?.line == "x")
    }
}

/// The parser's limits, which are looser than the prompt's.
@Suite struct HelpiiAnswerTests {
    @Test func nilAndEmptyAreNil() {
        #expect(HelpiiAnswer(parsing: nil) == nil)
        #expect(HelpiiAnswer(parsing: "  \n") == nil)
    }

    @Test func plainTextBecomesTheLineUnlessItHasABrace() {
        #expect(HelpiiAnswer(parsing: "It is done.")?.line == "It is done.")
        #expect(HelpiiAnswer(parsing: "broken {json") == nil)
    }

    @Test func badJSONThatStartsWithABraceIsRejected() {
        #expect(HelpiiAnswer(parsing: "{not json}") == nil)
    }

    @Test func fencesAreStripped() {
        #expect(HelpiiAnswer(parsing: "```json\n{\"outcome\":\"Done\"}\n```")?.line == "Done")
    }

    @Test func outcomeFallsBackToLineAndAnEmptyLineIsNil() {
        #expect(HelpiiAnswer(parsing: #"{"line":"Hi"}"#)?.line == "Hi")
        #expect(HelpiiAnswer(parsing: #"{"outcome":""}"#) == nil)
        #expect(HelpiiAnswer(parsing: #"{"numbers":[{"value":"1"}]}"#) == nil)
    }

    @Test func theLineIsSanitizedAndSoftLimited() {
        #expect(HelpiiAnswer(parsing: "{\"outcome\":\"**Big**  win\\nnow `code`\"}")?.line == "Big win now code")
        let long = String(repeating: "word ", count: 80)
        let line = HelpiiAnswer(parsing: "{\"outcome\":\"\(long)\"}")?.line ?? ""
        #expect(line.count <= 221)
        #expect(line.hasSuffix("…"))
    }

    @Test func numbersKeepThreeAndDropOverlongValues() throws {
        let answer = try #require(
            HelpiiAnswer(
                parsing: """
                    {"outcome":"x","numbers":[{"value":"123456789012","label":"ok","was":"1","of":"9","better":"HIGHER"},{"value":"1234567890123"},{"value":5},"7","8"]}
                    """))
        #expect(answer.numbers?.count == 3)
        #expect(answer.numbers?[0].value == "123456789012")
        #expect(answer.numbers?[0].better == "higher")
        #expect(answer.numbers?[1].value == "5")
        #expect(answer.numbers?[2].value == "7")
    }

    @Test func listKeepsFourRowsAndRankedOnlyWithAList() throws {
        let answer = try #require(HelpiiAnswer(parsing: #"{"outcome":"x","ranked":true,"list":[{"text":"a","detail":"b"},"c","d","e","f"]}"#))
        #expect(answer.list?.count == 4)
        #expect(answer.ranked == true)
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","ranked":true}"#)?.ranked == nil)
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","list":[]}"#)?.list == nil)
    }

    @Test func doneRowsFallBackToTextAndNormalizeLinks() throws {
        let answer = try #require(HelpiiAnswer(parsing: #"{"outcome":"x","done":[{"text":"Sent it","what":"to Sam","link":"https://a.example"},{"did":"Filed","link":"relative/path"}]}"#))
        #expect(answer.done?[0].did == "Sent it")
        #expect(answer.done?[0].link == "https://a.example")
        #expect(answer.done?[1].link == nil)
    }

    @Test func draftTakesEitherShape() {
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","draft":{"text":" Hi Sam ","to":"Sam"}}"#)?.draft == .init(text: "Hi Sam", to: "Sam"))
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","draft":"Hello"}"#)?.draft == .init(text: "Hello", to: nil))
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","draft":{"to":"Sam"}}"#)?.draft == nil)
    }

    @Test func askNeedsAtLeastTwoOfOneKind() {
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","ask":[{"answer":"Yes"}]}"#)?.ask == nil)
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","ask":[{"answer":"Yes"},{"text":"No"},"Maybe","Later","Never"]}"#)?.ask?.count == 4)
        let files = HelpiiAnswer(parsing: #"{"outcome":"x","ask":[{"answer":"A","file":"/a.pdf"},{"answer":"B","file":"/b.pdf"},{"answer":"C"}]}"#)?.ask
        #expect(files?.map(\.file) == ["/a.pdf", "/b.pdf"])
    }

    @Test func noteNextAndQuiet() {
        let answer = HelpiiAnswer(parsing: #"{"outcome":"x","note":"small","next":{"label":"Open","open":"https://a.example"},"quiet":true}"#)
        #expect(answer?.note == "small")
        #expect(answer?.next == .init(label: "Open", open: "https://a.example"))
        #expect(answer?.quiet == true)
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","quiet":false}"#)?.quiet == nil)
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","next":{"label":"Open"}}"#)?.next == nil)
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","next":{"label":"This label is far too long to fit on a button","open":"/a"}}"#)?.next == nil)
        #expect(HelpiiAnswer(parsing: #"{"outcome":"x","next":{"label":"Go","link":"/a"}}"#)?.next?.open == "/a")
    }

    @Test func linksMustBeWebOrAbsolute() {
        #expect(HelpiiAnswer.normalizedLink("HTTP://a.example") == "HTTP://a.example")
        #expect(HelpiiAnswer.normalizedLink(" /a/b ") == "/a/b")
        #expect(HelpiiAnswer.normalizedLink("relative") == nil)
        #expect(HelpiiAnswer.normalizedLink("") == nil)
        #expect(HelpiiAnswer.normalizedLink("~/x")?.hasPrefix("/") == true)
    }
}

@Suite struct NoteLanguageTests {
    private let sample = """
        # Trip Plan
        ## Page one
        > Take the morning train {big=9:15 note=cheapest}
        - [ ] Check prices {now}
        - [ ] Book seats
        Some text
        """

    @Test func guideCarriesTheObjectVocabularyAndLimits() {
        for token in ["::figure", "::sticky", "::ticket", ":::tiles", ":::letter", ":::sketch", "{pick}", "{needs}", "380 wide"] {
            #expect(NoteLanguage.guide.contains(token), "\(token)")
        }
    }

    @Test func addPlacesLinesAfterAnAnchorOrAtTheEnd() throws {
        #expect(try NoteLanguage.add("- new", after: "## Page one", to: sample).contains("## Page one\n- new"))
        #expect(try NoteLanguage.add("- end", after: nil, to: "a\n").hasSuffix("a\n- end\n"))
        #expect(throws: NoteLanguage.EditFailure.notFound("missing")) { try NoteLanguage.add("x", after: "missing", to: sample) }
        #expect(throws: NoteLanguage.EditFailure.notUnique("a")) { try NoteLanguage.add("x", after: "a", to: "a\na") }
    }

    @Test func replaceNeedsExactlyOneMatch() throws {
        #expect(try NoteLanguage.replace("Some text", with: "Other", in: sample).contains("Other"))
        #expect(throws: NoteLanguage.EditFailure.notFound("zzz")) { try NoteLanguage.replace("zzz", with: "x", in: sample) }
        #expect(throws: NoteLanguage.EditFailure.notUnique("[ ]")) { try NoteLanguage.replace("[ ]", with: "x", in: sample) }
    }

    @Test func removeWithAReasonKeepsTheLineCrossedThrough() throws {
        let kept = try NoteLanguage.remove("Some text", why: "too slow", in: sample)
        #expect(kept.contains("Some text {out}\n  too slow"))
        let gone = try NoteLanguage.remove("Some text", why: nil, in: sample)
        #expect(!gone.contains("Some text"))
    }

    @Test func tickMovesNowToTheNextBox() throws {
        let ticked = try NoteLanguage.tick("Check prices", next: "Book seats", in: sample)
        #expect(ticked.contains("- [x] Check prices\n"))
        #expect(ticked.contains("- [ ] Book seats {now}"))
    }

    @Test func answerReplacesTheLineOrAddsOne() {
        let updated = NoteLanguage.answer(line: "Take the 9:15", big: "$40", aside: nil, in: sample)
        #expect(updated.contains("> Take the 9:15 {big=$40}"))
        #expect(!updated.contains("morning train"))
        #expect(NoteLanguage.answer(line: "Hi", big: nil, aside: nil, in: "# Title\n## Page").contains("## Page\n> Hi"))
    }

    @Test func compositionReportsWhatWillLookBroken() {
        #expect(NoteLanguage.composition(of: sample).isEmpty)
        #expect(NoteLanguage.composition(of: "no title").contains { $0.contains("title") })
        #expect(NoteLanguage.composition(of: "# T\n## a\n## b\n## c\n## d\n## e").contains { $0.contains("5 pages") })
        #expect(NoteLanguage.composition(of: "# T\n- [ ] a {now}\n- [ ] b {now}").contains { $0.contains("{now}") })
        #expect(NoteLanguage.composition(of: "# T\n" + (1...7).map { "- item \($0)" }.joined(separator: "\n")).contains { $0.contains("7 items") })
        #expect(NoteLanguage.composition(of: "# T\n" + (1...6).map { "- item \($0)" }.joined(separator: "\n")).isEmpty)
        #expect(NoteLanguage.composition(of: "# T\n| a | b | c | d | e |").contains { $0.contains("columns") })
        #expect(NoteLanguage.composition(of: "# T\n" + String(repeating: "x", count: 261)).contains { $0.contains("260") })
        #expect(NoteLanguage.composition(of: "# T\n> x {big=1234567890123}").contains { $0.contains("13 characters") })
        #expect(NoteLanguage.composition(of: "# T\n> x {big=123456789012}").isEmpty)
    }
}
