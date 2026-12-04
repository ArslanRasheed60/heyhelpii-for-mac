import CoreGraphics

/// A stage's rectangles in canvas units.
public struct StageRects: Sendable, Equatable {
    public var rect: CGRect
    public var objectRect: CGRect
    public var labelArea: CGRect
    public var paperArea: CGRect?
    public var outerRect: CGRect

    public static func labelMargin(width: CGFloat) -> CGFloat { min(130, max(56, width * 0.2)) }

    public init(rect: CGRect, card: CGRect?, canvas: CGSize) {
        self.rect = rect
        let margin = Self.labelMargin(width: rect.width)
        objectRect = rect.width <= 2 * margin + 80 ? rect : rect.insetBy(dx: margin, dy: 6)

        let base = card ?? rect
        var clipped = base
        if canvas.width > 0 {
            let safe = CGRect(origin: .zero, size: canvas).insetBy(dx: 4, dy: 4)
            let cut = base.intersection(safe)
            let joined = cut.stageUnion(objectRect)
            clipped = joined.isNull ? base : joined
        }
        if card != nil {
            paperArea = clipped
            labelArea = clipped.insetBy(dx: 18, dy: 20).stageUnion(objectRect)
            let sheet = CGRect(x: clipped.minX - 2, y: clipped.minY - 12,
                               width: clipped.width + 2 + 3 + 2, height: clipped.height + 12 + 5 + 2)
            let canvasRect = CGRect(origin: .zero, size: canvas)
            let cut = canvas.width > 0 ? sheet.intersection(canvasRect) : sheet
            outerRect = cut.isNull ? sheet : cut
        } else {
            paperArea = nil
            labelArea = clipped
            outerRect = clipped
        }
    }

    public func drawableSize(pixelsPerUnit: CGFloat) -> CGSize {
        CGSize(width: (outerRect.width * pixelsPerUnit).rounded(.up), height: (outerRect.height * pixelsPerUnit).rounded(.up))
    }

    /// The object rectangle in drawable pixels.
    public func objectPixels(px: CGFloat) -> CGRect {
        CGRect(x: (objectRect.minX - outerRect.minX) * px, y: (objectRect.minY - outerRect.minY) * px,
               width: objectRect.width * px, height: objectRect.height * px)
    }
}

/// Handle placement.
public enum HandlePlacement {
    public static let minimumSize: CGFloat = 8

    /// The panel frame in screen coordinates, or `nil` when it should be ordered out.
    public static func frame(rect: CGRect?, display: CGRect, pointsPerUnit ppu: CGFloat) -> CGRect? {
        guard let rect, rect.width >= minimumSize, rect.height >= minimumSize else { return nil }
        return CGRect(x: display.minX + rect.minX * ppu, y: display.maxY - rect.maxY * ppu,
                      width: rect.width * ppu, height: rect.height * ppu)
    }

    /// A point in the panel's view (origin bottom-left, in points) to canvas units.
    public static func canvasPoint(viewPoint: CGPoint, panelFrame: CGRect, display: CGRect, pointsPerUnit ppu: CGFloat) -> CGPoint {
        let screenX = panelFrame.minX + viewPoint.x
        let screenY = panelFrame.minY + viewPoint.y
        return CGPoint(x: (screenX - display.minX) / ppu, y: (display.maxY - screenY) / ppu)
    }
}
