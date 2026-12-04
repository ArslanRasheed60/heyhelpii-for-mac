import CoreGraphics
import CursorMotionKit
import Foundation
import QuartzCore

/// The Core Animation of `CursorThinkingDotsView` and its state machine, without a view.
///
/// The caller feeds `configure` from each SwiftUI update, `movedToWindow` and `layout` from the view.
public final class ThinkingDotsLayers {
    public enum Key {
        public static let joinedPath = "thinkingDots.joinedPath"
        public static let joinedOpacity = "thinkingDots.joinedOpacity"
        public static let dotOpacity = "thinkingDots.dotOpacity"
        public static let settlePosition = "thinkingDots.settlePosition"
        public static let settleTransform = "thinkingDots.settleTransform"
        public static let loopPosition = "thinkingDots.loopPosition"
        public static let loopTransform = "thinkingDots.loopTransform"
        public static let gatherPosition = "thinkingDots.gatherPosition"
        public static let gatherTransform = "thinkingDots.gatherTransform"
        public static let fade = "thinkingDots.fade"
    }

    public typealias Geometry = ThinkingDotsGeometry

    public let glowContainer: CALayer
    public let joinedShapeLayer = CAShapeLayer()
    public let dotLayers: [CAShapeLayer]
    public var onCursorBodyHoldChange: ((Bool) -> Void)?

    public private(set) var isThinking = false
    public private(set) var mergesIntoTriangleWhenDone = true
    public private(set) var isHoldingCursorBody = false
    public private(set) var hasPlayedSplitThisTurn = false
    public private(set) var loopStartLayerTime = 0.0
    public private(set) var isLoopRunning = false
    public private(set) var animationsBuiltForYDown: Bool?
    public private(set) var finishGeneration = 0

    private let scheduler: any CursorScheduling
    private var hasBeenConfigured = false
    private var tint: OverlayCursorColorChoice?
    private var isInWindow = false
    private var bounds = CGRect(origin: .zero, size: ThinkingDotsLayers.viewSize)
    private var isYDown = true

    /// The view's size. It overflows the 24 × 24 SwiftUI frame, unclipped, so glow and orbit show.
    public static let viewSize = CGSize(width: 64, height: 64)
    public static let swiftUIFrame = CGSize(width: 24, height: 24)
    public static let glowOpacity: Float = 1
    public static let glowRadius: CGFloat = 8

    public init(glowContainer: CALayer = CALayer(), scheduler: any CursorScheduling) {
        self.glowContainer = glowContainer
        self.scheduler = scheduler
        let diameter = 2 * Geometry.dotRadius
        dotLayers = (0..<3).map { _ in
            let dot = CAShapeLayer()
            dot.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            dot.path = CGPath(ellipseIn: dot.bounds, transform: nil)
            dot.opacity = 0
            return dot
        }
        joinedShapeLayer.opacity = 0
        PieceGlow.configure(glowContainer, opacity: Self.glowOpacity, radius: Self.glowRadius)
        glowContainer.addSublayer(joinedShapeLayer)
        dotLayers.forEach(glowContainer.addSublayer)
        joinedShapeLayer.path = joinedPath(.rest)
    }

    private var now: Double { glowContainer.convertTime(scheduler.now, from: nil) }

    // MARK: Coordinates

    /// Geometry is y-down from the centre.
    public func layerPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: bounds.midX + point.x, y: bounds.midY + (isYDown ? point.y : -point.y))
    }

    private func joinedPath(_ shape: Geometry.JoinedShape) -> CGPath {
        let transform = CGAffineTransform(translationX: bounds.midX, y: bounds.midY)
            .scaledBy(x: 1, y: isYDown ? 1 : -1)
        return Geometry.joinedPath(shape, transform: transform)
    }

    /// Scale, then rotation by `±travelAngle`, negated when the layer is not flipped.
    public func poseTransform(_ pose: Geometry.DotPose) -> CATransform3D {
        CATransform3DConcat(
            CATransform3DMakeScale(pose.stretchAlong * pose.scale, pose.stretchAcross * pose.scale, 1),
            CATransform3DMakeRotation(isYDown ? pose.travelAngle : -pose.travelAngle, 0, 0, 1))
    }

    // MARK: Inputs

    public func configure(
        isThinking thinking: Bool, mergesIntoTriangleWhenDone merges: Bool, tint newTint: OverlayCursorColorChoice,
        isInWindow inWindow: Bool
    ) {
        mergesIntoTriangleWhenDone = merges
        isInWindow = inWindow
        if newTint != tint {
            tint = newTint
            LayerTransaction.withoutActions {
                glowContainer.shadowColor = newTint.cgColor
                joinedShapeLayer.fillColor = newTint.cgColor
                dotLayers.forEach { $0.fillColor = newTint.cgColor }
            }
        }
        let isFirst = !hasBeenConfigured
        hasBeenConfigured = true
        guard isFirst || thinking != isThinking else { return }
        isThinking = thinking
        if thinking {
            hasPlayedSplitThisTurn = false
            setHold(true)
            if inWindow { start(withSplit: true) }
        } else if isFirst {
            setHold(false)
        } else {
            finish()
        }
    }

    /// Rebuilds running animations when flippedness changes.
    public func layout(bounds newBounds: CGRect, isYDown yDown: Bool) {
        bounds = newBounds
        isYDown = yDown
        LayerTransaction.withoutActions {
            glowContainer.frame = newBounds
            joinedShapeLayer.frame = newBounds
            if !isThinking, !isLoopRunning { joinedShapeLayer.path = joinedPath(.rest) }
        }
        guard isThinking, isLoopRunning, let built = animationsBuiltForYDown, built != yDown else { return }
        start(withSplit: now < loopStartLayerTime)
    }

    public func setContentsScale(_ scale: CGFloat) {
        LayerTransaction.withoutActions {
            joinedShapeLayer.contentsScale = scale
            dotLayers.forEach { $0.contentsScale = scale }
        }
    }

    /// `viewDidMoveToWindow` while thinking restarts, with the split only if it has not played this turn.
    public func movedToWindow(isInWindow inWindow: Bool) {
        isInWindow = inWindow
        guard inWindow, isThinking else { return }
        start(withSplit: !hasPlayedSplitThisTurn)
    }

    public func dismantle() {
        finishGeneration += 1
        setHold(false)
    }

    private func setHold(_ holding: Bool) {
        guard holding != isHoldingCursorBody else { return }
        isHoldingCursorBody = holding
        onCursorBodyHoldChange?(holding)
    }

    // MARK: Start

    private func start(withSplit: Bool) {
        finishGeneration += 1
        let begin = now
        loopStartLayerTime = begin + (withSplit ? Geometry.splitTotal : 0)
        isLoopRunning = true
        hasPlayedSplitThisTurn = true
        animationsBuiltForYDown = isYDown
        LayerTransaction.withoutActions {
            removeAllAnimations()
            joinedShapeLayer.opacity = 0
            joinedShapeLayer.path = joinedPath(.rest)
            for (index, dot) in dotLayers.enumerated() {
                dot.opacity = 1
                dot.position = layerPoint(Geometry.polar(radius: Geometry.orbitRadius, slot: index))
                dot.transform = CATransform3DIdentity
            }
        }
        if withSplit { addSplit(begin: begin) }
        addOrbit(begin: loopStartLayerTime)
    }

    private func removeAllAnimations() {
        joinedShapeLayer.removeAllAnimations()
        dotLayers.forEach { $0.removeAllAnimations() }
    }

    private func addSplit(begin: Double) {
        joinedShapeLayer.add(
            LayerAnimations.keyframes(
                keyPath: "path", values: ThinkingDotsTimeline.splitShapes.map(joinedPath),
                duration: Geometry.splitDuration, beginTime: begin),
            forKey: Key.joinedPath)
        let keyTimes = [0, Geometry.splitOpacityKeyTime, 1]
        joinedShapeLayer.add(
            LayerAnimations.keyframes(
                keyPath: "opacity", values: [1, 0], keyTimes: keyTimes, mode: .discrete,
                duration: Geometry.splitTotal, beginTime: begin),
            forKey: Key.joinedOpacity)

        let scales = ThinkingDotsTimeline.settleScales
        for (index, dot) in dotLayers.enumerated() {
            dot.add(
                LayerAnimations.keyframes(
                    keyPath: "opacity", values: [0, 1], keyTimes: keyTimes, mode: .discrete,
                    duration: Geometry.splitTotal, beginTime: begin),
                forKey: Key.dotOpacity)
            let positions = ThinkingDotsTimeline.settlePositions(index: index).map { NSValue(point: layerPoint($0)) }
            let position = LayerAnimations.keyframes(
                keyPath: "position", values: positions, duration: Geometry.settleDuration,
                beginTime: begin + Geometry.splitDuration)
            position.fillMode = .backwards
            dot.add(position, forKey: Key.settlePosition)
            let transforms = scales.map { NSValue(caTransform3D: CATransform3DMakeScale($0, $0, 1)) }
            let transform = LayerAnimations.keyframes(
                keyPath: "transform", values: transforms, duration: Geometry.settleDuration,
                beginTime: begin + Geometry.splitDuration)
            transform.fillMode = .backwards
            dot.add(transform, forKey: Key.settleTransform)
        }
    }

    private func addOrbit(begin: Double) {
        for (index, dot) in dotLayers.enumerated() {
            let poses = ThinkingDotsTimeline.orbitPoses(index: index)
            let position = LayerAnimations.keyframes(
                keyPath: "position", values: poses.map { NSValue(point: layerPoint($0.center)) },
                duration: Geometry.loopPeriod, beginTime: begin)
            position.repeatCount = .infinity
            position.isRemovedOnCompletion = false
            dot.add(position, forKey: Key.loopPosition)
            let transform = LayerAnimations.keyframes(
                keyPath: "transform", values: poses.map { NSValue(caTransform3D: poseTransform($0)) },
                duration: Geometry.loopPeriod, beginTime: begin)
            transform.repeatCount = .infinity
            transform.isRemovedOnCompletion = false
            dot.add(transform, forKey: Key.loopTransform)
        }
    }

    // MARK: Finish

    private func finish() {
        isLoopRunning = false
        finishGeneration += 1
        guard isInWindow else {
            hideEverything()
            setHold(false)
            return
        }
        if mergesIntoTriangleWhenDone {
            merge()
        } else {
            fade()
        }
    }

    private func hideEverything() {
        LayerTransaction.withoutActions {
            removeAllAnimations()
            joinedShapeLayer.opacity = 0
            dotLayers.forEach { $0.opacity = 0 }
        }
    }

    private func merge() {
        let begin = now
        let elapsed = begin - loopStartLayerTime
        let poses = (0..<dotLayers.count).map { Geometry.gatherStartPose(elapsed: elapsed, index: $0) }
        LayerTransaction.withoutActions {
            removeAllAnimations()
            guard elapsed >= Geometry.mergeAnimatesFromElapsed else {
                joinedShapeLayer.path = joinedPath(.rest)
                joinedShapeLayer.opacity = 1
                dotLayers.forEach { $0.opacity = 0 }
                return
            }
            let keyTimes = [0, Geometry.gatherOpacityKeyTime, 1]
            for (index, dot) in dotLayers.enumerated() {
                let pose = poses[index]
                let gathered = layerPoint(Geometry.polar(radius: Geometry.joinedEndDistance, slot: pose.slot))
                let scaled = CATransform3DMakeScale(Geometry.settleStartScale, Geometry.settleStartScale, 1)
                dot.position = gathered
                dot.transform = scaled
                dot.opacity = 0
                dot.add(
                    LayerAnimations.basic(
                        keyPath: "position", from: NSValue(point: layerPoint(pose.center)),
                        to: NSValue(point: gathered), duration: Geometry.gatherMoveDuration,
                        timing: .easeInEaseOut, beginTime: begin),
                    forKey: Key.gatherPosition)
                dot.add(
                    LayerAnimations.basic(
                        keyPath: "transform", from: NSValue(caTransform3D: poseTransform(pose)),
                        to: NSValue(caTransform3D: scaled), duration: Geometry.gatherMoveDuration,
                        timing: .easeInEaseOut, beginTime: begin),
                    forKey: Key.gatherTransform)
                dot.add(
                    LayerAnimations.keyframes(
                        keyPath: "opacity", values: [1, 0], keyTimes: keyTimes, mode: .discrete,
                        duration: Geometry.gatherDuration, beginTime: begin),
                    forKey: Key.dotOpacity)
            }
            joinedShapeLayer.path = joinedPath(.rest)
            joinedShapeLayer.opacity = 1
            let path = LayerAnimations.keyframes(
                keyPath: "path", values: ThinkingDotsTimeline.mergeShapes.map(joinedPath),
                duration: Geometry.splitDuration, beginTime: begin + Geometry.gatherMoveDuration)
            path.fillMode = .backwards
            joinedShapeLayer.add(path, forKey: Key.joinedPath)
            joinedShapeLayer.add(
                LayerAnimations.keyframes(
                    keyPath: "opacity", values: [0, 1], keyTimes: keyTimes, mode: .discrete,
                    duration: Geometry.gatherDuration, beginTime: begin),
                forKey: Key.joinedOpacity)
        }
        scheduleRelease(after: elapsed >= Geometry.mergeAnimatesFromElapsed ? Geometry.gatherDuration : 0)
    }

    private func fade() {
        let begin = now
        LayerTransaction.withoutActions {
            joinedShapeLayer.removeAllAnimations()
            joinedShapeLayer.opacity = 0
            for dot in dotLayers {
                let shown = dot.presentation()
                let opacity = shown?.opacity ?? dot.opacity
                dot.position = shown?.position ?? dot.position
                dot.transform = shown?.transform ?? dot.transform
                dot.removeAllAnimations()
                dot.opacity = 0
                dot.add(
                    LayerAnimations.basic(
                        keyPath: "opacity", from: opacity, to: 0, duration: Geometry.fadeDuration, beginTime: begin),
                    forKey: Key.fade)
            }
        }
        setHold(false)
    }

    /// After the delay the triangle appears. The dots stay 0.1 s longer, which hides the swap.
    private func scheduleRelease(after delay: Double) {
        let generation = finishGeneration
        scheduler.after(delay) { [weak self] in
            guard let self, self.finishGeneration == generation, !self.isThinking else { return }
            self.setHold(false)
            self.scheduler.after(Geometry.holdReleaseOverlap) { [weak self] in
                guard let self, self.finishGeneration == generation, !self.isThinking else { return }
                self.hideEverything()
            }
        }
    }
}

/// The glow container every voice piece shares.
enum PieceGlow {
    static let defaultOpacity: Float = 0.6
    static let defaultRadius: CGFloat = 6

    static func configure(_ layer: CALayer, opacity: Float = defaultOpacity, radius: CGFloat = defaultRadius) {
        layer.masksToBounds = false
        layer.shadowOffset = .zero
        layer.shadowOpacity = opacity
        layer.shadowRadius = radius
    }
}
