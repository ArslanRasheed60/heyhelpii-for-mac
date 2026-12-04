import AppKit
import Combine
import CursorMotionKit
import QuartzCore
import SwiftUI

/// The audio level the bars read. The voice package adapts its own level model to this.
public protocol CursorAudioLevelSource: AnyObject {
    var currentLevel: CGFloat { get }
    var levelPublisher: AnyPublisher<CGFloat, Never> { get }
}

public final class CursorAudioLevelModel: CursorAudioLevelSource, ObservableObject {
    @Published public var level: CGFloat

    public init(level: CGFloat = 0) { self.level = level }

    public var currentLevel: CGFloat { level }
    public var levelPublisher: AnyPublisher<CGFloat, Never> { $level.eraseToAnyPublisher() }
}

/// The Core Animation of `CursorWaveformBarsView`.
public final class WaveformBarsLayers {
    public static let idleBreathKey = "cursorWaveform.idleBreath"
    public static func levelEaseKey(serial: Int) -> String { "cursorWaveform.levelEase.\(serial)" }
    public static let heightKeyPath = "bounds.size.height"

    private typealias Geometry = WaveformBarsGeometry

    public let glowContainer: CALayer
    public let barLayers: [CALayer]
    public private(set) var levelEaseSerialNumber = 0
    public private(set) var barImage: CGImage?

    private let scheduler: any CursorScheduling
    private let wallClock: () -> TimeInterval
    private var tint: OverlayCursorColorChoice?
    private var imageScale: CGFloat?
    private var levelSubscription: AnyCancellable?
    private weak var subscribedSource: (any CursorAudioLevelSource)?

    public init(
        glowContainer: CALayer = CALayer(), scheduler: any CursorScheduling,
        wallClock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate }
    ) {
        self.glowContainer = glowContainer
        self.scheduler = scheduler
        self.wallClock = wallClock
        barLayers = (0..<Geometry.barCount).map { _ in
            let bar = CALayer()
            bar.bounds = CGRect(x: 0, y: 0, width: Geometry.barWidth, height: Geometry.restingHeight)
            bar.contentsCenter = Geometry.contentsCenter
            return bar
        }
        PieceGlow.configure(glowContainer)
        barLayers.forEach(glowContainer.addSublayer)
    }

    public func layout(bounds: CGRect) {
        LayerTransaction.withoutActions {
            glowContainer.frame = bounds
            for (index, bar) in barLayers.enumerated() {
                bar.position = CGPoint(x: Geometry.barX(index, midX: bounds.midX), y: bounds.midY)
            }
        }
    }

    /// Re-renders the bar image when tint or scale changes.
    public func setTint(_ newTint: OverlayCursorColorChoice, backingScale: CGFloat) {
        guard newTint != tint || backingScale != imageScale else { return }
        tint = newTint
        imageScale = backingScale
        let scale = 2 * backingScale
        let image = Self.renderBarImage(tint: newTint, scale: scale)
        barImage = image
        LayerTransaction.withoutActions {
            glowContainer.shadowColor = newTint.cgColor
            for bar in barLayers {
                bar.contents = image
                bar.contentsScale = scale
            }
        }
    }

    /// The window's scale can change the bitmap without any new tint.
    public func setBackingScale(_ backingScale: CGFloat) {
        guard let tint else { return }
        setTint(tint, backingScale: backingScale)
    }

    /// A 2 × 4 point sRGB bitmap of a continuous rounded rectangle at `scale`.
    static func renderBarImage(tint: OverlayCursorColorChoice, scale: CGFloat) -> CGImage? {
        let size = Geometry.barImageSize
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)),
                bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        let shape = RoundedRectangle(cornerRadius: Geometry.barImageCornerRadius, style: .continuous)
        context.addPath(shape.path(in: CGRect(origin: .zero, size: size)).cgPath)
        context.setFillColor(tint.cgColor)
        context.fillPath()
        return context.makeImage()
    }

    /// Heights go to `bounds` without actions, skipped when unchanged. `animated` adds the additive ease.
    public func apply(level: CGFloat, animated: Bool) {
        let now = glowContainer.convertTime(scheduler.now, from: nil)
        LayerTransaction.withoutActions {
            for (index, bar) in barLayers.enumerated() {
                let new = Geometry.height(level: level, bar: index)
                let old = bar.bounds.height
                guard new != old else { continue }
                bar.bounds = CGRect(x: 0, y: 0, width: Geometry.barWidth, height: new)
                guard animated else { continue }
                levelEaseSerialNumber += 1
                let ease = LayerAnimations.basic(
                    keyPath: Self.heightKeyPath, from: old - new, to: 0, duration: Geometry.levelEaseDuration,
                    timing: .linear, beginTime: now)
                ease.isAdditive = true
                bar.add(ease, forKey: Self.levelEaseKey(serial: levelEaseSerialNumber))
            }
        }
    }

    /// On every move to a window.
    public func startIdleBreath() {
        let begin = glowContainer.convertTime(scheduler.now, from: nil)
        let clock = wallClock()
        let values = Geometry.breathValues.map { NSNumber(value: Double($0)) }
        for (index, bar) in barLayers.enumerated() {
            bar.removeAnimation(forKey: Self.idleBreathKey)
            let breath = LayerAnimations.keyframes(
                keyPath: Self.heightKeyPath, values: values, keyTimes: Geometry.breathKeyTimes,
                duration: Geometry.breathDuration, beginTime: begin)
            breath.isAdditive = true
            breath.repeatCount = .infinity
            breath.isRemovedOnCompletion = false
            breath.timeOffset = Geometry.breathTimeOffset(wallClock: clock, bar: index)
            bar.add(breath, forKey: Self.idleBreathKey)
        }
    }

    /// The first value applies unanimated; later ones through `dropFirst().removeDuplicates()`. Replaced when the
    /// source object changes.
    public func subscribe(to source: any CursorAudioLevelSource, isInWindow: @escaping () -> Bool) {
        guard source !== subscribedSource else { return }
        subscribedSource = source
        apply(level: source.currentLevel, animated: false)
        levelSubscription = source.levelPublisher
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] level in
                self?.apply(level: level, animated: isInWindow())
            }
    }
}

public final class CursorWaveformBarsView: CursorVoicePieceView {
    public let bars: WaveformBarsLayers

    public init(scheduler: any CursorScheduling) {
        let glow = CALayer()
        bars = WaveformBarsLayers(glowContainer: glow, scheduler: scheduler)
        super.init(frame: NSRect(origin: .zero, size: WaveformBarsGeometry.viewSize), glowContainer: glow)
    }

    public override func layout() {
        super.layout()
        bars.layout(bounds: bounds)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        bars.layout(bounds: bounds)
        guard window != nil else { return }
        bars.setBackingScale(LayerScale.resolved(for: self))
        bars.startIdleBreath()
    }
}

/// The waveform piece, framed 18 × 14.5 with its 58 × 54.5 view overflowing. An equatable view: the same model and tint
/// never update it.
public struct CursorWaveform: View {
    public var audioLevel: any CursorAudioLevelSource
    public var tint: OverlayCursorColorChoice
    public var scheduler: any CursorScheduling

    public init(
        audioLevel: any CursorAudioLevelSource, tint: OverlayCursorColorChoice, scheduler: any CursorScheduling
    ) {
        self.audioLevel = audioLevel
        self.tint = tint
        self.scheduler = scheduler
    }

    public var body: some View {
        EquatableView(content: Representable(audioLevel: audioLevel, tint: tint, scheduler: scheduler))
            .frame(width: WaveformBarsGeometry.viewSize.width, height: WaveformBarsGeometry.viewSize.height)
            .frame(width: WaveformBarsGeometry.swiftUIFrame.width, height: WaveformBarsGeometry.swiftUIFrame.height)
    }

    private struct Representable: NSViewRepresentable, Equatable {
        var audioLevel: any CursorAudioLevelSource
        var tint: OverlayCursorColorChoice
        var scheduler: any CursorScheduling

        static func == (lhs: Representable, rhs: Representable) -> Bool {
            lhs.audioLevel === rhs.audioLevel && lhs.tint == rhs.tint
        }

        func makeNSView(context: Context) -> CursorWaveformBarsView {
            CursorWaveformBarsView(scheduler: scheduler)
        }

        func updateNSView(_ view: CursorWaveformBarsView, context: Context) {
            view.bars.setTint(tint, backingScale: LayerScale.resolved(for: view))
            view.bars.subscribe(to: audioLevel) { [weak view] in view?.window != nil }
        }
    }
}
