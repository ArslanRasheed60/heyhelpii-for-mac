import Foundation

/// Note mode for jobs: one sheet the person watches being written. The note's parser, lint and renderer belong to
/// InkNotesKit (ink-notes.md); this owns the model-facing half: the guide, the tools' text transformations and the
/// composition limits the tools report back.
public enum NoteLanguage {
    public static let fileName = "note.md"

    public static let guide = """
        YOUR NOTE
        note.md is one sheet they watch being written, and when you finish it is the answer. It is not a report or a chat message. Write it only with the note tools, and read back any problems they report.
        Shape: # Title of 2 to 4 words, then 1 to 4 ## pages. The first line of the first page is the answer: > your answer {big=... note=... icon=...}, under 60 characters with the catch, and big at 8 characters or fewer. Aim for 25 to 40 lines, a page about 45 characters wide, lists of at most 5, tables of 2 or 3 columns, prose of at most two short sentences, each fact once.
        One-line objects: ::figure[label]{value,delta,good,note,icon} ::sticky[text]{color} (12 words or fewer) ::ticket[name]{from,to,when,price,seat,kind} ::photo[name]{query|path} ::place[name]{note,rating,hours} ::clip[quote]{by,source} ::file[label]{path} ::link[title]{url} ::ask[label]{say} ::question[text]{yes,no,yes_label,no_label,since,options,other,input,file} ::note[text] ::connect[App]{why} ::event[name]{when,end,where} ::progress[label]{value,note} ::status[label]{state,note} ::tally[label]{value,new} ::countdown[label]{to,note} ::spark[label]{values,unit,goal,good} ::streak[label]{days} ::run{n,at,next,note} ::quiet[text]{checked,at,runs}
        Blocks, closed by ::: are :::tiles :::receipt[title]{total} :::day[date] :::letter{to,subject,send} :::chart[title]{unit} :::review[title]{go,go_label} :::form[title]{submit} :::items[title]{actions} :::quiz[title] :::todo[title] :::gallery[title]{pick} :::criteria[title] :::pipeline[title] :::sketch[caption]{h}
        :::sketch has a canvas 380 wide, with h from 60 to 320, default 160. Shapes are box, circle, line, arrow, path, text, icon, dot, num. Modifiers are a color, fill, dashed, curve, big, small. Labels are 1 to 3 words. Never sketch your own steps.
        Marks at the end of a row: {pick} {out} with the reason on the next indented line, {new} {needs} {done} {now}.
        The first page runs in this order: the answer with big; 2 or 3 tiles; the real findings as rows; what needs them; a sticky only if new. Later pages hold full lists, sources and how you checked.
        Your first call writes the title, a provisional answer line, 3 to 5 plan boxes and the frame of the finished pages. Each read adds a final-form row, and no number goes in before it is found. The host removes the plan at the end.
        A repeating job's note is a dashboard updated in place: same title, pages, labels and tile order. Bump ::run, append to ::spark keeping 12, move {new}, keep up to eight finds, strike only what is gone, and make every number agree. A quiet run changes only the run line and readings. Keep a standing ::question with since, and use :::review before acting.
        When they tap something, change only what changed, keep every other line word for word, and add a ::note for what they chose.
        """

    public enum EditFailure: Error, Sendable, Equatable, LocalizedError {
        case notFound(String)
        case notUnique(String)

        public var errorDescription: String? {
            switch self {
            case .notFound(let text): return "Not found in the note: \(text)"
            case .notUnique(let text): return "Appears more than once in the note, so be more exact: \(text)"
            }
        }
    }

    /// `note_add`: after a page heading or exact line, or at the end when empty.
    public static func add(_ markdown: String, after anchor: String?, to note: String) throws -> String {
        var lines = note.components(separatedBy: "\n")
        guard let anchor, !anchor.isEmpty else {
            if lines.last == "" { lines.removeLast() }
            return (lines + [markdown]).joined(separator: "\n") + "\n"
        }
        let matches = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces) == anchor.trimmingCharacters(in: .whitespaces) }
        guard let first = matches.first else { throw EditFailure.notFound(anchor) }
        guard matches.count == 1 else { throw EditFailure.notUnique(anchor) }
        lines.insert(markdown, at: first + 1)
        return lines.joined(separator: "\n")
    }

    /// `note_replace`: exact text, once.
    public static func replace(_ find: String, with markdown: String, in note: String) throws -> String {
        let count = note.components(separatedBy: find).count - 1
        guard count > 0 else { throw EditFailure.notFound(find) }
        guard count == 1 else { throw EditFailure.notUnique(find) }
        return note.replacingOccurrences(of: find, with: markdown)
    }

    /// `note_remove`: with a reason it stays crossed through and carries the reason.
    public static func remove(_ find: String, why: String?, in note: String) throws -> String {
        var lines = note.components(separatedBy: "\n")
        let matches = lines.indices.filter { lines[$0].contains(find) }
        guard let first = matches.first else { throw EditFailure.notFound(find) }
        guard matches.count == 1 else { throw EditFailure.notUnique(find) }
        if let why, !why.isEmpty {
            lines[first] += " {out}"
            lines.insert("  \(why)", at: first + 1)
        } else {
            lines.remove(at: first)
        }
        return lines.joined(separator: "\n")
    }

    /// `note_tick`: ticks one box and moves `{now}` to the next.
    public static func tick(_ item: String, next: String?, in note: String) throws -> String {
        var lines = note.components(separatedBy: "\n")
        guard let index = lines.firstIndex(where: { $0.contains("- [ ]") && $0.contains(item) }) else { throw EditFailure.notFound(item) }
        lines[index] = lines[index].replacingOccurrences(of: "- [ ]", with: "- [x]").replacingOccurrences(of: " {now}", with: "")
        if let next, let nextIndex = lines.firstIndex(where: { $0.contains("- [ ]") && $0.contains(next) }), !lines[nextIndex].contains("{now}") {
            lines[nextIndex] += " {now}"
        }
        return lines.joined(separator: "\n")
    }

    /// `note_answer`: sets the first `> ` line, or adds one under the title.
    public static func answer(line: String, big: String?, aside: String?, in note: String) -> String {
        var attributes: [String] = []
        if let big, !big.isEmpty { attributes.append("big=\(big)") }
        if let aside, !aside.isEmpty { attributes.append("note=\(aside)") }
        let answerLine = "> \(line)" + (attributes.isEmpty ? "" : " {\(attributes.joined(separator: " "))}")

        var lines = note.components(separatedBy: "\n")
        if let index = lines.firstIndex(where: { $0.hasPrefix("> ") }) {
            lines[index] = answerLine
        } else if let page = lines.firstIndex(where: { $0.hasPrefix("## ") }) {
            lines.insert(answerLine, at: page + 1)
        } else if let title = lines.firstIndex(where: { $0.hasPrefix("# ") }) {
            lines.insert(answerLine, at: title + 1)
        } else {
            lines.insert(answerLine, at: 0)
        }
        return lines.joined(separator: "\n")
    }

    /// The numbers a note must stay within, to report back with each save. The full lint is InkNotesKit's.
    public static func composition(of note: String) -> [String] {
        var problems: [String] = []
        let lines = note.components(separatedBy: "\n")
        if !lines.contains(where: { $0.hasPrefix("# ") }) { problems.append("Open with a title of two to four words.") }
        let pages = lines.filter { $0.hasPrefix("## ") }.count
        if pages > 4 { problems.append("\(pages) pages: merge or cut the thinnest, four at most.") }
        let nowMarks = lines.filter { $0.contains("{now}") }.count
        if nowMarks > 1 { problems.append("{now} appears \(nowMarks) times: keep it on one step.") }

        var listRun = 0
        func closeList() {
            if listRun > 6 { problems.append("A list has \(listRun) items: keep the five that matter.") }
            listRun = 0
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { listRun += 1 } else { closeList() }
            if trimmed.hasPrefix("|"), !trimmed.contains("---") {
                let columns = trimmed.split(separator: "|").count
                if columns > 4 { problems.append("A table has \(columns) columns: four at most.") }
            }
            if !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("::"), !trimmed.hasPrefix("|"), trimmed.count > 260 {
                problems.append("A paragraph is over 260 characters long: keep it to two short sentences or fewer.")
            }
            if trimmed.hasPrefix("> "), let big = attribute("big", in: trimmed), big.count >= 13 {
                problems.append("The answer's big is \(big.count) characters: use a short number or name.")
            }
        }
        closeList()
        return problems
    }

    private static func attribute(_ name: String, in line: String) -> String? {
        guard let brace = line.range(of: "{"), let end = line.range(of: "}", options: .backwards), brace.upperBound <= end.lowerBound else { return nil }
        let inner = line[brace.upperBound..<end.lowerBound]
        guard let start = inner.range(of: "\(name)=") else { return nil }
        let value = inner[start.upperBound...]
        if value.hasPrefix("\"") {
            let rest = value.dropFirst()
            return rest.firstIndex(of: "\"").map { String(rest[..<$0]) } ?? String(rest)
        }
        return String(value.prefix { !$0.isWhitespace })
    }
}
