import CoreGraphics
import Foundation

/// One screen capture a drive steers by. `frame` is the display in AppKit global coordinates; `pixelSize` is the image
/// the model sees, so model coordinates are screenshot pixels, not points.
public struct DriveScreenCapture: Sendable, Equatable {
    public var displayID: UInt32
    public var frame: CGRect
    public var pixelSize: CGSize
    public var isPrimary: Bool
    public var imageData: Data?

    public init(displayID: UInt32, frame: CGRect, pixelSize: CGSize, isPrimary: Bool = false, imageData: Data? = nil) {
        self.displayID = displayID
        self.frame = frame
        self.pixelSize = pixelSize
        self.isPrimary = isPrimary
        self.imageData = imageData
    }
}

/// Screenshot pixels to and from global points.
public struct ScreenshotCoordinateMapper: Sendable, Equatable {
    public var frame: CGRect
    public var pixelSize: CGSize
    /// The height of the screen at the origin. CoreGraphics y runs down from its top edge.
    public var primaryScreenHeight: CGFloat

    /// Falls back to the capture's own frame when no primary screen is known.
    public init(capture: DriveScreenCapture, primaryScreenHeight: CGFloat?) {
        frame = capture.frame
        pixelSize = capture.pixelSize
        self.primaryScreenHeight = primaryScreenHeight ?? capture.frame.height
    }

    private var scaleX: CGFloat { frame.width / max(1, pixelSize.width) }
    private var scaleY: CGFloat { frame.height / max(1, pixelSize.height) }

    public func appKitPoint(imageX x: Double, imageY y: Double) -> CGPoint {
        CGPoint(x: frame.minX + x * scaleX, y: frame.maxY - y * scaleY)
    }

    public func coreGraphicsPoint(imageX x: Double, imageY y: Double) -> CGPoint {
        let appKit = appKitPoint(imageX: x, imageY: y)
        return CGPoint(x: appKit.x, y: primaryScreenHeight - appKit.y)
    }

    public func imagePoint(coreGraphics point: CGPoint) -> CGPoint {
        let appKitY = primaryScreenHeight - point.y
        return CGPoint(x: (point.x - frame.minX) / scaleX, y: (frame.maxY - appKitY) / scaleY)
    }

    public func containsImagePoint(_ point: CGPoint) -> Bool {
        point.x >= 0 && point.y >= 0 && point.x < pixelSize.width && point.y < pixelSize.height
    }

    public func displayRect(region: [Double]) -> CGRect? {
        guard region.count == 4 else { return nil }
        return CGRect(
            x: min(region[0], region[2]) * scaleX, y: min(region[1], region[3]) * scaleY,
            width: abs(region[2] - region[0]) * scaleX, height: abs(region[3] - region[1]) * scaleY)
    }
}
