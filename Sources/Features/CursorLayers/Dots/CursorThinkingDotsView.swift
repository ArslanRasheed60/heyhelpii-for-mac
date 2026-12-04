import AppKit
import CursorMotionKit
import SwiftUI

/// A layer-backed view with a glow container, unclipped and transparent to the mouse. `CursorVoicePieceLayerView`
public class CursorVoicePieceView: NSView {
    public let glowContainerLayer: CALayer

    public init(frame frameRect: NSRect, glowContainer: CALayer) {
        glowContainerLayer = glowContainer
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(glowContainer)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// `contentsAreFlipped` of the view's layer, or `isFlipped` without one.
    public var isYDown: Bool { layer?.contentsAreFlipped() ?? isFlipped }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

public final class CursorThinkingDotsView: CursorVoicePieceView {
    public let dots: ThinkingDotsLayers

    public init(scheduler: any CursorScheduling) {
        let glow = CALayer()
        dots = ThinkingDotsLayers(glowContainer: glow, scheduler: scheduler)
        super.init(frame: NSRect(origin: .zero, size: ThinkingDotsLayers.viewSize), glowContainer: glow)
    }

    public override func layout() {
        super.layout()
        dots.layout(bounds: bounds, isYDown: isYDown)
        dots.setContentsScale(LayerScale.resolved(for: self))
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        dots.setContentsScale(LayerScale.resolved(for: self))
        dots.layout(bounds: bounds, isYDown: isYDown)
        dots.movedToWindow(isInWindow: window != nil)
    }
}

/// The dots piece, framed 24 × 24 with its 64 × 64 view overflowing.
public struct CursorThinkingDots: View {
    public var isThinking: Bool
    public var mergesIntoTriangleWhenDone: Bool
    public var tint: OverlayCursorColorChoice
    public var scheduler: any CursorScheduling
    public var onCursorBodyHoldChange: (Bool) -> Void

    public init(
        isThinking: Bool, mergesIntoTriangleWhenDone: Bool, tint: OverlayCursorColorChoice,
        scheduler: any CursorScheduling, onCursorBodyHoldChange: @escaping (Bool) -> Void
    ) {
        self.isThinking = isThinking
        self.mergesIntoTriangleWhenDone = mergesIntoTriangleWhenDone
        self.tint = tint
        self.scheduler = scheduler
        self.onCursorBodyHoldChange = onCursorBodyHoldChange
    }

    public var body: some View {
        Representable(content: self)
            .frame(width: ThinkingDotsLayers.viewSize.width, height: ThinkingDotsLayers.viewSize.height)
            .frame(width: ThinkingDotsLayers.swiftUIFrame.width, height: ThinkingDotsLayers.swiftUIFrame.height)
    }

    private struct Representable: NSViewRepresentable {
        var content: CursorThinkingDots

        func makeNSView(context: Context) -> CursorThinkingDotsView {
            CursorThinkingDotsView(scheduler: content.scheduler)
        }

        func updateNSView(_ view: CursorThinkingDotsView, context: Context) {
            // A hold can change inside a SwiftUI update, which must not publish back into the graph.
            let onChange = content.onCursorBodyHoldChange
            view.dots.onCursorBodyHoldChange = { holding in
                DispatchQueue.main.async { onChange(holding) }
            }
            view.dots.configure(
                isThinking: content.isThinking, mergesIntoTriangleWhenDone: content.mergesIntoTriangleWhenDone,
                tint: content.tint, isInWindow: view.window != nil)
        }

        static func dismantleNSView(_ view: CursorThinkingDotsView, coordinator: ()) {
            view.dots.dismantle()
        }
    }
}
