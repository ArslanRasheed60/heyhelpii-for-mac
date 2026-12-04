import AppKit
import SwiftUI

/// Scroll-wheel axis lock. The first non-zero delta in a gesture picks the axis.
public struct MarkdownViewerTableScrollGesture: Equatable, Sendable {
    public enum Axis: Sendable { case horizontal, vertical }
    public private(set) var gestureAxis: Axis?

    public init() {}

    public enum Phase: Sendable { case began, mayBegin, changed, ended, cancelled }

    @discardableResult
    public mutating func update(phase: Phase, deltaX: CGFloat, deltaY: CGFloat) -> Axis? {
        if phase == .began || phase == .mayBegin { gestureAxis = nil }
        if gestureAxis == nil, deltaX != 0 || deltaY != 0 {
            gestureAxis = abs(deltaX) >= abs(deltaY) ? .horizontal : .vertical
        }
        let axis = gestureAxis
        if phase == .ended || phase == .cancelled { gestureAxis = nil }
        return axis
    }
}

/// Table attachment content. Hosts the grid; radius 8 with an outline drawn above it.
public final class MarkdownViewerTableScrollView: NSScrollView {
    public let content: MarkdownViewerTableContent
    public static let cornerRadius: CGFloat = 8
    public static let outlineRadius: CGFloat = 7.5

    private let tableHost: NSHostingView<HomeSpaceCoworkTableGrid>
    private let outlineView = MarkdownViewerTableOutlineView()
    private var scrollGesture = MarkdownViewerTableScrollGesture()
    private var lastWidth: CGFloat = -1
    public private(set) var measuredSize: NSSize = .zero

    public init(content: MarkdownViewerTableContent) {
        self.content = content
        tableHost = NSHostingView(rootView: HomeSpaceCoworkTableGrid(
            headers: content.headers,
            rows: content.rows,
            columnWidths: HomeSpaceCoworkTableLayout.columnWidths(
                headers: content.headers, rows: content.rows, availableWidth: 0
            )
        ))
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = false
        horizontalScrollElasticity = .allowed
        verticalScrollElasticity = .none
        documentView = tableHost
        wantsLayer = true
        layer?.cornerRadius = Self.cornerRadius
        layer?.masksToBounds = true
        addSubview(outlineView)
    }

    required init?(coder: NSCoder) { fatalError("not coded") }

    /// Size for an available width: the outline's 2 pt plus a scroller reserve when it scrolls.
    public func size(forAvailableWidth available: CGFloat) -> NSSize {
        let width = max(1, available)
        let inner = max(1, width - 2)
        if width == lastWidth { return measuredSize }
        lastWidth = width
        let columns = HomeSpaceCoworkTableLayout.columnWidths(
            headers: content.headers, rows: content.rows, availableWidth: inner
        )
        tableHost.rootView = HomeSpaceCoworkTableGrid(
            headers: content.headers, rows: content.rows, columnWidths: columns
        )
        let gridWidth = columns.reduce(0, +)
        tableHost.frame.size = NSSize(width: gridWidth, height: 1)
        let gridHeight = ceil(tableHost.fittingSize.height)
        tableHost.frame.size = NSSize(width: gridWidth, height: gridHeight)
        let scrolls = gridWidth > inner
        hasHorizontalScroller = scrolls
        let reserve = scrolls
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: NSScroller.preferredScrollerStyle)
            : 0
        measuredSize = NSSize(width: width, height: gridHeight + reserve + 2)
        return measuredSize
    }

    public override func tile() {
        super.tile()
        outlineView.frame = bounds
        contentView.frame = bounds.insetBy(dx: 1, dy: 1)
    }

    public override func scrollWheel(with event: NSEvent) {
        let phase: MarkdownViewerTableScrollGesture.Phase = switch event.phase {
        case .began: .began
        case .mayBegin: .mayBegin
        case .ended: .ended
        case .cancelled: .cancelled
        default: .changed
        }
        let axis = scrollGesture.update(phase: phase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY)
        guard let axis, let source = event.cgEvent?.copy() else {
            super.scrollWheel(with: event)
            return
        }
        Self.zeroOtherAxis(of: source, keeping: axis)
        guard let filtered = NSEvent(cgEvent: source) else {
            super.scrollWheel(with: event)
            return
        }
        if axis == .vertical {
            enclosingScrollView?.scrollWheel(with: filtered)
        } else {
            super.scrollWheel(with: filtered)
        }
    }

    private static func zeroOtherAxis(of event: CGEvent, keeping axis: MarkdownViewerTableScrollGesture.Axis) {
        let fields: [CGEventField] = axis == .vertical
            ? [.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2]
            : [.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1]
        for field in fields { event.setDoubleValueField(field, value: 0) }
    }
}

final class MarkdownViewerTableOutlineView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(HomeSpaceCoworkTableLayout.dividerOpacity).setStroke()
        let radius = MarkdownViewerTableScrollView.outlineRadius
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        path.lineWidth = 1
        path.stroke()
    }
}
