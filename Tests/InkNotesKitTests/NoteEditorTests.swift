import Foundation
import Testing
@testable import InkNotesKit

@Suite struct NoteEditorTests {
    let page = """
        # Trip

        ## Compare

        | Hotel | Price |
        |---|---|
        | Ada | 120 |

        - Bluebird {pick}
          near the station

        ## Sources

        - one
        """

    // MARK: Build list 141: note_add

    @Test func linesAreFoundInMatchOrder() {
        let lines = NoteEditor.lines(page)
        #expect(NoteEditor.find(lines, "  | Ada | 120 |\\nmore") == 6)  // the first non-blank line, trimmed, exact
        #expect(NoteEditor.find(lines, "- **bluebird**") == 8)  // loose: marks, bullet, emphasis, case
        #expect(NoteEditor.find(lines, "Ada |") == 6)  // contained
        #expect(NoteEditor.find(lines, "## sources") == 11)  // loose heading
        #expect(NoteEditor.find(lines, "station near") == 9)  // word overlap
        #expect(NoteEditor.find(lines, "nothing like it") == nil)
        #expect(NoteEditor.loose("- [x] **Book** the `room` {now}") == "book the room")
    }

    @Test func addGoesAtTheEndOfAPageOrUnderALine() {
        // After a page heading: at the end of that page, a blank line between kinds.
        let added = NoteEditor.add(page, after: "## Sources", md: "- two")
        #expect(added.error == nil && added.md.hasSuffix("## Sources\n\n- one\n- two\n"))
        // Only table rows after a heading go under that page's last row.
        let row = NoteEditor.add(page, after: "## Compare", md: "| Bo | 90 |")
        #expect(row.md.contains("| Ada | 120 |\n| Bo | 90 |\n\n- Bluebird"))
        // After a table row: a row goes right under it.
        #expect(NoteEditor.add(page, after: "| Ada | 120 |", md: "| Cy | 80 |").md.contains("| Ada | 120 |\n| Cy | 80 |\n"))
        // After a list item: after its detail lines.
        #expect(NoteEditor.add(page, after: "Bluebird", md: "- Redwood").md.contains("  near the station\n- Redwood\n"))
        // "" is the end of the note.
        #expect(NoteEditor.add(page, after: "", md: "Last line.").md.hasSuffix("- one\n\nLast line.\n"))
    }

    @Test func aMissingPageIsMadeElseTheHeadingsAreListed() {
        let made = NoteEditor.add(page, after: "## Budget", md: "About 900.")
        #expect(made.note == "made a new page \"Budget\"" && made.md.hasSuffix("- one\n\n## Budget\n\nAbout 900.\n"))
        #expect(NoteEditor.add(page, after: "Budget plan", md: "x").note == "made a new page \"Budget plan\"")
        let missing = NoteEditor.add(page, after: "| a | b | c |", md: "x")
        #expect(missing.error == "Couldn't find \"| a | b | c |\" in the note. Its headings: # Trip · ## Compare · ## Sources")
        #expect(NoteEditor.add("# T\n", after: "## Sources<parameter name=\"md\">- a", md: "").md == "# T\n\n## Sources\n\n- a\n")
    }

    @Test func theResultTellsThePagesAndWhatToFix() {
        let (saved, result) = NoteEditor.apply(tool: "note_add", arguments: ["after": "## Sources", "md": "- two"], note: page, isFirstRun: false)
        #expect(saved?.contains("- two") == true)
        #expect(result == "ok. The note's pages: # Trip · ## Compare · ## Sources")
        let (_, made) = NoteEditor.apply(tool: "note_add", arguments: ["after": "## Budget", "md": "x"], note: page, isFirstRun: false)
        #expect(made.hasPrefix("ok (made a new page \"Budget\"). The note's pages: "))
        let (none, error) = NoteEditor.apply(tool: "note_add", arguments: ["after": "a: b", "md": "x"], note: page, isFirstRun: false)
        #expect(none == nil && error.hasPrefix("Error: Couldn't find \"a: b\" in the note."))
        let (_, untitled) = NoteEditor.apply(tool: "note_add", arguments: ["after": "", "md": "x"], note: "", isFirstRun: false)
        #expect(untitled == "ok. The note's pages: \nOn the page now (fix before you finish): The note has no # title.")
        #expect(NoteEditor.scrubbed("See [the site](turn0search3)\u{E200}cite\u{E201}.") == "See the site.")
        let (_, guarded) = NoteEditor.apply(tool: "note", arguments: ["md": "# New"], note: "# Old\n", isFirstRun: true)
        #expect(guarded.hasPrefix("Error: your work is already on this page"))
        #expect(NoteEditor.apply(tool: "note", arguments: ["md": "# New"], note: "", isFirstRun: true) == ("# New\n", "Saved; the user sees it."))
        #expect(NoteEditor.previewText("# T\n```\ncode\nhalf") == "# T\n```\ncode\n```")
    }

    // MARK: Build list 142: note_replace

    @Test func replaceChangesTheExactTextWhereItIs() {
        // A cell or a number: only that text changes, the first time it appears.
        #expect(NoteEditor.replace(page, find: "120", md: "110").md.contains("| Ada | 110 |"))
        #expect(NoteEditor.replace("a 1\nb 1\n", find: "1", md: "2").md == "a 2\nb 1\n")
        // Across lines too.
        #expect(NoteEditor.replace("one\ntwo\nthree\n", find: "one\ntwo", md: "both").md == "both\nthree\n")
        // JavaScript's replace reads $& and $$ in the new text.
        #expect(NoteEditor.replace("cost 5\n", find: "5", md: "$$$&0").md == "cost $50\n")
    }

    @Test func replaceFallsBackToTheLineItNames() {
        // Not there as written: the line it names (loosely) becomes the new text; an empty md takes the line away.
        let swapped = NoteEditor.replace(page, find: "- **BLUEBIRD**", md: "- Redwood {pick}")
        #expect(swapped.md.contains("- Redwood {pick}\n  near the station") && !swapped.md.contains("Bluebird"))
        #expect(!NoteEditor.replace(page, find: "near  the station", md: "").md.contains("station"))
        #expect(NoteEditor.replace(page, find: "", md: "x").error == "find is empty")
        #expect(NoteEditor.replace(page, find: "zebra crossing", md: "x").error == "Couldn't find \"zebra crossing\" in the note.")
        let (_, result) = NoteEditor.apply(tool: "note_replace", arguments: ["find": "120", "md": "110"], note: page, isFirstRun: false)
        #expect(result == "ok. The note's pages: # Trip · ## Compare · ## Sources")
    }

    // MARK: Build list 143: note_remove

    @Test func removeWithAReasonCrossesTheOptionOut() {
        // A list item keeps its line, its mark becomes {out}, and its detail becomes the reason.
        let out = NoteEditor.remove(page, find: "Bluebird", why: "too far from the beach")
        #expect(out.md.contains("- Bluebird {out}\n  too far from the beach\n") && !out.md.contains("near the station"))
        #expect(InkListItems.mark(named: "out") == .gone)  // the page draws {out} crossed through
        // A table row keeps the mark inside its last cell; the reason is not written.
        #expect(NoteEditor.remove(page, find: "| Ada | 120 |", why: "full").md.contains("| Ada | 120 {out} |\n"))
        // A box is never crossed out: it goes.
        #expect(NoteEditor.remove("- [ ] Book it\n- [ ] Pay\n", find: "Book it", why: "done elsewhere").md == "- [ ] Pay\n")
    }

    @Test func removeWithoutAReasonTakesTheLineAndWhatBelongsToIt() {
        #expect(NoteEditor.remove(page, find: "Bluebird", why: "").md.contains("|\n\n## Sources"))
        #expect(NoteEditor.remove("# T\n\n:::tiles\n- a\n:::\n\nend\n", find: ":::tiles", why: "").md == "# T\n\nend\n")
        #expect(NoteEditor.remove(page, find: "## Sources", why: "").md.hasSuffix("- Bluebird {pick}\n  near the station\n\n- one\n"))
        #expect(NoteEditor.remove(page, find: "zebra crossing", why: "").error == "Couldn't find \"zebra crossing\" in the note.")
        #expect(NoteEditor.marked("- Ada {pick}", "out") == "- Ada {out}")
    }

    // MARK: Build list 144: note_tick

    let plan = "# Trip\n\n- [ ] Find hotels {now}\n- [ ] Compare prices\n- [ ] Book the room\n\nFind hotels near the beach.\n"

    @Test func tickTicksABoxAndMovesNow() {
        let ticked = NoteEditor.tick(plan, item: "find hotels", next: "Compare")
        #expect(ticked.md.contains("- [x] Find hotels\n- [ ] Compare prices {now}\n- [ ] Book the room\n"))
        // Only boxes are looked at: the sentence below with the same words is not ticked.
        #expect(ticked.md.contains("\nFind hotels near the beach.\n"))
        // A box already ticked is found when no open one matches; it stays ticked and loses {now}.
        let again = NoteEditor.tick(ticked.md, item: "Find hotels", next: "")
        #expect(again.md.contains("- [x] Find hotels\n- [ ] Compare prices\n"))
        // A `next` that names no open box is left alone.
        #expect(!NoteEditor.tick(plan, item: "Compare prices", next: "Fly home").md.contains("{now}"))
    }

    @Test func aMissedTickListsTheBoxes() {
        #expect(NoteEditor.tick(plan, item: "Pack the bags", next: "").error
            == "No plan box like \"Pack the bags\". Boxes: find hotels · compare prices · book the room")
        #expect(NoteEditor.tick("# T\n", item: "x", next: "").error == "No plan box like \"x\". Boxes: (none)")
    }

    // MARK: Build list 145: note_answer

    @Test func theAnswerLineGoesOnTheFirstPage() {
        // Right under the first ## heading, with only the values given.
        let first = NoteEditor.answer(page, line: "Book Ada,\nnear the sea", big: "$120", aside: "")
        #expect(first.md.contains("## Compare\n\n> Book Ada, near the sea {big=\"$120\"}\n\n| Hotel"))
        // Again: the page's first quote is replaced; quotes and braces in values are cleaned.
        let second = NoteEditor.answer(first.md, line: "Book Bo", big: "", aside: "say \"hi\" {now}")
        #expect(second.md.contains("> Book Bo {note=\"say 'hi' now\"}\n") && !second.md.contains("Book Ada"))
        #expect(NoteEditor.attribute(" a \"b\" {c} ") == "a 'b' c")
    }

    @Test func withNoPageTheAnswerMakesInShort() {
        #expect(NoteEditor.answer("# Trip\n\nIntro.\n", line: "Go", big: "", aside: "").md == "# Trip\n\n## In short\n\n> Go\n\nIntro.\n")
        #expect(NoteEditor.answer("", line: "Go", big: "", aside: "").md == "## In short\n\n> Go\n")
        // A quote between the title and the first page is left alone.
        #expect(NoteEditor.answer("# T\n\n> old\n\n## A\n\ntext\n", line: "New", big: "", aside: "").md == "# T\n\n> old\n\n## A\n\n> New\n\ntext\n")
        #expect(NoteEditor.answer(page, line: "", big: "", aside: "").error == "line is empty")
    }
}

