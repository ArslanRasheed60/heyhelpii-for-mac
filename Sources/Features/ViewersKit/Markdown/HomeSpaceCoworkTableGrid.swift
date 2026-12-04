import AppKit
import HelpiiDesign
import SwiftUI

/// Column widths for the table grid.
public enum HomeSpaceCoworkTableLayout {
    public static let minimumColumnWidth: CGFloat = 120
    public static let maximumColumnWidth: CGFloat = 360
    public static let horizontalPadding: CGFloat = 12 // home-window table cells
    public static let verticalPadding: CGFloat = 8
    public static let bodyFontSize: CGFloat = 13
    public static let searchIterations = 24
    public static let litRowFillOpacity = 0.14
    public static let dividerOpacity = 0.14 // home-window table
    public static let measureCacheLimit = 2000

    /// `measuredWidths[c]` is the widest cell text in the column.
    public static func columnWidths(measuredWidths: [CGFloat], availableWidth: CGFloat) -> [CGFloat] {
        let natural = measuredWidths.map {
            min(maximumColumnWidth, max(minimumColumnWidth, $0 + 2 * horizontalPadding))
        }
        let total = natural.reduce(0, +)
        guard availableWidth > 0, total > 0, availableWidth / total < 1 else { return natural }
        guard availableWidth + 0.5 >= CGFloat(natural.count) * minimumColumnWidth else { return natural }

        func width(at cap: CGFloat) -> CGFloat {
            natural.reduce(0) { $0 + min(max(cap, minimumColumnWidth), $1) }
        }
        var low = minimumColumnWidth
        var high = natural.max() ?? minimumColumnWidth
        for _ in 0..<searchIterations {
            let middle = (low + high) / 2
            if availableWidth < width(at: middle) { high = middle } else { low = middle }
        }

        var widths = natural.map { min(low, $0) }
        // Leftover goes evenly to the columns the cap shortened.
        let capped = natural.indices.filter { natural[$0] > low }
        let extra = availableWidth - widths.reduce(0, +)
        if extra > 0, !capped.isEmpty {
            for index in capped { widths[index] += extra / CGFloat(capped.count) }
        }
        return widths
    }

    /// Text used for measuring omits emphasis markers.
    public static func measurableText(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "_", with: "")
    }

    /// A row whose first cell starts with a check mark is lit.
    public static func isLitRow(_ row: [String]) -> Bool {
        row.first?.trimmingCharacters(in: .whitespaces).hasPrefix("✓") ?? false
    }

    private static let measureCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = measureCacheLimit
        return cache
    }()

    static func measure(_ text: String, isHeader: Bool) -> CGFloat {
        let key = "\(isHeader ? 1 : 0)|\(text)" as NSString
        if let cached = measureCache.object(forKey: key) { return CGFloat(cached.doubleValue) }
        let font = NSFont.systemFont(ofSize: bodyFontSize, weight: isHeader ? .semibold : .regular)
        let width = ceil((measurableText(text) as NSString).size(withAttributes: [.font: font]).width)
        measureCache.setObject(NSNumber(value: Double(width)), forKey: key)
        return width
    }

    public static func columnWidths(headers: [String], rows: [[String]], availableWidth: CGFloat) -> [CGFloat] {
        let measured = headers.indices.map { column -> CGFloat in
            var widest = measure(headers[column], isHeader: true)
            for row in rows where column < row.count {
                widest = max(widest, measure(row[column], isHeader: false))
            }
            return widest
        }
        return columnWidths(measuredWidths: measured, availableWidth: availableWidth)
    }
}

/// Shared table grid. Only what markdown tables use: the transcript's alignments and streaming state belong to
/// the owner of `HomeSpaceCoworkTranscript` and default off here.
public struct HomeSpaceCoworkTableGrid: View {
    public var headers: [String]
    public var rows: [[String]]
    public var columnWidths: [CGFloat]

    public init(headers: [String], rows: [[String]], columnWidths: [CGFloat]) {
        self.headers = headers
        self.rows = rows
        self.columnWidths = columnWidths
    }

    private var divider: Color { Color.primary.opacity(HomeSpaceCoworkTableLayout.dividerOpacity) }

    static let headerFill = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return (isDark
            ? NSColor(srgbRed: 59 / 255, green: 59 / 255, blue: 59 / 255, alpha: 1)
            : NSColor(srgbRed: 226 / 255, green: 226 / 255, blue: 226 / 255, alpha: 1)
        ).withAlphaComponent(0.55)
    }

    static let litFill = Color(.sRGB, red: 0.3, green: 0.78, blue: 0.48)
        .opacity(HomeSpaceCoworkTableLayout.litRowFillOpacity)

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(headers, isHeader: true, isLit: false)
            ForEach(rows.indices, id: \.self) { index in
                Rectangle().fill(divider).frame(height: 1)
                row(rows[index], isHeader: false, isLit: HomeSpaceCoworkTableLayout.isLitRow(rows[index]))
            }
        }
    }

    private func row(_ cells: [String], isHeader: Bool, isLit: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(columnWidths.indices, id: \.self) { column in
                HomeSpaceCoworkTableCell(text: column < cells.count ? cells[column] : "", isHeader: isHeader)
                    .frame(width: columnWidths[column], alignment: .topLeading)
                    .overlay(alignment: .trailing) {
                        if column < columnWidths.count - 1 {
                            Rectangle().fill(divider).frame(width: 1)
                        }
                    }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(isHeader ? Color(nsColor: Self.headerFill) : (isLit ? Self.litFill : Color.clear))
    }
}

struct HomeSpaceCoworkTableCell: View, Equatable {
    var text: String
    var isHeader: Bool

    private var content: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    var body: some View {
        Text(content)
            .font(.system(size: HomeSpaceCoworkTableLayout.bodyFontSize, weight: isHeader ? .semibold : .regular))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.horizontal, HomeSpaceCoworkTableLayout.horizontalPadding)
            .padding(.vertical, HomeSpaceCoworkTableLayout.verticalPadding)
    }
}
