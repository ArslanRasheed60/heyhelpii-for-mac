import AppKit
import CursorMotionKit
import QuartzCore
import SwiftUI

/// The scrolling level history of the notch surfaces.
public struct VoiceWaveformHistory: Sendable, Equatable {
    public static let sampleInterval = 0.05
    public static let minimumCapacity = 8
    public static let pitch: CGFloat = 4
    public static let barWidth: CGFloat = 2
    public static let minimumHeight: CGFloat = 3
    public static let heightRange: CGFloat = 17
    public static let cornerRadius: CGFloat = 1
    public static let baseAlpha: CGFloat = 0.55
    public static let alphaRange: CGFloat = 0.45
    public static let newBarScale: CGFloat = 0.8

    public private(set) var levels: [CGFloat] = []

    public init() {}

    public static func capacity(width: CGFloat) -> Int {
        max(minimumCapacity, Int((width / pitch).rounded(.down)))
    }

    /// Appends the clamped level and drops the oldest beyond capacity.
    public mutating func append(_ level: CGFloat, width: CGFloat) {
        levels.append(min(max(level, 0), 1))
        let capacity = Self.capacity(width: width)
        if levels.count > capacity { levels.removeFirst(levels.count - capacity) }
    }

    /// `x = i·4`, width 2, `height = max(3, 3 + level·17)`, `y = (H − height)/2`.
    public static func barFrame(index: Int, level: CGFloat, viewHeight: CGFloat) -> CGRect {
        let height = max(minimumHeight, minimumHeight + level * heightRange)
        return CGRect(x: CGFloat(index) * pitch, y: (viewHeight - height) / 2, width: barWidth, height: height)
    }

    public static func alpha(level: CGFloat) -> CGFloat { baseAlpha + alphaRange * level }
}

/// `CoreAnimationVoiceWaveformView`'s layers. The timer only runs while in a window.
public final class VoiceWaveformLayers {
    public let root: CALayer
    public private(set) var barLayers: [CALayer] = []
    public private(set) var history = VoiceWaveformHistory()
    public var themeColor: (CGFloat) -> CGColor
    public var currentLevel: () -> CGFloat

    private let scheduler: any CursorScheduling
    private var sampleTimer: (any CursorScheduledTask)?
    private var size = CGSize.zero
    private var laidOutHeight: CGFloat?

    public init(
        root: CALayer = CALayer(), scheduler: any CursorScheduling, themeColor: @escaping (CGFloat) -> CGColor,
        currentLevel: @escaping () -> CGFloat
    ) {
        self.root = root
        self.scheduler = scheduler
        self.themeColor = themeColor
        self.currentLevel = currentLevel
    }

    public func setRunning(_ running: Bool) {
        sampleTimer?.cancel()
        sampleTimer = nil
        guard running else { return }
        sampleTimer = scheduler.every(VoiceWaveformHistory.sampleInterval) { [weak self] in self?.sample() }
    }

    public func sample() {
        history.append(currentLevel(), width: size.width)
        layout(animated: true)
    }

    /// A height or appearance change relayouts unanimated.
    public func resized(to newSize: CGSize) {
        let heightChanged = newSize.height != laidOutHeight
        size = newSize
        layout(animated: !heightChanged)
    }

    public func appearanceChanged() { layout(animated: false) }

    private func layout(animated: Bool) {
        laidOutHeight = size.height
        let levels = history.levels
        while barLayers.count > levels.count { barLayers.removeLast().removeFromSuperlayer() }
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(VoiceWaveformHistory.sampleInterval)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        for (index, level) in levels.enumerated() {
            let isNew = index >= barLayers.count
            if isNew {
                let bar = CALayer()
                bar.cornerRadius = VoiceWaveformHistory.cornerRadius
                barLayers.append(bar)
                root.addSublayer(bar)
            }
            let bar = barLayers[index]
            let frame = VoiceWaveformHistory.barFrame(index: index, level: level, viewHeight: size.height)
            bar.frame = frame
            bar.backgroundColor = themeColor(VoiceWaveformHistory.alpha(level: level))
            if isNew, animated { addEntrance(to: bar) }
        }
        CATransaction.commit()
    }

    private func addEntrance(to bar: CALayer) {
        let duration = VoiceWaveformHistory.sampleInterval
        bar.add(
            LayerAnimations.basic(keyPath: "opacity", from: 0, to: 1, duration: duration, timing: .easeOut),
            forKey: "voiceWaveform.enterOpacity")
        let scale = VoiceWaveformHistory.newBarScale
        bar.add(
            LayerAnimations.basic(
                keyPath: "transform", from: NSValue(caTransform3D: CATransform3DMakeScale(scale, scale, 1)),
                to: NSValue(caTransform3D: CATransform3DIdentity), duration: duration, timing: .easeOut),
            forKey: "voiceWaveform.enterTransform")
    }
}

public final class CoreAnimationVoiceWaveformView: NSView {
    public private(set) var waveform: VoiceWaveformLayers!
    public var themeColor: NSColor
    public var currentLevel: () -> CGFloat

    public init(themeColor: NSColor, scheduler: any CursorScheduling, currentLevel: @escaping () -> CGFloat) {
        self.themeColor = themeColor
        self.currentLevel = currentLevel
        super.init(frame: .zero)
        wantsLayer = true
        waveform = VoiceWaveformLayers(
            root: layer ?? CALayer(), scheduler: scheduler,
            themeColor: { [weak self] alpha in self?.resolved(alpha: alpha) ?? CGColor(gray: 1, alpha: alpha) },
            currentLevel: { [weak self] in self?.currentLevel() ?? 0 })
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// `themeColor.opacity(…)` resolved in the current appearance.
    private func resolved(alpha: CGFloat) -> CGColor {
        var color = themeColor.withAlphaComponent(alpha).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = themeColor.withAlphaComponent(alpha).cgColor
        }
        return color
    }

    public override func layout() {
        super.layout()
        waveform.resized(to: bounds.size)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        waveform.setRunning(window != nil)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        waveform.appearanceChanged()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

public struct CoreAnimationVoiceWaveform: NSViewRepresentable {
    public var themeColor: NSColor
    public var scheduler: any CursorScheduling
    public var currentLevel: () -> CGFloat

    public init(
        themeColor: NSColor, scheduler: any CursorScheduling = RunLoopCursorScheduler(),
        currentLevel: @escaping () -> CGFloat
    ) {
        self.themeColor = themeColor
        self.scheduler = scheduler
        self.currentLevel = currentLevel
    }

    public func makeNSView(context: Context) -> CoreAnimationVoiceWaveformView {
        CoreAnimationVoiceWaveformView(themeColor: themeColor, scheduler: scheduler, currentLevel: currentLevel)
    }

    public func updateNSView(_ view: CoreAnimationVoiceWaveformView, context: Context) {
        view.themeColor = themeColor
        view.currentLevel = currentLevel
    }

    public static func dismantleNSView(_ view: CoreAnimationVoiceWaveformView, coordinator: ()) {
        view.waveform.setRunning(false)
    }
}
