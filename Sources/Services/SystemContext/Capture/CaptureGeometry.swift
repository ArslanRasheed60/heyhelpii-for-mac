import Foundation
import CoreGraphics

public struct CaptureDisplayInfo: Equatable, Sendable {
    public var displayID: UInt32
    public var frame: CGRect
    public var width: Int
    public var height: Int
    /// Frame of the `NSScreen` with this `NSScreenNumber`, nil when unmapped.
    public var screenFrame: CGRect?
    public var backingScale: CGFloat?
    public var isMainScreen: Bool
    public init(displayID: UInt32, frame: CGRect, width: Int, height: Int, screenFrame: CGRect? = nil,
                backingScale: CGFloat? = nil, isMainScreen: Bool = false) {
        self.displayID = displayID
        self.frame = frame
        self.width = width
        self.height = height
        self.screenFrame = screenFrame
        self.backingScale = backingScale
        self.isMainScreen = isMainScreen
    }
    /// Frame used for size and cursor tests: screen frame, or `SCDisplay.frame` origin with pixel-count size.
    public var captureFrame: CGRect {
        screenFrame ?? CGRect(x: frame.minX, y: frame.minY, width: CGFloat(width), height: CGFloat(height))
    }
}

public enum CaptureGeometry {
    public static let normalLongEdge = 1280
    public static let highResolutionCap = 2000
    public static let screenJPEGQuality = 0.8
    public static let regionJPEGQuality = 0.85
    public static let zoomMaxLongEdge = 1600.0
    public static let fallbackBackingScale: CGFloat = 2.0
    public static let samplerWidth = 192
    public static let contentProbeSize = (width: 320, height: 240)

    public static func longEdge(highResolution: Bool, frame: CGRect) -> Int {
        highResolution ? min(highResolutionCap, max(normalLongEdge, Int(max(frame.width, frame.height)))) : normalLongEdge
    }

    public static func requestSize(highResolution: Bool, frame: CGRect) -> (width: Int, height: Int) {
        let edge = longEdge(highResolution: highResolution, frame: frame)
        let aspect = Double(frame.width / max(1.0, frame.height))
        if frame.width < frame.height { return (Int(Double(edge) * aspect), edge) }
        return (edge, Int(Double(edge) / aspect))
    }

    /// Cursor display first. Sort frame is the screen frame, else `SCDisplay.frame`.
    public static func sorted(_ displays: [CaptureDisplayInfo], mouse: CGPoint) -> [CaptureDisplayInfo] {
        displays.sorted { a, b in
            (a.screenFrame ?? a.frame).contains(mouse) && !(b.screenFrame ?? b.frame).contains(mouse)
        }
    }

    /// Sent to the model, never shown. `index` is zero based, `count` is all shareable displays.
    public static func label(index: Int, count: Int, isCursorScreen: Bool) -> String {
        if count == 1 { return "the user's screen (the cursor is on it)" }
        return isCursorScreen ? "screen \(index + 1) of \(count) — cursor is on this screen (primary focus)"
                              : "screen \(index + 1) of \(count) — secondary screen"
    }

    public struct RegionPlan: Equatable, Sendable {
        public var sourceRect: CGRect
        public var width: Int
        public var height: Int
    }

    /// Steps 3 and 4. Nil when the region lies outside the screen.
    public static func regionPlan(displayFrame: CGRect, region: CGRect, maxPixelLongEdge: Double, backingScale: CGFloat?) -> RegionPlan? {
        let bounds = CGRect(x: 0, y: 0, width: displayFrame.width, height: displayFrame.height)
        let source = region.standardized.intersection(bounds)
        guard source.width >= 2, source.height >= 2 else { return nil }
        let scaleFactor = backingScale ?? fallbackBackingScale
        let scale = min(1.0, CGFloat(maxPixelLongEdge) / (max(source.width, source.height) * scaleFactor))
        return RegionPlan(sourceRect: source,
                          width: max(2, Int(source.width * scaleFactor * scale)),
                          height: max(2, Int(source.height * scaleFactor * scale)))
    }

    public static func samplerSize(display: CaptureDisplayInfo) -> (width: Int, height: Int) {
        let aspect = CGFloat(display.width) / max(1, CGFloat(display.height))
        return (samplerWidth, max(1, Int(CGFloat(samplerWidth) / aspect)))
    }
}

public enum CompanionCaptureError {
    public static let domain = "CompanionScreenCapture"
    private static func make(_ code: Int, _ text: String) -> NSError {
        NSError(domain: domain, code: code, userInfo: [NSLocalizedDescriptionKey: text])
    }
    public static let noDisplay = make(-1, "There is no display to capture")
    public static let nothingCaptured = make(-2, "Failed to capture any screen")
    public static let regionEncodeFailed = make(-2, "Failed to encode the region")
    public static let regionOutside = make(-3, "The region falls outside the screen")
    public static let noDisplayToSample = make(-3, "No display to sample")
    public static let unreadableSample = make(-4, "Could not read settle sample")
}
