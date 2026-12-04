import CoreGraphics
import DrawingMarks
import Foundation

/// Canvas size and scale: the painter's `configure`.
public struct CanvasMetrics: Sendable, Equatable {
    public var canvasSize: CGSize = .zero
    public var pointsPerUnit: Double = 1
    public var backingScale: Double = 2

    public init() {}

    /// `ppu = w>0 ? pointsW/w : 1`; `backingScale = max(1, backing)`.
    public init(canvasWidth w: Double, canvasHeight h: Double, pointsWidth: Double, backing: Double) {
        canvasSize = CGSize(width: w, height: h)
        pointsPerUnit = w > 0 ? pointsWidth / w : 1
        backingScale = Swift.max(1, backing)
    }

    /// Units per point: `1/max(ppu, 0.01)`.
    public var u: Double { 1 / Swift.max(pointsPerUnit, 0.01) }
    /// Device pixels per canvas unit.
    public var pxu: Double { pointsPerUnit * backingScale }
    public var stageBounds: CGRect { CGRect(x: 0, y: 0, width: canvasSize.width * pointsPerUnit, height: canvasSize.height * pointsPerUnit) }
}

/// `frame(rect, anchor)`: a layer's bounds keep the path's real coordinates, so `transform` acts about the SVG origin.
public struct LayerFrame: Sendable, Equatable {
    public var bounds: CGRect
    public var anchorPoint: CGPoint
    public var position: CGPoint

    public init(rect: CGRect, anchor: CGPoint) {
        bounds = rect
        if rect.width <= 0 || rect.height <= 0 {
            anchorPoint = .zero
            position = rect.origin
        } else {
            anchorPoint = CGPoint(x: (anchor.x - rect.minX) / rect.width, y: (anchor.y - rect.minY) / rect.height)
            position = anchor
        }
    }
}

/// Rect rules of the painter's layers.
public enum PaintRects {
    /// Path box, grown by the line width each side if stroked.
    public static func shape(pathBox: CGRect, lineWidth: Double, stroked: Bool) -> CGRect {
        if pathBox.isNull || pathBox.isEmpty && pathBox.width == 0 && pathBox.height == 0 { return .zero }
        return stroked ? pathBox.insetBy(dx: -lineWidth, dy: -lineWidth) : pathBox
    }

    /// Centreline box grown by `lineWidth/2 + 2`.
    public static func maskContainer(centrelineBox: CGRect, lineWidth: Double) -> CGRect {
        let grow = lineWidth / 2 + 2
        return centrelineBox.insetBy(dx: -grow, dy: -grow)
    }

    /// Path box grown by 10% of its width and height each side.
    public static func wash(pathBox: CGRect) -> CGRect {
        pathBox.insetBy(dx: -pathBox.width * WashFilter.boundsGrowth, dy: -pathBox.height * WashFilter.boundsGrowth)
    }

    /// Box grown by 2 each side.
    public static func grain(box: CGRect) -> CGRect {
        box.insetBy(dx: -GrainFilter.boundsGrowth, dy: -GrainFilter.boundsGrowth)
    }

    public static func photo(_ box: Box) -> CGRect {
        CGRect(x: box.x, y: box.y, width: Swift.max(8, box.w), height: Swift.max(8, box.h))
    }
}

public extension Box {
    var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

/// The canvas mapped onto its display. AppKit y is up, the canvas is down.
public struct CanvasScreenMapping: Sendable, Equatable {
    public var displayFrame: CGRect
    public var canvasSize: CGSize

    public init(displayFrame: CGRect, canvasSize: CGSize) {
        self.displayFrame = displayFrame
        self.canvasSize = canvasSize
    }

    /// Points per canvas unit, 1 if the canvas has no width.
    public var scale: Double { canvasSize.width > 0 ? displayFrame.width / canvasSize.width : 1 }

    public func screenPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: displayFrame.minX + p.x * scale, y: displayFrame.maxY - p.y * scale)
    }

    /// The screen rect of a canvas rect.
    public func screenRect(_ r: CGRect) -> CGRect {
        CGRect(x: displayFrame.minX + r.minX * scale, y: displayFrame.maxY - r.maxY * scale, width: r.width * scale, height: r.height * scale)
    }
}

/// Within a group nodes sort by depth, then arrival, so a repaint keeps its place. `PaintNode.depth`
public enum DepthOrder {
    /// The index in `existing` (bottom to top) a node of `depth` goes at. Equal depths keep arrival order.
    public static func insertionIndex(depth: Double, existing: [Double]) -> Int {
        existing.firstIndex { $0 > depth } ?? existing.count
    }
}
