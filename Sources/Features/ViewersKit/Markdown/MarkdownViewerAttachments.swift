import AppKit

extension NSAttributedString.Key {
    static let markdownViewerCopyBlock = NSAttributedString.Key("MarkdownViewerCopyBlock")
    static let markdownViewerTable = NSAttributedString.Key("MarkdownViewerTable")
    static let markdownViewerAnimatedImage = NSAttributedString.Key("MarkdownViewerAnimatedImage")
}

/// Reference type so two adjacent copyable blocks stay separate attribute runs.
public final class MarkdownViewerCopyBlock: NSObject {
    public let text: String
    public init(text: String) { self.text = text }
}

public final class MarkdownViewerTableContent: NSObject {
    public let headers: [String]
    public let rows: [[String]]
    public let plainText: String

    /// Rows are padded to the widest row; `plainText` is tab-joined lines.
    public init?(headers: [String], rows: [[String]]) {
        let columns = max(headers.count, rows.map(\.count).max() ?? 0)
        guard columns > 0 else { return nil }
        func pad(_ row: [String]) -> [String] { row + Array(repeating: "", count: columns - row.count) }
        self.headers = pad(headers)
        self.rows = rows.map(pad)
        self.plainText = ([self.headers] + self.rows)
            .map { $0.joined(separator: "\t") }
            .joined(separator: "\n")
    }
}

final class MarkdownViewerTableAttachmentCell: NSTextAttachmentCell {
    var size: NSSize
    init(size: NSSize) {
        self.size = size
        super.init(imageCell: nil)
    }
    required init(coder: NSCoder) { fatalError("not coded") }
    override func cellSize() -> NSSize { size }
    override func cellBaselineOffset() -> NSPoint { .zero }
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {}
}

final class MarkdownViewerAnimatedImageAttachmentCell: NSTextAttachmentCell {
    let size: NSSize
    init(size: NSSize) {
        self.size = size
        super.init(imageCell: nil)
    }
    required init(coder: NSCoder) { fatalError("not coded") }
    override func cellSize() -> NSSize { size }
    override func cellBaselineOffset() -> NSPoint { .zero }
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {}
}

/// Quote plate geometry, pure so it can be tested without drawing.
public struct MarkdownViewerQuotePlateGeometry: Equatable, Sendable {
    public var plate: CGRect
    public var accentBar: CGRect?

    public static let cornerRadius: CGFloat = 8
    public static let strokeWidth: CGFloat = 1
    public static let accentBarCornerRadius: CGFloat = 1

    public init(frame: CGRect, marginTop: CGFloat, marginBottom: CGFloat, topPadding: CGFloat) {
        let margined = CGRect(
            x: frame.minX,
            y: frame.minY + marginTop,
            width: frame.width,
            height: max(0, frame.height - marginTop - marginBottom)
        )
        plate = margined.insetBy(dx: 0.5, dy: 0.5)
        let barHeight = plate.height - 2 * topPadding
        accentBar = barHeight > 0
            ? CGRect(x: plate.minX + 12, y: plate.minY + topPadding, width: 2, height: barHeight)
            : nil
    }
}

final class MarkdownViewerQuotePlateBlock: NSTextBlock {
    override func drawBackground(
        withFrame frameRect: NSRect,
        in controlView: NSView?,
        characterRange charRange: NSRange,
        layoutManager: NSLayoutManager
    ) {
        let geometry = MarkdownViewerQuotePlateGeometry(
            frame: frameRect,
            marginTop: width(for: .margin, edge: .minY),
            marginBottom: width(for: .margin, edge: .maxY),
            topPadding: width(for: .padding, edge: .minY)
        )
        let radius = MarkdownViewerQuotePlateGeometry.cornerRadius
        let path = NSBezierPath(roundedRect: geometry.plate, xRadius: radius, yRadius: radius)
        MarkdownViewerPalette.quotePlateFill.setFill()
        path.fill()
        MarkdownViewerPalette.quotePlateStroke.setStroke()
        path.lineWidth = MarkdownViewerQuotePlateGeometry.strokeWidth
        path.stroke()
        if let bar = geometry.accentBar {
            MarkdownViewerPalette.quoteAccentBar.setFill()
            let barRadius = MarkdownViewerQuotePlateGeometry.accentBarCornerRadius
            NSBezierPath(roundedRect: bar, xRadius: barRadius, yRadius: barRadius).fill()
        }
    }
}
