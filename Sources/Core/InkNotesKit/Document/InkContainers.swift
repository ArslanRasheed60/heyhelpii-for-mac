import Foundation

enum InkContainers {
    private static let dayRegex = try! NSRegularExpression(pattern: #"^((?:\d{1,2}(?::\d{2})?\s*(?:am|pm|AM|PM)?)(?:\s*[–-]\s*\d{1,2}(?::\d{2})?\s*(?:am|pm|AM|PM)?)?|(?:Morning|Afternoon|Evening|Night|Lunch|Dinner|Breakfast))\s*(?:[:–-])?\s+"#)

    private static let receiptSeparators = [" | ", ": ", " \u{2026} ", "...", " \u{2014} ", " - ", "\t"]
    private static let gallerySeparators = [" \u{2014} ", " \u{2013} ", " - "]

    /// Blocks produced by one container. Tile children come back as several blocks.
    static func blocks(header: InkDirectiveHeader, body: [String], isPartial: Bool, tileStrip: inout Int) -> [InkDocument.Block] {
        if InkAliases.tiles.contains(header.name) {
            tileStrip += 1
            return tileChildren(strip: tileStrip, body: body, isPartial: isPartial)
        }
        guard let kind = InkAliases.container[header.name] else {
            return [unknownContainer(header: header, body: body)]
        }
        return [block(kind: kind, header: header, body: body, isPartial: isPartial)]
    }

    private static func block(kind: InkDocument.Kind, header: InkDirectiveHeader, body: [String], isPartial: Bool) -> InkDocument.Block {
        var block = InkDocument.Block(kind: kind, text: header.label, attributes: header.attributes)
        let lines = body.map(\.inkTrimmedWhitespace).filter { !$0.isEmpty }
        switch kind {
        case .receipt:
            block.items = capped(lines.map(receiptItem))
        case .day:
            block.items = capped(lines.map(dayItem))
        case .chart, .criteria, .pipeline, .form:
            block.items = capped(lines.map(keyValueItem))
        case .gallery:
            block.items = capped(lines.map(galleryItem))
        case .letter:
            block.text = body.joined(separator: "\n").inkTrimmedWhitespaceAndNewlines
            block.attributes["label"] = header.label.isEmpty ? nil : header.label
        case .drawing:
            block.attributes["lang"] = "sketch"
            block.attributes["caption"] = header.label.isEmpty ? nil : header.label
            block.text = body.joined(separator: "\n")
        case .sticky, .question:
            let joined = lines.joined(separator: " ")
            if !joined.isEmpty { block.text = header.label.isEmpty ? InkInline.clean(joined) : header.label + " " + InkInline.clean(joined) }
        case .review:
            block.items = reparsedItems(promoting: body, checklist: true, isPartial: isPartial, promoteOnlyInCheck: true)
        case .items:
            block.items = reparsedItems(promoting: body, checklist: false, isPartial: isPartial, promoteOnlyInCheck: false)
        case .todo:
            block.items = reparsedItems(promoting: body, checklist: true, isPartial: isPartial, promoteOnlyInCheck: false)
        case .quiz:
            block.items = capped(quizCards(lines))
        case .spark:
            applySparkBody(lines, to: &block)
        default:
            block.text = lines.joined(separator: " ")
        }
        return block
    }

    private static func capped(_ items: [InkDocument.Item]) -> [InkDocument.Item] {
        Array(items.prefix(InkDocumentLimits.maxListItems))
    }

    private static func unknownContainer(header: InkDirectiveHeader, body: [String]) -> InkDocument.Block {
        var attributes = header.attributes
        attributes["was"] = header.name
        let joined = body.map(\.inkTrimmedWhitespace).filter { !$0.isEmpty }.joined(separator: " ")
        let text = [header.label, InkInline.clean(joined)].filter { !$0.isEmpty }.joined(separator: " ")
        return InkDocument.Block(kind: .paragraph, text: text, attributes: attributes)
    }

    /// The kinds a strip tags. Any other child joins the page untagged.
    private static let tileKinds: Set<InkDocument.Kind> = [.figure, .spark, .status, .progress, .tally, .streak, .countdown]

    /// The children of the last parsed page join the current page.
    private static func tileChildren(strip: Int, body: [String], isPartial: Bool) -> [InkDocument.Block] {
        let parsed = InkParser.parse(body.joined(separator: "\n") + (isPartial ? "" : "\n"), isPartial: isPartial)
        return (parsed.pages.last?.blocks ?? []).map { child in
            var tagged = child
            if tileKinds.contains(child.kind) || child.kind == .paragraph {
                tagged.attributes["_tiles"] = String(strip)
            }
            return tagged
        }
    }

    // MARK: Line parsers

    /// The line stripped of list punctuation, and its mark and attributes.
    private static func unpack(_ line: String) -> (text: String, mark: InkDocument.Mark?, attributes: [String: String], url: String?) {
        var text = line
        var mark: InkDocument.Mark?
        var url: String?
        if let listed = InkListItems.parse(line) {
            text = rawText(of: line)
            mark = listed.item.mark
            url = listed.item.url
        }
        let stripped = InkAttributes.strip(text)
        text = stripped.text
        var attributes = stripped.attributes
        let trailing = InkListItems.strippingTrailingMarks(text)
        text = trailing.text
        if mark == nil { mark = trailing.mark }
        if mark == nil {
            for key in attributes.keys.sorted() where attributes[key]?.isEmpty == true {
                if let named = InkListItems.mark(named: key) {
                    mark = named
                    attributes[key] = nil
                    break
                }
            }
        }
        return (text.inkTrimmedWhitespace, mark, attributes, url)
    }

    /// The text after a bullet or number and checkbox, before cleaning.
    private static func rawText(of line: String) -> String {
        var body = Substring(line)
        for bullet in ["- ", "* ", "\u{2022} ", "+ "] where body.hasPrefix(bullet) {
            body = body.dropFirst(bullet.count)
            break
        }
        if let separator = body.firstIndex(where: { $0 == "." || $0 == ")" }), separator > body.startIndex,
           body[..<separator].allSatisfy(\.isNumber), body.index(after: separator) < body.endIndex,
           body[body.index(after: separator)] == " " {
            body = body[body.index(separator, offsetBy: 2)...]
        }
        if body.hasPrefix("[ ] ") { body = body.dropFirst(4) } else if body.hasPrefix("[ ]") || body.lowercased().hasPrefix("[x]") { body = body.dropFirst(3) }
        return String(body).inkTrimmedWhitespace
    }

    /// Split on the first of the separators.
    private static func receiptItem(_ line: String) -> InkDocument.Item {
        let unpacked = unpack(line)
        for separator in receiptSeparators {
            if let range = unpacked.text.range(of: separator) {
                let name = String(unpacked.text[..<range.lowerBound]).inkTrimmedWhitespace
                let amount = String(unpacked.text[range.upperBound...]).inkTrimmedWhitespace
                if !name.isEmpty, !amount.isEmpty {
                    let cleanName = InkInline.clean(name)
                    return InkDocument.Item(text: cleanName, detail: InkInline.clean(amount), cells: [cleanName, InkInline.clean(amount)], mark: unpacked.mark)
                }
            }
        }
        let cleanText = InkInline.clean(unpacked.text)
        return InkDocument.Item(text: cleanText, cells: [cleanText], mark: unpacked.mark)
    }

    /// Item text is what, detail is the time.
    private static func dayItem(_ line: String) -> InkDocument.Item {
        let unpacked = unpack(line)
        let text = unpacked.text
        if let match = dayRegex.firstMatch(in: text, range: text.inkFullNSRange),
           let whole = Range(match.range, in: text), let time = Range(match.range(at: 1), in: text) {
            let what = InkInline.clean(String(text[whole.upperBound...]))
            let when = String(text[time]).inkTrimmedWhitespace
            return InkDocument.Item(text: what, detail: when, cells: [what], mark: unpacked.mark)
        }
        let cleanText = InkInline.clean(text)
        return InkDocument.Item(text: cleanText, cells: [cleanText], mark: unpacked.mark)
    }

    private static func keyValueItem(_ line: String) -> InkDocument.Item {
        let unpacked = unpack(line)
        let text = unpacked.text
        if let colon = text.range(of: ":") {
            let name = InkInline.clean(String(text[..<colon.lowerBound]))
            let value = String(text[colon.upperBound...]).inkTrimmedWhitespace
            return InkDocument.Item(text: name, detail: value.isEmpty ? nil : InkInline.clean(value), cells: [name], mark: unpacked.mark)
        }
        let cleanText = InkInline.clean(text)
        return InkDocument.Item(text: cleanText, cells: [cleanText], mark: unpacked.mark)
    }

    /// A path or URL, then a caption after a dash. Item text is the caption, or the file name, and `url` is the path or
    /// link. `{path=…}` and `{url=…}` also supply it.
    private static func galleryItem(_ line: String) -> InkDocument.Item {
        let unpacked = unpack(line)
        var location = unpacked.attributes["path"] ?? unpacked.attributes["url"]
        var caption = ""
        if location != nil {
            caption = unpacked.text
        } else {
            var head = unpacked.text
            for separator in gallerySeparators {
                if let range = unpacked.text.range(of: separator) {
                    head = String(unpacked.text[..<range.lowerBound]).inkTrimmedWhitespace
                    caption = String(unpacked.text[range.upperBound...]).inkTrimmedWhitespace
                    break
                }
            }
            location = head
        }
        let label = caption.isEmpty ? (location ?? "") : caption
        return InkDocument.Item(text: InkInline.clean(label), cells: [location ?? ""], mark: unpacked.mark, url: location)
    }

    /// `q:`/`question:` starts a card, `a:`/`answer:` gives its answer; ` | ` splits one line.
    private static func quizCards(_ lines: [String]) -> [InkDocument.Item] {
        var cards: [InkDocument.Item] = []
        func value(_ line: String, prefixes: [String]) -> String? {
            let lowered = line.lowercased()
            for prefix in prefixes where lowered.hasPrefix(prefix) {
                return String(line.dropFirst(prefix.count)).inkTrimmedWhitespace
            }
            return nil
        }
        for raw in lines {
            let line = rawText(of: raw)
            if let question = value(line, prefixes: ["q:", "question:"]) {
                if let bar = question.range(of: " | ") {
                    let front = String(question[..<bar.lowerBound]).inkTrimmedWhitespace
                    var back = String(question[bar.upperBound...]).inkTrimmedWhitespace
                    back = value(back, prefixes: ["a:", "answer:"]) ?? back
                    cards.append(InkDocument.Item(text: InkInline.clean(front), detail: InkInline.clean(back)))
                } else {
                    cards.append(InkDocument.Item(text: InkInline.clean(question)))
                }
            } else if let answer = value(line, prefixes: ["a:", "answer:"]), !cards.isEmpty {
                let existing = cards[cards.count - 1].detail
                let cleaned = InkInline.clean(answer)
                cards[cards.count - 1].detail = existing.map { $0 + " " + cleaned } ?? cleaned
            } else if let bar = line.range(of: " | ") {
                cards.append(InkDocument.Item(
                    text: InkInline.clean(String(line[..<bar.lowerBound])),
                    detail: InkInline.clean(String(line[bar.upperBound...]))))
            } else if !cards.isEmpty {
                let cleaned = InkInline.clean(line)
                if let existing = cards[cards.count - 1].detail {
                    cards[cards.count - 1].detail = existing + " " + cleaned
                } else {
                    cards[cards.count - 1].text += " " + cleaned
                }
            } else {
                cards.append(InkDocument.Item(text: InkInline.clean(line)))
            }
        }
        return cards
    }

    /// Body lines become `values` and `labels`, joined with `, `.
    private static func applySparkBody(_ lines: [String], to block: inout InkDocument.Block) {
        guard !lines.isEmpty else { return }
        var values: [String] = []
        var labels: [String] = []
        for raw in lines {
            let line = rawText(of: raw)
            if let colon = line.range(of: ":") {
                labels.append(String(line[..<colon.lowerBound]).inkTrimmedWhitespace)
                values.append(String(line[colon.upperBound...]).inkTrimmedWhitespace)
            } else {
                values.append(line)
            }
        }
        if block.attributes["values"] == nil { block.attributes["values"] = values.joined(separator: ", ") }
        if block.attributes["labels"] == nil, !labels.isEmpty { block.attributes["labels"] = labels.joined(separator: ", ") }
    }

    private static func reparsedItems(promoting body: [String], checklist: Bool, isPartial: Bool, promoteOnlyInCheck: Bool) -> [InkDocument.Item] {
        let promoted = body.map { raw -> String in
            let trimmed = raw.inkTrimmedWhitespace
            let isIndented = raw.hasPrefix("  ") || raw.hasPrefix("\t")
            guard !trimmed.isEmpty, !isIndented, InkListItems.parse(trimmed) == nil else { return raw }
            return (checklist ? "- [ ] " : "- ") + trimmed
        }
        let parsed = InkParser.parse(promoted.joined(separator: "\n") + (isPartial ? "" : "\n"), isPartial: isPartial)
        let items = parsed.pages.flatMap(\.blocks).flatMap(\.items)
        return capped(items)
    }
}
