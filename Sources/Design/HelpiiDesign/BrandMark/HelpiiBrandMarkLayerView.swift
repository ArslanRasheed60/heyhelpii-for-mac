import AppKit
import SwiftUI

/// The layer-drawn face with its idle and working loops. Use directly when `isWorking` can be true, as the notch
/// activity surface does.
public struct HelpiiBrandMarkLayerView: NSViewRepresentable {
    public var markWidth: CGFloat
    public var strokeColor: Color
    public var isStatic: Bool
    public var isWorking: Bool
    public var strokeWeight: CGFloat
    public var blinkTrigger: Int

    public init(
        markWidth: CGFloat,
        strokeColor: Color,
        isStatic: Bool,
        isWorking: Bool,
        strokeWeight: CGFloat,
        blinkTrigger: Int = 0
    ) {
        self.markWidth = markWidth
        self.strokeColor = strokeColor
        self.isStatic = isStatic
        self.isWorking = isWorking
        self.strokeWeight = strokeWeight
        self.blinkTrigger = blinkTrigger
    }

    public func makeNSView(context: Context) -> HelpiiBrandMarkNSView {
        let size = HelpiiBrandMarkLayerGeometry.size(markWidth: markWidth)
        let view = HelpiiBrandMarkNSView(frame: CGRect(origin: .zero, size: size))
        view.apply(
            markWidth: markWidth,
            strokeColor: strokeColor.resolve(in: context.environment).cgColor,
            isStatic: isStatic,
            isWorking: isWorking,
            strokeWeight: strokeWeight,
            recolorDuration: nil
        )
        view.applyBlinkTrigger(blinkTrigger, canPlay: false)
        return view
    }

    public func updateNSView(_ view: HelpiiBrandMarkNSView, context: Context) {
        let isAnimated = context.transaction.animation != nil && !context.transaction.disablesAnimations
        view.apply(
            markWidth: markWidth,
            strokeColor: strokeColor.resolve(in: context.environment).cgColor,
            isStatic: isStatic,
            isWorking: isWorking,
            strokeWeight: strokeWeight,
            recolorDuration: isAnimated ? HelpiiBrandMarkTimeline.recolorDuration : nil
        )
        view.applyBlinkTrigger(blinkTrigger, canPlay: true)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: HelpiiBrandMarkNSView, context: Context) -> CGSize? {
        HelpiiBrandMarkLayerGeometry.size(markWidth: markWidth)
    }
}

/// The face's layers: the Option sign's long stroke and top bar, the two Control-sign eyes, and the two shut eyes a
/// tap blink shows.
public final class HelpiiBrandMarkNSView: HomeSpaceLoopingLayerHostView {
    let mouthLayer = CAShapeLayer()
    let mouthBarLayer = CAShapeLayer()
    let leftEyeLayer = CAShapeLayer()
    let rightEyeLayer = CAShapeLayer()
    let shutLeftEyeLayer = CAShapeLayer()
    let shutRightEyeLayer = CAShapeLayer()

    static let loopKey = "brandMarkLoop"
    static let tapBlinkKey = "brandMarkTapBlink"

    private var markWidth: CGFloat = 0
    public private(set) var isStatic = false
    public private(set) var isWorking = false
    private var strokeWeight: CGFloat = 1
    private var lastBlinkTrigger = 0

    private var shapeLayers: [CAShapeLayer] {
        [mouthLayer, mouthBarLayer, leftEyeLayer, rightEyeLayer, shutLeftEyeLayer, shutRightEyeLayer]
    }

    /// The four parts every pose moves, in `Pose` order.
    private var partLayers: [CAShapeLayer] { [leftEyeLayer, rightEyeLayer, mouthLayer, mouthBarLayer] }
    private var openEyeLayers: [CAShapeLayer] { [leftEyeLayer, rightEyeLayer] }
    private var shutEyeLayers: [CAShapeLayer] { [shutLeftEyeLayer, shutRightEyeLayer] }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        for shape in shapeLayers {
            shape.fillColor = nil
            shape.lineCap = .round
            shape.lineJoin = .round
            layer?.addSublayer(shape)
        }
        setEyesOpen()
    }

    func apply(
        markWidth: CGFloat,
        strokeColor: CGColor,
        isStatic: Bool,
        isWorking: Bool,
        strokeWeight: CGFloat,
        recolorDuration: Double?
    ) {
        if let recolorDuration, let old = mouthLayer.strokeColor, !CFEqual(old, strokeColor) {
            for shape in shapeLayers {
                let animation = CABasicAnimation(keyPath: "strokeColor")
                animation.fromValue = old
                animation.toValue = strokeColor
                animation.duration = recolorDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                shape.add(animation, forKey: "brandMarkRecolor")
            }
        }
        withoutActions {
            for shape in shapeLayers { shape.strokeColor = strokeColor }
        }
        guard markWidth != self.markWidth
            || isStatic != self.isStatic
            || isWorking != self.isWorking
            || strokeWeight != self.strokeWeight
        else { return }
        self.markWidth = markWidth
        self.isStatic = isStatic
        self.isWorking = isWorking
        self.strokeWeight = strokeWeight
        withoutActions { rebuildGeometry() }
        restartLoops()
    }

    /// The trigger is stored in every case.
    func applyBlinkTrigger(_ trigger: Int, canPlay: Bool) {
        guard trigger != lastBlinkTrigger else { return }
        lastBlinkTrigger = trigger
        guard canPlay, !isStatic, !isWorking, window != nil else { return }
        let times = HelpiiBrandMarkTimeline.keyTimes(
            HelpiiBrandMarkTimeline.TapBlink.times,
            over: HelpiiBrandMarkTimeline.TapBlink.duration
        )
        func blink(_ values: [Double]) -> CAKeyframeAnimation {
            let animation = keyframes("opacity", values: values, times: times, mode: .discrete)
            animation.duration = HelpiiBrandMarkTimeline.TapBlink.duration
            return animation
        }
        for eye in openEyeLayers { eye.add(blink(HelpiiBrandMarkTimeline.TapBlink.openValues), forKey: Self.tapBlinkKey) }
        for eye in shutEyeLayers { eye.add(blink(HelpiiBrandMarkTimeline.TapBlink.shutValues), forKey: Self.tapBlinkKey) }
    }

    /// Draws the still face; the loops move it from there.
    public override func rebuildGeometry() {
        guard markWidth > 0 else { return }
        let geometry = HelpiiBrandMarkLayerGeometry(markWidth: markWidth, strokeWeight: strokeWeight, bounds: bounds.size)
        let box = CGRect(x: geometry.originX, y: geometry.originY, width: geometry.width, height: geometry.height)
        for shape in shapeLayers {
            shape.lineWidth = geometry.lineWidth
            shape.frame = box
        }
        apply(pose: HelpiiBrandMarkTimeline.face, geometry)
        shutLeftEyeLayer.path = path(HelpiiBrandMarkTimeline.resample(HelpiiBrandMarkDesign.shutLeftEye, count: HelpiiBrandMarkTimeline.eyePointCount), geometry)
        shutRightEyeLayer.path = path(HelpiiBrandMarkTimeline.resample(HelpiiBrandMarkDesign.shutRightEye, count: HelpiiBrandMarkTimeline.eyePointCount), geometry)
    }

    public override func restartLoops() {
        for shape in shapeLayers { shape.removeAnimation(forKey: Self.loopKey) }
        withoutActions { setEyesOpen() }
        guard !isStatic, window != nil, markWidth > 0 else { return }
        if isWorking {
            install(HelpiiBrandMarkTimeline.Working.keyframes, length: HelpiiBrandMarkTimeline.Working.length)
        } else {
            install(HelpiiBrandMarkTimeline.Idle.keyframes, length: HelpiiBrandMarkTimeline.Idle.length)
        }
    }

    /// One looping group per part: its path through every pose, its line width, and for the Option sign's top bar its
    /// fade. Every step eases in and out.
    private func install(_ frames: [HelpiiBrandMarkTimeline.Keyframe], length: Double) {
        let geometry = HelpiiBrandMarkLayerGeometry(markWidth: markWidth, strokeWeight: strokeWeight, bounds: bounds.size)
        let times = HelpiiBrandMarkTimeline.keyTimes(frames.map(\.time), over: length)
        let easing = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: max(frames.count - 1, 0))
        let parts: [(CAShapeLayer, (HelpiiBrandMarkTimeline.Pose) -> [CGPoint])] = [
            (leftEyeLayer, \.leftEye), (rightEyeLayer, \.rightEye), (mouthLayer, \.mouth), (mouthBarLayer, \.mouthBar),
        ]
        for (layer, part) in parts {
            let paths = CAKeyframeAnimation(keyPath: "path")
            paths.values = frames.map { path(part($0.pose), geometry) }
            paths.keyTimes = times.map { NSNumber(value: $0) }
            paths.timingFunctions = easing
            let widths = keyframes("lineWidth", values: frames.map { Double(geometry.lineWidth * $0.pose.lineWidthScale) }, times: times, mode: .linear)
            widths.timingFunctions = easing
            var animations = [paths, widths]
            if layer === mouthBarLayer {
                let fade = keyframes("opacity", values: frames.map(\.pose.mouthBarOpacity), times: times, mode: .linear)
                fade.timingFunctions = easing
                animations.append(fade)
            }
            layer.add(group(animations, length: length), forKey: Self.loopKey)
        }
    }

    private func apply(pose: HelpiiBrandMarkTimeline.Pose, _ geometry: HelpiiBrandMarkLayerGeometry) {
        leftEyeLayer.path = path(pose.leftEye, geometry)
        rightEyeLayer.path = path(pose.rightEye, geometry)
        mouthLayer.path = path(pose.mouth, geometry)
        mouthBarLayer.path = path(pose.mouthBar, geometry)
        mouthBarLayer.opacity = Float(pose.mouthBarOpacity)
    }

    private func keyframes(
        _ keyPath: String,
        values: [Double],
        times: [Double],
        mode: CAAnimationCalculationMode
    ) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values.map { NSNumber(value: $0) }
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.calculationMode = mode
        return animation
    }

    /// Child durations must span the loop for the normalized key times to mean what they say.
    private func group(_ animations: [CAKeyframeAnimation], length: Double) -> CAAnimationGroup {
        let group = CAAnimationGroup()
        for animation in animations { animation.duration = length }
        group.animations = animations
        group.duration = length
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        return group
    }

    /// A polyline through the points. A part shrunk to one spot gets a hair-long segment so its round caps draw a dot.
    private func path(_ points: [CGPoint], _ geometry: HelpiiBrandMarkLayerGeometry) -> CGPath {
        var scaled = geometry.scaled(points)
        if let first = scaled.first, scaled.allSatisfy({ $0 == first }), let last = scaled.indices.last {
            scaled[last].x += 0.01
        }
        let path = CGMutablePath()
        path.addLines(between: scaled)
        return path
    }

    private func setEyesOpen() {
        for eye in openEyeLayers { eye.opacity = 1 }
        for eye in shutEyeLayers { eye.opacity = 0 }
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
