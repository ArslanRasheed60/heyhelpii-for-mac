import Foundation

/// There is no board variant: edits always apply to the page form.
public enum NoteEditor {
    /// An edit's result: the new note, or the error the model is told; `note` is said after "ok" (`made a new page "X"`).
    public struct Outcome: Equatable, Sendable {
        public var md: String
        public var error: String?
        public var note: String?
    }

    // MARK: Lines

    /// CRLF to LF, three or more newlines to two, leading newlines dropped, one final newline.
    static func normalized(_ text: String) -> String {
        var value = text.replacingOccurrences(of: "\r\n", with: "\n")
        value = value.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        value = value.replacingOccurrences(of: "^\n+", with: "", options: .regularExpression)
        if !value.isEmpty && !value.hasSuffix("\n") { value += "\n" }
        return value
    }

    static func lines(_ text: String) -> [String] {
        var parts = normalized(text).components(separatedBy: "\n")
        if parts.last == "" { parts.removeLast() }
        return parts
    }

    static func joined(_ lines: [String]) -> String {
        normalized(lines.joined(separator: "\n").replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression))
    }

    static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func matches(_ pattern: String, _ text: String, options: NSRegularExpression.Options = []) -> Bool {
        text.range(of: pattern, options: options.contains(.caseInsensitive) ? [.regularExpression, .caseInsensitive] : .regularExpression) != nil
    }

    static func replacing(_ pattern: String, in text: String, with template: String, caseInsensitive: Bool = false) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// The first match only, as JavaScript's `replace` with a non-global pattern.
    static func replacingFirst(_ pattern: String, in text: String, with template: String, caseInsensitive: Bool = false) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range, in: text)
        else { return text }
        let replacement = regex.replacementString(for: match, in: text, offset: 0, template: template)
        return text.replacingCharacters(in: range, with: replacement)
    }

    /// The kind of a line.
    enum Kind: Equatable { case blank, heading, table, fence, close, open, object, quote, list, detail, text }

    static func kind(_ line: String?) -> Kind {
        let raw = line ?? ""
        let value = trim(raw)
        if value.isEmpty { return .blank }
        if matches("^#{1,6} ", value) { return .heading }
        if value.hasPrefix("|") { return .table }
        if value.hasPrefix("```") { return .fence }
        if value == ":::" { return .close }
        if value.hasPrefix(":::") { return .open }
        if value.hasPrefix("::") { return .object }
        if value.hasPrefix(">") { return .quote }
        if matches("^([-*\u{2022}+]|\\d+[.)])\\s", value) { return matches("^\\s", raw) ? .detail : .list }
        if matches("^\\s", raw) { return .detail }
        return .text
    }

    /// A heading's level, else 0.
    static func level(_ line: String?) -> Int {
        let value = trim(line ?? "")
        guard let range = value.range(of: "^#{1,6} ", options: .regularExpression) else { return 0 }
        return value[range].filter { $0 == "#" }.count
    }

    /// The loose form a line is compared in.
    static func loose(_ line: String) -> String {
        var value = trim(line)
        value = replacingFirst("\\s*\\{[^{}]*\\}\\s*$", in: value, with: "")
        value = replacingFirst("\\s*\\{[^{}]*\\}\\s*$", in: value, with: "")
        value = replacingFirst("^(#+|>|[-*\u{2022}+]\\s+\\[[ xX]\\]|[-*\u{2022}+]|\\d+[.)])\\s*", in: value, with: "")
        value = replacingFirst("^::+\\w+\\[?", in: value, with: "")
        value = replacingFirst("\\]$", in: value, with: "")
        value = replacing("\\*\\*|__|`|~~", in: value, with: "")
        value = replacing("\\s+", in: value, with: " ")
        return trim(value).lowercased()
    }

    /// The words of a line (longer than one character) for the overlap match.
    static func words(_ line: String) -> Set<String> {
        let split = replacing("[^\\p{L}\\p{N}$\u{20AC}\u{00A3}%.]+", in: loose(line), with: "\u{0}")
        return Set(split.components(separatedBy: "\u{0}").filter { $0.utf16.count > 1 })
    }

    /// Whether each line sits inside a `:::` block or a fence.
    static func inside(_ lines: [String]) -> [Bool] {
        var result: [Bool] = []
        var block = false
        var fence = false
        for line in lines {
            let k = kind(line)
            result.append(block || fence)
            if k == .fence { fence.toggle() } else if !fence && k == .open { block = true } else if !fence && k == .close { block = false }
        }
        return result
    }

    /// The line a phrase names: the first non-blank line of the phrase, trimmed; exact, then loose, then contained, then loosely contained
    /// (4 characters or more), then the best word overlap of at least a half. First in the note wins; nothing checks it is the only one.
    static func find(_ lines: [String], _ phrase: String, only: ((String) -> Bool)? = nil) -> Int? {
        guard let needle = phrase.components(separatedBy: "\n").map(trim).first(where: { !$0.isEmpty }) else { return nil }
        let candidates = lines.indices.filter { !trim(lines[$0]).isEmpty && (only?(lines[$0]) ?? true) }
        if let hit = candidates.first(where: { trim(lines[$0]) == needle }) { return hit }
        let looseNeedle = loose(needle)
        if !looseNeedle.isEmpty, let hit = candidates.first(where: { loose(lines[$0]) == looseNeedle }) { return hit }
        if let hit = candidates.first(where: { lines[$0].contains(needle) }) { return hit }
        if looseNeedle.utf16.count >= 4, let hit = candidates.first(where: { loose(lines[$0]).contains(looseNeedle) }) { return hit }
        let wanted = words(needle)
        guard !wanted.isEmpty else { return nil }
        var best: Int?
        var bestScore = 0.0
        for index in candidates {
            let have = words(lines[index])
            let shared = wanted.intersection(have).count
            let score = Double(shared) / Double(max(wanted.count, min(have.count, wanted.count * 2)))
            if score > bestScore {
                bestScore = score
                best = index
            }
        }
        return bestScore >= 0.5 ? best : nil
    }

    /// Where a block that starts at `index` ends (new text goes there).
    static func end(_ lines: [String], _ index: Int, newKind: Kind) -> Int {
        let line = lines[index]
        let k = kind(line)
        let headingLevel = level(line)
        var next = index + 1
        if headingLevel > 0 {
            let limit = headingLevel == 1 ? 2 : headingLevel
            while next < lines.count && !(level(lines[next]) > 0 && level(lines[next]) <= limit) { next += 1 }
            while next > index + 1 && trim(lines[next - 1]).isEmpty { next -= 1 }
            return next
        }
        if k == .open {
            while next < lines.count && kind(lines[next]) != .close { next += 1 }
            return min(next + 1, lines.count)
        }
        if k == .fence {
            while next < lines.count && kind(lines[next]) != .fence { next += 1 }
            return min(next + 1, lines.count)
        }
        if k == .list {
            while next < lines.count && kind(lines[next]) == .detail { next += 1 }
            return next
        }
        if k == .table && newKind != .table {
            while next < lines.count && kind(lines[next]) == .table { next += 1 }
        }
        return next
    }

    /// Kinds that sit together with no blank line between.
    static func tight(_ a: Kind, _ b: Kind) -> Bool {
        (a == b && [.table, .list, .quote, .detail].contains(a)) || (a == .list && b == .detail) || (a == .detail && b == .list)
    }

    /// New lines put in at `index`, blank edges trimmed, a blank line on either side unless the neighbour is blank, the spot is inside a
    /// block, or the kinds sit together.
    static func insert(_ lines: [String], at index: Int, _ new: [String]) -> [String] {
        var added = new
        while let first = added.first, trim(first).isEmpty { added.removeFirst() }
        while let last = added.last, trim(last).isEmpty { added.removeLast() }
        guard !added.isEmpty else { return lines }
        let flags = inside(lines)
        let isInside = index > 0 && index < lines.count + 1 && (index < flags.count ? flags[index] : false) && kind(lines[index - 1]) != .close
        let before = Array(lines[..<index])
        let after = Array(lines[index...])
        let beforeKind = kind(before.last)
        let firstKind = kind(added.first)
        let lastKind = kind(added.last)
        let afterKind = kind(after.first)
        var result = before
        if !before.isEmpty && beforeKind != .blank && !isInside && !tight(beforeKind, firstKind) { result.append("") }
        result += added
        if !after.isEmpty && afterKind != .blank && !isInside && !tight(lastKind, afterKind) { result.append("") }
        return result + after
    }

    static func cut(_ text: String, _ count: Int) -> String { String(text.prefix(count)) }

    static func headings(_ lines: [String]) -> String {
        let found = lines.filter { level($0) > 0 }
        return found.isEmpty ? "(none)" : found.joined(separator: " \u{B7} ")
    }

    // MARK: The editors

    /// `note_add`.
    public static func add(_ note: String, after rawAfter: String, md rawMD: String) -> Outcome {
        var after = rawAfter
        var md = rawMD
        if let marker = after.range(of: "<parameter name=\"md\">") {
            if md.isEmpty { md = String(after[marker.upperBound...]) }
            after = trim(String(after[..<marker.lowerBound]))
        }
        if md.isEmpty && after.contains("\n") {
            md = after
            after = ""
        }
        let lines = lines(note)
        let new = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let newKind = kind(new.first { !trim($0).isEmpty } ?? "")
        if trim(after).isEmpty { return Outcome(md: joined(insert(lines, at: lines.count, new))) }
        let isHeading = matches("^#{1,6}\\s", trim(after))
        guard let index = find(lines, after, only: isHeading ? { level($0) > 0 } : nil) else {
            let page = trim(replacingFirst("^#+\\s*", in: after, with: ""))
            if matches("^#{2}\\s", trim(after)) || (!page.isEmpty && page.components(separatedBy: " ").count <= 5 && !matches("[|:>]", page)) {
                let withPage = insert(lines, at: lines.count, ["## \(page)"])
                return Outcome(md: joined(insert(withPage, at: withPage.count, new)), note: "made a new page \"\(page)\"")
            }
            return Outcome(md: note, error: "Couldn't find \"\(cut(after, 80))\" in the note. Its headings: \(headings(lines))")
        }
        let onlyRows = new.filter { !trim($0).isEmpty }.allSatisfy { kind($0) == .table }
            && !new.contains { matches("^\\s*\\|[\\s:|-]+\\|\\s*$", $0) && $0.contains("-") }
        if level(lines[index]) > 0 && onlyRows {
            let stop = end(lines, index, newKind: newKind)
            var lastRow = -1
            if index + 1 < stop { for row in (index + 1)..<stop where kind(lines[row]) == .table { lastRow = row } }
            if lastRow >= 0 {
                return Outcome(md: joined(Array(lines[...lastRow]) + new.filter { !trim($0).isEmpty } + Array(lines[(lastRow + 1)...])))
            }
        }
        return Outcome(md: joined(insert(lines, at: end(lines, index, newKind: newKind), new)))
    }

    /// JavaScript's `String.replace` with a string: the first occurrence, `$$`, `$&`, `` $` `` and `$'` read in the replacement.
    static func replacingFirstOccurrence(of find: String, in text: String, with replacement: String) -> String {
        guard let range = text.range(of: find) else { return text }
        var value = ""
        let characters = Array(replacement)
        var position = 0
        while position < characters.count {
            let character = characters[position]
            if character == "$", position + 1 < characters.count {
                switch characters[position + 1] {
                case "$": value.append("$"); position += 2; continue
                case "&": value += find; position += 2; continue
                case "`": value += text[..<range.lowerBound]; position += 2; continue
                case "'": value += text[range.upperBound...]; position += 2; continue
                default: break
                }
            }
            value.append(character)
            position += 1
        }
        return text.replacingCharacters(in: range, with: value)
    }

    /// `note_replace`: the exact text where it is (the first occurrence, across lines too); else the line it names becomes `md`
    /// (an empty `md` takes the line away).
    public static func replace(_ note: String, find: String, md: String) -> Outcome {
        guard !find.isEmpty else { return Outcome(md: note, error: "find is empty") }
        let whole = normalized(note)
        if whole.contains(find) { return Outcome(md: normalized(replacingFirstOccurrence(of: find, in: whole, with: md))) }
        let lines = lines(note)
        guard let index = Self.find(lines, find) else { return Outcome(md: note, error: "Couldn't find \"\(cut(find, 80))\" in the note.") }
        let new = md.isEmpty ? [] : md.components(separatedBy: "\n")
        return Outcome(md: joined(Array(lines[..<index]) + new + Array(lines[(index + 1)...])))
    }

    static let marks = "\\s*\\{(pick|out|new|needs|done|now|gone)\\}\\s*$"

    /// A line given a `{mark}` in place of the one it had; a table row keeps it inside its last cell.
    static func marked(_ line: String, _ mark: String) -> String {
        var value = replacingFirst(marks, in: line, with: "", caseInsensitive: true)
        if kind(line) == .table {
            value = replacingFirst("\\s*\\|\\s*$", in: value, with: "")
            return "\(replacingFirst(marks, in: value, with: "", caseInsensitive: true)) {\(mark)} |"
        }
        return "\(value) {\(mark)}"
    }

    static func isBox(_ line: String) -> Bool { matches("^\\s*[-*]\\s+\\[[ xX]\\]", line) }
    static func isOpenBox(_ line: String) -> Bool { matches("^\\s*[-*]\\s+\\[ \\]", line) }

    /// `note_remove`: with `why`, a list item or table row (not a box) is kept crossed through (`{out}`), a list item's detail becoming the
    /// reason; otherwise the line goes, with a list item's detail or a `:::` block's body.
    public static func remove(_ note: String, find: String, why: String) -> Outcome {
        let lines = lines(note)
        guard let index = Self.find(lines, find) else { return Outcome(md: note, error: "Couldn't find \"\(cut(find, 80))\" in the note.") }
        let k = kind(lines[index])
        if !why.isEmpty && (k == .list || k == .table) && !isBox(lines[index]) {
            var result = lines
            result[index] = marked(lines[index], "out")
            if k == .list {
                var next = index + 1
                while next < result.count && kind(result[next]) == .detail { next += 1 }
                result.replaceSubrange((index + 1)..<next, with: ["  \(why)"])
            }
            return Outcome(md: joined(result))
        }
        var next = index + 1
        if k == .list { while next < lines.count && kind(lines[next]) == .detail { next += 1 } }
        if k == .open {
            while next < lines.count && kind(lines[next]) != .close { next += 1 }
            next = min(next + 1, lines.count)
        }
        return Outcome(md: joined(Array(lines[..<index]) + Array(lines[next...])))
    }

    /// `note_tick`: an open box first, else any box; every box loses `{now}`; the box is ticked; `next`, an open box, gets `{now}`.
    public static func tick(_ note: String, item: String, next: String) -> Outcome {
        let lines = lines(note)
        guard let index = find(lines, item, only: isOpenBox) ?? find(lines, item, only: isBox) else {
            let boxes = lines.filter(isBox).map(loose)
            return Outcome(md: note, error: "No plan box like \"\(cut(item, 60))\". Boxes: \(boxes.isEmpty ? "(none)" : boxes.joined(separator: " \u{B7} "))")
        }
        var result = lines.map { isBox($0) ? replacingFirst("\\s*\\{now\\}\\s*$", in: $0, with: "", caseInsensitive: true) : $0 }
        result[index] = replacingFirst("\\[ \\]", in: result[index], with: "[x]")
        if !next.isEmpty, let now = find(result, next, only: isOpenBox) { result[now] += " {now}" }
        return Outcome(md: joined(result))
    }

    /// A value for an attribute: `"` to `'`, braces dropped, trimmed.
    static func attribute(_ value: String) -> String {
        trim(value.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: ""))
    }

    /// `note_answer`: `> line {big="…" note="…"}` as the first quote of the first `##` page, else right under its heading; with no page,
    /// `## In short` is made under the title.
    public static func answer(_ note: String, line: String, big: String, aside: String) -> Outcome {
        guard !line.isEmpty else { return Outcome(md: note, error: "line is empty") }
        let attributes = [big.isEmpty ? nil : "big=\"\(attribute(big))\"", aside.isEmpty ? nil : "note=\"\(attribute(aside))\""].compactMap { $0 }
        let quote = "> \(trim(line.replacingOccurrences(of: "\n", with: " ")))" + (attributes.isEmpty ? "" : " {\(attributes.joined(separator: " "))}")
        var lines = lines(note)
        var page = lines.firstIndex { level($0) == 2 }
        if page == nil {
            let title = lines.firstIndex { level($0) == 1 } ?? -1
            lines = insert(lines, at: title + 1, ["## In short"])
            page = lines.firstIndex { level($0) == 2 }
        }
        guard let start = page else { return Outcome(md: note, error: "line is empty") }
        var stop = start + 1
        while stop < lines.count && level(lines[stop]) != 2 && level(lines[stop]) != 1 { stop += 1 }
        if let existing = (start + 1..<stop).first(where: { kind(lines[$0]) == .quote }) {
            lines[existing] = quote
            return Outcome(md: joined(lines))
        }
        return Outcome(md: joined(insert(lines, at: start + 1, [quote])))
    }

    // MARK: Around an edit

    /// Links to the model's own search results become their words; private-use citation marks go.
    public static func scrubbed(_ text: String) -> String {
        var value = replacing("\\[([^\\]\\n]+)\\]\\(turn\\d+(?:search|news|view|fetch|open|image|file)\\d+\\)", in: text, with: "$1")
        guard value.unicodeScalars.contains(where: { (0xE200...0xE2FF).contains($0.value) }) else { return value }
        value = replacing("[ \\t]*\u{E200}[^\u{E201}]*\u{E201}", in: value, with: "")
        value = replacing("[ \\t]*\u{E200}[^\u{E201}\\n]*$", in: value, with: "")
        return replacing("[\u{E200}-\u{E2FF}]", in: value, with: "")
    }

    /// What the page still needs, at most six.
    public static func lint(_ text: String) -> [String] {
        var found: [String] = []
        let lines = text.components(separatedBy: "\n")
        if !lines.contains(where: { matches("^# \\S", $0) }) { found.append("The note has no # title.") }
        let pages = lines.filter { matches("^## \\S", $0) }.count
        if pages > 4 { found.append("The note has \(pages) pages; no more than four (combine or drop the thinnest).") }
        for (index, raw) in lines.enumerated() {
            let value = trim(raw)
            guard let range = value.range(of: "^:::(tiles|chart|letter|review)\\b", options: .regularExpression) else { continue }
            if matches(":::\\s*$", String(value.dropFirst(3))) { continue }
            var next = index + 1
            while next < lines.count && trim(lines[next]).isEmpty { next += 1 }
            if next < lines.count && trim(lines[next]) == ":::" { found.append("A \(value[range]) block has nothing in it: add content or remove it.") }
        }
        var page = "the first page"
        var listCount = 0
        var paragraph = ""
        func close() {
            if paragraph.utf16.count > 260 {
                found.append("On \u{201C}\(page)\u{201D}, a paragraph is \(paragraph.utf16.count) characters long: keep it to two short sentences or fewer.")
            }
            paragraph = ""
        }
        for raw in lines + [""] {
            let value = trim(raw)
            if value.hasPrefix("## ") {
                close()
                page = trim(String(value.dropFirst(3)))
                listCount = 0
                continue
            }
            if matches("^([-*]|\\d+\\.) ", value) {
                close()
                listCount += 1
                if listCount == 7 { found.append("On \u{201C}\(page)\u{201D}, a list runs past six items: keep the five that matter, or make it a table.") }
                continue
            }
            listCount = 0
            if value.hasPrefix("|") {
                close()
                let columns = value.components(separatedBy: "|").count - 2
                if columns > 4 && !found.contains(where: { $0.contains("columns") }) {
                    found.append("On \u{201C}\(page)\u{201D}, a table has \(columns) columns: the page only fits four.")
                }
                continue
            }
            if value.isEmpty || matches("^(#|>|:|```)", value) {
                close()
                continue
            }
            paragraph = paragraph.isEmpty ? value : "\(paragraph) \(value)"
        }
        var unique: [String] = []
        for item in found where !unique.contains(item) { unique.append(item) }
        return Array(unique.prefix(6))
    }

    /// For a preview while `md` streams: the last line (still arriving) dropped, an open fence or `:::` block closed.
    public static func previewText(_ md: String) -> String {
        guard !md.isEmpty else { return "" }
        var lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        lines.removeLast()
        var block = false
        var fence = false
        for line in lines {
            let k = kind(line)
            if k == .fence { fence.toggle() } else if !fence && k == .open { block = true } else if !fence && k == .close { block = false }
        }
        if fence { lines.append("```") }
        if block { lines.append(":::") }
        return lines.joined(separator: "\n")
    }

    /// `outline`: the `#` and `##` lines.
    static func outline(_ text: String) -> String {
        text.components(separatedBy: "\n").filter { matches("^#{1,2} ", $0) }.joined(separator: " \u{B7} ")
    }

    /// Dispatch over the five edits.
    public static func edit(_ note: String, tool: String, arguments: [String: String]) -> Outcome {
        let value = { (key: String) in arguments[key] ?? "" }
        switch tool {
        case "note_add": return add(note, after: value("after"), md: value("md"))
        case "note_replace": return replace(note, find: value("find"), md: value("md"))
        case "note_remove": return remove(note, find: value("find"), why: value("why"))
        case "note_tick": return tick(note, item: value("item"), next: value("next"))
        case "note_answer": return answer(note, line: value("line"), big: value("big"), aside: value("aside"))
        default: return Outcome(md: note, error: "unknown op \(tool)")
        }
    }

    /// One call: the note to save (nil when nothing is saved) and the tool's result.
    public static func apply(tool: String, arguments: [String: String], note: String, isFirstRun: Bool) -> (saved: String?, result: String) {
        if tool == "note" {
            if isFirstRun && !trim(note).isEmpty {
                return (nil, "Error: your work is already on this page, and the user saw it being written. Edit it with note_add, note_replace, note_remove, note_tick and note_answer (several can go in one response), and keep every line that is still correct.")
            }
            let md = arguments["md"] ?? ""
            guard !trim(md).isEmpty else { return (nil, "Error: the note was empty.") }
            let saved = scrubbed(md.hasSuffix("\n") ? md : md + "\n")
            let problems = lint(saved)
            return (saved, problems.isEmpty ? "Saved; the user sees it." : "Saved; the user sees it. Before you finish, fix these:\n- " + problems.joined(separator: "\n- "))
        }
        let outcome = edit(note, tool: tool, arguments: arguments)
        if let error = outcome.error { return (nil, "Error: \(error)") }
        let saved = scrubbed(outcome.md)
        let problems = lint(saved)
        let made = outcome.note.map { " (\($0))" } ?? ""
        return (saved, "ok\(made). The note's pages: \(outline(saved))" + (problems.isEmpty ? "" : "\nOn the page now (fix before you finish): \(problems.joined(separator: " "))"))
    }
}
