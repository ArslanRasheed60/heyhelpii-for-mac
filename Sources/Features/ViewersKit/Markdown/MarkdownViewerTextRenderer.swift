import AppKit
import Foundation

/// Blocks to attributed text.
public enum MarkdownViewerTextRenderer {
    public struct RenderResult {
        public var attributedText: NSAttributedString
        public var remoteImageSourcesToLoad: [String]
    }

    public static let inlineDocumentScale: CGFloat = 0.875
    static let maximumImageWidth: CGFloat = 660
    static let maximumImageHeight: CGFloat = 360

    public static func render(
        _ blocks: [MarkdownViewerBlock],
        baseDirectory: URL?,
        loadedImages: [String: NSImage] = [:]
    ) -> RenderResult {
        let output = NSMutableAttributedString()
        var remote: [String] = []
        for (index, block) in blocks.enumerated() {
            if index > 0 { appendSpacer(to: output, textBlocks: []) }
            append(block, to: output, baseDirectory: baseDirectory, loadedImages: loadedImages,
                   remote: &remote, textBlocks: [])
        }
        return RenderResult(attributedText: output, remoteImageSourcesToLoad: remote)
    }

    /// Spacer paragraph: `\n` at system 1, max line height 1.
    private static func appendSpacer(to output: NSMutableAttributedString, textBlocks: [NSTextBlock]) {
        let style = NSMutableParagraphStyle()
        style.maximumLineHeight = 1
        style.textBlocks = textBlocks
        output.append(NSAttributedString(string: "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 1),
            .paragraphStyle: style,
        ]))
    }

    private static func append(
        _ block: MarkdownViewerBlock,
        to output: NSMutableAttributedString,
        baseDirectory: URL?,
        loadedImages: [String: NSImage],
        remote: inout [String],
        textBlocks: [NSTextBlock]
    ) {
        switch block.kind {
        case .heading(let level, let text):
            let (size, before): (CGFloat, CGFloat) = switch level {
            case 1: (28, 18)
            case 2: (22, 24)
            case 3: (18, 18)
            default: (16, 14)
            }
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = before
            style.paragraphSpacing = 6
            style.textBlocks = textBlocks
            let line = NSMutableAttributedString(attributedString: inline(
                text, size: size, weight: level < 3 ? .bold : .semibold, color: MarkdownViewerPalette.heading
            ))
            line.append(NSAttributedString(string: "\n"))
            apply(style, to: line)
            output.append(line)

        case .paragraph(let text):
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 5.5
            style.paragraphSpacingBefore = 7
            style.paragraphSpacing = 7
            style.textBlocks = textBlocks
            let line = NSMutableAttributedString(attributedString: inline(
                text, size: 16, weight: .regular, color: MarkdownViewerPalette.body
            ))
            line.append(NSAttributedString(string: "\n"))
            apply(style, to: line)
            output.append(line)

        case .codeBlock(_, let code):
            appendCode(code, to: output, textBlocks: textBlocks)

        case .blockquote(let children):
            appendQuote(children, to: output, baseDirectory: baseDirectory, loadedImages: loadedImages,
                        remote: &remote, textBlocks: textBlocks)

        case .list(let items):
            appendList(items, to: output, textBlocks: textBlocks)

        case .table(let headers, let rows):
            appendTable(headers: headers, rows: rows, to: output, textBlocks: textBlocks)

        case .image(let alt, let source):
            appendImage(alt: alt, source: source, to: output, baseDirectory: baseDirectory,
                        loadedImages: loadedImages, remote: &remote, textBlocks: textBlocks)

        case .horizontalRule:
            let rule = NSTextBlock()
            rule.setContentWidth(100, type: .percentageValueType)
            rule.backgroundColor = MarkdownViewerPalette.rule
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = 18
            style.paragraphSpacing = 18
            style.maximumLineHeight = 1
            style.textBlocks = textBlocks + [rule]
            output.append(NSAttributedString(string: "\u{00A0}\n", attributes: [
                .font: NSFont.systemFont(ofSize: 1),
                .paragraphStyle: style,
            ]))
        }
    }

    private static func apply(_ style: NSParagraphStyle, to string: NSMutableAttributedString) {
        string.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: string.length))
    }

    private static func appendCode(_ code: String, to output: NSMutableAttributedString, textBlocks: [NSTextBlock]) {
        let lines = code.components(separatedBy: "\n")
        let start = output.length
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        for (index, line) in lines.enumerated() {
            let first = index == 0
            let last = index == lines.count - 1
            let block = NSTextBlock()
            block.setContentWidth(100, type: .percentageValueType)
            block.backgroundColor = MarkdownViewerPalette.codeBlockBackground
            block.setWidth(16, type: .absoluteValueType, for: .padding, edge: .minX)
            block.setWidth(first ? 46 : 16, type: .absoluteValueType, for: .padding, edge: .maxX)
            block.setWidth(first ? 12 : 0, type: .absoluteValueType, for: .padding, edge: .minY)
            block.setWidth(last ? 12 : 0, type: .absoluteValueType, for: .padding, edge: .maxY)
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3.5
            style.paragraphSpacingBefore = first ? 8 : 0
            style.paragraphSpacing = last ? 8 : 0
            style.textBlocks = textBlocks + [block]
            output.append(NSAttributedString(string: line + "\n", attributes: [
                .font: font,
                .foregroundColor: MarkdownViewerPalette.body,
                .paragraphStyle: style,
            ]))
        }
        output.addAttribute(.markdownViewerCopyBlock, value: MarkdownViewerCopyBlock(text: code),
                            range: NSRange(location: start, length: output.length - start))
    }

    private static func appendQuote(
        _ children: [MarkdownViewerBlock],
        to output: NSMutableAttributedString,
        baseDirectory: URL?,
        loadedImages: [String: NSImage],
        remote: inout [String],
        textBlocks: [NSTextBlock]
    ) {
        let isCallout = MarkdownViewerParser.isCallout(children)
        let plate = MarkdownViewerQuotePlateBlock()
        plate.setContentWidth(100, type: .percentageValueType)
        plate.setWidth(24, type: .absoluteValueType, for: .padding, edge: .minX)
        plate.setWidth(isCallout ? 12 : 42, type: .absoluteValueType, for: .padding, edge: .maxX)
        plate.setWidth(10, type: .absoluteValueType, for: .padding, edge: .minY)
        plate.setWidth(10, type: .absoluteValueType, for: .padding, edge: .maxY)
        plate.setWidth(4, type: .absoluteValueType, for: .margin, edge: .minY)
        plate.setWidth(4, type: .absoluteValueType, for: .margin, edge: .maxY)

        let start = output.length
        let nested = textBlocks + [plate]
        for (index, child) in children.enumerated() {
            if index > 0 { appendSpacer(to: output, textBlocks: nested) }
            append(child, to: output, baseDirectory: baseDirectory, loadedImages: loadedImages,
                   remote: &remote, textBlocks: nested)
        }
        if output.length == start { appendSpacer(to: output, textBlocks: nested) }
        if !isCallout {
            let range = NSRange(location: start, length: output.length - start)
            let text = output.attributedSubstring(from: range).string
                .trimmingCharacters(in: .whitespacesAndNewlines)
            output.addAttribute(.markdownViewerCopyBlock, value: MarkdownViewerCopyBlock(text: text), range: range)
        }
    }

    private static func appendList(
        _ items: [MarkdownViewerListItem],
        to output: NSMutableAttributedString,
        textBlocks: [NSTextBlock]
    ) {
        for (index, item) in items.enumerated() {
            let indent = CGFloat(item.indentLevel) * 22
            let style = NSMutableParagraphStyle()
            style.firstLineHeadIndent = indent
            style.headIndent = indent + 24
            style.tabStops = [NSTextTab(textAlignment: .left, location: indent + 24)]
            style.lineSpacing = 5.5
            style.paragraphSpacing = index == items.count - 1 ? 12 : 5
            style.paragraphSpacingBefore = index == 0 ? 7 : 0
            style.textBlocks = textBlocks

            let line = NSMutableAttributedString(attributedString: marker(for: item))
            line.append(NSAttributedString(string: "\t", attributes: [.font: NSFont.systemFont(ofSize: 16)]))
            line.append(inline(item.inlineMarkdown, size: 16, weight: .regular, color: MarkdownViewerPalette.body))
            line.append(NSAttributedString(string: "\n"))
            apply(style, to: line)
            output.append(line)
        }
    }

    static func marker(for item: MarkdownViewerListItem) -> NSAttributedString {
        if let checked = item.checkboxState {
            return NSAttributedString(string: checked ? "☑" : "☐", attributes: [
                .font: NSFont.systemFont(ofSize: 14),
                .foregroundColor: checked ? MarkdownViewerPalette.body : MarkdownViewerPalette.secondary,
            ])
        }
        if let ordinal = item.ordinalLabel {
            return NSAttributedString(string: ordinal, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .regular),
                .foregroundColor: MarkdownViewerPalette.secondary,
            ])
        }
        return NSAttributedString(string: item.indentLevel == 0 ? "•" : "◦", attributes: [
            .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: MarkdownViewerPalette.secondary,
        ])
    }

    private static func appendTable(
        headers: [String],
        rows: [[String]],
        to output: NSMutableAttributedString,
        textBlocks: [NSTextBlock]
    ) {
        guard let content = MarkdownViewerTableContent(headers: headers, rows: rows) else { return }
        let attachment = NSTextAttachment()
        attachment.attachmentCell = MarkdownViewerTableAttachmentCell(size: NSSize(width: 1, height: 1))
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 8
        style.paragraphSpacing = 8
        style.textBlocks = textBlocks
        let line = NSMutableAttributedString(attachment: attachment)
        line.append(NSAttributedString(string: "\n"))
        let range = NSRange(location: 0, length: line.length)
        line.addAttributes([.font: NSFont.systemFont(ofSize: 13.5), .paragraphStyle: style], range: range)
        line.addAttribute(.markdownViewerTable, value: content, range: NSRange(location: 0, length: 1))
        output.append(line)
    }

    static func displayedImageSize(for size: CGSize) -> CGSize {
        let scale = min(1, maximumImageWidth / max(1, size.width), maximumImageHeight / max(1, size.height))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private static func appendImage(
        alt: String,
        source: String,
        to output: NSMutableAttributedString,
        baseDirectory: URL?,
        loadedImages: [String: NSImage],
        remote: inout [String],
        textBlocks: [NSTextBlock]
    ) {
        let lowered = source.lowercased()
        let isRemote = lowered.hasPrefix("http://") || lowered.hasPrefix("https://")
        var image: NSImage?
        if isRemote {
            image = loadedImages[source]
            if image == nil, !remote.contains(source) { remote.append(source) }
        } else {
            image = localImage(source: source, baseDirectory: baseDirectory, loadedImages: loadedImages)
        }

        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 10
        style.paragraphSpacing = 10
        style.textBlocks = textBlocks

        guard let image, image.size.width > 0, image.size.height > 0 else {
            let fallback = alt.isEmpty ? (isRemote ? "Loading image…" : "") : alt
            output.append(NSAttributedString(string: "🖼 " + fallback + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: 12.5),
                .foregroundColor: MarkdownViewerPalette.secondary,
                .paragraphStyle: style,
            ]))
            return
        }

        let size = displayedImageSize(for: image.size)
        let attachment = NSTextAttachment()
        let line: NSMutableAttributedString
        if DocumentAnimatedImageSupport.isAnimated(image) {
            attachment.attachmentCell = MarkdownViewerAnimatedImageAttachmentCell(size: size)
            line = NSMutableAttributedString(attachment: attachment)
            line.addAttribute(.markdownViewerAnimatedImage, value: image, range: NSRange(location: 0, length: 1))
        } else {
            let scaled = image.copy() as? NSImage ?? image
            scaled.size = size
            attachment.image = scaled
            attachment.bounds = CGRect(origin: .zero, size: size)
            line = NSMutableAttributedString(attachment: attachment)
        }
        line.append(NSAttributedString(string: "\n"))
        apply(style, to: line)
        output.append(line)
    }

    /// Local image path.
    static func localImagePath(source: String, baseDirectory: URL?) -> String {
        var path = source
        if source.lowercased().hasPrefix("file://") {
            path = URL(string: source)?.path ?? source.removingPercentEncoding ?? source
        }
        path = (path as NSString).expandingTildeInPath
        if path.hasPrefix("/") { return path }
        guard let baseDirectory else { return path }
        return baseDirectory.appendingPathComponent(path).path
    }

    private static func localImage(
        source: String,
        baseDirectory: URL?,
        loadedImages: [String: NSImage]
    ) -> NSImage? {
        if let loaded = loadedImages[source] { return loaded }
        return NSImage(contentsOfFile: localImagePath(source: source, baseDirectory: baseDirectory))
    }

    private static let inlineImageExpression = try! NSRegularExpression(pattern: #"!\[([^\]]*)\]\("#)

    /// Presentation-intent bits: 1 italic, 2 bold, 4 code, 0x20 strikethrough.
    public static func inline(
        _ markdown: String,
        size: CGFloat,
        weight: NSFont.Weight,
        color: NSColor
    ) -> NSAttributedString {
        let converted = inlineImageExpression.stringByReplacingMatches(
            in: markdown,
            range: NSRange(markdown.startIndex..., in: markdown),
            withTemplate: "[$1]("
        )
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: converted, options: options) else {
            return NSAttributedString(string: markdown, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: color,
            ])
        }

        let output = NSMutableAttributedString()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            let isBold = intent.contains(.stronglyEmphasized)
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            var font = NSFont.systemFont(ofSize: size, weight: isBold ? .semibold : weight)
            if intent.contains(.code) {
                font = NSFont.monospacedSystemFont(ofSize: size - 2, weight: isBold ? .semibold : weight)
                attributes[.backgroundColor] = MarkdownViewerPalette.inlineCodeBackground
            }
            if intent.contains(.emphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            attributes[.font] = font
            if intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = MarkdownViewerPalette.link
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            output.append(NSAttributedString(string: text, attributes: attributes))
        }
        return output
    }

    /// Removes trailing newlines, scales fonts above 1 pt (rounded to nearest even tie) and paragraph metrics and tab
    /// stops. The full page does not use this.
    public static func scaled(_ source: NSAttributedString, by scale: CGFloat) -> NSAttributedString {
        let output = NSMutableAttributedString(attributedString: source)
        let newlines = CharacterSet.newlines
        while output.length > 0 {
            let last = (output.string as NSString).character(at: output.length - 1)
            guard let unit = Unicode.Scalar(last), newlines.contains(unit) else { break }
            output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1))
        }
        let whole = NSRange(location: 0, length: output.length)
        output.enumerateAttribute(.font, in: whole) { value, range, _ in
            guard let font = value as? NSFont, font.pointSize > 1 else { return }
            let size = (font.pointSize * scale).rounded(.toNearestOrEven)
            let scaledFont = NSFont(descriptor: font.fontDescriptor, size: size) ?? font
            output.addAttribute(.font, value: scaledFont, range: range)
        }
        output.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
            style.lineSpacing *= scale
            style.paragraphSpacing *= scale
            style.paragraphSpacingBefore *= scale
            style.headIndent *= scale
            style.firstLineHeadIndent *= scale
            style.minimumLineHeight *= scale
            style.maximumLineHeight *= scale
            style.tabStops = style.tabStops.map {
                NSTextTab(textAlignment: $0.alignment, location: $0.location * scale, options: $0.options)
            }
            output.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return output
    }
}
