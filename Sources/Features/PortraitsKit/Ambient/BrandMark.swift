import AppKit
import QuartzCore
import SwiftUI

/// Mouth stays put, the upper group looks around.
public enum HelpiiBrandMarkGeometry {
    public static let designSize = CGSize(width: 48, height: 31)
    static let mouth = [CGPoint(x: 24.3, y: 23.3), CGPoint(x: 33.4, y: 23.3)]
    static let openZig = [CGPoint(x: 9.5, y: 12.4), CGPoint(x: 14.5, y: 6.5), CGPoint(x: 24.3, y: 23.3)]
    static let openRightEye = [CGPoint(x: 27.1, y: 12.4), CGPoint(x: 32.86, y: 6.5), CGPoint(x: 38.4, y: 12.4)]
    static let shutZig = [CGPoint(x: 9.5, y: 9.5), CGPoint(x: 14.5, y: 9.5), CGPoint(x: 24.3, y: 23.3)]
    static let shutRightEye = [CGPoint(x: 27.1, y: 9.5), CGPoint(x: 38.4, y: 9.5)]
    static let groupAnchor = CGPoint(x: 24.3, y: 23.3)

    public static func height(forWidth width: CGFloat) -> CGFloat { width * 31 / 48 }

    public static func lineWidth(markWidth: CGFloat, strokeWeight: CGFloat) -> CGFloat {
        markWidth * 3 / 48 * strokeWeight
    }

    static func path(_ points: [CGPoint], scaleX: CGFloat, scaleY: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.x * scaleX, y: $0.y * scaleY) })
        return path
    }

    /// One row of the working loop: three strokes collapsed to bouncing dots or the open mark.
    struct WorkingFrame {
        var time: Double
        var zig: [CGPoint]
        var eye: [CGPoint]
        var mouth: [CGPoint]
        var weight: CGFloat
    }

    private static let open = (zig: openZig, eye: openRightEye, mouth: mouth)

    private static func openFrame(_ time: Double) -> WorkingFrame {
        WorkingFrame(time: time, zig: open.zig, eye: open.eye, mouth: open.mouth, weight: 1)
    }

    private static func dotsFrame(_ time: Double, left: CGFloat, middle: CGFloat, right: CGFloat) -> WorkingFrame {
        WorkingFrame(
            time: time,
            zig: Array(repeating: CGPoint(x: 8, y: left), count: 3),
            eye: Array(repeating: CGPoint(x: 40, y: right), count: 3),
            mouth: Array(repeating: CGPoint(x: 24, y: middle), count: 2),
            weight: 2.3
        )
    }

    static let workingDuration = 6.6
    static let workingFrames: [WorkingFrame] = [
        openFrame(0),
        openFrame(3),
        dotsFrame(3.35, left: 16, middle: 16, right: 16),
        dotsFrame(3.6, left: 6.5, middle: 16, right: 16),
        dotsFrame(3.85, left: 16, middle: 6.5, right: 16),
        dotsFrame(4.1, left: 16, middle: 16, right: 6.5),
        dotsFrame(4.35, left: 16, middle: 16, right: 16),
        dotsFrame(4.6, left: 6.5, middle: 16, right: 16),
        dotsFrame(4.85, left: 16, middle: 6.5, right: 16),
        dotsFrame(5.1, left: 16, middle: 16, right: 6.5),
        dotsFrame(5.35, left: 16, middle: 16, right: 16),
        openFrame(5.8),
        openFrame(6.6),
    ]
}

/// `HelpiiBrandMarkLayerView.MarkView`).
public final class HelpiiBrandMarkHostView: NSView {
    public let mouthLayer = CAShapeLayer()
    public let upperGroupLayer = CALayer()
    public let openZigLayer = CAShapeLayer()
    public let openRightEyeLayer = CAShapeLayer()
    public let shutZigLayer = CAShapeLayer()
    public let shutRightEyeLayer = CAShapeLayer()

    public private(set) var markWidth: CGFloat = 0
    public private(set) var isStatic = false
    public private(set) var isWorking = false
    public private(set) var strokeWeight: CGFloat = 1
    private var lastBlinkTrigger = 0

    private var strokes: [CAShapeLayer] { [mouthLayer, openZigLayer, openRightEyeLayer, shutZigLayer, shutRightEyeLayer] }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for stroke in strokes {
            stroke.fillColor = nil
            stroke.lineCap = .round
            stroke.lineJoin = .round
        }
        layer?.addSublayer(mouthLayer)
        layer?.addSublayer(upperGroupLayer)
        for stroke in [openZigLayer, openRightEyeLayer, shutZigLayer, shutRightEyeLayer] {
            upperGroupLayer.addSublayer(stroke)
        }
        resetEyeOpacities()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Recolor animates unless the caller disabled animation.
    public func configure(
        markWidth: CGFloat,
        strokeWeight: CGFloat,
        color: CGColor,
        isStatic: Bool,
        isWorking: Bool,
        recolorDuration: CFTimeInterval? = 0.28
    ) {
        if let recolorDuration, let current = mouthLayer.strokeColor, current != color {
            for stroke in strokes {
                let animation = CABasicAnimation(keyPath: "strokeColor")
                animation.fromValue = current
                animation.toValue = color
                animation.duration = recolorDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                stroke.add(animation, forKey: "brandMarkRecolor")
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for stroke in strokes { stroke.strokeColor = color }
        CATransaction.commit()

        guard markWidth != self.markWidth || isStatic != self.isStatic || isWorking != self.isWorking || strokeWeight != self.strokeWeight else { return }
        self.markWidth = markWidth
        self.strokeWeight = strokeWeight
        self.isStatic = isStatic
        self.isWorking = isWorking
        needsLayout = true
        layoutMark()
        restartAnimations()
    }

    public override func layout() {
        super.layout()
        layoutMark()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restartAnimations()
    }

    private func layoutMark() {
        guard markWidth > 0 else { return }
        let height = HelpiiBrandMarkGeometry.height(forWidth: markWidth)
        let originX = (bounds.width - markWidth) / 2
        let originY = (bounds.height - height) / 2
        let scaleX = markWidth / 48
        let scaleY = height / 31
        let lineWidth = HelpiiBrandMarkGeometry.lineWidth(markWidth: markWidth, strokeWeight: strokeWeight)
        let frame = CGRect(x: 0, y: 0, width: markWidth, height: height)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for stroke in strokes {
            stroke.lineWidth = lineWidth
            stroke.frame = frame
        }
        mouthLayer.frame = CGRect(x: originX, y: originY, width: markWidth, height: height)
        mouthLayer.path = HelpiiBrandMarkGeometry.path(HelpiiBrandMarkGeometry.mouth, scaleX: scaleX, scaleY: scaleY)
        openZigLayer.path = HelpiiBrandMarkGeometry.path(HelpiiBrandMarkGeometry.openZig, scaleX: scaleX, scaleY: scaleY)
        openRightEyeLayer.path = HelpiiBrandMarkGeometry.path(HelpiiBrandMarkGeometry.openRightEye, scaleX: scaleX, scaleY: scaleY)
        shutZigLayer.path = HelpiiBrandMarkGeometry.path(HelpiiBrandMarkGeometry.shutZig, scaleX: scaleX, scaleY: scaleY)
        shutRightEyeLayer.path = HelpiiBrandMarkGeometry.path(HelpiiBrandMarkGeometry.shutRightEye, scaleX: scaleX, scaleY: scaleY)
        upperGroupLayer.bounds = frame
        upperGroupLayer.anchorPoint = CGPoint(x: scaleX * 24.3 / markWidth, y: scaleY * 23.3 / height)
        upperGroupLayer.position = CGPoint(x: originX + scaleX * 24.3, y: originY + scaleY * 23.3)
        CATransaction.commit()
    }

    private func resetEyeOpacities() {
        openZigLayer.opacity = 1
        openRightEyeLayer.opacity = 1
        shutZigLayer.opacity = 0
        shutRightEyeLayer.opacity = 0
    }

    private func removeLoops() {
        upperGroupLayer.removeAnimation(forKey: "brandMarkLook")
        mouthLayer.removeAnimation(forKey: "brandMarkMouth")
        openZigLayer.removeAnimation(forKey: "brandMarkShift")
        openRightEyeLayer.removeAnimation(forKey: "brandMarkShift")
        for stroke in [openZigLayer, openRightEyeLayer, shutZigLayer, shutRightEyeLayer] {
            stroke.removeAnimation(forKey: "brandMarkEye")
        }
        resetEyeOpacities()
    }

    /// Idle look with two blinks, or the working loop with the bouncing dots.
    public func restartAnimations() {
        removeLoops()
        guard !isStatic, window != nil, markWidth > 0 else { return }
        if isWorking {
            addLookAndBlink(duration: HelpiiBrandMarkGeometry.workingDuration, lookTimes: [0.6, 1.15, 1.6, 2.1], blinkTimes: [2.35, 2.62])
            addWorkingMorph()
        } else {
            addLookAndBlink(duration: 6.16, lookTimes: [1.9, 2.45, 3.2, 3.7], blinkTimes: [4.2, 4.47])
        }
    }

    private func addLookAndBlink(duration: Double, lookTimes: [Double], blinkTimes: [Double]) {
        let times = ([0] + lookTimes + [duration]).map { NSNumber(value: $0 / duration) }
        let functions = [
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(controlPoints: 0.4, 0, 0.6, 1.2),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .linear),
        ]
        func held(_ keyPath: String, _ value: CGFloat) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = [0, 0, value, value, 0, 0]
            animation.keyTimes = times
            animation.timingFunctions = functions
            animation.calculationMode = .linear
            return animation
        }
        // −4.5 degrees and 3 percent of the width.
        let group = loop([held("transform.rotation.z", -0.07853981633974483), held("transform.translation.x", -markWidth * 0.03)], duration: duration)
        upperGroupLayer.add(group, forKey: "brandMarkLook")

        let blinkKeyTimes = [0, blinkTimes[0], blinkTimes[0] + 0.09, blinkTimes[1], blinkTimes[1] + 0.09, duration]
            .map { NSNumber(value: $0 / duration) }
        func blink(shut: Bool) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = shut ? [0, 1, 0, 1, 0] : [1, 0, 1, 0, 1]
            animation.keyTimes = blinkKeyTimes
            animation.calculationMode = .discrete
            return animation
        }
        openZigLayer.add(loop([blink(shut: false)], duration: duration), forKey: "brandMarkEye")
        openRightEyeLayer.add(loop([blink(shut: false)], duration: duration), forKey: "brandMarkEye")
        shutZigLayer.add(loop([blink(shut: true)], duration: duration), forKey: "brandMarkEye")
        shutRightEyeLayer.add(loop([blink(shut: true)], duration: duration), forKey: "brandMarkEye")
    }

    private func addWorkingMorph() {
        let height = HelpiiBrandMarkGeometry.height(forWidth: markWidth)
        let scaleX = markWidth / 48
        let scaleY = height / 31
        let base = HelpiiBrandMarkGeometry.lineWidth(markWidth: markWidth, strokeWeight: strokeWeight)
        let frames = HelpiiBrandMarkGeometry.workingFrames
        let duration = HelpiiBrandMarkGeometry.workingDuration
        let times = frames.map { NSNumber(value: $0.time / duration) }
        let functions = (1..<frames.count).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }

        func morph(_ points: (HelpiiBrandMarkGeometry.WorkingFrame) -> [CGPoint]) -> CAAnimationGroup {
            let path = CAKeyframeAnimation(keyPath: "path")
            path.values = frames.map { HelpiiBrandMarkGeometry.path(points($0), scaleX: scaleX, scaleY: scaleY) }
            path.keyTimes = times
            path.timingFunctions = functions
            let width = CAKeyframeAnimation(keyPath: "lineWidth")
            width.values = frames.map { base * $0.weight }
            width.keyTimes = times
            width.timingFunctions = functions
            return loop([path, width], duration: duration)
        }
        openZigLayer.add(morph { $0.zig }, forKey: "brandMarkShift")
        openRightEyeLayer.add(morph { $0.eye }, forKey: "brandMarkShift")
        mouthLayer.add(morph { $0.mouth }, forKey: "brandMarkMouth")
    }

    private func loop(_ animations: [CAAnimation], duration: Double) -> CAAnimationGroup {
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        return group
    }

    /// A short double blink on tap.
    public func tapBlink(trigger: Int, animated: Bool) {
        guard trigger != lastBlinkTrigger else { return }
        lastBlinkTrigger = trigger
        guard animated, !isStatic, !isWorking, window != nil else { return }
        func blink(shut: Bool) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = shut ? [1, 0, 1, 0] : [0, 1, 0, 1]
            animation.keyTimes = [0, 0.09, 0.27, 0.36].map { NSNumber(value: $0 / 0.36) }
            animation.calculationMode = .discrete
            animation.duration = 0.36
            return animation
        }
        openZigLayer.add(blink(shut: false), forKey: "brandMarkTapBlink")
        openRightEyeLayer.add(blink(shut: false), forKey: "brandMarkTapBlink")
        shutZigLayer.add(blink(shut: true), forKey: "brandMarkTapBlink")
        shutRightEyeLayer.add(blink(shut: true), forKey: "brandMarkTapBlink")
    }
}

/// SwiftUI wrapper. A transaction animation that is not disabled turns on the recolor.
public struct HelpiiBrandMarkLayerView: NSViewRepresentable {
    public var color: Color
    public var markWidth: CGFloat
    public var isStatic: Bool
    public var isWorking: Bool
    public var strokeWeight: CGFloat
    public var blinkTrigger: Int

    public init(color: Color, markWidth: CGFloat, isStatic: Bool = false, isWorking: Bool = false, strokeWeight: CGFloat = 1, blinkTrigger: Int = 0) {
        self.color = color
        self.markWidth = markWidth
        self.isStatic = isStatic
        self.isWorking = isWorking
        self.strokeWeight = strokeWeight
        self.blinkTrigger = blinkTrigger
    }

    public func makeNSView(context: Context) -> HelpiiBrandMarkHostView { HelpiiBrandMarkHostView(frame: .zero) }

    public func updateNSView(_ view: HelpiiBrandMarkHostView, context: Context) {
        let animated = context.transaction.animation != nil && !context.transaction.disablesAnimations
        view.configure(
            markWidth: markWidth,
            strokeWeight: strokeWeight,
            color: color.resolvedCGColor(in: context.environment),
            isStatic: isStatic,
            isWorking: isWorking,
            recolorDuration: animated ? 0.28 : nil
        )
        view.tapBlink(trigger: blinkTrigger, animated: animated)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: HelpiiBrandMarkHostView, context: Context) -> CGSize? {
        CGSize(width: markWidth, height: HelpiiBrandMarkGeometry.height(forWidth: markWidth))
    }
}
