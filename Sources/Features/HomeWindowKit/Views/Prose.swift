import AppKit
import HelpiiDesign
import SwiftUI

public enum HeyHelpiiProseStyle {
    public static let baseSize: CGFloat = 14
    public static let compactBaseSize: CGFloat = 13

    public static func checklistSize(compact: Bool = false) -> CGFloat { compact ? compactBaseSize : baseSize }
    public static let lineSpacing: CGFloat = 6
    public static let paragraphSpacing: CGFloat = 12
    public static let headingSize: CGFloat = 16
    public static let compactHeadingSize: CGFloat = 14.5
    public static let headingSpacingBefore: CGFloat = 4
    public static let listIndent: CGFloat = 20
    public static let wideListIndent: CGFloat = 28
    public static let listItemSpacing: CGFloat = 4
    public static let inlineCodeSize: CGFloat = 12.5

    /// Ordered lists with wide numbers use 28.
    public static func listIndent(ordered: Bool, itemCount: Int) -> CGFloat {
        ordered && itemCount >= 10 ? wideListIndent : listIndent
    }

    /// One run of consecutive prose blocks as selectable text.
    public static func attributedText(_ blocks: [HeyHelpiiMarkdownBlock], compact: Bool = false) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var isFirst = true
        for block in blocks {
            if !isFirst { result.append(NSAttributedString(string: "\n")) }
            switch block {
            case .heading(_, let text):
                let paragraph = baseParagraph()
                paragraph.paragraphSpacingBefore = isFirst ? 0 : headingSpacingBefore
                result.append(inline(text, font: .systemFont(ofSize: compact ? compactHeadingSize : headingSize, weight: .semibold), paragraph: paragraph))
            case .paragraph(let text):
                result.append(inline(text, font: .systemFont(ofSize: compact ? compactBaseSize : baseSize), paragraph: baseParagraph()))
            case .quote(let text):
                result.append(inline(text, font: .systemFont(ofSize: compact ? compactBaseSize : baseSize), paragraph: baseParagraph(), color: HomeSpaceWindowTheme.Token.primaryText.nsColor.withAlphaComponent(0.75)))
            case .bullets(let items):
                result.append(list(items, ordered: false, compact: compact))
            case .numbered(let items):
                result.append(list(items, ordered: true, compact: compact))
            default:
                break
            }
            isFirst = false
        }
        return result
    }

    private static func baseParagraph() -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = paragraphSpacing
        return style
    }

    private static func list(_ items: [String], ordered: Bool, compact: Bool) -> NSAttributedString {
        let indent = listIndent(ordered: ordered, itemCount: items.count)
        let result = NSMutableAttributedString()
        for (index, item) in items.enumerated() {
            let paragraph = baseParagraph()
            paragraph.headIndent = indent
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            paragraph.paragraphSpacing = index == items.count - 1 ? paragraphSpacing : listItemSpacing
            let marker = ordered ? "\(index + 1).\t" : "•\t"
            let font = NSFont.systemFont(ofSize: compact ? compactBaseSize : baseSize)
            result.append(NSAttributedString(string: marker, attributes: [
                .font: font,
                .foregroundColor: HomeSpaceWindowTheme.Token.primaryText.nsColor,
                .paragraphStyle: paragraph,
            ]))
            result.append(inline(item, font: font, paragraph: paragraph))
            if index < items.count - 1 { result.append(NSAttributedString(string: "\n")) }
        }
        return result
    }

    /// Inline markup uses Foundation's inline Markdown.
    static func inline(_ text: String, font: NSFont, paragraph: NSParagraphStyle, color: NSColor = HomeSpaceWindowTheme.Token.primaryText.nsColor) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        let result = NSMutableAttributedString()
        for run in parsed.runs {
            var runFont = font
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                runFont = .monospacedSystemFont(ofSize: inlineCodeSize, weight: .regular)
            } else {
                var traits = NSFontDescriptor.SymbolicTraits()
                if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
                if intent.contains(.emphasized) { traits.insert(.italic) }
                if !traits.isEmpty {
                    runFont = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
                }
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: runFont,
                .foregroundColor: color,
                .paragraphStyle: paragraph,
            ]
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = HomeSpaceWindowTheme.Token.link.nsColor
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        return result
    }
}

/// Splits a reply into prose runs and other blocks, and shows them.
struct HeyHelpiiReplyView: View {
    enum Segment: Identifiable {
        case prose([HeyHelpiiMarkdownBlock])
        case other(HeyHelpiiMarkdownBlock)

        var id: String {
            switch self {
            case .prose(let blocks): "prose-" + (blocks.first?.id ?? "")
            case .other(let block): block.id
            }
        }
    }

    var text: String
    /// The reply is still arriving: its newest block fades and grows in (`HomeSpaceMagicalAppearModifier`).
    var isStreaming = false
    var openURL: (URL) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One laid-out part of a streaming reply. Ids go by block position, so a part keeps its identity while its text grows.
    struct StreamingPiece: Identifiable, Equatable {
        var id: String
        var blocks: [HeyHelpiiMarkdownBlock]
        var isProse: Bool
        /// `ProseBlock.isStreamingTail`: the reply's last block while it is still being written.
        var isStreamingTail: Bool
        /// A new block arrives with the fade; a run of settled prose just takes over text that was already showing.
        var arrivesWithFade: Bool { isStreamingTail || !isProse }
    }

    /// Settled prose blocks merge into runs as in `segments`; the last block stands alone as the streaming tail.
    static func streamingPieces(_ blocks: [HeyHelpiiMarkdownBlock]) -> [StreamingPiece] {
        var pieces: [StreamingPiece] = []
        for (index, block) in blocks.enumerated() {
            let isTail = index == blocks.count - 1
            if block.isProse, !isTail {
                if let last = pieces.indices.last, pieces[last].isProse {
                    pieces[last].blocks.append(block)
                } else {
                    pieces.append(StreamingPiece(id: "run-\(index)", blocks: [block], isProse: true, isStreamingTail: false))
                }
            } else if block.isProse {
                pieces.append(StreamingPiece(id: "tail-\(index)", blocks: [block], isProse: true, isStreamingTail: true))
            } else {
                pieces.append(StreamingPiece(id: "block-\(index)", blocks: [block], isProse: false, isStreamingTail: isTail))
            }
        }
        return pieces
    }

    static func segments(_ blocks: [HeyHelpiiMarkdownBlock]) -> [Segment] {
        var result: [Segment] = []
        var run: [HeyHelpiiMarkdownBlock] = []
        for block in blocks {
            if block.isProse {
                run.append(block)
            } else {
                if !run.isEmpty { result.append(.prose(run)); run = [] }
                result.append(.other(block))
            }
        }
        if !run.isEmpty { result.append(.prose(run)) }
        return result
    }

    var body: some View {
        if isStreaming {
            let pieces = Self.streamingPieces(HeyHelpiiMarkdownParser.parse(text))
            VStack(alignment: .leading, spacing: 12) {
                ForEach(pieces) { piece in
                    Group {
                        if piece.isProse {
                            HomeSpaceProseRunTextView(text: HeyHelpiiProseStyle.attributedText(piece.blocks), openURL: openURL)
                        } else if let block = piece.blocks.first {
                            HeyHelpiiNonProseBlock(block: block, openURL: openURL)
                        }
                    }
                    .transition(piece.arrivesWithFade ? .asymmetric(insertion: .homeSpaceMagicalAppear, removal: .identity) : .identity)
                }
            }
            .animation(reduceMotion ? nil : HomeSpaceMagicalAppear.arrival, value: pieces.map(\.id))
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Self.segments(HeyHelpiiMarkdownParser.cachedBlocks(text))) { segment in
                    switch segment {
                    case .prose(let blocks):
                        HomeSpaceProseRunTextView(text: HeyHelpiiProseStyle.attributedText(blocks), openURL: openURL)
                    case .other(let block):
                        HeyHelpiiNonProseBlock(block: block, openURL: openURL)
                    }
                }
            }
        }
    }
}

struct HomeSpaceMagicalAppearModifier: ViewModifier {
    var isArriving: Bool

    func body(content: Content) -> some View {
        content
            .opacity(HomeSpaceMagicalAppear.opacity(isArriving: isArriving))
            .scaleEffect(HomeSpaceMagicalAppear.scale(isArriving: isArriving), anchor: .bottomLeading)
    }
}

public enum HomeSpaceMagicalAppear {
    public static func opacity(isArriving: Bool) -> Double { isArriving ? 0 : 1 }
    public static func scale(isArriving: Bool) -> Double { isArriving ? 0.62 : 1 }
    /// A quick spring with a small overshoot.
    public static let arrivalResponse = 0.34
    public static let arrivalDamping = 0.78
    public static let arrival = Animation.spring(response: arrivalResponse, dampingFraction: arrivalDamping, blendDuration: 0)
}

extension AnyTransition {
    /// Exact: `.modifier(active: isArriving true, identity: isArriving false)`.
    static var homeSpaceMagicalAppear: AnyTransition {
        .modifier(active: HomeSpaceMagicalAppearModifier(isArriving: true), identity: HomeSpaceMagicalAppearModifier(isArriving: false))
    }
}

/// `HomeSpaceProseRunTextView`: self-sizing selectable text view.
struct HomeSpaceProseRunTextView: NSViewRepresentable {
    var text: NSAttributedString
    var openURL: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL) }

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView()
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ nsView: NSTextView, context: Context) {
        context.coordinator.openURL = openURL
        if nsView.attributedString() != text {
            nsView.textStorage?.setAttributedString(text)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let container = nsView.textContainer, let manager = nsView.layoutManager else { return nil }
        let width = proposal.width ?? HeyHelpiiWindowMetrics.transcriptMaxWidth
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(manager.usedRect(for: container).height))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var openURL: (URL) -> Void

        init(openURL: @escaping (URL) -> Void) {
            self.openURL = openURL
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
            guard let url else { return false }
            openURL(url)
            return true
        }
    }
}

/// Code block, table, rule, callout, checklist, chart and sources.
struct HeyHelpiiNonProseBlock: View {
    var block: HeyHelpiiMarkdownBlock
    var openURL: (URL) -> Void = { _ in }

    var body: some View {
        switch block {
        case .code(_, let lines):
            VStack(alignment: .leading, spacing: 0) {
                Text(lines.joined(separator: "\n"))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(WindowInk.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(WindowInk.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(WindowInk.primary.opacity(0.1), lineWidth: 1))
        case .table(let headers, let alignments, let rows):
            HomeSpaceCoworkTableView(headers: headers, alignments: alignments, rows: rows)
        case .rule:
            WindowInk.primary.opacity(0.14).frame(height: 1)
        case .callout(let kind, let text):
            HomeSpaceReplyCalloutView(kind: kind, text: text, openURL: openURL)
        case .checklist(let items):
            HomeSpaceReplyChecklistView(items: items, openURL: openURL)
        case .chart(let chart):
            HomeSpaceReplyChartView(chart: chart)
        case .sources(let items):
            HomeSpaceReplySourcesView(sources: items, openURL: openURL)
        default:
            EmptyView()
        }
    }
}

/// Width memo not reproduced; SwiftUI's grid measures natural widths and the scroll view takes the excess.
struct HomeSpaceCoworkTableView: View {
    static let dividerOpacity = 0.14

    var headers: [String]
    var alignments: [HeyHelpiiMarkdownBlock.ColumnAlignment]
    var rows: [[String]]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { ForEach(Array(headers.enumerated()), id: \.offset) { cell($0.element, column: $0.offset, isHeader: true) } }
                divider
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow { ForEach(Array(row.enumerated()), id: \.offset) { cell($0.element, column: $0.offset, isHeader: false) } }
                    if index < rows.count - 1 { divider }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(WindowInk.primary.opacity(Self.dividerOpacity), lineWidth: 1))
        }
        .scrollIndicators(.automatic)
    }

    private var divider: some View {
        WindowInk.primary.opacity(Self.dividerOpacity).frame(height: 1).gridCellUnsizedAxes(.horizontal)
    }

    private func cell(_ text: String, column: Int, isHeader: Bool) -> some View {
        Text(text)
            .font(.system(size: 13, weight: isHeader ? .semibold : .regular))
            .foregroundStyle(WindowInk.primary)
            .lineSpacing(3)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: alignment(column))
    }

    private func alignment(_ column: Int) -> Alignment {
        guard column < alignments.count else { return .leading }
        switch alignments[column] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

struct HomeSpaceReplyCalloutView: View {
    typealias Metrics = HomeSpaceReplyCalloutMetrics

    var kind: HeyHelpiiMarkdownBlock.CalloutKind
    var text: String
    var openURL: (URL) -> Void = { _ in }

    private var tint: Color {
        let value = kind.tint
        return Color(.sRGB, red: value.red, green: value.green, blue: value.blue, opacity: 1)
    }

    /// Inline markup as the reply's own text has it; a link opens through the window.
    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var parsed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        for run in parsed.runs where run.link != nil {
            parsed[run.range].foregroundColor = HomeSpaceWindowTheme.Token.link.color
            parsed[run.range].underlineStyle = .single
        }
        return parsed
    }

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.spacing) {
            Image(systemName: kind.symbolName)
                .font(.system(size: Metrics.iconSize, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, Metrics.iconTopPadding)
            Text(Self.attributed(text))
                .font(.system(size: Metrics.textSize))
                .foregroundStyle(WindowInk.primary)
                .lineSpacing(Metrics.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .environment(\.openURL, OpenURLAction { url in
                    openURL(url)
                    return .handled
                })
        }
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, Metrics.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous).fill(tint.opacity(Metrics.fillOpacity)))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous).stroke(tint.opacity(Metrics.strokeOpacity), lineWidth: Metrics.strokeWidth))
    }
}

struct HomeSpaceReplyChecklistView: View {
    typealias Metrics = HomeSpaceReplyChecklistMetrics

    var items: [HeyHelpiiMarkdownBlock.ChecklistItem]
    var compact = false
    var openURL: (URL) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.rowSpacing) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: Metrics.boxTextSpacing) {
                    HomeSpaceReplyChecklistBox(isDone: item.isDone)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - Metrics.boxBaselineDrop }
                    Text(HomeSpaceReplyCalloutView.attributed(item.text))
                        .font(.system(size: HeyHelpiiProseStyle.checklistSize(compact: compact)))
                        .foregroundStyle(WindowInk.primary)
                        .lineSpacing(Metrics.lineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .environment(\.openURL, OpenURLAction { url in
                            openURL(url)
                            return .handled
                        })
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(item.isDone ? "Done" : "Not done")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A green box with a white tick when done, an outlined box when not.
struct HomeSpaceReplyChecklistBox: View {
    typealias Metrics = HomeSpaceReplyChecklistMetrics

    var isDone: Bool

    var body: some View {
        ZStack {
            if isDone {
                RoundedRectangle(cornerRadius: Metrics.boxCornerRadius, style: .continuous)
                    .fill(Color(.sRGB, red: Metrics.doneFill.red, green: Metrics.doneFill.green, blue: Metrics.doneFill.blue, opacity: 1))
                Image(systemName: "checkmark")
                    .font(.system(size: Metrics.tickSize, weight: .heavy))
                    .foregroundStyle(Color.white)
            } else {
                RoundedRectangle(cornerRadius: Metrics.boxCornerRadius, style: .continuous)
                    .stroke(WindowInk.secondary.opacity(Metrics.emptyStrokeOpacity), lineWidth: Metrics.emptyStrokeWidth)
            }
        }
        .frame(width: Metrics.boxSize, height: Metrics.boxSize)
    }
}

struct HomeSpaceReplySourcesView: View {
    typealias Metrics = HomeSpaceReplySourcesMetrics

    var sources: [HeyHelpiiMarkdownBlock.Source]
    var openURL: (URL) -> Void = { _ in }
    var iconStore: HelpiiSiteIconStore?

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.headingSpacing) {
            Text("SOURCES")
                .font(.system(size: Metrics.headingSize, weight: .semibold))
                .tracking(Metrics.headingTracking)
                .foregroundStyle(WindowInk.secondary)
            // `HomeSpaceReplyChipFlow(spacing:)`: chips measured at their own size, wrapping left to right.
            FlexWrapHStackLayout(horizontalSpacing: Metrics.chipSpacing, verticalSpacing: Metrics.chipSpacing) {
                ForEach(Array(sources.enumerated()), id: \.offset) { _, source in
                    HomeSpaceReplySourceChip(source: source, openURL: openURL, iconStore: iconStore)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HomeSpaceReplySourceChip: View {
    typealias Metrics = HomeSpaceReplySourcesMetrics

    var source: HeyHelpiiMarkdownBlock.Source
    var openURL: (URL) -> Void
    var iconStore: HelpiiSiteIconStore?

    var body: some View {
        Button {
            if let url = URL(string: source.url) { openURL(url) }
        } label: {
            HStack(spacing: Metrics.chipInnerSpacing) {
                HomeSpaceLinkFavicon(urlString: source.url, size: Metrics.iconSize, store: iconStore) {
                    Image(systemName: "globe")
                        .font(.system(size: Metrics.fallbackIconSize, weight: .medium))
                        .foregroundStyle(WindowInk.secondary)
                }
                .clipShape(RoundedRectangle(cornerRadius: Metrics.iconCornerRadius, style: .continuous))
                Text(source.chipTitle)
                    .font(.system(size: Metrics.titleSize, weight: .medium))
                    .foregroundStyle(WindowInk.primary.opacity(Metrics.titleOpacity))
                    .lineLimit(1)
            }
            .padding(.horizontal, Metrics.chipHorizontalPadding)
            .padding(.vertical, Metrics.chipVerticalPadding)
            // SwiftUI strokes a continuous capsule with a stray tick at each end (seen in a rendered picture), so
            // HeyHelpii uses the circular capsule: the same outline without the ticks.
            .background(Capsule(style: .circular).fill(HomeSpaceWindowTheme.Token.surfaceD35L255.color))
            .overlay(Capsule(style: .circular).stroke(HomeSpaceWindowTheme.Token.surfaceD65L214.color, lineWidth: Metrics.chipStrokeWidth))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(source.url)
    }
}
