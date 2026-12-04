import Foundation

public enum InkBrief {
    /// How the agent saves the note.
    public enum NoteWriter: String, Sendable, CaseIterable {
        case applyPatch, fileTools, noteTools
    }

    public static let defaultNoteTextLimit = 24_000

    public struct Input: Sendable {
        public var target: InkNoteTarget
        public var notePath: String
        public var writer: NoteWriter
        public var freshPage: InkNotePage?
        public var currentNoteText: String?
        public var guidePath: String?
        public var noteTextLimit: Int
        public var endsWithReplyBlocks: Bool

        public init(target: InkNoteTarget, notePath: String, writer: NoteWriter, freshPage: InkNotePage? = nil, currentNoteText: String? = nil, guidePath: String? = nil, noteTextLimit: Int = InkBrief.defaultNoteTextLimit, endsWithReplyBlocks: Bool = false) {
            self.target = target
            self.notePath = notePath
            self.writer = writer
            self.freshPage = freshPage
            self.currentNoteText = currentNoteText
            self.guidePath = guidePath
            self.noteTextLimit = noteTextLimit
            self.endsWithReplyBlocks = endsWithReplyBlocks
        }
    }

    /// UserDefaults Bool, default true.
    public static let streamPatchesDefaultsKey = "HelpiiLiveNotesStreamPatches"

    public static func streamsPatches(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: streamPatchesDefaultsKey) as? Bool ?? true
    }

    /// File tools when the streamed-patch default is off, else apply_patch.
    public static func writer(streamPatches: Bool, hasNoteTools: Bool) -> NoteWriter {
        if hasNoteTools { return .noteTools }
        return streamPatches ? .applyPatch : .fileTools
    }

    public static func compose(_ input: Input) -> String {
        var parts: [String] = []
        let heading: String
        switch input.target {
        case .job: heading = "THIS JOB'S NOTE"
        case .helpii: heading = "THIS HELPII'S NOTE"
        }
        parts.append("\(heading): \(input.notePath)")
        parts.append(essentials)
        if let page = input.freshPage {
            parts.append(freshPageParagraph(page))
        }
        parts.append(writeInstructions(input.writer))
        parts.append(problemsParagraph)
        if !input.endsWithReplyBlocks {
            parts.append(replyParagraph)
        }
        if let noteText = currentNoteWrapper(input.currentNoteText, limit: input.noteTextLimit) {
            parts.append(noteText)
        }
        if let guide = input.guidePath {
            parts.append("The full guide to every object, sketches and kept dashboards is at \(guide). Read it when you need something not listed here.")
        }
        return parts.joined(separator: "\n\n")
    }

    public static let planBrief = """
    THIS JOB'S PLAN
    Keep your plan tool current: it is the progress bar the user watches. In your first response give it 3 to 5 steps of a few words each, in the order the work happens, and update it as each step finishes.
    """

    private static let essentials = """
    The note is the page the user watches while you work, and when you finish it is the answer. They see one sheet of paper that updates each time you save: new words are written by a pen, words you remove are crossed out, and objects land on the page. It is markdown plus paper objects, one per line:
    # Title   two to four words
    ## Page name   one to four pages; the first page is the answer
    > The answer in a line, with the catch. {big="$599" note="steadiest under $700"}   first line of the first page; big is 8 characters or fewer
    ::figure[label]{value="$9,250" delta="+12%"}   ::sticky[the catch, 12 words at most]{color=yellow}   ::photo[name]{query="what to search for"}
    :::chart[Price per month]{unit=$}  lines "Name: 49", {pick} on one  :::
    ::file[what it is]{path=/absolute/path}   ::link[source]{url=https://…}
    ::ask[next step]{say="the full instruction you'll get back"}   ::question[a decision only they can make]{yes="…" no="…"}
    :::letter{to="…" subject="…" send="…"}  the message exactly as it would go out  :::
    :::review[Do these?]{go="…" go_label="Do it"}  "- [x] action" lines; nothing happens until they tick and tap  :::
    Marks go at the end of a list item or table row: {pick} {out} {new} {needs} {done} {now}. A reason goes on an indented line under the item.

    THE FIRST PAGE IS THE SUBSTANCE
    While you work it holds your plan: 3 to 6 short - [ ] boxes, {now} on the current one, ticked as you go. The plan comes off when you finish. Then, in order: the answer line with its big, a :::tiles strip of 2 or 3 numbers under it (::figure, ::progress[label]{value="3/5"}, ::status[label]{state=ok|watch|bad}), the findings themselves as rows, then what needs them. Tiles may carry icon= with an SF Symbol name. Draw a :::chart or a :::sketch only when it shows what rows can't. Later pages hold the rest.

    COMPOSITION
    A page is about 45 characters wide and 25 to 40 lines long, with one to four pages. Lists stop at five items, tables keep two or three short columns, the answer line stays under 60 characters, tile strips run 2 or 3 tiles (2 to 8 on a dashboard). Say each fact once, only facts you found, and make the thing instead of describing it.
    """

    private static func writeInstructions(_ writer: NoteWriter) -> String {
        switch writer {
        case .applyPatch:
            return "Save the note with apply_patch in the same response as your next search or read: first an Add File patch, then Update File patches on only the lines that change. Replace the whole file only when its shape is wrong. Never use a shell command."
        case .fileTools:
            return "Save the note with your write tool first (title and plan), then your edit tool for each change, in the same response as your next search or read. Touch only the lines that differ."
        case .noteTools:
            return "Write the note only with the note tools: note for its first lines, note_add for new lines and rows (after = the last row or the page heading), note_tick for a box, note_answer for the answer line, note_replace and note_remove to change or cut a line. They need no reply, so keep working and send several together when several things changed. Never touch the file with write, edit, bash or apply_patch."
        }
    }

    private static func freshPageParagraph(_ page: InkNotePage) -> String {
        if page.isRoutineRun {
            return "A FRESH PAGE FOR THIS RUN\nThis is a scheduled run, so the note was cleared and the user sees a blank page for it. Write note.md again from the top about this run only, plan first, leading with what is new. The run line goes right after the answer line's tiles. The previous page is at .helpii/previous-note.md if you need it."
        }
        return "A FRESH PAGE FOR THIS MESSAGE\nThe user just sent a new message, so the note was cleared and they see their message over a blank page. Write note.md again from the top for this message, plan first."
    }

    private static let problemsParagraph = "The app checks the page after every save. When a note.problems file shows up next to note.md, it lists lines that will render badly; fix them in your next save. If there is no such file, the page is fine."

    private static let replyParagraph = "The note is not your final message: end the turn with the answer in your reply too, which is the note in short and never more."

    private static func currentNoteWrapper(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let trimmed = text.inkTrimmedWhitespaceAndNewlines
        guard !trimmed.isEmpty else { return nil }
        let shown = trimmed.count > limit ? String(trimmed.prefix(limit)) : trimmed
        return "THE NOTE AS IT IS NOW, exactly as the user sees it. Change these lines; your later saves in this conversation are newer versions:\n<note_as_it_is_now>\n\(shown)\n</note_as_it_is_now>"
    }

    /// The guide file's contents.
    public static let guide = """
    # How to write note.md

    OBJECTS, one per line
    ::figure[revenue]{value="$9,250" delta="+12%" good=down was="$8,100"}  a number; two or three in a row read as a stat strip
    ::sticky[the catch, 12 words at most]{color=yellow|pink|blue|green|orange|purple}
    ::ticket[ANA NH7]{from="Boston (BOS)" to="Lisbon (LIS)" when="May 12, 9:40 pm" price="$842" seat="32K" gate="B4" kind=flight|train|event}
    :::receipt[Trip budget]{total="$3,380"}  "Flights: $1,684" lines  :::   total is added up when left out
    ::photo[name]{query="what to search for"} or {path=/a/file.png}
    ::place[Time Out Market]{note="go hungry" rating=4.6 hours="10am to midnight"}
    :::day[Saturday May 13]  "9:30 Walk the old town" lines; {needs} on a clash  :::
    :::letter{to="Dana" subject="Re: launch" send="Send this reply"}  the message as it would go out  :::
    ::clip[a quote worth keeping]{by=Author source=https://…}
    :::chart[Price per month]{unit=$}  "Name: 49" lines, {pick} on one  :::
    ::file[what it is]{path=/absolute/path}   ::link[source]{url=https://…}
    ::ask[next step]{say="the full instruction you'll get back"}
    ::question[a decision only they can make]{yes="…" no="…" yes_label="…" no_label="…"}
    ::question[Which first?]{options="A | B | C" other="Somewhere else"}; input="…" asks for typed text; file="…" asks for a file
    ::note[a margin note beside what it explains]
    :::review[Do these?]{go="…" go_label="Do it" skip_label="Not now"}  "- [x] action" lines; indented reasons; nothing happens until they approve  :::
    :::form[Before I start]{submit="Here are my details"}  "Town", "Age: e.g. 17", "Format: PDF | Word", "CV: file" lines  :::
    :::items[Leads]{actions="Draft pitch | Skip"}  "- [Name](https://…) detail" rows; every row gets the buttons  :::
    :::quiz[Drill]  "Q: …" then "A: …" per card  :::
    :::todo[14-day plan]  "- [ ] Day 1" lines they tick over days  :::
    :::gallery[Options]{pick="Use this"}  "path-or-url — caption" lines: images, videos, pages, audio  :::
    ::event[Check-up]{when="2026-10-20 15:00" end="15:45" where="12 Main St"}   when with no time is all day
    :::criteria[What I look for]  "Roles: editor" lines they can edit  :::

    SKETCHES
    :::sketch[caption]{h=150} one shape per line, then :::. The canvas is 380 wide and h tall (50 to 320, default 160); x grows right, y grows down. box x y w h, circle x y r, line x1 y1 x2 y2, arrow x1 y1 x2 y2, path x,y x,y, text x y "words", icon x y symbol [size], dot x y, num x y "1". After the numbers, in any order: "label", a color (ink blue red green orange purple pink yellow gray), fill, dashed, curve, big, small. One per page at most, and only when a picture says what words can't.

    KEPT THINGS: THE DASHBOARD
    A routine's note is a dashboard updated in place each run: the same title, page names, labels and tile order. Change values, not labels.
    ::run{n=6 at="Sun 8:01" next="Mon 8:00" note="140 listings checked"}   first line of the first page
    :::tiles  2 to 8 tiles: figures, sparks, statuses, progress, tallies, streaks, countdowns  :::
    ::spark[Signups]{values="96, 104, 118" unit=/day goal=150 good=down}  append this run's reading, keep the last 12
    ::status[Payouts]{state=ok|watch|bad|off note="last payout Oct 9"}
    ::progress[Syllabus]{value="11/22" note="half way"}   value as 11/22, 62% or 0.62
    ::tally[Leads]{value=23 new=5}   ::streak[Study]{days="xxxx.xx?"}   x done, . missed, - rest, ? today
    ::countdown[Midterms]{to="2026-10-21 09:00" note="Room 204"}
    :::pipeline[Leads]  "Found: 23" "Contacted: 4" lines  :::
    ::quiet[Nothing new since yesterday]{checked="14 sources" at="7:02" runs=2}   a run that found nothing: change only the run line and the readings, and add this one line under it

    A STANDING QUESTION keeps the same words every run with since= the day it was first asked. REVIEW BEFORE ACTING: when they asked to check first, or an action is hard to undo, propose it in a :::review and do none of it until the go-ahead comes back.

    WHEN THEY TAP SOMETHING
    What they tap comes back as their next message. Start from the note as it is and change only what changed, keep every box they ticked, and put a ::note beside the change. An answered ::question or :::form comes off the page; a sent letter becomes one line; an acted-on row is marked {done} or {out}; a picked :::gallery option is {pick} and the rest {out}.
    """

    /// Writes the guide where the brief can point the agent at it.
    @discardableResult
    public static func writeGuide(toDirectory directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("note-guide.md")
        try guide.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
