import AppKit
import HelpiiDesign
import SwiftUI

/// Mouse location comes from `NSEvent.mouseLocation` so it is screen-global.
public final class NotchChatResizeGripView: NSView {
    public var edges: NotchChatResizeEdges = .bottom
    public var currentSize: () -> CGSize = { .zero }
    public var apply: (CGSize) -> Void = { _ in }
    public var reset: () -> Void = {}
    public var setResizing: (Bool) -> Void = { _ in }
    public var finished: (CGSize) -> Void = { _ in }

    private var dragStartMouse: CGPoint?
    private var dragStartWidth: CGFloat = 0
    private var dragStartHeight: CGFloat = 0
    private var trackingArea: NSTrackingArea?

    public override var mouseDownCanMoveWindow: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    public override func cursorUpdate(with event: NSEvent) { cursor.set() }
    public override func mouseEntered(with event: NSEvent) { cursor.set() }
    public override func mouseExited(with event: NSEvent) { if dragStartMouse == nil { NSCursor.arrow.set() } }

    var cursor: NSCursor {
        if #available(macOS 15, *), let position = NSCursor.FrameResizePosition(rawValue: UInt(edges.cursorPositionRawValue)) {
            return NSCursor.frameResize(position: position, directions: .all)
        }
        switch edges {
        case .bottom: return .resizeUpDown
        case .left, .right: return .resizeLeftRight
        default: return .crosshair
        }
    }

    public override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            reset()
            return
        }
        let size = currentSize()
        dragStartMouse = NSEvent.mouseLocation
        dragStartWidth = size.width
        dragStartHeight = size.height
        setResizing(true)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let dragStartMouse else { return }
        apply(NotchChatResizeDrag.size(edges: edges, startMouse: dragStartMouse, mouse: NSEvent.mouseLocation, startSize: CGSize(width: dragStartWidth, height: dragStartHeight)))
    }

    public override func mouseUp(with event: NSEvent) {
        guard dragStartMouse != nil else { return }
        dragStartMouse = nil
        setResizing(false)
        finished(currentSize())
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { NSCursor.arrow.set() }
    }
}

struct NotchChatResizeGrip: NSViewRepresentable {
    let edges: NotchChatResizeEdges
    let store: NotchChatSizeStore
    let screenHeight: CGFloat?
    let top: CGFloat
    let finished: (CGSize) -> Void

    func makeNSView(context: Context) -> NotchChatResizeGripView {
        let view = NotchChatResizeGripView()
        update(view)
        return view
    }

    func updateNSView(_ view: NotchChatResizeGripView, context: Context) { update(view) }

    private func update(_ view: NotchChatResizeGripView) {
        let store = store, screenHeight = screenHeight, top = top
        view.edges = edges
        view.currentSize = { CGSize(width: store.width, height: store.height(screenHeight: screenHeight, top: top)) }
        view.apply = { store.apply(width: $0.width, height: $0.height, screenHeight: screenHeight, top: top) }
        view.reset = { store.reset() }
        view.setResizing = { store.isResizing = $0 }
        view.finished = finished
    }
}

/// Layout: side grips 7 wide, top 60 and bottom 18 clear; bottom row 7 high with corners 18 wide; second corner row 18 high with cells 7 wide.
public struct NotchChatResizeHandles: View {
    let store: NotchChatSizeStore
    let screenHeight: CGFloat?
    let top: CGFloat
    let finished: (CGSize) -> Void

    public init(store: NotchChatSizeStore, screenHeight: CGFloat?, top: CGFloat, finished: @escaping (CGSize) -> Void = { _ in }) {
        self.store = store
        self.screenHeight = screenHeight
        self.top = top
        self.finished = finished
    }

    private func grip(_ edges: NotchChatResizeEdges) -> NotchChatResizeGrip {
        NotchChatResizeGrip(edges: edges, store: store, screenHeight: screenHeight, top: top, finished: finished)
    }

    public var body: some View {
        ZStack {
            HStack(spacing: 0) {
                grip(.left).frame(width: 7)
                Spacer(minLength: 0)
                grip(.right).frame(width: 7)
            }
            .padding(.top, 60)
            .padding(.bottom, 18)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    grip([.left, .bottom]).frame(width: 7, height: 18)
                    Spacer(minLength: 0)
                    grip([.right, .bottom]).frame(width: 7, height: 18)
                }
                HStack(spacing: 0) {
                    grip([.left, .bottom]).frame(width: 18)
                    grip(.bottom)
                    grip([.right, .bottom]).frame(width: 18)
                }
                .frame(height: 7)
            }
        }
    }
}
