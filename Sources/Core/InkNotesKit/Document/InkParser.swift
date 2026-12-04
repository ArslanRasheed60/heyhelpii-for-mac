import Foundation

public enum InkParser {
    /// Parses a note. `isPartial` is a streamed preview: the unfinished last line is held back.
    public static func parse(_ text: String, isPartial: Bool = false) -> InkDocument {
        var builder = Builder()
        var lines = lex(text)
        if isPartial, !text.hasSuffix("\n") { trimPartialTail(&lines) }

        var index = 0
        while index < lines.count {
            let raw = lines[index]
            let line = raw.inkTrimmedWhitespace
            index += 1
            if line.isEmpty {
                builder.flushParagraph()
            } else if line.hasPrefix("```") {
                builder.flushParagraph()
                index = parseFence(language: String(line.dropFirst(3)), lines: lines, from: index, into: &builder)
            } else if line.hasPrefix(":::") {
                builder.flushParagraph()
                index = parseContainer(line: line, lines: lines, from: index, isPartial: isPartial, into: &builder)
            } else if (line.hasPrefix("- ::") || line.hasPrefix("* ::")) && !line.hasPrefix("- :::") {
                builder.flushParagraph()
                appendDirective(String(line.dropFirst(4)), into: &builder)
            } else if line.hasPrefix("::") {
                builder.flushParagraph()
                appendDirective(String(line.dropFirst(2)), into: &builder)
            } else if line.hasPrefix("# ") {
                builder.flushParagraph()
                let title = InkInline.clean(InkAttributes.strip(String(line.dropFirst(2))).text)
                if builder.document.title == nil {
                    builder.document.title = title
                } else {
                    builder.append(InkDocument.Block(kind: .heading, text: title))
                }
            } else if line.hasPrefix("## ") {
                builder.flushParagraph()
                let stripped = InkAttributes.strip(String(line.dropFirst(3)))
                let isBoard = stripped.attributes["board"] != nil || stripped.attributes["layout"] == "board"
                builder.startPage(name: InkInline.clean(stripped.text), isBoard: isBoard)
            } else if line.hasPrefix("### ") || line.hasPrefix("#### ") {
                builder.flushParagraph()
                let text = line.drop(while: { $0 == "#" }).description.inkTrimmedWhitespace
                builder.append(InkDocument.Block(kind: .heading, text: InkInline.clean(text)))
            } else if line == "---" || line == "***" || line == "___" {
                builder.flushParagraph()
                builder.append(InkDocument.Block(kind: .rule))
            } else if line.hasPrefix(">") {
                builder.flushParagraph()
                index = parseAnswer(first: line, lines: lines, from: index, into: &builder)
            } else if line.hasPrefix("|") {
                builder.flushParagraph()
                var rows = [line]
                while index < lines.count {
                    let next = lines[index].inkTrimmedWhitespace
                    guard next.hasPrefix("|") else { break }
                    rows.append(next)
                    index += 1
                }
                builder.append(InkTables.block(lines: rows))
            } else if let first = InkListItems.parse(line) {
                builder.flushParagraph()
                index = parseList(first: first, lines: lines, from: index, into: &builder)
            } else {
                builder.paragraph.append(line)
            }
        }
        builder.flushParagraph()
        return builder.document
    }

    // MARK: Lexing

    /// `\r\n` becomes `\n`, the text splits on `\n`, then each directive line that packs several `::x{…} ::y{…}` splits
    /// into one line per directive.
    static func lex(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .flatMap(splitPackedDirectives)
    }

    private static func splitPackedDirectives(_ line: String) -> [String] {
        let trimmed = line.inkTrimmedWhitespace
        guard trimmed.hasPrefix("::"), !trimmed.hasPrefix(":::"), trimmed.contains("} ::") else { return [line] }
        let parts = trimmed.components(separatedBy: "} ::")
        return parts.enumerated().map { index, part in
            var piece = index == 0 ? part : "::" + part
            if index != parts.count - 1, !piece.hasSuffix("}") { piece += "}" }
            return piece
        }
    }

    /// Step 3: the unfinished tail of a streamed note.
    private static func trimPartialTail(_ lines: inout [String]) {
        guard let last = lines.last else { return }
        lines.removeLast()
        let trimmed = last.inkTrimmedWhitespace
        let isHeldBack = trimmed.hasPrefix("::") || trimmed.hasPrefix("|") || trimmed.hasPrefix("```")
            || trimmed.hasPrefix("#") || trimmed.hasPrefix("[") || trimmed.contains("{") || !trimmed.contains(" ")
        guard !isHeldBack, let lastSpace = last.lastIndex(of: " ") else { return }
        let cut = String(last[..<lastSpace])
        let cutTrimmed = cut.inkTrimmedWhitespace
        guard !cutTrimmed.isEmpty else { return }
        // A list line that no longer parses after the cut stays removed.
        let wasListLine = InkListItems.parse(trimmed) != nil
        if wasListLine, InkListItems.parse(cutTrimmed) == nil { return }
        lines.append(cut)
    }

    // MARK: Fences

    private static func parseFence(language: String, lines: [String], from start: Int, into builder: inout Builder) -> Int {
        let lang = language.inkTrimmedWhitespace.lowercased()
        var index = start
        var body: [String] = []
        while index < lines.count {
            let raw = lines[index]
            index += 1
            if raw.inkTrimmedWhitespace.hasPrefix("```") { break }
            body.append(raw)
        }
        let text = body.joined(separator: "\n")
        if lang == "draw" || lang == "sketch" {
            builder.append(InkDocument.Block(kind: .drawing, text: text, attributes: ["lang": "sketch"]))
        } else {
            builder.append(InkDocument.Block(kind: .code, text: text, attributes: lang.isEmpty ? [:] : ["lang": lang]))
        }
        return index
    }

    // MARK: Directives

    /// Alias table; an unknown name becomes a paragraph with `was=<name>`.
    private static func appendDirective(_ rest: String, into builder: inout Builder) {
        let header = InkDirectiveHeader(line: rest)
        if let kind = InkAliases.single[header.name] {
            builder.append(InkDocument.Block(kind: kind, text: header.label, attributes: header.attributes))
        } else {
            var attributes = header.attributes
            if !header.name.isEmpty { attributes["was"] = header.name }
            builder.append(InkDocument.Block(kind: .paragraph, text: header.label, attributes: attributes))
        }
    }

    /// Body collection. A body ends at an exact `:::`. An unclosed one also ends at the next `# `, `## `,
    /// `:::x`, or (outside tiles) the next `::` line. In a closed non-tile container single `::` lines are set
    /// aside and emitted after it.
    private static func parseContainer(line: String, lines: [String], from start: Int, isPartial: Bool, into builder: inout Builder) -> Int {
        let rest = String(line.dropFirst(3)).inkTrimmedWhitespace
        guard !rest.isEmpty else { return start }
        let header = InkDirectiveHeader(line: rest)
        let isTiles = InkAliases.tiles.contains(header.name)
        let closes = closesAhead(lines: lines, from: start, isPartial: isPartial)

        var index = start
        var body: [String] = []
        var setAside: [String] = []
        while index < lines.count {
            let raw = lines[index]
            let trimmed = raw.inkTrimmedWhitespace
            if trimmed == ":::" {
                index += 1
                break
            }
            let isSingleDirective = trimmed.hasPrefix("::") && !trimmed.hasPrefix(":::")
            if !isTiles, closes, isSingleDirective {
                setAside.append(trimmed)
                index += 1
                continue
            }
            let isNewSection = trimmed.hasPrefix("# ") || trimmed.hasPrefix("## ") || (trimmed.hasPrefix(":::") && trimmed.count > 3)
            if isNewSection || (!isTiles && isSingleDirective) { break }
            body.append(raw)
            index += 1
        }

        for block in InkContainers.blocks(header: header, body: body, isPartial: isPartial, tileStrip: &builder.tileStrips) {
            builder.append(block)
        }
        for single in setAside {
            appendDirective(String(single.dropFirst(2)), into: &builder)
        }
        return index
    }

    /// Whether a closing `:::` comes before the next section. Running out of lines counts as closing only while
    /// streaming, because the rest may still arrive.
    private static func closesAhead(lines: [String], from start: Int, isPartial: Bool) -> Bool {
        var index = start
        while index < lines.count {
            let trimmed = lines[index].inkTrimmedWhitespace
            if trimmed == ":::" { return true }
            if trimmed.hasPrefix("# ") || trimmed.hasPrefix("## ") || (trimmed.hasPrefix(":::") && trimmed.count > 3) { return false }
            index += 1
        }
        return isPartial
    }

    // MARK: Answer and quote

    /// Consecutive `>` lines join with a space. Answer when it opens the only page, or carries `big`.
    private static func parseAnswer(first: String, lines: [String], from start: Int, into builder: inout Builder) -> Int {
        var parts = [String(first.dropFirst()).inkTrimmedWhitespace]
        var index = start
        while index < lines.count {
            let next = lines[index].inkTrimmedWhitespace
            guard next.hasPrefix(">") else { break }
            parts.append(String(next.dropFirst()).inkTrimmedWhitespace)
            index += 1
        }
        let stripped = InkAttributes.strip(parts.joined(separator: " "))
        let pages = builder.document.pages
        let opensOnlyPage = pages.count <= 1 && (pages.last?.blocks.isEmpty ?? true)
        let kind: InkDocument.Kind = opensOnlyPage || stripped.attributes["big"] != nil ? .answer : .quote
        builder.append(InkDocument.Block(kind: kind, text: InkInline.clean(stripped.text), attributes: stripped.attributes))
        return index
    }

    // MARK: Lists

    /// A list runs through same-kind lines. A blank line continues it only when the next line is a
    /// same-kind item. Indented lines become the item's detail, joined with a space.
    private static func parseList(first: InkListLine, lines: [String], from start: Int, into builder: inout Builder) -> Int {
        var items = [first.item]
        var details: [[String]] = [[]]
        var index = start
        while index < lines.count {
            let raw = lines[index]
            let trimmed = raw.inkTrimmedWhitespace
            if trimmed.isEmpty {
                let next = index + 1
                if next < lines.count, let following = InkListItems.parse(lines[next].inkTrimmedWhitespace), following.kind == first.kind {
                    index += 1
                    continue
                }
                break
            }
            let isIndented = raw.hasPrefix("  ") || raw.hasPrefix("\t")
            if !isIndented {
                guard let listed = InkListItems.parse(trimmed), listed.kind == first.kind else { break }
                items.append(listed.item)
                details.append([])
                index += 1
                continue
            }
            let detail = InkListItems.parse(trimmed)?.item.text ?? InkInline.clean(trimmed)
            details[details.count - 1].append(detail)
            index += 1
        }
        let finished = zip(items, details).prefix(InkDocumentLimits.maxListItems).map { item, lines -> InkDocument.Item in
            var item = item
            if !lines.isEmpty { item.detail = lines.joined(separator: " ") }
            return item
        }
        builder.append(InkDocument.Block(kind: first.kind, items: Array(finished)))
        return index
    }

    // MARK: Builder

    private struct Builder {
        var document = InkDocument()
        var paragraph: [String] = []
        var tileStrips = 0

        /// The first block makes the default page; a full page drops the block.
        mutating func append(_ block: InkDocument.Block) {
            if document.pages.isEmpty {
                document.pages.append(InkDocument.Page(name: InkDocumentLimits.defaultFirstPageName))
            }
            let last = document.pages.count - 1
            if document.pages[last].blocks.count < InkDocumentLimits.maxBlocksPerPage {
                document.pages[last].blocks.append(block)
            }
        }

        /// Renames an empty only-page, else appends up to the cap.
        mutating func startPage(name: String, isBoard: Bool) {
            if let last = document.pages.last, last.blocks.isEmpty, document.pages.count == 1 {
                document.pages[0] = InkDocument.Page(name: name.isEmpty ? "Page 1" : name, isBoard: isBoard)
                return
            }
            guard document.pages.count < InkDocumentLimits.maxPages else { return }
            let resolved = name.isEmpty ? "Page \(document.pages.count + 1)" : name
            document.pages.append(InkDocument.Page(name: resolved, isBoard: isBoard))
        }

        /// Link-only lines become link blocks between paragraphs.
        mutating func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let lines = paragraph
            paragraph = []
            var run: [String] = []
            for line in lines {
                if let links = InkInline.linkOnlyLine(line) {
                    emitParagraph(run)
                    run = []
                    for link in links {
                        append(InkDocument.Block(kind: .link, text: InkInline.clean(link.label), attributes: ["url": link.url]))
                    }
                } else {
                    run.append(line)
                }
            }
            emitParagraph(run)
        }

        /// Lines join with a space when every line but the last runs past 63 characters (wrapped prose), else with a
        /// newline.
        private mutating func emitParagraph(_ lines: [String]) {
            guard !lines.isEmpty else { return }
            let wrapped = lines.count < 2 || lines.dropLast().allSatisfy { $0.count > 63 }
            let joined = lines.joined(separator: wrapped ? " " : "\n")
            let linked = InkInline.extractingInlineLinks(joined)
            let stripped = InkAttributes.strip(joined)
            var attributes = stripped.attributes
            if let url = linked.firstURL, attributes["url"] == nil { attributes["url"] = url }
            append(InkDocument.Block(kind: .paragraph, text: InkInline.clean(stripped.text), attributes: attributes))
        }
    }
}
