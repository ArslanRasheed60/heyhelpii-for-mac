import Foundation
import Testing
@testable import InkNotesKit

@Suite("Value parsers")
struct InkValueTests {
    @Test func numberFields() throws {
        let number = try #require(InkNumber("$1,402.50"))
        #expect(number.value == 1402.5)
        #expect(number.prefix == "$")
        #expect(number.suffix == "")
        #expect(number.decimals == 2)
        #expect(number.usesGrouping)
        #expect(number.showsPlus == false)
    }

    @Test func numberSignsAndPlus() throws {
        #expect(try #require(InkNumber("+12%")).showsPlus)
        #expect(try #require(InkNumber("+12%")).suffix == "%")
        #expect(try #require(InkNumber("-3")).value == -3)
        #expect(try #require(InkNumber("$-3")).value == -3)
    }

    @Test func unicodeMinusAndEnDashNormalize() throws {
        #expect(try #require(InkNumber("\u{2212}4")).value == -4)
        #expect(try #require(InkNumber("\u{2013}4")).value == -4)
    }

    @Test(arguments: [("2k", 2000.0, 1e3), ("3m", 3e6, 1e6), ("4b", 4e9, 1e9), ("5bn", 5e9, 1e9)])
    func numberScales(text: String, value: Double, scale: Double) throws {
        let number = try #require(InkNumber(text))
        #expect(number.value == value)
        #expect(number.scale == scale)
    }

    @Test func numberLeadingDot() throws {
        #expect(try #require(InkNumber(".5")).value == 0.5)
    }

    @Test func numberRejectsLongInputAndWords() {
        #expect(InkNumber(String(repeating: "1", count: 41)) == nil)
        #expect(InkNumber(String(repeating: "1", count: 40)) != nil)
        #expect(InkNumber("no digits") == nil)
        #expect(InkNumber("") == nil)
    }

    @Test func numberFormatsWithGroupingAndFixedFraction() throws {
        let number = try #require(InkNumber("$1,402.50"))
        #expect(number.formatted() == "$1,402.50")
        #expect(number.formatted(9999) == "$9,999.00")
    }

    @Test func numberFormatKeepsScaleSuffix() throws {
        let number = try #require(InkNumber("1.2k"))
        #expect(number.formatted() == "1.2k")
    }

    @Test func changeEasingIsCubicOut() {
        #expect(InkNumber.changeEasing(0) == 0)
        #expect(InkNumber.changeEasing(1) == 1)
        #expect(abs(InkNumber.changeEasing(0.5) - 0.875) < 1e-9)
        #expect(InkNumber.changeEasing(-1) == 0)
        #expect(InkNumber.changeEasing(2) == 1)
    }

    @Test func seriesSplitsOnAllSeparatorsAndStripsBrackets() {
        #expect(InkSeries("[96, 104 | 118; 133 142]").values == [96, 104, 118, 133, 142])
        #expect(InkSeries("($29, $29, $35)").values == [29, 29, 35])
    }

    @Test func seriesChange() {
        #expect(InkSeries.change(from: [1, 2, 3], to: [1, 2, 3, 4]) == .init(added: 1, slid: 0))
        #expect(InkSeries.change(from: [1, 2, 3], to: [2, 3, 4]) == .init(added: 1, slid: 1))
        #expect(InkSeries.change(from: [1, 2, 3], to: [1, 2, 3]) == .init(added: 0, slid: 0))
        #expect(InkSeries.change(from: [], to: [1, 2]) == .init(added: 2, slid: 0))
    }

    @Test(arguments: ["ok", "okay", "good", "green", "up", "fine", "healthy", "on", "live", "clear", "pass", "passing", "done", "yes", "ready", "paid", "on track", "ontrack", "won", "great", "steady", "normal"])
    func statusOK(word: String) {
        #expect(InkStatusState(word: word) == .ok)
        #expect(InkStatusState(word: word.uppercased()) == .ok)
    }

    @Test(arguments: ["watch", "warn", "warning", "amber", "yellow", "orange", "slow", "pending", "risk", "at risk", "caution", "degraded", "soon", "waiting", "needs", "needs you", "close", "behind", "check", "maybe"])
    func statusWatch(word: String) {
        #expect(InkStatusState(word: word) == .watch)
    }

    @Test(arguments: ["bad", "red", "fail", "failing", "failed", "error", "overdue", "broken", "blocked", "critical", "alert", "down", "no", "lost", "missed", "stopped", "off track", "urgent"])
    func statusBad(word: String) {
        #expect(InkStatusState(word: word) == .bad)
    }

    @Test func statusOffIsEverythingElse() {
        #expect(InkStatusState(word: "") == .off)
        #expect(InkStatusState(word: "whatever") == .off)
    }

    @Test func statusDisplayWords() {
        #expect(InkStatusState.bad.displayWord == "DOWN")
        #expect(InkStatusState.watch.displayWord == "WATCH")
    }

    @Test(arguments: [("3/5", 0.6), ("62%", 0.62), ("0.62", 0.62), ("62", 0.62), ("11/22", 0.5), ("120%", 1.0)])
    func progressForms(value: String, fraction: Double) throws {
        let progress = InkProgress(value: value)
        #expect(abs(try #require(progress.fraction) - fraction) < 1e-9)
    }

    @Test func progressWithTotal() throws {
        let block = InkDocument.Block(kind: .progress, attributes: ["done": "3", "target": "4"])
        #expect(try #require(InkProgress(block: block).fraction) == 0.75)
    }

    @Test func progressNoNumberHasNoFraction() {
        #expect(InkProgress(value: "soon").fraction == nil)
        #expect(InkProgress(value: "soon").display == "soon")
    }

    @Test func progressKeyOrder() {
        let block = InkDocument.Block(kind: .progress, attributes: ["progress": "0.5", "percent": "90%"])
        #expect(InkProgress(block: block).fraction == 0.5)
    }

    @Test(arguments: ["done", "yes", "y", "x", "✓", "1", "hit", "did"])
    func streakDoneWords(word: String) {
        #expect(InkStreakDay(word: word) == .done)
    }

    @Test(arguments: ["missed", "miss", "no", "n", "0"])
    func streakMissedWords(word: String) {
        #expect(InkStreakDay(word: word) == .missed)
    }

    @Test(arguments: ["skip", "skipped", "rest", "off", "-"])
    func streakSkippedWords(word: String) {
        #expect(InkStreakDay(word: word) == .skipped)
    }

    @Test(arguments: ["today", "now", "?"])
    func streakTodayWords(word: String) {
        #expect(InkStreakDay(word: word) == .today)
    }

    @Test(arguments: ["upcoming", "later", "_"])
    func streakUpcomingWords(word: String) {
        #expect(InkStreakDay(word: word) == .upcoming)
    }

    @Test func streakCharacters() {
        let done: [Character] = ["x", "X", "✓", "✔", "1", "y", "Y", "●", "#", "*", "■", "█", "+", "v", "V", "☑"]
        #expect(done.allSatisfy { InkStreakDay(character: $0) == .done })
        let missed: [Character] = [".", "0", "n", "N", "✗", "×", "o", "O"]
        #expect(missed.allSatisfy { InkStreakDay(character: $0) == .missed })
        let skipped: [Character] = ["-", "r", "R", "/"]
        #expect(skipped.allSatisfy { InkStreakDay(character: $0) == .skipped })
        #expect(InkStreakDay(character: "?") == .today)
        #expect(InkStreakDay(character: "T") == .today)
        #expect(InkStreakDay(character: "_") == .upcoming)
    }

    @Test func streakParsesCharacterStringAndWords() {
        #expect(InkStreakDay.parse("xx.-?") == [.done, .done, .missed, .skipped, .today])
        #expect(InkStreakDay.parse("done, missed, today") == [.done, .missed, .today])
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func dateFormatCountIsThirtyTwo() {
        #expect(InkDates.formats.count == 32)
    }

    @Test(arguments: [
        "2026-10-21 09:00", "2026-10-21T09:00", "2026-10-21T09:00:00", "2026-10-21 09:00:00", "2026-10-21 9:00 AM",
        "Oct 21, 2026 9:00 AM", "Oct 21, 2026 09:00", "Oct 21 2026 9:00 AM", "October 21, 2026 9:00 AM", "2026-10-21 9 AM", "Oct 21, 2026 9 AM",
    ])
    func datesWithYearAndTime(text: String) {
        let parsed = InkDates.parse(text, now: date(2026, 1, 1), calendar: calendar)
        #expect(parsed == date(2026, 10, 21, 9, 0))
    }

    @Test(arguments: ["2026-10-21", "Oct 21, 2026", "Oct 21 2026", "October 21, 2026", "21 Oct 2026", "21 October 2026"])
    func datesWithYearOnly(text: String) {
        #expect(InkDates.parse(text, now: date(2026, 1, 1), calendar: calendar) == date(2026, 10, 21))
    }

    @Test func dateWithoutYearTakesCurrentYear() {
        #expect(InkDates.parse("Oct 21", now: date(2026, 10, 1), calendar: calendar) == date(2026, 10, 21))
    }

    @Test func dateWithoutYearMovesForwardWhenOverSixtyDaysPast() {
        #expect(InkDates.parse("Jan 5", now: date(2026, 10, 1), calendar: calendar) == date(2027, 1, 5))
    }

    @Test func dateWithoutYearStaysWhenUnderSixtyDaysPast() {
        #expect(InkDates.parse("Sep 20", now: date(2026, 10, 1), calendar: calendar) == date(2026, 9, 20))
    }

    @Test func meridiemNormalizes() {
        #expect(InkDates.parse("Oct 21, 2026 9pm", now: date(2026, 1, 1), calendar: calendar) == date(2026, 10, 21, 21, 0))
        #expect(InkDates.parse("Oct 21 9:30 p.m", now: date(2026, 10, 1), calendar: calendar) == date(2026, 10, 21, 21, 30))
    }

    @Test func weekdayWordsAreIgnored() {
        #expect(InkDates.parse("Tues Oct 21, 2026", now: date(2026, 1, 1), calendar: calendar) == date(2026, 10, 21))
        #expect(InkDates.parse("thurs Oct 21, 2026", now: date(2026, 1, 1), calendar: calendar) == date(2026, 10, 21))
    }

    @Test func garbageDateIsNil() {
        #expect(InkDates.parse("soonish", now: date(2026, 1, 1), calendar: calendar) == nil)
        #expect(InkDates.parse("", now: date(2026, 1, 1), calendar: calendar) == nil)
    }

    @Test func remainingMinutesHoursDays() {
        let now = date(2026, 10, 1, 12)
        #expect(InkRemaining(to: now.addingTimeInterval(600), now: now, calendar: calendar).big == "10")
        let hours = InkRemaining(to: now.addingTimeInterval(7200), now: now, calendar: calendar)
        #expect(hours.big == "2")
        #expect(hours.unit == "hours")
        let days = InkRemaining(to: date(2026, 10, 4, 1), now: now, calendar: calendar)
        #expect(days.big == "3")
        #expect(days.unit == "days")
    }

    @Test func remainingPastWords() {
        let now = date(2026, 10, 10, 12)
        #expect(InkRemaining(to: now.addingTimeInterval(-600), now: now, calendar: calendar).unit == "min ago")
        #expect(InkRemaining(to: now.addingTimeInterval(-3700), now: now, calendar: calendar).unit == "hour ago")
        #expect(InkRemaining(to: now.addingTimeInterval(-7300), now: now, calendar: calendar).unit == "hours ago")
        #expect(InkRemaining(to: date(2026, 10, 9), now: now, calendar: calendar).unit == "day ago")
        let past = InkRemaining(to: date(2026, 10, 7), now: now, calendar: calendar)
        #expect(past.unit == "days ago")
        #expect(past.isPast)
    }

    @Test func pipelineFromItemsOrAttributes() {
        let fromItems = InkPipeline(block: InkDocument.Block(kind: .pipeline, items: [.init(text: "Found", detail: "23")]))
        #expect(fromItems.stages.map(\.name) == ["Found"])
        #expect(fromItems.stages.map(\.value) == ["23"])
        let fromSteps = InkPipeline(block: InkDocument.Block(kind: .pipeline, attributes: ["steps": "a > b | c; d, e"]))
        #expect(fromSteps.stages.map(\.name) == ["a", "b", "c", "d", "e"])
    }

    @Test func runLineFields() {
        let line = InkRunLine(block: InkDocument.Block(kind: .run, attributes: ["n": "6", "at": "Sun 8:01", "next": "Mon 8:00", "note": "140 checked", "extra": "x"]))
        #expect(line.number == 6)
        #expect(line.at == "Sun 8:01")
        #expect(line.next == "Mon 8:00")
        #expect(line.note == "140 checked")
        #expect(line.extras == ["extra": "x"])
        #expect(InkRunLine(block: InkDocument.Block(kind: .run, attributes: ["edition": "12", "date": "x"])).number == 12)
    }

    @Test func runDisplayDate() {
        #expect(InkRunLine.displayDate(date(2026, 10, 11), calendar: calendar) == "Sun Oct 11")
    }

    @Test func dayLabel() {
        let label = InkDayLabel(label: "Saturday May 13 in Lisbon")
        #expect(label.weekday == "SAT")
        #expect(label.month == "May")
        #expect(label.day == "13")
        #expect(label.caption == "in Lisbon")
    }
}

@Suite("Lint")
struct InkLintTests {
    private func problems(_ text: String) -> [String] {
        InkLint.problems(in: InkParser.parse(text))
    }

    private func hasProblem(_ text: String, containing fragment: String) -> Bool {
        problems(text).contains { $0.contains(fragment) }
    }

    @Test func cleanNoteHasNoProblems() {
        #expect(problems("# Two words\n> Short line. {big=\"$599\"}\n- one\n- two\n").isEmpty)
        #expect(InkLint.fileContents(for: InkParser.parse("# Title\nwords\n")) == nil)
    }

    @Test func missingTitle() {
        #expect(hasProblem("words\n", containing: "# title"))
    }

    @Test func tooManyPages() {
        #expect(!hasProblem("# T\n## 1\nx\n## 2\nx\n## 3\nx\n## 4\nx\n", containing: "pages"))
        #expect(hasProblem("# T\n## 1\nx\n## 2\nx\n## 3\nx\n## 4\nx\n## 5\nx\n", containing: "merge or cut the thinnest"))
    }

    @Test func nowOnMoreThanOneStep() {
        #expect(!hasProblem("# T\n- [ ] a {now}\n- [ ] b\n", containing: "{now}"))
        #expect(hasProblem("# T\n- [ ] a {now}\n- [ ] b {now}\n", containing: "keep it on one step"))
    }

    @Test(arguments: ["::", "](", "**", "`", "{", "}", "<"])
    func rawTokensReported(token: String) {
        let document = InkDocument(title: "T", pages: [.init(name: "A", blocks: [.init(kind: .paragraph, text: "shows \(token) here")])])
        #expect(InkLint.problems(in: document).contains { $0.contains("as raw text") })
    }

    @Test func paragraphLength() {
        let at = String(repeating: "a", count: 260)
        let over = String(repeating: "a", count: 261)
        #expect(!hasProblem("# T\n\(at)\n", containing: "two short sentences"))
        #expect(hasProblem("# T\n\(over)\n", containing: "two short sentences"))
    }

    @Test func bigLength() {
        #expect(!hasProblem("# T\n> a {big=\"123456789012\"}\n", containing: "short number"))
        #expect(hasProblem("# T\n> a {big=\"1234567890123\"}\n", containing: "use a short number or name"))
    }

    @Test func listLength() {
        let six = (1...6).map { "- i\($0)" }.joined(separator: "\n")
        let seven = (1...7).map { "- i\($0)" }.joined(separator: "\n")
        #expect(!hasProblem("# T\n\(six)\n", containing: "keep the five"))
        #expect(hasProblem("# T\n\(seven)\n", containing: "keep the five that matter"))
    }

    @Test func tableColumns() {
        #expect(!hasProblem("# T\n| a | b | c | d |\n|---|---|---|---|\n", containing: "four at most"))
        #expect(hasProblem("# T\n| a | b | c | d | e |\n|---|---|---|---|---|\n", containing: "four at most"))
    }

    @Test func ticketNeedsFromOrTo() {
        #expect(hasProblem("# T\n::ticket[x]\n", containing: "isn't a ticket"))
        #expect(!hasProblem("# T\n::ticket[x]{to=\"Lisbon (LIS)\"}\n", containing: "isn't a ticket"))
    }

    @Test func photoNeedsQueryOrPath() {
        #expect(hasProblem("# T\n::photo[x]\n", containing: "needs query= or path="))
        #expect(!hasProblem("# T\n::photo[x]{query=\"y\"}\n", containing: "query="))
    }

    @Test func unknownDirectiveListsKnownObjects() {
        let problem = problems("# T\n::wibble[x]\n").first { $0.contains("wibble") }
        #expect(problem?.contains("sticky") == true)
    }

    @Test func fileHeaderAndName() {
        let contents = InkLint.fileContents(for: InkParser.parse("words\n"))
        #expect(contents?.hasPrefix("Lines that will render badly on the page (fix them the next time you save note.md):\n") == true)
        #expect(InkLint.fileName == "note.problems")
    }
}

@Suite("Sketch grammar")
struct InkSketchTests {
    private func shape(_ line: String) -> InkSketchModel.Shape? {
        InkSketchModel.parse(line: line)
    }

    @Test func heightDefaultsAndClamps() {
        #expect(InkSketchModel(block: .init(kind: .drawing)).height == 160)
        #expect(InkSketchModel(block: .init(kind: .drawing, attributes: ["h": "10"])).height == 50)
        #expect(InkSketchModel(block: .init(kind: .drawing, attributes: ["h": "900"])).height == 320)
        #expect(InkSketchModel(block: .init(kind: .drawing, attributes: ["h": "150"])).height == 150)
    }

    @Test(arguments: ["box", "rect", "rectangle"])
    func boxAliases(name: String) {
        #expect(shape("\(name) 1 2 3 4")?.geometry == .box(x: 1, y: 2, width: 3, height: 4))
    }

    @Test(arguments: ["circle", "oval", "ring"])
    func circleAliases(name: String) {
        #expect(shape("\(name) 1 2 3")?.geometry == .circle(x: 1, y: 2, radius: 3))
    }

    @Test func lineAndArrow() {
        let from = InkSketchModel.Point(x: 1, y: 2), to = InkSketchModel.Point(x: 3, y: 4)
        #expect(shape("line 1 2 3 4")?.geometry == .line(from: from, to: to))
        #expect(shape("arrow 1 2 3 4")?.geometry == .arrow(from: from, to: to))
    }

    @Test(arguments: ["path", "poly", "polyline", "curve"])
    func pathAliases(name: String) {
        #expect(shape("\(name) 1,2 3,4")?.geometry == .path([.init(x: 1, y: 2), .init(x: 3, y: 4)]))
    }

    @Test(arguments: ["text", "label", "write"])
    func textAliases(name: String) {
        let parsed = shape("\(name) 1 2 \"Hello there\"")
        #expect(parsed?.geometry == .text(x: 1, y: 2))
        #expect(parsed?.label == "Hello there")
    }

    @Test func iconDefaultsAndClamps() {
        #expect(shape("icon 1 2 star.fill")?.geometry == .icon(x: 1, y: 2, name: "star.fill", size: 24))
        #expect(shape("symbol 1 2 star 5")?.geometry == .icon(x: 1, y: 2, name: "star", size: 10))
        #expect(shape("icon 1 2 star 100")?.geometry == .icon(x: 1, y: 2, name: "star", size: 64))
    }

    @Test(arguments: ["dot", "point"])
    func dots(name: String) {
        #expect(shape("\(name) 1 2")?.geometry == .dot(x: 1, y: 2))
    }

    @Test(arguments: ["num", "number", "badge"])
    func badges(name: String) {
        let parsed = shape("\(name) 1 2 \"3\"")
        #expect(parsed?.geometry == .badge(x: 1, y: 2))
        #expect(parsed?.label == "3")
    }

    @Test(arguments: ["fill", "filled", "fillin"])
    func fillFlags(flag: String) {
        #expect(shape("box 1 2 3 4 \(flag)")?.isFilled == true)
    }

    @Test(arguments: ["dashed", "dash", "dotted"])
    func dashFlags(flag: String) {
        #expect(shape("box 1 2 3 4 \(flag)")?.isDashed == true)
    }

    @Test(arguments: ["curve", "curved", "bend", "bent"])
    func curveFlags(flag: String) {
        #expect(shape("arrow 1 2 3 4 \(flag)")?.isCurved == true)
    }

    @Test(arguments: ["big", "large", "bold"])
    func bigFlags(flag: String) {
        #expect(shape("text 1 2 \"x\" \(flag)")?.size == .big)
    }

    @Test(arguments: ["small", "tiny"])
    func smallFlags(flag: String) {
        #expect(shape("text 1 2 \"x\" \(flag)")?.size == .small)
    }

    @Test func optionsInAnyOrderAfterNumbers() {
        let parsed = shape("box 10 50 100 50 \"Your turn\" blue fill")
        #expect(parsed?.label == "Your turn")
        #expect(parsed?.color == .blue)
        #expect(parsed?.isFilled == true)
        let other = shape("box 10 50 100 50 fill blue \"Your turn\"")
        #expect(other?.label == "Your turn")
        #expect(other?.color == .blue)
    }

    @Test func colorTable() {
        #expect(InkSketchModel.Color.blue.hex == 0x2F6FD6)
        #expect(InkSketchModel.Color.red.hex == 0xD84A44)
        #expect(InkSketchModel.Color.green.hex == 0x2E9A5E)
        #expect(InkSketchModel.Color.orange.hex == 0xE2782C)
        #expect(InkSketchModel.Color.purple.hex == 0x7E57C8)
        #expect(InkSketchModel.Color.pink.hex == 0xD9508F)
        #expect(InkSketchModel.Color.yellow.hex == 0xC99A06)
        #expect(InkSketchModel.Color.gray.hex == 0x80848C)
        #expect(InkSketchModel.Color.ink.hex == nil)
        #expect(shape("dot 1 2 grey")?.color == .gray)
        #expect(shape("dot 1 2 black")?.color == .ink)
    }

    @Test func unknownShapeAndMissingNumbersAreNil() {
        #expect(shape("hexagon 1 2 3") == nil)
        #expect(shape("box 1 2") == nil)
        #expect(shape("") == nil)
    }

    @Test func randomIsSeededAndRanged() {
        var first = InkSketchRandom(seed: 42)
        var second = InkSketchRandom(seed: 42)
        let a = (0..<20).map { _ in first.next() }
        let b = (0..<20).map { _ in second.next() }
        #expect(a == b)
        #expect(a.allSatisfy { (0..<1).contains($0) })
    }
}
