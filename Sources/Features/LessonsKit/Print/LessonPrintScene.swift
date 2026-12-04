import CoreGraphics
import Foundation
import QuartzCore

/// The layers and Core Animation of one print, built on a plain root layer so they can be checked without a window.
/// Keys, values and curves are those of.
@MainActor
public final class LessonPrintScene {
    public let containerLayer = CALayer()
    public let cardLayer = CALayer()
    public let paperLayer = CALayer()
    public let titleLayer = CALayer()
    public private(set) var dimLayer: CALayer?
    public private(set) var flashLayer: CALayer?

    private let placement: LessonPrintPlacement
    private let timeline: LessonPrintTimeline

    public init(
        root: CALayer,
        placement: LessonPrintPlacement,
        timeline: LessonPrintTimeline,
        scale: CGFloat,
        cardImage: CGImage?,
        titleImage: CGImage?,
        warpLayer: CALayer? = nil
    ) {
        self.placement = placement
        self.timeline = timeline

        containerLayer.frame = placement.containerFrame
        containerLayer.masksToBounds = true

        cardLayer.anchorPoint = CGPoint(x: 0.5, y: 1)
        cardLayer.frame = placement.cardFrame
        let bounds = CGRect(origin: .zero, size: placement.cardFrame.size)
        paperLayer.frame = bounds
        paperLayer.contentsScale = scale
        paperLayer.contents = cardImage
        paperLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        paperLayer.shadowOpacity = 0.34
        paperLayer.shadowRadius = 12
        paperLayer.shadowOffset = CGSize(width: 0, height: -5)
        paperLayer.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: LessonPrintLayout.paperCornerRadius,
            cornerHeight: LessonPrintLayout.paperCornerRadius,
            transform: nil
        )
        titleLayer.frame = bounds
        titleLayer.contentsScale = scale
        titleLayer.contents = titleImage
        cardLayer.addSublayer(paperLayer)
        cardLayer.addSublayer(titleLayer)
        containerLayer.addSublayer(cardLayer)

        switch timeline.path {
        case .reduceMotion:
            root.addSublayer(containerLayer)
            buildReduceMotion()
        case .grow:
            root.addSublayer(containerLayer)
            buildGrow()
            buildFlight()
        case .warp:
            buildWarpBackdrop(root: root, warpLayer: warpLayer, scale: scale)
            buildFlight()
        }
    }

    private func buildReduceMotion() {
        cardLayer.add(
            Self.fade(from: 0, to: 1, begin: timeline.start, duration: LessonPrintTimeline.reduceMotionFadeIn),
            forKey: Self.fadeKey(timeline.start)
        )
        let fadeOutAt = timeline.start + LessonPrintTimeline.reduceMotionFadeOutAt
        cardLayer.add(
            Self.fade(from: 1, to: 0, begin: fadeOutAt, duration: LessonPrintTimeline.reduceMotionFadeOut),
            forKey: Self.fadeKey(fadeOutAt)
        )
    }

    private func buildGrow() {
        cardLayer.add(
            Self.fade(from: 0, to: 1, begin: timeline.start, duration: LessonPrintTimeline.growFadeDuration),
            forKey: Self.fadeKey(timeline.start)
        )
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.88
        grow.toValue = 1
        grow.duration = 0.3
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        grow.beginTime = timeline.start
        grow.fillMode = .backwards
        cardLayer.add(grow, forKey: "grow")
    }

    private func buildWarpBackdrop(root: CALayer, warpLayer: CALayer?, scale: CGFloat) {
        let dim = CALayer()
        dim.frame = root.bounds
        dim.backgroundColor = CGColor(gray: 0, alpha: 1)
        dim.opacity = 0
        root.addSublayer(dim)
        dimLayer = dim

        let total = timeline.dimEnd - timeline.start
        let dimming = CAKeyframeAnimation(keyPath: "opacity")
        dimming.values = [0, LessonPrintTimeline.dimOpacity, LessonPrintTimeline.dimOpacity, 0]
        dimming.keyTimes = [
            0,
            NSNumber(value: LessonPrintTimeline.dimRise / total),
            NSNumber(value: (timeline.flightStart - timeline.start) / total),
            1,
        ]
        dimming.beginTime = timeline.start
        dimming.duration = total
        dimming.fillMode = .both
        dimming.isRemovedOnCompletion = false
        dim.add(dimming, forKey: "dim")

        if let warpLayer {
            warpLayer.frame = root.bounds
            warpLayer.contentsScale = scale
            root.addSublayer(warpLayer)
        }
        root.addSublayer(containerLayer)

        // The card waits, invisible, while the warp lands where it sits.
        let hidden = CABasicAnimation(keyPath: "opacity")
        hidden.fromValue = 0
        hidden.toValue = 0
        hidden.beginTime = timeline.start
        hidden.duration = timeline.warpEnd - timeline.start
        hidden.fillMode = .backwards
        cardLayer.add(hidden, forKey: "hidden")
        titleLayer.add(
            Self.fade(from: 0, to: 1, begin: timeline.warpEnd, duration: LessonPrintTimeline.titleFadeDuration),
            forKey: Self.fadeKey(timeline.warpEnd)
        )

        let flash = CALayer()
        flash.frame = root.bounds
        flash.backgroundColor = CGColor(gray: 1, alpha: 1)
        flash.opacity = 0
        root.addSublayer(flash)
        flashLayer = flash

        let flashing = CAKeyframeAnimation(keyPath: "opacity")
        flashing.values = [0, LessonPrintTimeline.flashOpacity, 0]
        flashing.keyTimes = [0, 0.3, 1]
        flashing.beginTime = timeline.start
        flashing.duration = LessonPrintTimeline.flashDuration
        flash.add(flashing, forKey: "flash")
    }

    private func buildFlight() {
        cardLayer.add(flightAnimation(), forKey: "flight")
        cardLayer.add(swingAnimation(), forKey: "swing")
        cardLayer.add(tuckAnimation(), forKey: "tuck")
    }

    /// Off to the side and back up to the home point, shrinking, with a small roll.
    private func flightAnimation() -> CAAnimationGroup {
        let start = placement.cardPosition
        let width = placement.screenSize.width
        let height = placement.screenSize.height
        let path = CGMutablePath()
        path.move(to: start)
        // The second control point rises from the home point by a share of the screen's height, not the card's.
        path.addCurve(
            to: placement.home,
            control1: CGPoint(x: start.x + width * 0.15, y: start.y + height * 0.05),
            control2: CGPoint(x: placement.home.x + width * 0.02, y: placement.home.y - height * 0.2)
        )
        let position = CAKeyframeAnimation(keyPath: "position")
        position.path = path
        position.calculationMode = .paced

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = placement.dockedScale

        let rotation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        rotation.values = [0, -0.1, 0.04, 0]
        rotation.keyTimes = [0, 0.35, 0.8, 1]

        let group = CAAnimationGroup()
        group.animations = [position, scale, rotation]
        group.duration = LessonPrintTimeline.flightDuration
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.42, 0, 0.2, 1)
        group.beginTime = timeline.flightStart
        group.fillMode = .both
        group.isRemovedOnCompletion = false
        return group
    }

    /// The docked card swings on its clip after landing.
    private func swingAnimation() -> CAAnimationGroup {
        let rotation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        rotation.values = [0, 0.13, -0.09, 0.05, -0.02, 0]
        rotation.keyTimes = [0, 0.18, 0.42, 0.64, 0.84, 1]
        rotation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 5)

        let bounce = CAKeyframeAnimation(keyPath: "position.y")
        bounce.values = [placement.home.y, placement.home.y - 3, placement.home.y]
        bounce.keyTimes = [0, 0.3, 1]
        bounce.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]

        let group = CAAnimationGroup()
        group.animations = [rotation, bounce]
        group.duration = LessonPrintTimeline.swingDuration
        group.beginTime = timeline.swingStart
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        return group
    }

    /// Up behind the clip by its own docked height and six more, so nothing is left showing.
    private func tuckAnimation() -> CABasicAnimation {
        let tuck = CABasicAnimation(keyPath: "position.y")
        tuck.fromValue = placement.home.y
        tuck.toValue = Double(placement.home.y) + placement.dockedHeight + 6
        tuck.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.9, 0.5)
        tuck.beginTime = timeline.tuckStart
        tuck.duration = LessonPrintTimeline.tuckDuration
        tuck.fillMode = .forwards
        tuck.isRemovedOnCompletion = false
        return tuck
    }

    static func fade(from: Float, to: Float, begin: TimeInterval, duration: TimeInterval) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = to
        fade.beginTime = begin
        fade.duration = duration
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        return fade
    }

    static func fadeKey(_ begin: TimeInterval) -> String {
        "fade-\(begin)"
    }
}
