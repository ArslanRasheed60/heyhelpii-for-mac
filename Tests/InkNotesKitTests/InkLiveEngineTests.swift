import Foundation
import Testing
@testable import InkNotesKit

private func input(_ text: String, at: Double, isEdit: Bool = false, isPartial: Bool = false, startsNewEdit: Bool? = nil) -> InkLiveNote.Input {
    InkLiveNote.Input(at: at, document: InkParser.parse(text, isPartial: isPartial), isEdit: isEdit, isPartial: isPartial, startsNewEdit: startsNewEdit)
}

private func close(_ a: Double, _ b: Double, tolerance: Double = 1e-6) -> Bool {
    abs(a - b) <= tolerance
}

@Suite("Pen timing")
struct InkPenTimingTests {
    @Test func characterWeights() {
        #expect(InkPenTiming.weight(" ") == 0.8)
        #expect(InkPenTiming.weight("a") == 1)
        #expect(InkPenTiming.weight(InkInlineMarker.boldOpen) == 0)
        #expect(InkPenTiming.weight(InkInlineMarker.linkClose) == 0)
    }

    @Test(arguments: [",", ";", ":"])
    func clausePause(mark: Character) {
        #expect(InkPenTiming.pause(after: mark, next: " ", previous: "a") == 3.5)
    }

    @Test(arguments: [".", "!", "?", "…"])
    func sentencePause(mark: Character) {
        #expect(InkPenTiming.pause(after: mark, next: " ", previous: "a") == 6)
    }

    @Test func dotBetweenDigitsAndRepeatedDotsDoNotPause() {
        #expect(InkPenTiming.pause(after: ".", next: "5", previous: "3") == 0)
        #expect(InkPenTiming.pause(after: ".", next: ".", previous: "a") == 0)
        #expect(InkPenTiming.pause(after: ".", next: "a", previous: ".") == 0)
    }

    @Test func dashAndNewlinePauses() {
        #expect(InkPenTiming.pause(after: "—", next: nil, previous: nil) == 2.5)
        #expect(InkPenTiming.pause(after: "–", next: nil, previous: nil) == 2.5)
        #expect(InkPenTiming.pause(after: "\n", next: nil, previous: nil) == 4)
    }

    @Test func weightedLengthSumsWeightsAndPauses() {
        // "a, b." = a 1, comma 1 + 3.5, space 0.8, b 1, dot 1 + 6
        #expect(close(InkPenTiming.weightedLength("a, b."), 14.3))
    }

    @Test func blockRates() {
        #expect(close(InkPenTiming.blockRate(.heading), 31.2))
        #expect(close(InkPenTiming.blockRate(.answer), 31.2))
        #expect(close(InkPenTiming.blockRate(.paragraph), 62.4))
        #expect(close(InkPenTiming.blockRate(.quote), 62.4))
        #expect(close(InkPenTiming.blockRate(.code), 115.2))
        #expect(close(InkPenTiming.blockRate(.letter), 115.2))
        #expect(InkPenTiming.blockRate(.sticky) == 48)
        #expect(InkPenTiming.titleRate == 24)
        #expect(InkPenTiming.itemRate == 48)
        #expect(InkPenTiming.cellRate == 80)
        #expect(InkPenTiming.detailRate == 86.4)
    }

    @Test func backlogSpeedIsClampedOneToTwoPointFive() {
        #expect(InkPenTiming.backlogSpeed(backlog: 0, pending: 0) == 1)
        #expect(InkPenTiming.backlogSpeed(backlog: 4, pending: 10) == 1)
        #expect(close(InkPenTiming.backlogSpeed(backlog: 7, pending: 0), 1.5))
        #expect(InkPenTiming.backlogSpeed(backlog: 100, pending: 0) == 2.5)
        #expect(InkPenTiming.backlogSpeed(backlog: 0, pending: 100_000) == 2.5)
    }

    @Test func pendingOverTwelveSecondsCompressesLogarithmically() {
        let speed = InkPenTiming.backlogSpeed(backlog: 0, pending: 20)
        let compressed = 12 + 8 * log(2.0)
        #expect(close(speed, 20 / compressed))
    }

    @Test func spanCompressionOverOnePointFive() {
        #expect(InkPenTiming.spanSpeed(1) == 1)
        #expect(InkPenTiming.spanSpeed(1.5) == 1)
        let compressed = log(2.0) + 1.5
        #expect(close(InkPenTiming.spanSpeed(2.5), 2.5 / compressed))
    }

    @Test func strikeDurationClamps() {
        #expect(InkPenTiming.strikeDuration(characters: 1) == 0.3)
        #expect(close(InkPenTiming.strikeDuration(characters: 45), 0.5))
        #expect(InkPenTiming.strikeDuration(characters: 900) == 0.8)
    }

    @Test func wordStrikeDuration() {
        #expect(close(InkPenTiming.wordStrikeDuration(characters: 3), 0.8 * 0.3))
        #expect(close(InkPenTiming.wordStrikeDuration(characters: 60), 0.3))
    }

    @Test func jaccardOfWordSets() {
        #expect(InkPenTiming.lineSimilarity("a b", "a b") == 1)
        #expect(close(InkPenTiming.lineSimilarity("a b c", "a b d"), 0.5))
        #expect(InkPenTiming.lineSimilarity("", "x") == 0)
        #expect(InkPenTiming.lineSimilarity("Hello World", "hello world") == 1)
        #expect(InkPenTiming.isSameLine("a b c d", "a b c e") == true)
        #expect(InkPenTiming.isSameLine("a b c", "a b d") == false)
    }

    @Test func charactersWrittenFollowWeights() {
        let text = "abcd"
        #expect(InkPenTiming.charactersWritten(text, fraction: 0) == 0)
        #expect(InkPenTiming.charactersWritten(text, fraction: 1) == 4)
        #expect(InkPenTiming.charactersWritten(text, fraction: 0.1) == 1)
        #expect(InkPenTiming.charactersWritten(text, fraction: 0.5) == 3)
    }

    @Test func cumulativeWeightsEndAtTotal() {
        let cumulative = InkPenTiming.cumulativeWeights("ab")
        #expect(cumulative == [0, 1, 2])
    }
}

@Suite("Live engine")
struct InkLiveEngineTests {
    @Test func firstVersionWritesTitleThenPageThenBlocks() throws {
        let note = InkLiveNote.replay([input("# Hi\nwords here\n", at: 100)])
        #expect(note.versionCount == 1)
        let title = try #require(note.title?.segments.first?.written)
        // A new title waits the 0.3 s gap, then writes at 24 weighted characters per second.
        #expect(close(title.lowerBound, 100.3))
        #expect(close(title.upperBound, 100.3 + 2.0 / 24))
        let page = note.pages[0]
        // The default page writes instantly.
        #expect(page.name.segments.first?.written?.lowerBound == page.name.segments.first?.written?.upperBound)
        let block = page.blocks[0]
        #expect(close(block.landsAt, title.upperBound + 0.1))
        let written = try #require(block.words.segments.first?.written)
        // Prose: 0.14 s fade, then 62.4 weighted characters per second.
        #expect(close(written.lowerBound, block.landsAt + 0.14))
        #expect(close(written.upperBound - written.lowerBound, InkPenTiming.weightedLength("words here") / 62.4))
        #expect(close(note.penFreeAt, written.upperBound))
    }

    @Test func secondPageNameWritesAtPenRate() throws {
        let note = InkLiveNote.replay([input("x\n## Second\ny\n", at: 0)])
        let second = try #require(note.pages[1].name.segments.first?.written)
        #expect(close(second.upperBound - second.lowerBound, InkPenTiming.weightedLength("Second") / 24))
    }

    @Test func objectsLandSlowerThanProse() {
        let note = InkLiveNote.replay([input("::sticky[hi]\n", at: 0)])
        let block = note.pages[0].blocks[0]
        // 0.55 s for an object, then the words.
        #expect(close(block.words.segments[0].written!.lowerBound, block.landsAt + 0.55))
    }

    @Test func aTableLandsAsAnObject() throws {
        #expect(InkLiveNote.objectKinds.contains(.table))
    }

    @Test func tableRowsWriteCellByCellAtEighty() throws {
        let note = InkLiveNote.replay([input("| A | B |\n|---|---|\n| one | two |\n", at: 0)])
        let row = note.pages[0].blocks[0].items[0]
        #expect(row.cells.count == 2)
        let cell = try #require(row.cells[0].segments[0].written)
        #expect(close(cell.upperBound - cell.lowerBound, 3.0 / 80))
        // The row's own words are carried without pen time.
        #expect(row.words.segments[0].written == nil)
    }

    @Test func listItemWritesAtFortyEightWithDetailAtEightySixPointFour() throws {
        let note = InkLiveNote.replay([input("- thing\n  why\n", at: 0)])
        let item = note.pages[0].blocks[0].items[0]
        let words = try #require(item.words.segments[0].written)
        #expect(close(words.upperBound - words.lowerBound, 5.0 / 48))
        let detail = try #require(item.detail?.segments[0].written)
        #expect(close(detail.upperBound - detail.lowerBound, 3.0 / 86.4))
    }

    @Test func leadInAppliesOnlyWhenThePenIsIdle() {
        var note = InkLiveNote.replay([input("# T\nhello\n", at: 0)])
        let free = note.penFreeAt
        note.advance(input("# T\nhello\n\nworld\n", at: free + 10, isEdit: true))
        let block = note.pages[0].blocks[1]
        // The new block starts 0.35 s after the version, plus the 0.1 land gap.
        #expect(close(block.landsAt, free + 10 + 0.35 + 0.1))
    }

    @Test func noLeadInWhileThePenIsBusy() {
        var note = InkLiveNote.replay([input("# T\nhello there\n", at: 0)])
        let free = note.penFreeAt
        note.advance(input("# T\nhello there\n\nworld\n", at: 0.01, isEdit: true))
        let block = note.pages[0].blocks[1]
        #expect(close(block.landsAt, free + 0.1))
    }

    @Test func laterVersionsQueueOnPenFreeAt() {
        var note = InkLiveNote.replay([input("# T\none\n", at: 0)])
        let free = note.penFreeAt
        note.advance(input("# T\none\n\ntwo\n", at: 0.01, isEdit: true))
        #expect(note.pages[0].blocks[1].landsAt >= free)
    }

    @Test func aChangedWordStrikesAndTheNewOneWrites() throws {
        var note = InkLiveNote.replay([input("# T\nthe quick fox\n", at: 0)])
        note.advance(input("# T\nthe slow fox\n", at: 100, isEdit: true))
        let words = note.pages[0].blocks[0].words
        #expect(words.text == "the slow fox")
        let struck = try #require(words.segments.first { $0.struck != nil })
        #expect(struck.text.contains("quick"))
        #expect(struck.struckInEdit == 1)
        let fresh = try #require(words.segments.first { $0.text.contains("slow") })
        #expect(fresh.edit == 1)
        let freshWindow = try #require(fresh.written)
        let struckWindow = try #require(struck.struck)
        #expect(freshWindow.lowerBound >= struckWindow.upperBound - 1e-9)
    }

    @Test func wordStrikeTimeUsesTheEditFormula() throws {
        var note = InkLiveNote.replay([input("# T\nthe quick fox\n", at: 0)])
        note.advance(input("# T\nthe fox\n", at: 100, isEdit: true))
        let struck = try #require(note.pages[0].blocks[0].words.segments.first { $0.struck != nil }?.struck)
        // "quick " is 6 characters: min(1, 6/6 + 0.3) * 0.3 = 0.3
        #expect(close(struck.upperBound - struck.lowerBound, 0.3))
    }

    @Test func aRewrittenLineStrikesWholeThenWritesAgain() {
        var note = InkLiveNote.replay([input("# T\none two three four five six\n", at: 0)])
        note.advance(input("# T\nseven eight nine ten eleven twelve\n", at: 100, isEdit: true))
        let segments = note.pages[0].blocks[0].words.segments
        #expect(segments.count == 2)
        #expect(segments[0].struck != nil)
        #expect(segments[0].text.hasPrefix("one two"))
        #expect(segments[1].text == "seven eight nine ten eleven twelve")
    }

    @Test func wholeLineStrikeTimeClamps() throws {
        var note = InkLiveNote.replay([input("# T\none two three four five six\n", at: 0)])
        note.advance(input("# T\nseven eight nine ten eleven twelve\n", at: 100, isEdit: true))
        let segments = note.pages[0].blocks[0].words.segments
        let struck = try #require(segments[0].struck)
        let chars = "one two three four five six".count
        #expect(close(struck.upperBound - struck.lowerBound, min(0.8, max(0.3, Double(chars) / 90))))
    }

    @Test func shortLineEditsDiffInPlaceEvenWhenMostlyDifferent() {
        var note = InkLiveNote.replay([input("# T\na b c\n", at: 0)])
        note.advance(input("# T\nx y z\n", at: 100, isEdit: true))
        let words = note.pages[0].blocks[0].words
        #expect(words.text == "x y z")
        // Under five words the line never counts as rewritten, so words strike one at a time.
        #expect(words.segments.filter { $0.struck != nil }.count >= 1)
    }

    @Test func nonEditChangeVanishesInsteadOfStriking() throws {
        var note = InkLiveNote.replay([input("# T\nthe quick fox\n", at: 0)])
        note.advance(input("# T\nthe slow fox\n", at: 100, isEdit: false))
        let words = note.pages[0].blocks[0].words
        #expect(words.segments.allSatisfy { $0.struck == nil })
        #expect(words.segments.contains { $0.vanishesAt != nil })
        #expect(words.text == "the slow fox")
    }

    @Test func partialVersionNeverTakesBackCommittedWords() {
        var note = InkLiveNote.replay([input("# T\nthe quick fox\n", at: 0)])
        let before = note.pages[0].blocks[0].words
        note.advance(input("# T\nthe slow fox\n", at: 100, isEdit: true, isPartial: true))
        // A streamed patch with a removal of saved words leaves them; the settled save settles it.
        #expect(note.pages[0].blocks[0].words.text == before.text)
    }

    @Test func partialVersionAddsPreviewWordsThatASavedVersionCommits() throws {
        var note = InkLiveNote.replay([input("# T\nthe quick fox\n", at: 0)])
        note.advance(input("# T\nthe quick fox jumps \n", at: 100, isEdit: true, isPartial: true))
        let preview = try #require(note.pages[0].blocks[0].words.segments.first { $0.isPreview })
        #expect(preview.text.contains("jumps"))
        #expect(note.pages[0].blocks[0].isPreview == false)
        // A settled version with a change commits the words it keeps.
        note.advance(input("# T\nthe quick fox jumps high\n", at: 101, isEdit: true))
        #expect(note.pages[0].blocks[0].words.segments.allSatisfy { !$0.isPreview })
    }

    @Test func aStrikeLastsUntilTheNextEditThenVanishes() throws {
        var note = InkLiveNote.replay([input("# T\nthe quick fox\n", at: 0)])
        note.advance(input("# T\nthe fox\n", at: 100, isEdit: true))
        let struck = try #require(note.pages[0].blocks[0].words.segments.first { $0.struck != nil })
        #expect(struck.vanishesAt == nil)
        note.advance(input("# T\nthe fox ran\n", at: 200, isEdit: true, startsNewEdit: true))
        let later = try #require(note.pages[0].blocks[0].words.segments.first { $0.struck != nil })
        #expect(later.vanishesAt == 200)
    }

    @Test func aStrikeSurvivesAnotherVersionOfTheSameEdit() throws {
        var note = InkLiveNote.replay([input("# T\nthe quick fox\n", at: 0)])
        note.advance(input("# T\nthe fox\n", at: 100, isEdit: true))
        note.advance(input("# T\nthe fox ran\n", at: 110, isEdit: true))
        let struck = try #require(note.pages[0].blocks[0].words.segments.first { $0.struck != nil })
        #expect(struck.vanishesAt == nil)
    }

    @Test func partialTruncatedTailKeepsTheSavedBlock() {
        var note = InkLiveNote.replay([input("# T\n- one\n- two\n- three\n", at: 0)])
        let before = note.pages[0].blocks[0]
        note.advance(input("# T\n- one\n- two\n", at: 100, isEdit: true, isPartial: true))
        #expect(note.pages[0].blocks[0].items.count == before.items.count)
        #expect(note.pages[0].blocks[0].items.allSatisfy { $0.goneAt == nil })
    }

    @Test func removedBlockStrikesInAnEditAndVanishesOnTheNextEdit() throws {
        var note = InkLiveNote.replay([input("# T\nalpha beta gamma\n\n::sticky[going away now]\n", at: 0)])
        note.advance(input("# T\nalpha beta gamma\n", at: 100, isEdit: true))
        let gone = try #require(note.pages[0].blocks.first { $0.kind == .sticky })
        #expect(gone.goneAt != nil)
        #expect(gone.goneInEdit == 1)
        #expect(gone.vanishesAt == nil)
        note.advance(input("# T\nalpha beta gamma delta\n", at: 1000, isEdit: true, startsNewEdit: true))
        let later = try #require(note.pages[0].blocks.first { $0.kind == .sticky })
        #expect(later.vanishesAt == 1000)
    }

    @Test(arguments: ["- [ ] box one\n", "::ask[go there]\n", "::question[which one]\n", "::quiet[nothing new]\n"])
    func someKindsVanishTheMomentTheyGo(line: String) throws {
        var note = InkLiveNote.replay([input("# T\nkeep this line\n\n\(line)", at: 0)])
        note.advance(input("# T\nkeep this line\n", at: 100, isEdit: true))
        let gone = try #require(note.pages[0].blocks.first { $0.goneAt != nil })
        #expect(gone.vanishesAt == gone.goneAt)
    }

    @Test func blocksAlignBySimilarityAcrossAMove() {
        var note = InkLiveNote.replay([input("# T\nfirst paragraph words\n\n::sticky[careful with this]\n", at: 0)])
        let stickyID = note.pages[0].blocks[1].id
        note.advance(input("# T\n::sticky[careful with this]\n\nfirst paragraph words\n", at: 100, isEdit: true))
        #expect(note.pages[0].blocks.contains { $0.id == stickyID && $0.goneAt == nil })
    }

    @Test func blockKeepsIdentityWhenAttributesChange() {
        var note = InkLiveNote.replay([input("# T\n::figure[Revenue]{value=\"$1\"}\n", at: 0)])
        let id = note.pages[0].blocks[0].id
        note.advance(input("# T\n::figure[Revenue]{value=\"$2\"}\n", at: 100, isEdit: true))
        let block = note.pages[0].blocks[0]
        #expect(block.id == id)
        #expect(block.stamps.count == 2)
        #expect(block.current.attributes["value"] == "$2")
    }

    @Test func changeMemoryRecordsPreviousValues() {
        var note = InkLiveNote.replay([input("# T\n::figure[Revenue]{value=\"$1\" delta=\"+1\"}\n", at: 0)])
        note.advance(input("# T\n::figure[Revenue]{value=\"$2\" delta=\"+1\"}\n", at: 100, isEdit: true))
        let block = note.pages[0].blocks[0]
        let document = block.document(at: 1000)
        #expect(document.attributes["_prev_value"] == "$1")
        #expect(document.attributes["_was"] == "$1")
        #expect(document.attributes["_prev_delta"] == nil)
        #expect(document.attributes["_changed_edit"] == "1")
        #expect(document.attributes["_changed_at"] != nil)
        // Before the change landed the old value shows.
        #expect(block.document(at: 50).attributes["value"] == "$1")
    }

    @Test func valueChangeAddsTheNumberGap() {
        var note = InkLiveNote.replay([input("# T\n::figure[Revenue]{value=\"$1\"}\n", at: 0)])
        let free = note.penFreeAt
        note.advance(input("# T\n::figure[Revenue]{value=\"$2\"}\n", at: free + 100, isEdit: true))
        #expect(close(note.penFreeAt, free + 100 + 0.35 + 0.45))
    }

    @Test func tickOnAnItemTakesTheBlockGap() {
        var note = InkLiveNote.replay([input("# T\n- [ ] one\n- [ ] two\n", at: 0)])
        let free = note.penFreeAt
        note.advance(input("# T\n- [x] one\n- [ ] two\n", at: free + 100, isEdit: true))
        #expect(close(note.penFreeAt, free + 100 + 0.35 + 0.3))
        #expect(note.pages[0].blocks[0].items[0].current.isChecked == true)
    }

    @Test func newItemOnAnExistingListWritesWithoutDisturbingTheOthers() {
        var note = InkLiveNote.replay([input("# T\n- one\n- two\n", at: 0)])
        let ids = note.pages[0].blocks[0].items.map(\.id)
        note.advance(input("# T\n- one\n- two\n- three\n", at: 100, isEdit: true))
        let items = note.pages[0].blocks[0].items
        #expect(items.count == 3)
        #expect(Array(items.prefix(2).map(\.id)) == ids)
    }

    @Test func removedItemStrikesInPlace() throws {
        var note = InkLiveNote.replay([input("# T\n- apples and pears\n- bananas are great\n- cherries from spain\n", at: 0)])
        note.advance(input("# T\n- apples and pears\n- cherries from spain\n", at: 100, isEdit: true))
        let items = note.pages[0].blocks[0].items
        #expect(items.map { InkInlineMarker.strip($0.current.text) } == ["apples and pears", "bananas are great", "cherries from spain"])
        #expect(items[1].goneAt != nil)
        #expect(items[0].goneAt == nil)
    }

    @Test func pageGoneTakesItsBlocksAfterThreeTenths() throws {
        var note = InkLiveNote.replay([input("# T\nx\n## Second\nsomething here\n", at: 0)])
        note.advance(input("# T\nx\n", at: 100, isEdit: true))
        let second = try #require(note.pages.first { $0.name.text == "Second" })
        #expect(second.blocks[0].goneAt == 100)
        #expect(second.blocks[0].vanishesAt == 100.3)
    }

    @Test func pageMatchesByNameSimilarity() {
        var note = InkLiveNote.replay([input("# T\na\n## New leads today\nb\n", at: 0)])
        let id = note.pages[1].id
        note.advance(input("# T\na\n## New leads this week today\nb\n", at: 100, isEdit: true))
        #expect(note.pages[1].id == id || note.pages.contains { $0.id == id })
    }

    @Test func editGroupsContinueUnderSixHundredSeconds() {
        var note = InkLiveNote.replay([input("# T\none\n", at: 0)])
        note.advance(input("# T\none two\n", at: 10, isEdit: true))
        #expect(note.editStarts.count == 1)
        note.advance(input("# T\none two three\n", at: 300, isEdit: true))
        #expect(note.editStarts.count == 1)
        note.advance(input("# T\none two three four\n", at: 1000, isEdit: true))
        #expect(note.editStarts.count == 2)
    }

    @Test func startsNewEditForcesANewGroup() {
        var note = InkLiveNote.replay([input("# T\none\n", at: 0)])
        note.advance(input("# T\none two\n", at: 10, isEdit: true))
        note.advance(input("# T\none two three\n", at: 11, isEdit: true, startsNewEdit: true))
        #expect(note.editStarts.count == 2)
        #expect(note.latestEdit == 2)
    }

    @Test func nonEditVersionsAddNoEditStart() {
        var note = InkLiveNote.replay([input("# T\none\n", at: 0)])
        note.advance(input("# T\none two\n", at: 10, isEdit: false))
        #expect(note.editStarts.isEmpty)
        #expect(note.lastVersionWasEdit == false)
    }

    @Test func versionBookkeeping() {
        var note = InkLiveNote.replay([input("# T\none\n", at: 5)])
        #expect(note.lastVersionAt == 5)
        note.advance(input("# T\none\n\ntwo\n", at: 7, isEdit: true, isPartial: true))
        #expect(note.lastVersionAt == 7)
        #expect(note.lastVersionWasPartial)
        #expect(note.lastVersionWasEdit)
        #expect(note.versionCount == 2)
        #expect(note.versionArrivals == [5, 7])
        #expect(note.focusKnownSince.count == 2)
    }

    @Test func backlogSpeedsUpWriting() throws {
        let long = String(repeating: "word ", count: 200).inkTrimmedWhitespace
        var slow = InkLiveNote.replay([input("# T\n\(long)\n", at: 0)])
        let free = slow.penFreeAt
        var fast = slow
        slow.advance(input("# T\n\(long)\n\nsecond paragraph right here\n", at: free + 10, isEdit: true))
        fast.advance(input("# T\n\(long)\n\nsecond paragraph right here\n", at: free - 12, isEdit: true))
        let slowWritten = try #require(slow.pages[0].blocks[1].words.segments[0].written)
        let fastWritten = try #require(fast.pages[0].blocks[1].words.segments[0].written)
        #expect((fastWritten.upperBound - fastWritten.lowerBound) < (slowWritten.upperBound - slowWritten.lowerBound))
    }

    @Test func streamedPatchStretchesToFillTheGapButNotBelowPointSix() throws {
        var note = InkLiveNote.replay([input("# T\none\n", at: 0)])
        note.advance(input("# T\none\n\nfirst bit \n", at: 100, isEdit: true, isPartial: true))
        let free = note.penFreeAt
        note.advance(input("# T\none\n\nfirst bit\n\nsecond paragraph is here \n", at: max(free, 100) + 0.1, isEdit: true, isPartial: true))
        let segments = note.pages[0].blocks[2].words.segments
        let written = try #require(segments[0].written)
        let atSpeedOne = InkPenTiming.weightedLength(segments[0].text) / 62.4
        #expect((written.upperBound - written.lowerBound) >= atSpeedOne - 1e-9)
        #expect((written.upperBound - written.lowerBound) <= atSpeedOne / 0.6 + 1e-9)
    }

    @Test func replayIsAPureFunctionOfVersions() {
        let inputs = [input("# T\none\n", at: 0), input("# T\none two\n", at: 5, isEdit: true), input("# T\nthree\n", at: 9, isEdit: true)]
        #expect(InkLiveNote.replay(inputs) == InkLiveNote.replay(inputs))
    }

    @Test func reopeningAtALaterClockShowsEverythingFinished() {
        let note = InkLiveNote.replay([input("# T\none two\n", at: 0)])
        let segment = note.pages[0].blocks[0].words.segments[0]
        #expect(segment.charactersWritten(at: 1_000_000) == segment.text.count)
        #expect(note.isSettled(at: 1_000_000))
    }

    @Test func writingProgressesOnTheInjectedClock() throws {
        let note = InkLiveNote.replay([input("# T\none two three four\n", at: 0)])
        let segment = note.pages[0].blocks[0].words.segments[0]
        let written = try #require(segment.written)
        #expect(segment.charactersWritten(at: written.lowerBound - 1) == 0)
        let midway = segment.charactersWritten(at: (written.lowerBound + written.upperBound) / 2)
        #expect(midway > 0 && midway < segment.text.count)
        #expect(segment.charactersWritten(at: written.upperBound) == segment.text.count)
    }

    @Test func penScheduleCoalescesBusyWindows() {
        let note = InkLiveNote.replay([input("# T\none\n", at: 0)])
        let schedule = note.penSchedule
        #expect(!schedule.busy.isEmpty)
        #expect(schedule.isBusy(at: note.title!.segments[0].written!.lowerBound))
        #expect(!schedule.isBusy(at: note.penFreeAt + 10))
        #expect(schedule.arrivals.contains(0))
    }

    @Test func penFocusFollowsTheWritingAndWaitsUntilKnown() {
        let note = InkLiveNote.replay([input("# T\none\n", at: 50)])
        let block = note.pages[0].blocks[0]
        let segment = block.words.segments[0].written!
        let focus = note.penFocus(at: (segment.lowerBound + segment.upperBound) / 2)
        #expect(focus?.placeID == block.id)
        #expect(focus?.isLanding == false)
        #expect(note.penFocus(at: 49) == nil)
    }

    @Test func rowMotionStates() {
        let note = InkLiveNote.replay([input("# T\none\n", at: 0)])
        let block = note.pages[0].blocks[0]
        let motion = note.rowMotion(for: block)
        #expect(motion.state(at: block.landsAt - 1) == .notYet)
        #expect(motion.state(at: block.landsAt + 0.01) == .moving)
        #expect(motion.state(at: note.penFreeAt + 10) == .settled)
    }

    @Test func documentReadsBackWithoutGoneBlocks() {
        var note = InkLiveNote.replay([input("# T\nalpha beta gamma\n\n::sticky[going away now]\n", at: 0)])
        note.advance(input("# T\nalpha beta gamma\n", at: 100, isEdit: true))
        #expect(note.document.pages[0].blocks.map(\.kind) == [.paragraph])
        #expect(note.document.title == "T")
    }

    @Test func tailExtension() {
        let note = InkLiveNote.replay([input("# T\none\n", at: 0)])
        #expect(close(note.tailEndsAt, note.penFreeAt + 0.6))
    }

    @Test func aFarJumpTakesTheHopAndRecordsAnArrival() {
        var note = InkLiveNote.replay([input("# T\none\n\ntwo\n\nthree\n\nfour\n\nfive words here now\n", at: 0)])
        note.advance(input("# T\none changed\n\ntwo\n\nthree\n\nfour\n\nfive words here now\n", at: 100, isEdit: true))
        note.advance(input("# T\none changed\n\ntwo\n\nthree\n\nfour\n\nfive words here now plus\n", at: 200, isEdit: true))
        #expect(note.pages[0].blocks[4].penArrivals.count == 1)
    }

    @Test func kindCompatibility() {
        #expect(InkLiveNote.kindsCompatible(.list, .numbered))
        #expect(InkLiveNote.kindsCompatible(.paragraph, .note))
        #expect(InkLiveNote.kindsCompatible(.quote, .paragraph))
        #expect(!InkLiveNote.kindsCompatible(.list, .checklist))
        #expect(InkLiveNote.kindsCompatible(.sticky, .sticky))
    }
}

@Suite("Grouping")
struct InkGroupingTests {
    private func groups(_ text: String) -> [InkGroup] {
        let note = InkLiveNote.replay([input(text, at: 0)])
        return InkGrouping.groups(page: note.pages[0], clock: 1_000)
    }

    @Test func adjacentMergingKindsBecomeOneRow() {
        let result = groups("::figure[A]{value=1}\n::figure[B]{value=2}\n::sticky[c]\n::sticky[d]\n")
        #expect(result.map(\.kind) == [.figure, .sticky])
        #expect(result[0].blocks.count == 2)
        #expect(result[1].blocks.count == 2)
    }

    @Test func nonMergingKindsStaySeparate() {
        #expect(groups("- a\n\nwords\n\n- b\n").count == 3)
    }

    @Test func tileRunsGroupByStripNumber() {
        let result = groups(":::tiles\n::figure[A]{value=1}\n::status[B]{state=ok}\n:::\n:::tiles\n::figure[C]{value=3}\n:::\n")
        #expect(result.map(\.kind) == [.tiles, .tiles])
        #expect(result[0].blocks.count == 2)
        #expect(result[1].blocks.count == 1)
    }

    @Test func linksUnderASourcesHeadingAreLabelled() {
        let result = groups("### Sources\n::link[A]{url=https://a.example}\n::link[B]{url=https://b.example}\n")
        #expect(result[1].kind == .link)
        #expect(result[1].blocks[0].current.attributes["_labelled"] == "1")
    }

    @Test func linksUnderOtherHeadingsAreNotLabelled() {
        let result = groups("### Things\n::link[A]{url=https://a.example}\n")
        #expect(result[1].blocks[0].current.attributes["_labelled"] == nil)
    }

    @Test func linksOnASourcesPageAreLabelled() {
        let note = InkLiveNote.replay([input("x\n## Further reading\n::link[A]{url=https://a.example}\n", at: 0)])
        let result = InkGrouping.groups(page: note.pages[1], clock: 1_000)
        #expect(result[0].blocks[0].current.attributes["_labelled"] == "1")
    }

    @Test func filesPastTheFirstFromTheSameFolderSink() {
        let result = groups("::file[Main]{path=/tmp/site/index.html}\n\nwords\n\n::file[Style]{path=/tmp/site/style.css}\n\n::file[Script]{path=/tmp/site/a.js}\n")
        #expect(result.map(\.kind) == [.file, .paragraph, .file])
        #expect(result[0].blocks.count == 1)
        #expect(result[2].blocks.count == 2)
        #expect(InkGrouping.isSupportingFiles(result[2]))
    }

    @Test func filesFromElsewhereStay() {
        let result = groups("::file[A]{path=/tmp/one/a.pdf}\n\nwords\n\n::file[B]{path=/tmp/two/b.pdf}\n")
        #expect(result.map(\.kind) == [.file, .paragraph, .file])
        #expect(!InkGrouping.isSupportingFiles(result[2]))
    }

    @Test func vanishedBlocksAreHidden() {
        var note = InkLiveNote.replay([input("# T\nalpha beta gamma\n\n- [ ] box\n", at: 0)])
        note.advance(input("# T\nalpha beta gamma\n", at: 100, isEdit: true))
        #expect(InkGrouping.groups(page: note.pages[0], clock: 1_000).map(\.kind) == [.paragraph])
    }

    @Test func pageMetrics() {
        #expect(InkPageMetrics.pageWidth == 450)
        #expect(InkPageMetrics.pageHeight == 560)
        #expect(InkPageMetrics.contentWidth == 378)
        #expect(InkPageMetrics.headerHeight(isFirstPage: false, hasTitle: false) == 60)
        #expect(InkPageMetrics.headerHeight(isFirstPage: true, hasTitle: false) == 78)
        #expect(InkPageMetrics.headerHeight(isFirstPage: true, hasTitle: true) == 92)
    }

    @Test func dashboardSplit() {
        let board = InkDashboardBoard(document: InkParser.parse("""
        # Daily
        ## Today
        ::run{n=6 at="Sun" next="Mon"}
        > Headline {big="2"}
        ::quiet[Nothing new]{runs=2}
        :::tiles
        ::figure[Leads]{value=23}
        ::status[Site]{state=watch}
        :::
        ## Your move
        - pick one
        ## New
        - Lead one {new}
        ## Reading
        ::link[A]{url=https://a.example}
        """))
        #expect(board.run != nil)
        #expect(board.answer?.text == "Headline")
        #expect(board.quiet?.text == "Nothing new")
        #expect(board.strip.count == 2)
        #expect(board.move.count == 1)
        #expect(board.sources.count == 1)
        #expect(board.sections.map(\.title) == ["New"])
        #expect(board.overall == .watch)
        #expect(board.changes.new == 1)
        #expect(InkDashboardBoard.usesBoard(InkParser.parse("::run{n=1}\n")))
        #expect(!InkDashboardBoard.usesBoard(InkParser.parse("words\n")))
    }
}
