import Foundation

/// Line-based block parser.
public enum MarkdownViewerParser {
    static let maximumListIndentLevel = 5

    public static func parse(_ text: String) -> [MarkdownViewerBlock] {
        let lines = text.components(separatedBy: .newlines)
        var blocks: [MarkdownViewerBlock] = []
        var buffer: [String] = []
        var index = 0

        func flush() {
            guard !buffer.isEmpty else { return }
            blocks.append(.init(kind: .paragraph(inlineMarkdown: buffer.joined(separator: " "))))
            buffer.removeAll()
        }

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.isEmpty {
                flush()
                index += 1
                continue
            }

            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                let fence = String(line.prefix(3))
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                index += 1
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        index += 1
                        break
                    }
                    code.append(lines[index])
                    index += 1
                }
                blocks.append(.init(kind: .codeBlock(
                    language: language.isEmpty ? nil : language,
                    code: code.joined(separator: "\n")
                )))
                continue
            }

            if !buffer.isEmpty, let level = setextLevel(line) {
                blocks.append(.init(kind: .heading(level: level, inlineMarkdown: buffer.joined(separator: " "))))
                buffer.removeAll()
                index += 1
                continue
            }

            if let heading = atxHeading(line) {
                flush()
                blocks.append(.init(kind: .heading(level: heading.level, inlineMarkdown: heading.text)))
                index += 1
                continue
            }

            if isRule(line) {
                flush()
                blocks.append(.init(kind: .horizontalRule))
                index += 1
                continue
            }

            if line.hasPrefix(">") {
                flush()
                var quoted: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }
                    var content = candidate.dropFirst()
                    if content.first == " " { content = content.dropFirst() }
                    quoted.append(String(content))
                    index += 1
                }
                blocks.append(.init(kind: .blockquote(childBlocks: parse(quoted.joined(separator: "\n")))))
                continue
            }

            if line.contains("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) {
                flush()
                let header = tableCells(line)
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !candidate.isEmpty, candidate.contains("|") else { break }
                    rows.append(tableCells(candidate))
                    index += 1
                }
                blocks.append(.init(kind: .table(headerCells: header, rows: rows)))
                continue
            }

            if listItem(raw) != nil {
                flush()
                var items: [MarkdownViewerListItem] = []
                while index < lines.count {
                    let candidate = lines[index]
                    if candidate.trimmingCharacters(in: .whitespaces).isEmpty {
                        var next = index + 1
                        while next < lines.count, lines[next].trimmingCharacters(in: .whitespaces).isEmpty {
                            next += 1
                        }
                        guard next < lines.count, listItem(lines[next]) != nil else { break }
                        index = next
                        continue
                    }
                    if let item = listItem(candidate) {
                        items.append(item)
                    } else if candidate.hasPrefix("  "), !items.isEmpty {
                        let continuation = candidate.trimmingCharacters(in: .whitespaces)
                        items[items.count - 1].inlineMarkdown += " " + continuation
                    } else {
                        break
                    }
                    index += 1
                }
                blocks.append(.init(kind: .list(items: items)))
                continue
            }

            if let image = wholeLineImage(line) {
                flush()
                blocks.append(.init(kind: .image(alternateText: image.alt, source: image.source)))
                index += 1
                continue
            }

            buffer.append(raw)
            index += 1
        }
        flush()
        return blocks
    }

    static func setextLevel(_ line: String) -> Int? {
        guard line.count >= 2 else { return nil }
        if line.allSatisfy({ $0 == "=" }) { return 1 }
        if line.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    static func atxHeading(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var text = String(rest).trimmingCharacters(in: .whitespaces)
        while let last = text.last, last == "#" || last.isWhitespace { text.removeLast() }
        return (hashes, text)
    }

    static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    static func isTableSeparator(_ rawLine: String) -> Bool {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard line.contains("-"), line.contains("|") || line.hasPrefix(":") else { return false }
        return line.allSatisfy { "|-: ".contains($0) }
    }

    static func tableCells(_ rawLine: String) -> [String] {
        var line = Substring(rawLine.trimmingCharacters(in: .whitespaces))
        if line.first == "|" { line = line.dropFirst() }
        if line.last == "|" { line = line.dropLast() }
        return line.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func listItem(_ rawLine: String) -> MarkdownViewerListItem? {
        var width = 0
        var rest = Substring(rawLine)
        while let first = rest.first, first == " " || first == "\t" {
            width += first == " " ? 1 : 4
            rest = rest.dropFirst()
        }

        var ordinal: String?
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            rest = rest.dropFirst(2)
        } else {
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty else { return nil }
            let after = rest.dropFirst(digits.count)
            guard let marker = after.first, marker == "." || marker == ")", after.dropFirst().first == " " else {
                return nil
            }
            ordinal = digits + "."  // the label always uses a dot, even after `)`
            rest = after.dropFirst(2)
        }

        var checkbox: Bool?
        let lowered = rest.prefix(4).lowercased()
        if lowered == "[ ] " {
            checkbox = false
            rest = rest.dropFirst(4)
        } else if lowered == "[x] " {
            checkbox = true
            rest = rest.dropFirst(4)
        }

        return MarkdownViewerListItem(
            indentLevel: min(width / 2, maximumListIndentLevel),
            ordinalLabel: ordinal,
            checkboxState: checkbox,
            inlineMarkdown: String(rest)
        )
    }

    private static let imageExpression = try! NSRegularExpression(
        pattern: #"^!\[([^\]]*)\]\(\s*(\S+?)(?:\s+"[^"]*")?\s*\)$"#
    )

    static func wholeLineImage(_ line: String) -> (alt: String, source: String)? {
        let range = NSRange(line.startIndex..., in: line)
        guard imageExpression.firstMatch(in: line, range: range) != nil,
              let altEnd = line.firstIndex(of: "]")
        else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<altEnd])
        let opening = line.index(altEnd, offsetBy: 2)
        let inner = line[opening..<line.index(before: line.endIndex)]
        guard let source = inner.split(whereSeparator: \.isWhitespace).first else { return nil }
        return (alt, String(source))
    }

    /// Callout test: the first child paragraph opens with one of the labelled bold markers.
    static func isCallout(_ children: [MarkdownViewerBlock]) -> Bool {
        guard case .paragraph(let text)? = children.first?.kind else { return false }
        let start = text.prefix(24).lowercased()
        return ["**note** ·", "**tip** ·", "**important** ·", "**warning** ·", "**caution** ·"]
            .contains { start.hasPrefix($0) }
    }
}
