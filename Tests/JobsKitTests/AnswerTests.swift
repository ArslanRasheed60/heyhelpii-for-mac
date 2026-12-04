import Foundation
import Testing
@testable import JobsKit

@Suite("HelpiiAnswer parser")
struct HelpiiAnswerParserTests {
    func parse(_ object: [String: Any]) -> HelpiiAnswer? {
        let data = try! JSONSerialization.data(withJSONObject: object)
        return HelpiiAnswerParser.parse(String(data: data, encoding: .utf8))
    }

    @Test func nilAndEmptyReturnNil() {
        #expect(HelpiiAnswerParser.parse(nil) == nil)
        #expect(HelpiiAnswerParser.parse("  \n ") == nil)
    }

    @Test func plainTextBecomesLineOnly() {
        #expect(HelpiiAnswerParser.parse("Just **a** `line`\nhere") == HelpiiAnswer(line: "Just a line here"))
    }

    @Test func plainTextWithBraceIsRejected() {
        #expect(HelpiiAnswerParser.parse("text with { brace") == nil)
        #expect(HelpiiAnswerParser.parse("{not json at all}") == nil)
    }

    @Test func fenceIsStripped() {
        let raw = "```json\n{\"outcome\":\"Fenced\"}\n```\ntrailing"
        #expect(HelpiiAnswerParser.parse(raw)?.line == "Fenced")
    }

    @Test func outcomeWinsOverLineAndLineIsFallback() {
        #expect(parse(["outcome": "A", "line": "B"])?.line == "A")
        #expect(parse(["line": "B"])?.line == "B")
        #expect(parse(["numbers": [["value": "1"]]]) == nil)
    }

    @Test func lineSanitizerCutsAtLastSpace() {
        let long = String(repeating: "word ", count: 60)
        let line = parse(["outcome": long])?.line ?? ""
        #expect(line.hasSuffix("…"))
        #expect(line.count <= 221)
        #expect(line.hasSuffix("word…"))
    }

    @Test func lineExactly220IsKept() {
        let text = String(repeating: "a", count: 220)
        #expect(parse(["outcome": text])?.line == text)
        #expect(parse(["outcome": text + "b"])?.line == text + "…")
    }

    @Test func numbersKeepFirstThreeAndCoerceNumbers() {
        let answer = parse(["outcome": "x", "numbers": [["value": 12], ["value": "2"], ["value": "3"], ["value": "4"], "5"]])
        #expect(answer?.numbers?.map(\.value) == ["12", "2", "3"])
    }

    @Test func numberValueHardLimitDropsElement() {
        let answer = parse(["outcome": "x", "numbers": [["value": String(repeating: "1", count: 13)], ["value": String(repeating: "1", count: 12)]]])
        #expect(answer?.numbers?.count == 1)
        #expect(answer?.numbers?[0].value.count == 12)
    }

    @Test func emptyMappedListStaysNil() {
        #expect(parse(["outcome": "x", "numbers": [["label": "no value"]]])?.numbers == nil)
        #expect(parse(["outcome": "x", "list": [true]])?.list == nil)
    }

    @Test func numberOptionalFieldsAndBetterFilter() {
        let answer = parse(["outcome": "x", "numbers": [["value": "1", "label": String(repeating: "l", count: 40), "was": "2", "of": String(repeating: "9", count: 13), "better": "HIGHER"], ["value": "2", "better": "sideways"]]])
        let first = answer?.numbers?[0]
        #expect(first?.label?.hasSuffix("…") == true)
        #expect(first?.was == "2")
        #expect(first?.of == nil)
        #expect(first?.better == "higher")
        #expect(answer?.numbers?[1].better == nil)
    }

    @Test func booleanIsNotCoercedToString() {
        #expect(parse(["outcome": "x", "numbers": [["value": true]]])?.numbers == nil)
    }

    @Test func listLimitsAndRanked() {
        let rows: [Any] = [["text": "a", "detail": "d"], "b", ["text": String(repeating: "t", count: 57)], ["text": "c"], ["text": "d"], ["text": "e"]]
        let answer = parse(["outcome": "x", "list": rows, "ranked": true])
        #expect(answer?.list?.map(\.text) == ["a", "b", "c", "d"])
        #expect(answer?.ranked == true)
        #expect(parse(["outcome": "x", "ranked": true])?.ranked == nil)
        #expect(parse(["outcome": "x", "list": ["a"], "ranked": 1])?.ranked == nil)
    }

    @Test func doneRowsAliasAndLink() {
        let answer = parse(["outcome": "x", "done": [["did": "Sent", "what": "mail", "link": "HTTPS://a.com "], ["text": "Alias", "link": "relative/path"], "Scalar", ["did": "Fourth"]]])
        #expect(answer?.done?.map(\.did) == ["Sent", "Alias", "Scalar"])
        #expect(answer?.done?[0].link == "HTTPS://a.com")
        #expect(answer?.done?[1].link == nil)
    }

    @Test func draftForms() {
        #expect(parse(["outcome": "x", "draft": ["text": " Hi ", "to": "Sam"]])?.draft == HelpiiAnswer.Draft(text: "Hi", to: "Sam"))
        #expect(parse(["outcome": "x", "draft": " Plain "])?.draft == HelpiiAnswer.Draft(text: "Plain"))
        #expect(parse(["outcome": "x", "draft": ["to": "Sam"]])?.draft == nil)
        #expect(parse(["outcome": "x", "draft": ["text": String(repeating: "d", count: 8001)]])?.draft?.text.count == 8000)
        #expect(parse(["outcome": "x", "draft": ["text": "t", "to": String(repeating: "n ", count: 30)]])?.draft?.to?.hasSuffix("…") == true)
    }

    @Test func askNeedsTwoAndPrefersFiles() {
        #expect(parse(["outcome": "x", "ask": ["Only"]])?.ask == nil)
        #expect(parse(["outcome": "x", "ask": ["A", "B", "C", "D", "E"]])?.ask?.count == 4)
        let files: [Any] = [["file": "/a"], ["file": "/b"], ["file": "/c"], ["file": "/d"], "text"]
        #expect(parse(["outcome": "x", "ask": files])?.ask?.map(\.file) == ["/a", "/b", "/c"])
        let one: [Any] = [["file": "/a"], ["answer": "Y"], ["text": "N"]]
        #expect(parse(["outcome": "x", "ask": one])?.ask?.map(\.answer) == ["Y", "N"])
    }

    @Test func httpFileChoiceBecomesPlain() {
        let ask: [Any] = [["file": "https://a", "answer": "One"], ["answer": "Two"]]
        let parsed = parse(["outcome": "x", "ask": ask])?.ask
        #expect(parsed?.map(\.answer) == ["One", "Two"])
        #expect(parsed?[0].file == nil)
    }

    @Test func noteNextQuiet() {
        let answer = parse(["outcome": "x", "note": String(repeating: "n", count: 101), "next": ["label": "Open", "link": "https://a"], "quiet": true])
        #expect(answer?.note?.hasSuffix("…") == true)
        #expect(answer?.next == HelpiiAnswer.Next(label: "Open", open: "https://a"))
        #expect(answer?.quiet == true)
        #expect(parse(["outcome": "x", "next": ["label": String(repeating: "l", count: 27), "open": "https://a"]])?.next == nil)
        #expect(parse(["outcome": "x", "next": ["label": "L"]])?.next == nil)
        #expect(parse(["outcome": "x", "quiet": 1])?.quiet == nil)
    }

    @Test func tildeLinkExpands() {
        let link = HelpiiAnswerParser.normalizedLink("~/file.txt")
        #expect(link?.hasPrefix("/") == true && link?.hasSuffix("/file.txt") == true)
        #expect(HelpiiAnswerParser.normalizedLink("   ") == nil)
    }

    @Test func sanitizerCollapsesRepeatedSpaces() {
        #expect(HelpiiAnswerParser.sanitize("a    b\n\nc", limit: 50) == "a b c")
    }
}

@Suite("HelpiiAnswer derived values")
struct HelpiiAnswerDerivedTests {
    @Test func looks() {
        #expect(HelpiiAnswer(line: "x").numbersLook == nil)
        #expect(HelpiiAnswer(line: "x", numbers: [.init(value: "1")]).numbersLook == .hero)
        #expect(HelpiiAnswer(line: "x", numbers: [.init(value: "1"), .init(value: "2")]).numbersLook == .tiles)
        #expect(HelpiiAnswer(line: "x", numbers: [.init(value: "1", of: "2")]).numbersLook == .progress)
        #expect(HelpiiAnswer(line: "x", numbers: [.init(value: "1", of: "2"), .init(value: "1", was: "2")]).numbersLook == .changes)
    }

    let numbers = [HelpiiAnswer.Number(value: "1")]
    let list = [HelpiiAnswer.Row(text: "r")]
    let done = [HelpiiAnswer.DoneRow(did: "d")]
    let draft = HelpiiAnswer.Draft(text: "t")
    let ask = [HelpiiAnswer.Choice(answer: "a"), HelpiiAnswer.Choice(answer: "b")]

    @Test func blockPriority() {
        #expect(HelpiiAnswer(line: "x", numbers: numbers, list: list).blocks == [.numbers, .list])
        #expect(HelpiiAnswer(line: "x", numbers: numbers, list: list, done: done).blocks == [.numbers, .list])
        #expect(HelpiiAnswer(line: "x", numbers: numbers, list: list, draft: draft).blocks == [.numbers, .draft])
        #expect(HelpiiAnswer(line: "x", numbers: numbers, list: list, draft: draft, ask: ask).blocks == [.numbers, .ask])
        #expect(HelpiiAnswer(line: "x", list: list, done: done, draft: draft, ask: ask).blocks == [.list, .ask])
        #expect(HelpiiAnswer(line: "x", numbers: numbers, quiet: true).blocks == [])
    }

    @Test func hostEncoderRenamesLine() throws {
        let json = HelpiiAnswer(line: "Done", next: .init(label: "Open", open: "https://a/b")).hostJSON()
        #expect(json == #"{"next":{"label":"Open","open":"https://a/b"},"outcome":"Done"}"#)
    }

    @Test func codableKeysAreFieldNames() throws {
        let data = try JSONEncoder().encode(HelpiiAnswer(line: "L"))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["line"] as? String == "L")
        #expect(object?["outcome"] == nil)
    }

    @Test func moveStates() {
        #expect(HelpiiAnswer.Number(value: "1").move.word == nil)
        #expect(HelpiiAnswer.Number(value: "1").move.arrow == .clear)
        let same = HelpiiAnswer.Number(value: "5", was: "5", better: "higher").move
        #expect(same.word == "same" && same.arrow == .ink(0.4) && same.pill == .ink(0.07) && same.wordColor == .ink(0.55))
        let noBetter = HelpiiAnswer.Number(value: "6", was: "5").move
        #expect(noBetter.word == nil && noBetter.arrow == .ink(0.55) && noBetter.pill == .clear)
        #expect(HelpiiAnswer.Number(value: "n/a", was: "5", better: "higher").move.word == nil)
        // Different text, same number: neutral.
        #expect(HelpiiAnswer.Number(value: "1k", was: "1000", better: "higher").move.word == nil)
    }

    @Test func moveDirectionAndCorrectedWorseColors() {
        let better = HelpiiAnswer.Number(value: "6", was: "5", better: "higher").move
        #expect(better.word == "better" && better.arrow == AnswerColor(0.12, 0.62, 0.29) && better.pill == AnswerColor(0.84, 0.94, 0.86) && better.wordColor == AnswerColor(0.08, 0.48, 0.22))
        let worse = HelpiiAnswer.Number(value: "6", was: "5", better: "lower").move
        #expect(worse.word == "worse" && worse.arrow == AnswerColor(0.76, 0.25, 0.05) && worse.pill == AnswerColor(0.99, 0.89, 0.83) && worse.wordColor == AnswerColor(0.71, 0.25, 0.05))
        #expect(HelpiiAnswer.Number(value: "4", was: "5", better: "lower").move.word == "better")
    }

    @Test func numericParse() {
        #expect(HelpiiAnswer.Number.numeric("$1,200") == 1200)
        #expect(HelpiiAnswer.Number.numeric("1.5k") == 1500)
        #expect(HelpiiAnswer.Number.numeric("2M") == 2_000_000)
        #expect(HelpiiAnswer.Number.numeric("-3%") == -3)
        #expect(HelpiiAnswer.Number.numeric("none") == nil)
    }

    @Test func progress() {
        #expect(HelpiiAnswer.Number(value: "3", of: "4").progressFraction == 0.75)
        #expect(HelpiiAnswer.Number(value: "9", of: "4").progressFraction == 1)
        #expect(HelpiiAnswer.Number(value: "-1", of: "4").progressFraction == 0)
        #expect(HelpiiAnswer.Number(value: "1", of: "0").progressFraction == nil)
        #expect(HelpiiAnswer.Number(value: "3", of: "4").progressCaption == "of 4")
    }

    let posix = Locale(identifier: "en_US_POSIX")

    func date(_ day: Int, _ hour: Int) -> Date {
        utcCalendar().date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
    }

    @Test func whenText() {
        let now = date(15, 12)
        let text = { HelpiiAnswer.whenText($0, now: now, calendar: utcCalendar(), locale: posix) }
        #expect(text(date(15, 9)).hasPrefix("at "))
        #expect(text(date(16, 9)).hasPrefix("tomorrow "))
        #expect(text(date(14, 9)).hasPrefix("yesterday "))
        #expect(text(date(18, 9)).hasPrefix("Sunday "))
        #expect(text(date(25, 9)) == "Oct 25")
        #expect(text(date(1, 9)) == "Oct 1")
    }

    @Test func whenLineOnlyForQuietOrChanges() {
        let now = date(15, 12)
        let plain = HelpiiAnswer(line: "x").whenLine(checkedAt: now, nextCheckAt: nil, now: now, calendar: utcCalendar(), locale: posix)
        #expect(plain == "")
        let quiet = HelpiiAnswer(line: "x", quiet: true)
        let both = quiet.whenLine(checkedAt: date(15, 9), nextCheckAt: date(16, 9), now: now, calendar: utcCalendar(), locale: posix)
        #expect(both.hasPrefix("Checked at ") && both.contains(" · next check tomorrow "))
        let lone = quiet.whenLine(checkedAt: nil, nextCheckAt: date(16, 9), now: now, calendar: utcCalendar(), locale: posix)
        #expect(lone.hasPrefix("Next check tomorrow "))
        let past = quiet.whenLine(checkedAt: nil, nextCheckAt: date(14, 9), now: now, calendar: utcCalendar(), locale: posix)
        #expect(past == "")
    }

    @Test func choiceFollowUpExactText() {
        #expect(HelpiiAnswer.choiceFollowUp(answer: "Yes") == "To answer your question, the user picked \"Yes\" on the job's card.")
        #expect(HelpiiAnswer.choiceFollowUp(answer: "Yes", file: "/a.png") == "To answer your question, the user picked \"Yes\" on the job's card. The file they picked: /a.png")
    }
}

@Suite("show_result")
struct ShowResultTests {
    @Test func outcomes() {
        var tally = ShowResultTally()
        let missing = tally.handle(argumentsJSON: #"{"outcome":"x"}"#) { _ in true }
        #expect(missing.status == "error" && missing.message == "Pass the job's codexThreadId to show_result.")
        #expect(tally.cardErrorsThisTurn == 0)

        let noLine = tally.handle(argumentsJSON: #"{"codexThreadId":"t"}"#) { _ in true }
        #expect(noLine.message == "This card is missing its outcome line.")
        #expect(tally.cardErrorsThisTurn == 1)

        let notBack = tally.handle(argumentsJSON: #"{"codexThreadId":"t","outcome":"x"}"#) { _ in false }
        #expect(notBack.message == "No job with that codexThreadId has just returned.")
        #expect(tally.cardErrorsThisTurn == 2)

        let shown = tally.handle(argumentsJSON: #"{"codexThreadId":"t","outcome":"x","list":["a","b"],"numbers":[{"value":"1"}]}"#) { $0 == "t" }
        #expect(shown.status == "shown" && shown.json == #"{"status":"shown"}"#)
        #expect(shown.answer?.line == "x")
        #expect(tally.cardsShownThisTurn == ["t"] && tally.cardBlocksShownThisTurn == 2)
    }
}

@Suite("Final reply parser")
struct FinalReplyParserTests {
    @Test func extractsAllNineBlocksAndLeavesBody() {
        let reply = """
        Here is the result.

        <SUMMARY>One sentence.</SUMMARY>
        <DONE_TITLE>"Report Ready".</DONE_TITLE>
        <NEXT_ACTIONS>
        - Send it to Sam.
        * "Make a chart"
        • Shorten it
        </NEXT_ACTIONS>
        <ARTIFACTS>
        - /tmp/a.pdf
        `https://b.com`
        </ARTIFACTS>
        <ROUTINE>{"action":"create"}</ROUTINE>
        <COMPUTER_USE_REQUEST>Click Send</COMPUTER_USE_REQUEST>
        <WAIT_FOR>{"step":"Log in","page":"https://a","done_when_url_contains":"dashboard"}</WAIT_FOR>
        <LEARNED>
        - Topic: what worked
        </LEARNED>
        <ANSWER>{"outcome":"Line"}</ANSWER>
        """
        let parsed = FinalReplyParser.parse(reply, now: referenceDate)
        #expect(parsed.body == "Here is the result.")
        #expect(parsed.summary == "One sentence.")
        #expect(parsed.doneTitle == "Report Ready")
        #expect(parsed.nextActions == ["Send it to Sam", "Make a chart", "Shorten it"])
        #expect(parsed.artifacts == ["/tmp/a.pdf", "https://b.com"])
        #expect(parsed.routineJSON == #"{"action":"create"}"#)
        #expect(parsed.computerUseRequest == "Click Send")
        #expect(parsed.userStep == HelpiiJobUserStep(step: "Log in", page: "https://a", doneWhenURLContains: "dashboard", askedAt: referenceDate))
        #expect(parsed.learned == ["Topic: what worked"])
        #expect(parsed.answer?.line == "Line")
    }

    @Test func tagSpacingAndCaseAreNormalized() {
        let parsed = FinalReplyParser.parse("Body < summary >Hi</ SUMMARY > and < / done_title>", now: referenceDate)
        #expect(parsed.summary == "Hi")
        #expect(parsed.body.hasPrefix("Body"))
    }

    @Test func unclosedSummaryIsClosedAtTheEnd() {
        let parsed = FinalReplyParser.parse("Body\n<SUMMARY>Cut off", now: referenceDate)
        #expect(parsed.summary == "Cut off")
        #expect(parsed.body == "Body")
    }

    @Test func unclosedOtherTagStaysVisible() {
        let parsed = FinalReplyParser.parse("Body <ARTIFACTS>/a", now: referenceDate)
        #expect(parsed.artifacts.isEmpty)
        #expect(parsed.body == "Body <ARTIFACTS>/a")
    }

    @Test func caps() {
        let parsed = FinalReplyParser.parse("""
        <SUMMARY>\(String(repeating: "s", count: 400))</SUMMARY>
        <DONE_TITLE>\(String(repeating: "t", count: 70))</DONE_TITLE>
        <NEXT_ACTIONS>a\nb\nc\nd\ne</NEXT_ACTIONS>
        <ARTIFACTS>\((1...10).map { "/\($0)" }.joined(separator: "\n"))</ARTIFACTS>
        <COMPUTER_USE_REQUEST>\(String(repeating: "c", count: 500))</COMPUTER_USE_REQUEST>
        <LEARNED>1\n2\n3\n4</LEARNED>
        """, now: referenceDate)
        #expect(parsed.summary?.count == 320)
        #expect(parsed.doneTitle?.count == 60)
        #expect(parsed.nextActions.count == 4)
        #expect(parsed.artifacts.count == 8)
        #expect(parsed.computerUseRequest?.count == 400)
        #expect(parsed.learned.count == 3)
    }

    @Test func answerLineIsSummaryFallbackAndExplicitSummaryWins() {
        #expect(FinalReplyParser.parse(#"<ANSWER>{"outcome":"From answer"}</ANSWER>"#, now: referenceDate).summary == "From answer")
        #expect(FinalReplyParser.parse(#"<SUMMARY>Mine</SUMMARY><ANSWER>{"outcome":"From answer"}</ANSWER>"#, now: referenceDate).summary == "Mine")
    }

    @Test func noTagsMeansBodyOnly() {
        let parsed = FinalReplyParser.parse("  Plain reply with 2 < 3  ", now: referenceDate)
        #expect(parsed == FinalReply(body: "Plain reply with 2 < 3"))
    }

    @Test func visibleBodyRemovesEveryBlock() {
        #expect(FinalReplyParser.visibleBody(of: "A<SUMMARY>x</SUMMARY>B<summary>y</summary>C<LEARNED>z</LEARNED>") == "ABC")
    }

    @Test func workReplyPartsKeepOnlyPathsAndLinks() {
        let parts = WorkReplyParts(reply: "Body<DONE_TITLE>Title</DONE_TITLE><ARTIFACTS>relative.txt\n/abs.txt\nhttps://a</ARTIFACTS>")
        #expect(parts.title == "Title")
        #expect(parts.artifacts == ["/abs.txt", "https://a"])
        #expect(parts.body == "Body")
    }
}
