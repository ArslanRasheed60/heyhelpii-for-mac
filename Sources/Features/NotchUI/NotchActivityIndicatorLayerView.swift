import AppKit
import Combine
import CursorLayers
import NotchCore
import QuartzCore
import SwiftUI

public struct NotchActivityIndicatorView: NSViewRepresentable {
    public var kind: NotchIndicatorKind
    public var tint: NotchRGBA
    public var audioLevel: (any NotchAudioLevelSource)?

    public init(kind: NotchIndicatorKind, tint: NotchRGBA, audioLevel: (any NotchAudioLevelSource)? = nil) {
        self.kind = kind
        self.tint = tint
        self.audioLevel = audioLevel
    }

    public func makeNSView(context: Context) -> NotchActivityIndicatorLayerView { NotchActivityIndicatorLayerView() }

    public func updateNSView(_ view: NotchActivityIndicatorLayerView, context: Context) {
        view.configure(kind: kind, tint: tint, audioLevel: audioLevel)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NotchActivityIndicatorLayerView, context: Context) -> CGSize? {
        kind.intrinsicSize
    }
}

public final class NotchActivityIndicatorLayerView: NSView {
    public private(set) var kind: NotchIndicatorKind?
    public private(set) var tint: NotchRGBA?
    public private(set) var elementLayers: [CALayer] = []
    public private(set) var innerElementLayers: [CALayer] = []
    public private(set) var cursorLayer: CAShapeLayer?
    public private(set) var appliedMicLevel: Double = -1

    private weak var observedAudioLevel: (any NotchAudioLevelSource)?
    private var audioSubscription: AnyCancellable?
    private var throttle = NotchMicLevelThrottle()
    private var isTrailingApplyScheduled = false
    private let now: () -> Date

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var intrinsicContentSize: NSSize { kind?.intrinsicSize ?? .zero }

    public func configure(kind newKind: NotchIndicatorKind, tint newTint: NotchRGBA, audioLevel: (any NotchAudioLevelSource)?) {
        let decision = NotchIndicatorMath.lifecycle(previous: kind, previousTint: tint, new: newKind, newTint: newTint)
        let sameKind = kind == newKind
        kind = newKind
        tint = newTint
        bindAudio(newKind == .listeningBars ? audioLevel : nil)
        invalidateIntrinsicContentSize()
        switch decision {
        case .rebuild: rebuild()
        case .dictationModeTransition: transitionDictationMode()
        case .tintUpdate where sameKind: updateTint()
        case .tintUpdate, .nothing: break
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Keeps loops alive after the panel is ordered out and in.
        guard window != nil, kind != nil else { return }
        let all = elementLayers + innerElementLayers + (cursorLayer.map { [$0] } ?? [])
        if all.contains(where: { ($0.animationKeys() ?? []).isEmpty }) && !isStaticDashZeroOnly { rebuild() }
    }

    /// Dash 0 is static in recording mode, so an empty dash layer alone is not a lost animation.
    private var isStaticDashZeroOnly: Bool {
        guard case .dictationDashes(true) = kind else { return false }
        return elementLayers.dropFirst().allSatisfy { !($0.animationKeys() ?? []).isEmpty }
    }

    // MARK: Build

    private func rebuild() {
        guard let kind, let tint, let root = layer else { return }
        NotchLayerTransaction.withoutActions {
            (elementLayers + innerElementLayers).forEach { $0.removeFromSuperlayer() }
            cursorLayer?.removeFromSuperlayer()
            elementLayers = []
            innerElementLayers = []
            cursorLayer = nil
            appliedMicLevel = -1
            switch kind {
            case .listeningBars: buildBars(root, tint: tint, listening: true)
            case .speakingBars: buildBars(root, tint: tint, listening: false)
            case .thinkingDots: buildDots(root, tint: tint, spec: .thinking)
            case .agentDots: buildDots(root, tint: tint, spec: .agent)
            case .dictationDashes(let isRecording):
                buildDashes(root, tint: tint)
                applyDashMode(isRecording: isRecording)
            case .dockedCursor: buildDocked(root, tint: tint)
            }
        }
    }

    /// 49 samples, wall-clock `timeOffset`, so a rebuild never jumps.
    private func keyframe(_ path: String, period: Double, _ value: (Double) -> Any) -> CAKeyframeAnimation {
        let frames = NotchIndicatorMath.keyframes(period: period) { $0 }
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = frames.map { value($0.value) }
        animation.keyTimes = frames.map { NSNumber(value: $0.keyTime) }
        animation.calculationMode = .linear
        animation.duration = period
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = NotchIndicatorMath.timeOffset(now: now(), period: period)
        return animation
    }

    private func buildBars(_ root: CALayer, tint: NotchRGBA, listening: Bool) {
        for i in 0..<4 {
            let bar = CALayer()
            bar.backgroundColor = tint.cgColor
            bar.cornerRadius = 1
            bar.bounds = CGRect(x: 0, y: 0, width: 2, height: 3)
            bar.position = NotchIndicatorMath.barPosition(index: i)
            root.addSublayer(bar)
            elementLayers.append(bar)
            if listening {
                bar.add(keyframe("opacity", period: NotchIndicatorMath.listeningPeriod) {
                    NotchIndicatorMath.listeningOpacity(t: $0, index: i)
                }, forKey: "opacity")
            } else {
                bar.add(keyframe("bounds", period: NotchIndicatorMath.speakingPeriod) {
                    NSValue(rect: CGRect(x: 0, y: 0, width: 2, height: NotchIndicatorMath.speakingHeight(t: $0, index: i)))
                }, forKey: "height")
            }
        }
        if listening { applyMicLevel() }
    }

    private func buildDots(_ root: CALayer, tint: NotchRGBA, spec: NotchDotSpec) {
        for i in 0..<3 {
            let outer = CALayer()
            outer.bounds = CGRect(x: 0, y: 0, width: spec.diameter, height: spec.diameter)
            outer.position = spec.position(index: i)
            outer.shadowColor = tint.cgColor
            outer.shadowRadius = 3
            outer.shadowOffset = .zero
            let inner = CALayer()
            inner.frame = outer.bounds
            inner.cornerRadius = spec.diameter / 2
            inner.backgroundColor = tint.cgColor
            outer.addSublayer(inner)
            root.addSublayer(outer)
            elementLayers.append(outer)
            innerElementLayers.append(inner)
            outer.add(keyframe("opacity", period: spec.period) { spec.opacity(t: $0, index: i) }, forKey: "opacity")
            outer.add(keyframe("shadowOpacity", period: spec.period) { spec.haloOpacity(t: $0, index: i) }, forKey: "halo")
            inner.add(keyframe("transform", period: spec.period) {
                let s = spec.scale(t: $0, index: i)
                return NSValue(caTransform3D: CATransform3DMakeScale(s, s, 1))
            }, forKey: "scale")
        }
    }

    private func buildDashes(_ root: CALayer, tint: NotchRGBA) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for i in 0..<4 {
            let outer = CALayer()
            outer.anchorPoint = CGPoint(x: 0, y: 0.5)
            outer.bounds = CGRect(x: 0, y: 0, width: 5, height: 2.5)
            outer.position = NotchIndicatorMath.dashPosition(index: i, scale: scale)
            let inner = CALayer()
            inner.frame = outer.bounds
            inner.cornerRadius = 1
            inner.backgroundColor = tint.cgColor
            outer.addSublayer(inner)
            root.addSublayer(outer)
            elementLayers.append(outer)
            innerElementLayers.append(inner)
        }
    }

    private func applyDashMode(isRecording: Bool) {
        for (i, (outer, inner)) in zip(elementLayers, innerElementLayers).enumerated() {
            outer.removeAllAnimations()
            inner.removeAllAnimations()
            outer.opacity = 1
            outer.transform = CATransform3DIdentity
            inner.transform = CATransform3DIdentity
            if isRecording {
                inner.opacity = Float(NotchIndicatorMath.recordingInnerOpacity)
                guard let frames = NotchIndicatorMath.typingKeyframes(index: i) else { continue }
                outer.add(typing("opacity", frames: frames) { $0 }, forKey: "typing.opacity")
                outer.add(typing("transform", frames: frames) {
                    let s = NotchIndicatorMath.typingScale($0)
                    return NSValue(caTransform3D: CATransform3DMakeScale(s, s, 1))
                }, forKey: "typing.scale")
            } else {
                inner.opacity = 1
                inner.add(keyframe("opacity", period: NotchIndicatorMath.listeningPeriod) {
                    NotchIndicatorMath.shimmerOpacity(t: $0, index: i)
                }, forKey: "shimmer.opacity")
                inner.add(keyframe("transform", period: NotchIndicatorMath.listeningPeriod) {
                    NSValue(caTransform3D: CATransform3DMakeScale(1, NotchIndicatorMath.shimmerScaleY(t: $0, index: i), 1))
                }, forKey: "shimmer.scale")
            }
        }
    }

    private func typing(_ path: String, frames: (values: [Double], keyTimes: [Double]), _ map: (Double) -> Any) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = frames.values.map(map)
        animation.keyTimes = frames.keyTimes.map { NSNumber(value: $0) }
        let easeOut = CAMediaTimingFunction(name: .easeOut), linear = CAMediaTimingFunction(name: .linear)
        animation.timingFunctions = [easeOut, linear, easeOut, linear]
        animation.duration = NotchIndicatorMath.typingPeriod
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = NotchIndicatorMath.timeOffset(now: now(), period: NotchIndicatorMath.typingPeriod)
        return animation
    }

    private func buildDocked(_ root: CALayer, tint: NotchRGBA) {
        let cursor = CAShapeLayer()
        let rect = CGRect(x: 0, y: 0, width: 14, height: 14)
        let path = CursorTriangleShape().path(in: rect).cgPath
        cursor.bounds = rect
        cursor.position = CGPoint(x: 7, y: 7)
        cursor.path = path
        cursor.fillColor = tint.cgColor
        cursor.shadowPath = path
        cursor.shadowColor = tint.cgColor
        cursor.shadowOpacity = 0.85
        cursor.shadowOffset = .zero
        cursor.shadowRadius = 3
        cursor.transform = CATransform3DMakeRotation(NotchIndicatorMath.dockedRotationRadians, 0, 0, 1)
        root.addSublayer(cursor)
        cursorLayer = cursor
        cursor.add(keyframe("shadowRadius", period: NotchIndicatorMath.dockedPeriod) {
            NotchIndicatorMath.dockedGlowRadius(t: $0)
        }, forKey: "glow")
    }

    // MARK: Mic level

    private func bindAudio(_ source: (any NotchAudioLevelSource)?) {
        guard source !== observedAudioLevel || (source == nil && audioSubscription != nil) else { return }
        observedAudioLevel = source
        audioSubscription = source?.audioPowerLevelPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.micLevelChanged() }
    }

    func micLevelChanged() {
        switch throttle.levelChanged(now: now()) {
        case .applyNow:
            applyMicLevel()
        case .scheduleTrailing(let date):
            guard !isTrailingApplyScheduled else { return }
            isTrailingApplyScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, date.timeIntervalSince(now()))) { [weak self] in
                guard let self else { return }
                self.isTrailingApplyScheduled = false
                self.throttle.trailingApplied(now: self.now())
                self.applyMicLevel()
            }
        }
    }

    private func applyMicLevel() {
        guard kind == .listeningBars else { return }
        let level = NotchIndicatorMath.clampedMicLevel(observedAudioLevel?.currentAudioPowerLevel)
        guard NotchIndicatorMath.shouldApplyMicLevel(level, applied: appliedMicLevel) else { return }
        appliedMicLevel = level
        for (i, bar) in elementLayers.enumerated() {
            bar.add(keyframe("bounds", period: NotchIndicatorMath.listeningPeriod) {
                NSValue(rect: CGRect(x: 0, y: 0, width: 2, height: NotchIndicatorMath.listeningHeight(t: $0, index: i, level: level)))
            }, forKey: "height")
        }
    }

    // MARK: Changes

    /// Additive settle deltas; representing the scale delta as a ratio is this code's reading of "deltas".
    private func transitionDictationMode() {
        guard case .dictationDashes(let isRecording) = kind, elementLayers.count == 4, innerElementLayers.count == 4 else {
            rebuild()
            return
        }
        let layers = elementLayers + innerElementLayers
        let before = layers.map { (opacity: ($0.presentation() ?? $0).opacity, scale: ($0.presentation() ?? $0).transform.m11) }
        NotchLayerTransaction.withoutActions { applyDashMode(isRecording: isRecording) }
        for (layer, old) in zip(layers, before) {
            addSettle(layer, path: "opacity", from: old.opacity - layer.opacity, to: Float(0))
            let scale = layer.transform.m11
            if scale > 0.01 {
                let ratio = old.scale / scale
                addSettle(layer, path: "transform",
                          from: NSValue(caTransform3D: CATransform3DMakeScale(ratio, ratio, 1)),
                          to: NSValue(caTransform3D: CATransform3DIdentity))
            }
        }
    }

    private func addSettle(_ layer: CALayer, path: String, from: Any, to: Any) {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        animation.isAdditive = true
        animation.duration = NotchIndicatorMath.modeSettleDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "settle.\(path).\(UUID().uuidString)")
    }

    /// Only `thinkingDots` crossfades.
    private func updateTint() {
        guard let kind, let tint else { return }
        let color = tint.cgColor
        NotchLayerTransaction.withoutActions {
            switch kind {
            case .listeningBars, .speakingBars:
                elementLayers.forEach { $0.backgroundColor = color }
            case .thinkingDots:
                for (outer, inner) in zip(elementLayers, innerElementLayers) {
                    crossfade(outer, path: "shadowColor", from: (outer.presentation() ?? outer).shadowColor)
                    crossfade(inner, path: "backgroundColor", from: (inner.presentation() ?? inner).backgroundColor)
                    outer.shadowColor = color
                    inner.backgroundColor = color
                }
            case .agentDots:
                elementLayers.forEach { $0.shadowColor = color }
                innerElementLayers.forEach { $0.backgroundColor = color }
            case .dictationDashes:
                innerElementLayers.forEach { $0.backgroundColor = color }
            case .dockedCursor:
                cursorLayer?.fillColor = color
                cursorLayer?.shadowColor = color
            }
        }
    }

    private func crossfade(_ layer: CALayer, path: String, from: CGColor?) {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.duration = 0.34
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        layer.add(animation, forKey: "tint.\(path)")
    }
}
