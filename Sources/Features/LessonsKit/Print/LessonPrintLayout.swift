import CoreGraphics
import Foundation

/// The polaroid's geometry, in points with the origin at the bottom left as the card image is drawn.
public struct LessonPrintLayout: Sendable, Equatable {
    public static let maximumCardWidth = 560.0
    public static let minimumCardWidth = 300.0
    public static let screenWidthShare = 0.32
    public static let marginShare = 0.045
    public static let captionShare = 0.17
    public static let minimumAspect = 0.2
    public static let paperCornerRadius = 4.0
    public static let photoCornerRadius = 1.5

    public var cardSize: CGSize
    public var photoRect: CGRect
    public var captionRect: CGRect

    /// The picture keeps the screen's shape, whatever the picture is.
    public init(screenSize: CGSize) {
        let width = min(Self.maximumCardWidth, max(Self.minimumCardWidth, Double(screenSize.width) * Self.screenWidthShare))
        self.init(cardWidth: width, aspect: Double(screenSize.width) / max(1, Double(screenSize.height)))
    }

    /// Photo above a caption strip. There is a margin above and beside the photo but none under the caption.
    public init(cardWidth: Double, aspect: Double) {
        let margin = (cardWidth * Self.marginShare).rounded()
        let photoWidth = cardWidth - margin * 2
        let photoHeight = (photoWidth / max(Self.minimumAspect, aspect)).rounded()
        let captionHeight = (photoWidth * Self.captionShare).rounded()
        cardSize = CGSize(width: cardWidth, height: margin + photoHeight + captionHeight)
        photoRect = CGRect(x: margin, y: captionHeight, width: photoWidth, height: photoHeight)
        captionRect = CGRect(x: margin, y: 0, width: photoWidth, height: captionHeight)
    }
}

/// Where the card sits on the screen and where it docks, in the panel's layer space, y up.
public struct LessonPrintPlacement: Sendable, Equatable {
    public static let verticalCentreShare = 0.54
    public static let dockedWidth = 68.0
    public static let homeOverlap = 7.0

    public var screenSize: CGSize
    public var topInset: Double
    /// The clipping layer's frame. It ends under the menu bar, so a docked card hangs from it and tucks out of sight.
    public var containerFrame: CGRect
    public var cardFrame: CGRect
    public var home: CGPoint
    public var dockedScale: Double
    public var dockedHeight: Double

    public init(screen: LessonScreen, layout: LessonPrintLayout) {
        screenSize = screen.frame.size
        topInset = Self.topInset(screen: screen)
        let width = Double(screenSize.width)
        let height = Double(screenSize.height)
        let cardWidth = Double(layout.cardSize.width)
        let cardHeight = Double(layout.cardSize.height)
        containerFrame = CGRect(x: 0, y: 0, width: width, height: height - topInset)
        cardFrame = CGRect(
            x: ((width - cardWidth) / 2).rounded(),
            y: (height * Self.verticalCentreShare - cardHeight / 2).rounded(),
            width: cardWidth,
            height: cardHeight
        )
        home = CGPoint(x: width / 2, y: height - topInset + Self.homeOverlap)
        dockedScale = Self.dockedWidth / cardWidth
        dockedHeight = cardHeight * dockedScale
    }

    /// Safe area if > 1, else the menu bar's height if > 1, else 24.
    public static func topInset(screen: LessonScreen) -> Double {
        if screen.safeAreaTop > 1 { return Double(screen.safeAreaTop) }
        let bar = Double(screen.frame.maxY - screen.visibleFrame.maxY)
        return bar > 1 ? bar : 24
    }

    /// The card's anchor is the middle of its top edge, so this is where the flight starts.
    public var cardPosition: CGPoint {
        CGPoint(x: cardFrame.midX, y: cardFrame.maxY)
    }
}

/// When each stage of a print happens, in `CACurrentMediaTime` seconds.
public struct LessonPrintTimeline: Sendable, Equatable {
    public enum Path: Sendable, Equatable {
        /// Nothing moves: fade in, hold, fade out.
        case reduceMotion
        /// The card pops up over the screen. Used when printing while no drawing is up.
        case grow
        /// The whole screen warps down into the card as the drawing leaves.
        case warp
    }

    public static let growFlightDelay = 0.22 + 0.4
    public static let warpDelay = 0.04
    public static let warpDuration = 0.55
    public static let warpLinkStop = 0.63
    public static let warpHold = 0.4
    public static let dimTail = 0.42
    public static let dimRise = 0.34
    public static let dimOpacity = 0.3
    public static let flashDuration = 0.22
    public static let flashOpacity = 0.32
    public static let growFadeDuration = 0.2
    public static let titleFadeDuration = 0.25
    public static let flightDuration = 0.62
    public static let swingDuration = 0.55
    public static let tuckDuration = 0.24
    public static let finishSlack = 0.05
    public static let reduceMotionFadeIn = 0.2
    public static let reduceMotionFadeOutAt = 1.1
    public static let reduceMotionFadeOut = 0.3
    public static let reduceMotionFinish = 1.45
    public static let minimumFinishDelay = 0.1

    public var path: Path
    public var start: TimeInterval
    public var warpStart: TimeInterval
    public var warpEnd: TimeInterval
    public var dimEnd: TimeInterval
    public var flightStart: TimeInterval
    public var swingStart: TimeInterval
    public var tuckStart: TimeInterval
    public var finish: TimeInterval

    public init(path: Path, start: TimeInterval) {
        self.path = path
        self.start = start
        switch path {
        case .reduceMotion:
            warpStart = start
            warpEnd = start
            dimEnd = start
            flightStart = start
            swingStart = start
            tuckStart = start
            finish = start + Self.reduceMotionFinish
        case .grow:
            warpStart = start
            warpEnd = start
            dimEnd = start
            flightStart = start + Self.growFlightDelay
            swingStart = flightStart + Self.flightDuration
            tuckStart = swingStart + Self.swingDuration
            finish = tuckStart + Self.tuckDuration + Self.finishSlack
        case .warp:
            warpStart = start + Self.warpDelay
            warpEnd = warpStart + Self.warpDuration
            flightStart = warpEnd + Self.warpHold
            dimEnd = flightStart + Self.dimTail
            swingStart = flightStart + Self.flightDuration
            tuckStart = swingStart + Self.swingDuration
            finish = tuckStart + Self.tuckDuration + Self.finishSlack
        }
    }

    /// `warp` needs both the caller's request and a warp that could be built; Reduce Motion beats both.
    public static func path(reduceMotion: Bool, hasWarp: Bool) -> Path {
        if reduceMotion { return .reduceMotion }
        return hasWarp ? .warp : .grow
    }

    /// Warp progress and whether it is done, from the time since the warp's start.
    public static func warpProgress(elapsed: TimeInterval) -> (progress: Float, isFinished: Bool) {
        (Float(max(0, min(1, elapsed / warpDuration))), elapsed >= warpLinkStop)
    }
}
