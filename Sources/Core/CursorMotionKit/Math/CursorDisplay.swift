import CoreGraphics
import Foundation

/// A key built from a display frame, for maps of per-screen state.
public struct ScreenFrameKey: Sendable, Hashable, CustomStringConvertible {
    public let description: String

    public init(_ frame: CGRect) {
        description = "\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))"
    }
}

/// What the cursor needs to know about one display, supplied by the host so no AppKit enters this package.
///
/// `frame` and `visibleFrame` are AppKit global coordinates (bottom-left origin). "Local" is top-left origin within
/// `frame`, which is where the companion's centre lives.
public struct CursorDisplay: Sendable, Hashable {
    public var frame: CGRect
    public var visibleFrame: CGRect?
    public var maximumFramesPerSecond: Int?
    /// Width and height of the notch from `safeAreaInsets` and the auxiliary top areas, zero without one.
    public var notchSize: CGSize

    public init(
        frame: CGRect, visibleFrame: CGRect? = nil, maximumFramesPerSecond: Int? = nil, notchSize: CGSize = .zero
    ) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.maximumFramesPerSecond = maximumFramesPerSecond
        self.notchSize = notchSize
    }

    public var key: ScreenFrameKey { ScreenFrameKey(frame) }

    public var size: CGSize { frame.size }

    public func local(fromGlobal global: CGPoint) -> CGPoint {
        CGPoint(x: global.x - frame.minX, y: frame.height - (global.y - frame.minY))
    }

    public func global(fromLocal local: CGPoint) -> CGPoint {
        CGPoint(x: local.x + frame.minX, y: frame.minY + frame.height - local.y)
    }

    public func contains(global: CGPoint) -> Bool { frame.contains(global) }

    /// True when `other`'s centre lies in this display, or the two frames are equal.
    public func matches(displayFrame other: CGRect) -> Bool {
        frame.contains(CGPoint(x: other.midX, y: other.midY)) || frame.equalTo(other)
    }

    /// `visibleFrame` in local space, falling back to the whole screen.
    public var localVisibleFrame: CGRect {
        let visible = visibleFrame ?? frame
        return CGRect(
            x: visible.minX - frame.minX, y: frame.maxY - visible.maxY, width: visible.width, height: visible.height)
    }

    public var pointerRateHz: Int {
        max(CursorConstants.minimumFollowRateHz, maximumFramesPerSecond ?? CursorConstants.minimumFollowRateHz)
    }

    /// `min(120, max(60, fps))` for the stroke follower timer.
    public var followerRateHz: Int {
        min(
            CursorConstants.followerRateRange.upperBound,
            max(
                CursorConstants.followerRateRange.lowerBound,
                maximumFramesPerSecond ?? CursorConstants.followerRateRange.lowerBound))
    }
}

/// Mover positions on a stage view.
public enum MoverGeometry {
    /// Rounds to the nearest backing pixel. The scale is the window's, else the main screen's, else 2.
    public static func snapped(_ value: CGFloat, backingScale: CGFloat?) -> CGFloat {
        let scale = backingScale ?? CursorConstants.appearanceFallbackBackingScale
        return (value * scale).rounded() / scale
    }

    /// The `sublayerTransform` translation for a model position. `ySign` is measured once from the layer tree.
    public static func translation(
        model: CGPoint, role: OverlayCursorStageRole, backingScale: CGFloat?, ySign: CGFloat
    ) -> CGVector {
        let anchor = role.localAnchor
        return CGVector(
            dx: snapped(model.x, backingScale: backingScale) - anchor.x,
            dy: (snapped(model.y, backingScale: backingScale) - anchor.y) * ySign)
    }
}
