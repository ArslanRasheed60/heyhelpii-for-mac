import AppKit

/// The small copy control over code blocks and quotes.
final class MarkdownViewerCopyBlockButton: NSView {
    static let side: CGFloat = 22
    static let inset: CGFloat = 6
    static let resetDelay: TimeInterval = 1.4

    /// Frame rule, in text-view coordinates.
    static func frame(
        originX: CGFloat,
        originY: CGFloat,
        lineFragment: CGRect,
        blockRightPadding: CGFloat,
        blockTopPadding: CGFloat,
        containerWidth: CGFloat
    ) -> CGRect {
        CGRect(
            x: originX + min(lineFragment.maxX + blockRightPadding, containerWidth) - side - inset,
            y: originY + (lineFragment.minY - blockTopPadding) + inset,
            width: side,
            height: side
        )
    }

    let copyText: String
    var onCopied: (() -> Void)?
    private let imageView = NSImageView()
    private(set) var isHovered = false
    private(set) var didCopy = false
    private var resetWorkItem: DispatchWorkItem?
    private var trackingArea: NSTrackingArea?

    init(copyText: String) {
        self.copyText = copyText
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        layer?.cornerRadius = 6
        imageView.frame = bounds
        imageView.imageScaling = .scaleNone
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        toolTip = "Copy"
        setAccessibilityLabel("Copy")
        setAccessibilityRole(.button)
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("not coded") }

    deinit { resetWorkItem?.cancel() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidChangeEffectiveAppearance() { refreshAppearance() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshAppearance()
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        performCopy()
    }

    func performCopy(pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(copyText, forType: .string)
        onCopied?()
        resetWorkItem?.cancel()
        didCopy = true
        refreshAppearance()
        let item = DispatchWorkItem { [weak self] in
            self?.didCopy = false
            self?.refreshAppearance()
        }
        resetWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.resetDelay, execute: item)
    }

    static func tintAlpha(isHoveredOrCopied: Bool, isDark: Bool) -> CGFloat {
        guard isHoveredOrCopied else { return 0.5 }
        return isDark ? 0.95 : 0.8
    }

    static func backgroundAlpha(isHovered: Bool, isDark: Bool) -> CGFloat {
        guard isHovered else { return 0 }
        return isDark ? 0.1 : 0.07
    }

    private func refreshAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let base = isDark ? NSColor.white : NSColor.black
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        imageView.image = NSImage(systemSymbolName: didCopy ? "checkmark" : "doc.on.doc", accessibilityDescription: "Copy")?
            .withSymbolConfiguration(configuration)
        imageView.contentTintColor = base.withAlphaComponent(
            Self.tintAlpha(isHoveredOrCopied: isHovered || didCopy, isDark: isDark)
        )
        layer?.backgroundColor = base
            .withAlphaComponent(Self.backgroundAlpha(isHovered: isHovered, isDark: isDark)).cgColor
    }
}
