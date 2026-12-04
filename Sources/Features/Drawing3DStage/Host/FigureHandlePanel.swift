import AppKit

/// The click-taking panel over a figure. The rest of the overlay stays click-through because this is the only thing
/// over the figure that takes the mouse.
public final class FigureHandlePanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

/// A nearly clear view: alpha 1/255 is invisible, and enough for the window server to route clicks to it.
final class FigureHandleView: NSView {
    weak var handle: FigureStageHandle?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0, alpha: 0.0039215686)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { handle?.pointerHover(inside: true) }
    override func mouseMoved(with event: NSEvent) { handle?.pointerHover(inside: true) }
    override func mouseExited(with event: NSEvent) { handle?.pointerHover(inside: false) }
    override func mouseDown(with event: NSEvent) { handle?.down(viewPoint: convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { handle?.dragged(viewPoint: convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { handle?.up(viewPoint: convert(event.locationInWindow, from: nil)) }
}

/// One per stage, made by the canvas right after the stage.
public final class FigureStageHandle {
    public weak var host: FigureStageHost?
    public private(set) lazy var panel: FigureHandlePanel = makePanel()
    public let displayFrame: CGRect
    public let pointsPerUnit: CGFloat
    public weak var canvasWindow: NSWindow?

    public init(host: FigureStageHost, displayFrame: CGRect, pointsPerUnit: CGFloat, canvasWindow: NSWindow?) {
        self.host = host
        self.displayFrame = displayFrame
        self.pointsPerUnit = pointsPerUnit
        self.canvasWindow = canvasWindow
        host.model.onInteractiveRectChange = { [weak self] rect in self?.place(rect) }
    }

    private func makePanel() -> FigureHandlePanel {
        let panel = FigureHandlePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = canvasWindow?.level ?? NSWindow.Level(rawValue: 999)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let view = FigureHandleView(frame: .zero)
        view.handle = self
        panel.contentView = view
        return panel
    }

    func place(_ rect: CGRect?) {
        guard let frame = HandlePlacement.frame(rect: rect, display: displayFrame, pointsPerUnit: pointsPerUnit) else {
            panel.orderOut(nil)
            return
        }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        guard !panel.isVisible else { return }
        if let canvasWindow, canvasWindow.isVisible {
            panel.order(.above, relativeTo: canvasWindow.windowNumber)
        } else {
            panel.orderFrontRegardless()
        }
    }

    /// Every handler first checks the stage is still in a tree.
    private var liveHost: FigureStageHost? {
        guard let host, host.layer.superlayer != nil else {
            tearDown()
            return nil
        }
        return host
    }

    private func canvasPoint(_ viewPoint: CGPoint) -> CGPoint {
        HandlePlacement.canvasPoint(viewPoint: viewPoint, panelFrame: panel.frame, display: displayFrame, pointsPerUnit: pointsPerUnit)
    }

    func pointerHover(inside: Bool) {
        guard liveHost != nil else { return }
        (inside ? NSCursor.openHand : NSCursor.arrow).set()
    }

    func down(viewPoint: CGPoint) {
        guard let host = liveHost else { return }
        NSCursor.closedHand.set()
        host.model.pointerDown(at: canvasPoint(viewPoint))
    }

    func dragged(viewPoint: CGPoint) {
        guard let host = liveHost else { return }
        NSCursor.closedHand.set()
        host.model.pointerDragged(to: canvasPoint(viewPoint))
        host.startLink()
    }

    func up(viewPoint: CGPoint) {
        guard let host = liveHost else { return }
        NSCursor.openHand.set()
        host.model.pointerUp(at: canvasPoint(viewPoint), pickEach: { host.pickEach(points: $0) })
        host.startLink()
    }

    public func tearDown() {
        host?.model.onInteractiveRectChange = nil
        host?.model.onPartClicked = nil
        host = nil
        if panel.isVisible, panel.frame.contains(NSEvent.mouseLocation) { NSCursor.arrow.set() }
        panel.orderOut(nil)
        (panel.contentView as? FigureHandleView)?.handle = nil
    }
}
