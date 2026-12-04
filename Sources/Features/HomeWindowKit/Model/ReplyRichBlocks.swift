import Foundation

/// A quote that opens with `[!kind]` becomes a callout; a bullet list whose every item opens with a tick box becomes a
/// checklist; a code block labelled `chart` that reads as one becomes a chart; a "Sources" heading followed by a list
/// of links becomes the sources row.
public enum HeyHelpiiReplyRichBlocks {
    public static func enrich(_ blocks: [HeyHelpiiMarkdownBlock]) -> [HeyHelpiiMarkdownBlock] {
        var result: [HeyHelpiiMarkdownBlock] = []
        var index = 0
        while index < blocks.count {
            let block = blocks[index]
            index += 1
            switch block {
            case .heading(let level, let text):
                // A heading of level 2 or deeper named "Sources" or "Source", straight before a list whose every item is a
                // link, becomes the sources row, and both blocks are used up.
                if level >= 2, isSourcesHeading(text), index < blocks.count, case .bullets(let items) = blocks[index] {
                    let sources = items.compactMap(source(fromBullet:))
                    if !sources.isEmpty, sources.count == items.count {
                        result.append(.sources(sources))
                        index += 1
                        continue
                    }
                }
                result.append(block)
            case .quote(let text):
                if let callout = callout(fromQuote: text) {
                    result.append(.callout(kind: callout.kind, text: callout.text))
                } else {
                    result.append(block)
                }
            case .bullets(let items):
                // Every item must read as a tick-box line, or the list stays a list.
                let ticked = items.compactMap(checklistItem(fromBullet:))
                if !ticked.isEmpty, ticked.count == items.count {
                    result.append(.checklist(ticked))
                } else {
                    result.append(block)
                }
            case .code(let language, let lines):
                if language?.lowercased() == "chart", let chart = HeyHelpiiReplyChart.parse(lines: lines) {
                    result.append(.chart(chart))
                } else {
                    result.append(block)
                }
            default:
                result.append(block)
            }
        }
        return result
    }

    /// The heading's text with anything but letters and digits trimmed off both ends, lowercased.
    public static func isSourcesHeading(_ text: String) -> Bool {
        let name = text.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
        return name == "sources" || name == "source"
    }

    /// Exact: `[title](url)` whose url starts with `http` (any case); or, failing that shape, the first `http://` or
    /// `https://` run in the item, with no title. A bracketed item whose url is not http is no source.
    public static func source(fromBullet item: String) -> HeyHelpiiMarkdownBlock.Source? {
        let trimmed = item.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("["), let middle = trimmed.range(of: "]("), let close = trimmed[middle.upperBound...].firstIndex(of: ")") {
            let title = trimmed[trimmed.index(after: trimmed.startIndex)..<middle.lowerBound].trimmingCharacters(in: .whitespaces)
            let url = trimmed[middle.upperBound..<close].trimmingCharacters(in: .whitespaces)
            return url.lowercased().hasPrefix("http") ? .init(title: title, url: url) : nil
        }
        guard let match = trimmed.range(of: "https?://\\S+", options: .regularExpression) else { return nil }
        return .init(title: "", url: String(trimmed[match]))
    }

    /// Exact: the item starts with `[ ] `, `[x] ` or `[X] ` (tried in that order); the rest, trimmed of spaces, is the
    /// text; an empty text is no item.
    public static func checklistItem(fromBullet item: String) -> HeyHelpiiMarkdownBlock.ChecklistItem? {
        for (prefix, isDone) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where item.hasPrefix(prefix) {
            let text = item.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : .init(isDone: isDone, text: text)
        }
        return nil
    }

    /// The trimmed quote starts with `[!`, the word up to the first `]` (lowercased) names the kind, and what follows
    /// the bracket, trimmed, is the text. An unknown word or an empty text leaves the quote a quote.
    public static func callout(fromQuote quote: String) -> (kind: HeyHelpiiMarkdownBlock.CalloutKind, text: String)? {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("[!"), let bracket = trimmed.firstIndex(of: "]") else { return nil }
        let wordStart = trimmed.index(trimmed.startIndex, offsetBy: 2)
        guard wordStart <= bracket, let kind = HeyHelpiiMarkdownBlock.CalloutKind(rawValue: trimmed[wordStart..<bracket].lowercased()) else { return nil }
        let text = trimmed[trimmed.index(after: bracket)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : (kind, text)
    }
}

public extension HeyHelpiiMarkdownBlock.CalloutKind {
    var symbolName: String {
        switch self {
        case .note: "info.circle.fill"
        case .tip: "lightbulb.fill"
        case .important: "star.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .caution: "exclamationmark.octagon.fill"
        }
    }

    /// Exact: one sRGB colour per kind, the same in light and dark.
    var tint: (red: Double, green: Double, blue: Double) {
        switch self {
        case .note: (0.42, 0.66, 1.0)
        case .tip: (0.36, 0.82, 0.54)
        case .important: (0.7, 0.56, 1.0)
        case .warning: (1.0, 0.72, 0.3)
        case .caution: (1.0, 0.45, 0.42)
        }
    }
}

/// `HomeSpaceReplyCalloutView`'s numbers.
public enum HomeSpaceReplyCalloutMetrics {
    public static let spacing: Double = 9
    public static let horizontalPadding: Double = 12
    public static let verticalPadding: Double = 10
    public static let cornerRadius: Double = 9
    public static let fillOpacity = 0.11
    public static let strokeOpacity = 0.26
    public static let strokeWidth: Double = 1
    public static let iconSize: Double = 12.5
    public static let iconTopPadding: Double = 2.5
    public static let textSize: Double = 13.5
    public static let lineSpacing: Double = 4
}

/// `HomeSpaceReplyChecklistView`'s numbers.
public enum HomeSpaceReplyChecklistMetrics {
    public static let rowSpacing: Double = 7
    public static let boxTextSpacing: Double = 9
    public static let boxSize: Double = 15
    public static let boxCornerRadius: Double = 4
    /// The box's bottom sits 3 pt under the text's first baseline.
    public static let boxBaselineDrop: Double = 3
    public static let tickSize: Double = 8.5
    public static let lineSpacing: Double = 5
    public static let emptyStrokeOpacity = 0.75
    public static let emptyStrokeWidth: Double = 1.3
    /// The ticked box's green, the same in light and dark.
    public static let doneFill: (red: Double, green: Double, blue: Double) = (0.3, 0.78, 0.48)
}

public extension HeyHelpiiMarkdownBlock.Source {
    static let titleLimit = 32

    /// The title when there is one of up to 32 characters; otherwise the link's host without `www.`.
    var chipTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, trimmed.count <= Self.titleLimit { return trimmed }
        return (URL(string: url)?.host ?? url).replacingOccurrences(of: "www.", with: "")
    }
}

/// `HomeSpaceReplySourcesView`'s numbers.
public enum HomeSpaceReplySourcesMetrics {
    public static let headingSpacing: Double = 7
    public static let headingSize: Double = 10
    public static let headingTracking: Double = 0.9
    public static let chipSpacing: Double = 6
    public static let chipInnerSpacing: Double = 5
    public static let chipHorizontalPadding: Double = 9
    public static let chipVerticalPadding: Double = 5
    public static let chipStrokeWidth: Double = 1
    public static let iconSize: Double = 13
    public static let iconCornerRadius: Double = 3
    public static let fallbackIconSize: Double = 10
    public static let titleSize: Double = 11.5
    public static let titleOpacity = 0.88
}
