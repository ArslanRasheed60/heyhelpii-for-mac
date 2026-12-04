import AppKit

/// Base of the layer-animated decorations. Subclasses override the two hooks.
open class HomeSpaceLoopingLayerHostView: NSView {
    private var lastLaidOutSize: CGSize = .zero

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    open override var isFlipped: Bool { true }

    open override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Runs inside a transaction with actions disabled. Slot +0x70.
    open func rebuildGeometry() {}

    /// Slot +0x78.
    open func restartLoops() {}

    open override func layout() {
        super.layout()
        guard bounds.size != lastLaidOutSize else { return }
        lastLaidOutSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rebuildGeometry()
        CATransaction.commit()
        restartLoops()
    }

    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        applyBackingScale()
        restartLoops()
    }

    open override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyBackingScale()
    }

    private func applyBackingScale() {
        let scale = window?.backingScaleFactor ?? 2
        func apply(to layer: CALayer) {
            layer.contentsScale = scale
            // Going below the first level is our reading: the shape layers inside the upper group need it to draw
            // sharply.
            layer.sublayers?.forEach(apply)
        }
        if let layer { apply(to: layer) }
    }
}
