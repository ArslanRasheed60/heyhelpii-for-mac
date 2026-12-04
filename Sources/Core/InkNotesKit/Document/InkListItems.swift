import Foundation

/// One parsed list line: the item and which list it belongs to.
struct InkListLine: Equatable {
    var kind: InkDocument.Kind
    var item: InkDocument.Item
}

/// List lines and their marks.
enum InkListItems {
    private static let bullets = ["- ", "* ", "\u{2022} ", "+ "]
    private static let markPattern = #"\s*\{\s*(new|needs|done|pick|now|gone|out|ruled-out|ruledout|no|skip)\s*\}"#
    private static let trailingMarkRegex = try! NSRegularExpression(pattern: markPattern + "\\s*$", options: [.caseInsensitive])

    static func mark(named name: String) -> InkDocument.Mark? {
        switch name.inkTrimmedWhitespace.lowercased() {
        case "new": .new
        case "needs": .needs
        case "done": .done
        case "pick": .pick
        case "now": .now
        case "gone", "out", "ruled-out", "ruledout", "no", "skip": .gone
        default: nil
        }
    }

    /// Removes trailing `{mark}` groups and returns the last-read one.
    static func strippingTrailingMarks(_ text: String) -> (text: String, mark: InkDocument.Mark?) {
        var current = text
        var found: InkDocument.Mark?
        while let match = trailingMarkRegex.firstMatch(in: current, range: current.inkFullNSRange),
              let whole = Range(match.range, in: current), let group = Range(match.range(at: 1), in: current) {
            if found == nil { found = mark(named: String(current[group])) }
            current = String(current[..<whole.lowerBound])
        }
        return (current, found)
    }

    /// Returns the list line for `trimmed`, or nil when it is not a list line.
    static func parse(_ trimmed: String) -> InkListLine? {
        var kind = InkDocument.Kind.list
        var number: Int?
        var body: Substring
        if let bullet = bullets.first(where: { trimmed.hasPrefix($0) }) {
            body = trimmed.dropFirst(bullet.count)
        } else if let numbered = numberedPrefix(trimmed) {
            kind = .numbered
            number = numbered.number
            body = numbered.body
        } else {
            return nil
        }

        var isChecked: Bool?
        if body.hasPrefix("[ ] ") {
            isChecked = false
            body = body.dropFirst(4)
        } else if body.hasPrefix("[ ]") {
            isChecked = false
            body = body.dropFirst(3)
        } else if body.lowercased().hasPrefix("[x]") {
            isChecked = true
            body = body.dropFirst(3)
        }
        if isChecked != nil, kind == .list { kind = .checklist }

        // A `{mark}`-only prefix, as in `{new} text`.
        var prefixMark: InkDocument.Mark?
        if body.hasPrefix("{"), let close = body.firstIndex(of: "}"),
           let named = mark(named: String(body[body.index(after: body.startIndex)..<close])) {
            prefixMark = named
            body = body[body.index(after: close)...]
        }

        let stripped = InkAttributes.strip(String(body).inkTrimmedWhitespace)
        var attributes = stripped.attributes
        var text = stripped.text
        let marked = strippingTrailingMarks(text)
        text = marked.text
        // A mark read as a bare attribute key counts too (`{pick}` reaches the attribute parser first).
        var chosenMark = prefixMark ?? marked.mark
        if chosenMark == nil {
            for key in attributes.keys.sorted() where attributes[key]?.isEmpty == true {
                if let named = mark(named: key) {
                    chosenMark = named
                    attributes[key] = nil
                    break
                }
            }
        }

        // A first token `[text](http…)` becomes marked text with its URL.
        var url: String?
        if text.hasPrefix("["), let closeBracket = text.firstIndex(of: "]") {
            let afterBracket = text.index(after: closeBracket)
            if afterBracket < text.endIndex, text[afterBracket] == "(",
               let closeParen = text[afterBracket...].firstIndex(of: ")") {
                let candidate = String(text[text.index(after: afterBracket)..<closeParen])
                if candidate.hasPrefix("http") {
                    url = candidate
                    let label = text[text.index(after: text.startIndex)..<closeBracket]
                    let tail = text[text.index(after: closeParen)...]
                    text = "\(InkInlineMarker.linkOpen)\(label)\(InkInlineMarker.linkClose)\(tail)"
                }
            }
        }
        if url == nil, let attributeURL = attributes["url"], attributeURL.hasPrefix("http") { url = attributeURL }
        if url == nil { url = InkInline.extractingInlineLinks(text).firstURL }

        return InkListLine(kind: kind, item: InkDocument.Item(
            text: InkInline.clean(text), mark: chosenMark, isChecked: isChecked, url: url, number: number))
    }

    private static func numberedPrefix(_ trimmed: String) -> (number: Int, body: Substring)? {
        guard let separator = trimmed.firstIndex(where: { $0 == "." || $0 == ")" }), separator > trimmed.startIndex else { return nil }
        let digits = trimmed[..<separator]
        guard digits.count < 4, digits.allSatisfy(\.isNumber), let number = Int(digits) else { return nil }
        let afterSeparator = trimmed.index(after: separator)
        guard afterSeparator < trimmed.endIndex, trimmed[afterSeparator] == " " else { return nil }
        return (number, trimmed[trimmed.index(after: afterSeparator)...])
    }
}
