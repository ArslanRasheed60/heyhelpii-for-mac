import AppKit

public enum MarkdownViewerPageLayout {
    public static let maximumTextWidth: CGFloat = 660
    public static let minimumHorizontalInset: CGFloat = 36
    public static let verticalInset: CGFloat = 52
    public static let insetChangeThreshold: CGFloat = 0.5

    public static func horizontalInset(forWidth width: CGFloat) -> CGFloat {
        max(minimumHorizontalInset, (width - maximumTextWidth) / 2)
    }
}

/// Text view for both the full page and inline documents. TextKit 1, since `NSTextBlock` requires it.
public final class MarkdownViewerSelectableTextView: NSTextView {
    public var usesPageLayout = false
    public var onCopyWholeDocumentWhenNothingSelected: (() -> Void)?
    public var onCopyBlock: (() -> Void)?
    public var onOpenLink: ((Any) -> Void)?

    public var embeddedImagesActive = true {
        didSet { embeddedImages.forEach { $0.view.playbackAllowed = embeddedImagesActive } }
    }

    private struct EmbeddedTable { var location: Int; var view: MarkdownViewerTableScrollView }
    private struct EmbeddedImage { var location: Int; var view: DocumentAnimatedImageView }
    private struct CopyButton { var range: NSRange; var view: MarkdownViewerCopyBlockButton }

    private var embeddedTables: [EmbeddedTable] = []
    private var embeddedImages: [EmbeddedImage] = []
    private var copyButtons: [CopyButton] = []
    private var isLayingOutEmbeddedContent = false
    private var lastEmbeddedLayoutGeometry: (width: CGFloat, inset: CGFloat)?

    public convenience init() {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(container)
        self.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = true
        isRichText = true
        importsGraphics = false
        drawsBackground = false
        allowsUndo = false
        linkTextAttributes = [.cursor: NSCursor.pointingHand, .foregroundColor: MarkdownViewerPalette.link]
    }

    public func configureForPage() {
        usesPageLayout = true
        textContainerInset = NSSize(width: MarkdownViewerPageLayout.minimumHorizontalInset,
                                    height: MarkdownViewerPageLayout.verticalInset)
        textContainer?.widthTracksTextView = true
        textContainer?.lineFragmentPadding = 0
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    }

    public func configureForInline() {
        textContainerInset = .zero
        textContainer?.widthTracksTextView = true
        textContainer?.heightTracksTextView = false
        textContainer?.lineFragmentPadding = 0
        textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        isVerticallyResizable = false
        isHorizontallyResizable = false
        layoutManager?.allowsNonContiguousLayout = false
    }

    public func setDocument(_ text: NSAttributedString) {
        textStorage?.setAttributedString(text)
        rebuildEmbeddedContent()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        if usesPageLayout {
            let inset = MarkdownViewerPageLayout.horizontalInset(forWidth: newSize.width)
            if abs(inset - textContainerInset.width) > MarkdownViewerPageLayout.insetChangeThreshold {
                textContainerInset = NSSize(width: inset, height: MarkdownViewerPageLayout.verticalInset)
            }
        }
        super.setFrameSize(newSize)
        layoutEmbeddedContent()
    }

    public override func layout() {
        super.layout()
        layoutEmbeddedContent()
    }

    func rebuildEmbeddedContent() {
        copyButtons.forEach { $0.view.removeFromSuperview() }
        embeddedTables.forEach { $0.view.removeFromSuperview() }
        embeddedImages.forEach { $0.view.removeFromSuperview() }
        copyButtons = []
        embeddedTables = []
        embeddedImages = []
        lastEmbeddedLayoutGeometry = nil

        guard let storage = textStorage else { return }
        let whole = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.markdownViewerCopyBlock, in: whole) { value, range, _ in
            guard let block = value as? MarkdownViewerCopyBlock else { return }
            let button = MarkdownViewerCopyBlockButton(copyText: block.text)
            button.onCopied = { [weak self] in self?.onCopyBlock?() }
            addSubview(button)
            copyButtons.append(CopyButton(range: range, view: button))
        }
        storage.enumerateAttribute(.markdownViewerTable, in: whole) { value, range, _ in
            guard let content = value as? MarkdownViewerTableContent else { return }
            let view = MarkdownViewerTableScrollView(content: content)
            addSubview(view)
            embeddedTables.append(EmbeddedTable(location: range.location, view: view))
        }
        storage.enumerateAttribute(.markdownViewerAnimatedImage, in: whole) { value, range, _ in
            guard let image = value as? NSImage else { return }
            let view = DocumentAnimatedImageView(frame: .zero)
            view.sourceImage = image
            view.playbackAllowed = embeddedImagesActive
            addSubview(view)
            embeddedImages.append(EmbeddedImage(location: range.location, view: view))
        }
        layoutEmbeddedContent()
    }

    func layoutEmbeddedContent() {
        guard !isLayingOutEmbeddedContent, let manager = layoutManager, let container = textContainer else { return }
        let geometry = (width: bounds.width, inset: textContainerInset.width)
        if let last = lastEmbeddedLayoutGeometry, last.width == geometry.width, last.inset == geometry.inset { return }
        guard bounds.width > 0 else { return }
        isLayingOutEmbeddedContent = true
        defer { isLayingOutEmbeddedContent = false }
        lastEmbeddedLayoutGeometry = geometry

        let origin = textContainerOrigin
        manager.ensureLayout(for: container)

        for table in embeddedTables {
            let glyph = manager.glyphIndexForCharacter(at: table.location)
            let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let size = table.view.size(forAvailableWidth: fragment.width)
            if let attachment = textStorage?.attribute(.attachment, at: table.location, effectiveRange: nil)
                as? NSTextAttachment,
               let cell = attachment.attachmentCell as? MarkdownViewerTableAttachmentCell,
               cell.size != size {
                cell.size = size
                manager.invalidateLayout(forCharacterRange: NSRange(location: table.location, length: 1),
                                         actualCharacterRange: nil)
            }
        }
        manager.ensureLayout(for: container)

        for table in embeddedTables {
            place(table.view, location: table.location, manager: manager, container: container, origin: origin)
            table.view.needsLayout = true
        }
        for image in embeddedImages {
            place(image.view, location: image.location, manager: manager, container: container, origin: origin)
        }
        for button in copyButtons {
            let glyph = manager.glyphIndexForCharacter(at: button.range.location)
            let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let paddings = textBlockPaddings(at: button.range.location)
            button.view.frame = MarkdownViewerCopyBlockButton.frame(
                originX: origin.x,
                originY: origin.y,
                lineFragment: fragment,
                blockRightPadding: paddings.right,
                blockTopPadding: paddings.top,
                containerWidth: container.size.width
            )
        }
    }

    private func textBlockPaddings(at location: Int) -> (right: CGFloat, top: CGFloat) {
        let style = textStorage?.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
        guard let block = style?.textBlocks.last else { return (0, 0) }
        return (block.width(for: .padding, edge: .maxX), block.width(for: .padding, edge: .minY))
    }

    private func place(
        _ view: NSView,
        location: Int,
        manager: NSLayoutManager,
        container: NSTextContainer,
        origin: CGPoint
    ) {
        let glyphRange = manager.glyphRange(forCharacterRange: NSRange(location: location, length: 1),
                                            actualCharacterRange: nil)
        let rect = manager.boundingRect(forGlyphRange: glyphRange, in: container)
        view.frame = rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    // MARK: Pasteboard

    public override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        var types = super.writablePasteboardTypes
        if !types.contains(.string) { types.append(.string) }
        return types
    }

    public override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let storage = textStorage else {
            return super.writeSelection(to: pboard, type: type)
        }
        let ranges = selectedRanges.map(\.rangeValue)
        let text = ranges.map { Self.plainText(of: storage, in: $0) }.joined(separator: "\n")
        return pboard.setString(text, forType: .string)
    }

    /// Replaces table attachment characters with the table's tab-separated text, walking runs in reverse.
    public static func plainText(of text: NSAttributedString, in range: NSRange) -> String {
        let output = NSMutableString(string: (text.string as NSString).substring(with: range))
        var replacements: [(NSRange, String)] = []
        text.enumerateAttribute(.markdownViewerTable, in: range) { value, run, _ in
            guard let content = value as? MarkdownViewerTableContent else { return }
            replacements.append((NSRange(location: run.location - range.location, length: run.length), content.plainText))
        }
        for (run, replacement) in replacements.reversed() {
            output.replaceCharacters(in: run, with: replacement)
        }
        return output as String
    }

    public override func copy(_ sender: Any?) {
        if selectedRange().length == 0, let handler = onCopyWholeDocumentWhenNothingSelected {
            handler()
        } else {
            super.copy(sender)
        }
    }

    public override func clicked(onLink link: Any, at charIndex: Int) {
        if let onOpenLink {
            onOpenLink(link)
        } else {
            super.clicked(onLink: link, at: charIndex)
        }
    }
}
