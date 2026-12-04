import Foundation

/// The list of lines that will render badly, written beside the note.
public enum InkLint {
    public static let fileName = "note.problems"
    public static let header = "Lines that will render badly on the page (fix them the next time you save note.md):"

    public static let maxPages = 4
    public static let maxNowMarks = 1
    public static let maxParagraphCharacters = 260
    public static let maxBigCharacters = 12 // `< 0xd` passes
    public static let maxListItems = 6
    public static let maxTableColumns = 4
    /// (`0x22 < count`), the `first(where:)` over the table's cells flattened by. Characters only, no word rule.
    public static let maxTableCellCharacters = 34

    private static let rawTokens = ["::", "](", "**", "`", "{", "}", "<"]

    /// Empty when the page is clean, in which case the file must not exist.
    public static func problems(in document: InkDocument) -> [String] {
        var problems: [String] = []
        if document.title == nil {
            problems.append("# title: open with a title of two to four words.")
        }
        if document.pages.count > maxPages {
            problems.append("\(document.pages.count) pages: merge or cut the thinnest.")
        }
        let nowCount = document.pages.flatMap(\.blocks).flatMap(\.items).filter { $0.mark == .now }.count
        if nowCount > maxNowMarks {
            problems.append("{now} on \(nowCount) lines: keep it on one step.")
        }
        for page in document.pages {
            for block in page.blocks {
                problems.append(contentsOf: blockProblems(block))
            }
        }
        return problems
    }

    /// The file's contents, or nil when clean.
    public static func fileContents(for document: InkDocument) -> String? {
        let problems = problems(in: document)
        guard !problems.isEmpty else { return nil }
        return ([header] + problems.map { "- " + $0 }).joined(separator: "\n") + "\n"
    }

    private static func blockProblems(_ block: InkDocument.Block) -> [String] {
        var problems: [String] = []
        if let was = block.attributes["was"] {
            let known = InkAliases.knownObjectNames.joined(separator: ", ")
            problems.append("::\(was) isn't an object. Known objects: \(known).")
        }
        if block.kind != .code, block.kind != .drawing {
            problems.append(contentsOf: rawTokenProblems(block.text))
            for item in block.items {
                problems.append(contentsOf: rawTokenProblems(item.text))
                if let detail = item.detail { problems.append(contentsOf: rawTokenProblems(detail)) }
            }
        }
        switch block.kind {
        case .paragraph:
            if block.text.count > maxParagraphCharacters {
                problems.append("A paragraph is \(block.text.count) characters long: keep it to two short sentences or fewer.")
            }
        case .answer:
            if let big = block.attributes["big"], big.count > maxBigCharacters {
                problems.append("big=\"\(big)\" is too long: use a short number or name.")
            }
        case .list, .checklist, .numbered:
            if block.items.count > maxListItems {
                problems.append("A list has \(block.items.count) items: keep the five that matter.")
            }
        case .table:
            if block.columns.count > maxTableColumns {
                problems.append("A table has \(block.columns.count) columns: four at most.")
            }
            // Only the table's first long cell is named.
            if let cell = block.items.flatMap(\.cells).first(where: { $0.count > maxTableCellCharacters }) {
                problems.append("The table cell \u{201C}\(cell.replacingOccurrences(of: "\n", with: " "))\u{201D} is too long: a number or two or three words; the why goes under the table.")
            }
        case .ticket:
            if block.attribute("from") == nil, block.attribute("to") == nil {
                problems.append("::ticket[\(block.text)] has no from= or to=, so it isn't a ticket.")
            }
        case .photo:
            if block.attribute("query") == nil, block.attribute("path") == nil {
                problems.append("::photo[\(block.text)] needs query= or path=.")
            }
        default:
            break
        }
        return problems
    }

    private static func rawTokenProblems(_ text: String) -> [String] {
        let bare = InkInlineMarker.strip(text)
        for token in rawTokens where bare.contains(token) {
            return ["\"\(bare.prefix(60))\" shows \(token) as raw text."]
        }
        return []
    }
}
