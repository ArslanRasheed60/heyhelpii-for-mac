import Foundation
import ViewersKit

/// Reply block model (`HomeSpaceCoworkMarkdownBlock`). The parser's last pass makes `callout` from a quote, `checklist`
/// from a list of tick-box lines, `chart` from a code block labelled `chart` and `sources` from a "Sources" heading
/// over a list of links.
public enum HeyHelpiiMarkdownBlock: Equatable, Sendable, Identifiable {
    public enum ColumnAlignment: Equatable, Sendable { case leading, center, trailing }
    public enum CalloutKind: String, Equatable, Sendable { case note, tip, important, warning, caution }
    public struct ChecklistItem: Equatable, Sendable {
        public var isDone: Bool
        public var text: String
        public init(isDone: Bool, text: String) {
            self.isDone = isDone
            self.text = text
        }
    }
    public struct Source: Equatable, Sendable {
        public var title: String
        public var url: String
        public init(title: String, url: String) {
            self.title = title
            self.url = url
        }
    }

    case heading(level: Int, text: String)
    case paragraph(String)
    case bullets([String])
    case numbered([String])
    case code(language: String?, lines: [String])
    case quote(String)
    case table(headers: [String], alignments: [ColumnAlignment], rows: [[String]])
    case callout(kind: CalloutKind, text: String)
    case checklist([ChecklistItem])
    case chart(HeyHelpiiReplyChart)
    case sources([Source])
    case rule

    public var id: String {
        switch self {
        case .heading(let level, let text): "h\(level)-\(text)"
        case .paragraph(let text): "p-\(text)"
        case .bullets(let items): "ul-\(items.joined(separator: "|"))"
        case .numbered(let items): "ol-\(items.joined(separator: "|"))"
        case .code(_, let lines): "code-\(lines.joined(separator: "\n"))"
        case .quote(let text): "q-\(text)"
        case .table(let headers, _, let rows): "table-\(headers.joined(separator: "|"))-\(rows.count)"
        case .callout(_, let text): "callout-\(text)"
        case .checklist(let items): "check-\(items.map(\.text).joined(separator: "|"))"
        case .chart(let chart): "chart-\(chart.title ?? "")-\(chart.points.map { "\($0.label)=\($0.valueText)" }.joined(separator: "|"))"
        case .sources(let items): "sources-\(items.map(\.url).joined(separator: "|"))"
        case .rule: "hr"
        }
    }

    /// Consecutive prose blocks merge into one selectable text view.
    public var isProse: Bool {
        switch self {
        case .heading, .paragraph, .bullets, .numbered, .quote: true
        default: false
        }
    }
}

public enum HeyHelpiiMarkdownParser {
    private static let cache = NSCache<NSString, BlockBox>()

    private final class BlockBox {
        let blocks: [HeyHelpiiMarkdownBlock]
        init(_ blocks: [HeyHelpiiMarkdownBlock]) { self.blocks = blocks }
    }

    /// `HomeSpaceCoworkMarkdownCache`, keyed by text.
    public static func cachedBlocks(_ text: String) -> [HeyHelpiiMarkdownBlock] {
        if let hit = cache.object(forKey: text as NSString) { return hit.blocks }
        let blocks = parse(text)
        cache.setObject(BlockBox(blocks), forKey: text as NSString)
        return blocks
    }

    public static func parse(_ text: String) -> [HeyHelpiiMarkdownBlock] {
        // The model's citation markers come out first.
        let lines = ModelCitationCleaner.clean(text).components(separatedBy: "\n")
        var blocks: [HeyHelpiiMarkdownBlock] = []
        var paragraph: [String] = []
        var index = 0

        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph = []
            }
        }

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.isEmpty {
                flush()
                index += 1
                continue
            }
            if line.hasPrefix("```") {
                flush()
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                index += 1
                blocks.append(.code(language: language.isEmpty ? nil : language, lines: code))
                continue
            }
            if line == "---" || line == "***" || line == "___" {
                flush()
                blocks.append(.rule)
                index += 1
                continue
            }
            if let heading = heading(line) {
                flush()
                blocks.append(heading)
                index += 1
                continue
            }
            if line.hasPrefix(">") {
                flush()
                var quoted: [String] = []
                while index < lines.count {
                    let current = lines[index].trimmingCharacters(in: .whitespaces)
                    guard current.hasPrefix(">") else { break }
                    quoted.append(String(current.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.quote(quoted.joined(separator: "\n")))
                continue
            }
            if bullet(line) != nil {
                flush()
                var items: [String] = []
                while index < lines.count, let item = bullet(lines[index].trimmingCharacters(in: .whitespaces)) {
                    items.append(item)
                    index += 1
                }
                blocks.append(.bullets(items))
                continue
            }
            if numbered(line) != nil {
                flush()
                var items: [String] = []
                while index < lines.count, let item = numbered(lines[index].trimmingCharacters(in: .whitespaces)) {
                    items.append(item)
                    index += 1
                }
                blocks.append(.numbered(items))
                continue
            }
            if line.contains("|"), index + 1 < lines.count, let alignments = separatorAlignments(lines[index + 1]) {
                flush()
                let headers = cells(line)
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let current = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !current.isEmpty, current.contains("|") else { break }
                    rows.append(cells(current))
                    index += 1
                }
                blocks.append(.table(headers: headers, alignments: alignments, rows: rows))
                continue
            }
            paragraph.append(line)
            index += 1
        }
        flush()
        return HeyHelpiiReplyRichBlocks.enrich(blocks)
    }

    private static func heading(_ line: String) -> HeyHelpiiMarkdownBlock? {
        let level = line.prefix { $0 == "#" }.count
        guard level > 0, level <= 6, line.dropFirst(level).first == " " else { return nil }
        return .heading(level: level, text: line.dropFirst(level).trimmingCharacters(in: .whitespaces))
    }

    private static func bullet(_ line: String) -> String? {
        for marker in ["- ", "* ", "• ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func numbered(_ line: String) -> String? {
        let digits = line.prefix(while: \.isNumber)
        guard !digits.isEmpty else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return String(rest.dropFirst(2))
    }

    static func cells(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func separatorAlignments(_ line: String) -> [HeyHelpiiMarkdownBlock.ColumnAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-"), trimmed.contains("|") else { return nil }
        var result: [HeyHelpiiMarkdownBlock.ColumnAlignment] = []
        for cell in cells(trimmed) {
            guard cell.contains("---"), cell.allSatisfy({ $0 == "-" || $0 == ":" }) else { return nil }
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): result.append(.center)
            case (false, true): result.append(.trailing)
            default: result.append(.leading)
            }
        }
        return result
    }
}
