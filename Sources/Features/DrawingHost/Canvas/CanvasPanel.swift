import AppKit
import DrawingPen
import QuartzCore

/// What the canvas needs of its panel. There is one, moved between displays.
@MainActor public protocol CanvasPanelHosting: AnyObject {
    var exists: Bool { get }
    var isVisible: Bool { get }
    var frame: CGRect { get }
    /// `Ensure(frame)`: create if needed, and if the frame differs, move without display and resize the root layer.
    func ensure(frame: CGRect)
    func orderFrontRegardless()
    func orderOut()
    func destroy()
    func setTourLevel(_ isTour: Bool)
    var nsWindow: NSWindow? { get }
}

/// Exact panel numbers not already in `PenCanvasPanelConfiguration`.
public enum CanvasPanelConstants {
    public static let level = PenCanvasPanelConfiguration.level
    public static let tourLevel = 25
}

@MainActor public final class DrawingCanvasPanel: CanvasPanelHosting {
    private let layersBottomToTop: () -> [CALayer]
    private let registerCaptureExcluded: (NSWindow) -> Void
    private var panel: NSPanel?
    private var rootLayer: CALayer?

    public init(layersBottomToTop: @escaping () -> [CALayer], registerCaptureExcluded: @escaping (NSWindow) -> Void = { _ in }) {
        self.layersBottomToTop = layersBottomToTop
        self.registerCaptureExcluded = registerCaptureExcluded
    }

    public var exists: Bool { panel != nil }
    public var isVisible: Bool { panel?.isVisible ?? false }
    public var frame: CGRect { panel?.frame ?? .zero }
    public var nsWindow: NSWindow? { panel }
    public var root: CALayer? { rootLayer }

    public func ensure(frame: CGRect) {
        if panel == nil { build(frame: frame) }
        guard let panel, panel.frame != frame else { return }
        panel.setFrame(frame, display: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rootLayer?.frame = CGRect(origin: .zero, size: frame.size)
        CATransaction.commit()
    }

    private func build(frame: CGRect) {
        let panel = NSPanel(
            contentRect: frame, styleMask: NSWindow.StyleMask(rawValue: PenCanvasPanelConfiguration.styleMaskRawValue),
            backing: .buffered, defer: false)
        panel.isOpaque = PenCanvasPanelConfiguration.isOpaque
        panel.backgroundColor = .clear
        panel.hasShadow = PenCanvasPanelConfiguration.hasShadow
        panel.ignoresMouseEvents = PenCanvasPanelConfiguration.ignoresMouseEvents
        panel.hidesOnDeactivate = PenCanvasPanelConfiguration.hidesOnDeactivate
        panel.isReleasedWhenClosed = PenCanvasPanelConfiguration.isReleasedWhenClosed
        panel.level = NSWindow.Level(rawValue: CanvasPanelConstants.level)
        panel.collectionBehavior = NSWindow.CollectionBehavior(rawValue: PenCanvasPanelConfiguration.collectionBehaviorRawValue)
        panel.sharingType = NSWindow.SharingType(rawValue: PenCanvasPanelConfiguration.sharingTypeRawValue) ?? .readOnly
        registerCaptureExcluded(panel)

        let content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let root = CALayer()
        root.frame = content.bounds
        content.layer = root
        content.wantsLayer = true
        for layer in layersBottomToTop() { root.addSublayer(layer) }
        panel.contentView = content
        self.panel = panel
        rootLayer = root
    }

    public func orderFrontRegardless() { panel?.orderFrontRegardless() }
    public func orderOut() { panel?.orderOut(nil) }

    public func destroy() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        rootLayer = nil
    }

    public func setTourLevel(_ isTour: Bool) {
        panel?.level = NSWindow.Level(rawValue: isTour ? CanvasPanelConstants.tourLevel : CanvasPanelConstants.level)
    }
}
