import AppKit
import CoreText
import QuartzCore
import SwiftUI

// Motion primitives: ping-pong, orbit, phase bars and dots,
// breathing text and morphing text. Shimmer is `CursorLayers.CoreAnimationShimmerSweep`, the modifier monitor is OnboardingKit's.
// Animation builders are plain functions; a host installs them only with a window and a nonzero size.

private func noActions(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
}

private func centered(_ transform: CATransform3D, anchor: CGPoint, size: CGSize) -> CATransform3D {
    let dx = (0.5 - anchor.x) * size.width, dy = (0.5 - anchor.y) * size.height
    return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-dx, -dy, 0), transform), CATransform3DMakeTranslation(dx, dy, 0))
}

// MARK: Ping-pong

public struct CoreAnimationPingPongTrack: Hashable, Sendable {
    public enum Property: Hashable, Sendable { case opacity, scale, translationX }
    public var property: Property
    public var fromValue: CGFloat
    public var toValue: CGFloat
    public var halfCycleDuration: Double

    public init(_ property: Property, from: CGFloat, to: CGFloat, half: Double) {
        self.property = property
        fromValue = from
        toValue = to
        halfCycleDuration = half
    }

    func transform(_ value: CGFloat, anchor: CGPoint, size: CGSize) -> CATransform3D {
        property == .scale ? centered(CATransform3DMakeScale(value, value, 1), anchor: anchor, size: size) : CATransform3DMakeTranslation(value, 0, 0)
    }

    /// Basic, `easeInEaseOut`, autoreverse, forever, not removed. Not additive.
    public func animation(anchor: CGPoint = CGPoint(x: 0.5, y: 0.5), size: CGSize) -> CABasicAnimation {
        let animation: CABasicAnimation
        if property == .opacity {
            animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = fromValue
            animation.toValue = toValue
        } else {
            animation = CABasicAnimation(keyPath: "transform")
            animation.fromValue = NSValue(caTransform3D: transform(fromValue, anchor: anchor, size: size))
            animation.toValue = NSValue(caTransform3D: transform(toValue, anchor: anchor, size: size))
        }
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.duration = halfCycleDuration
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }

    public static func key(_ index: Int) -> String { "coreAnimationPingPong.\(index)" }
}

public extension CoreAnimationPingPongTrack {
    static let handoffDot = [Self(.scale, from: 0.85, to: 1.25, half: 0.8), Self(.opacity, from: 0.55, to: 0.95, half: 0.8)]
    static let skillShimmerRow = [Self(.opacity, from: 1, to: 0.45, half: 0.9)]
    static let streamingDot = [Self(.opacity, from: 1, to: 0.35, half: 0.8)]
}

public final class CoreAnimationPingPongHostView: NSView {
    let hostingView = NSHostingView(rootView: AnyView(EmptyView()))
    var tracks: [CoreAnimationPingPongTrack] = []
    var isStatic = false
    private var installed: [String] = []
    private var animatedSize: CGSize = .zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        hostingView.sizingOptions = []
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Resting values are always applied.
    func reinstall() {
        guard let target = hostingView.layer else { return }
        noActions {
            installed.forEach { target.removeAnimation(forKey: $0) }
            installed = []
            animatedSize = bounds.size
            target.opacity = Float(tracks.first { $0.property == .opacity }?.fromValue ?? 1)
            let first = tracks.first { $0.property != .opacity }
            target.transform = first?.transform(first?.fromValue ?? 0, anchor: target.anchorPoint, size: bounds.size) ?? CATransform3DIdentity
            guard !isStatic, window != nil, bounds.width > 0, bounds.height > 0 else { return }
            for (index, track) in tracks.enumerated() {
                let key = CoreAnimationPingPongTrack.key(index)
                target.add(track.animation(anchor: target.anchorPoint, size: bounds.size), forKey: key)
                installed.append(key)
            }
        }
    }

    func ensure() {
        guard !isStatic, window != nil, !tracks.isEmpty, let target = hostingView.layer else { return }
        if installed.isEmpty || installed.contains(where: { target.animation(forKey: $0) == nil }) { reinstall() }
    }

    public override func layout() {
        super.layout()
        hostingView.frame = bounds
        bounds.size != animatedSize ? reinstall() : ensure()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ensure()
    }
}

public struct CoreAnimationPingPongLoop<Content: View>: NSViewRepresentable {
    var size: CGSize
    var tracks: [CoreAnimationPingPongTrack]
    var isStatic: Bool
    let content: AnyView

    public init(size: CGSize, tracks: [CoreAnimationPingPongTrack], isStatic: Bool = false, @ViewBuilder content: () -> Content) {
        self.size = size
        self.tracks = tracks
        self.isStatic = isStatic
        self.content = AnyView(content())
    }

    public func makeNSView(context: Context) -> CoreAnimationPingPongHostView {
        let view = CoreAnimationPingPongHostView(frame: NSRect(origin: .zero, size: size))
        view.hostingView.rootView = AnyView(content.environment(\.self, context.environment))
        view.tracks = tracks
        view.isStatic = isStatic
        return view
    }

    public func updateNSView(_ view: CoreAnimationPingPongHostView, context: Context) {
        view.hostingView.rootView = AnyView(content.environment(\.self, context.environment))
        if view.tracks != tracks || view.isStatic != isStatic {
            view.tracks = tracks
            view.isStatic = isStatic
            view.reinstall()
        } else {
            view.ensure()
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: CoreAnimationPingPongHostView, context: Context) -> CGSize? { size }
}

// MARK: Orbit

public struct CoreAnimationOrbitPath: Hashable, Sendable {
    public var orbitRadius: CGFloat
    public var orbitAngularSpeed: Double
    public var orbitAngleOffset: Double
    public var bobAmplitude: CGFloat
    public var bobAngularSpeed: Double
    public var bobPhaseOffset: Double

    public init(orbitRadius: CGFloat, orbitAngularSpeed: Double, orbitAngleOffset: Double, bobAmplitude: CGFloat, bobAngularSpeed: Double, bobPhaseOffset: Double) {
        self.orbitRadius = orbitRadius
        self.orbitAngularSpeed = orbitAngularSpeed
        self.orbitAngleOffset = orbitAngleOffset
        self.bobAmplitude = bobAmplitude
        self.bobAngularSpeed = bobAngularSpeed
        self.bobPhaseOffset = bobPhaseOffset
    }

    public static func skill(index: Int, count: Int, baseOffset: Double) -> Self {
        Self(
            orbitRadius: 44, orbitAngularSpeed: 0.55, orbitAngleOffset: baseOffset + Double(index) * 2 * .pi / Double(max(count, 1)),
            bobAmplitude: 2.5, bobAngularSpeed: 1.6, bobPhaseOffset: Double(index) * 2.1)
    }

    /// Where the paused static copy sits, by the same formula.
    public func position(at time: Double) -> CGPoint {
        let angle = orbitAngularSpeed * time + orbitAngleOffset
        return CGPoint(
            x: orbitRadius * cos(angle), y: orbitRadius * sin(angle) + bobAmplitude * sin(bobAngularSpeed * time + bobPhaseOffset))
    }

    static func phaseOffset(duration: Double, time: Double, speed: Double, offset: Double) -> Double {
        var phase = (time * speed + offset).truncatingRemainder(dividingBy: 2 * .pi)
        if phase < 0 { phase += 2 * .pi }
        return duration * phase / (2 * .pi)
    }

    private func keyframes(duration: Double, phase: Double, value: (Double) -> CATransform3D) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = (0...96).map { NSValue(caTransform3D: value(2 * .pi * Double($0) / 96)) }
        animation.keyTimes = (0...96).map { NSNumber(value: Double($0) / 96) }
        animation.calculationMode = .linear
        animation.isAdditive = true
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = phase
        return animation
    }

    /// All instances stay in phase on the reference date clock.
    public func orbitAnimation(time: Double, sign: CGFloat) -> CAKeyframeAnimation {
        let duration = 2 * .pi / orbitAngularSpeed
        return keyframes(duration: duration, phase: Self.phaseOffset(duration: duration, time: time, speed: orbitAngularSpeed, offset: orbitAngleOffset)) {
            CATransform3DMakeTranslation(orbitRadius * cos($0), orbitRadius * sin($0) * sign, 0)
        }
    }

    public func bobAnimation(time: Double, sign: CGFloat) -> CAKeyframeAnimation {
        let duration = 2 * .pi / bobAngularSpeed
        return keyframes(duration: duration, phase: Self.phaseOffset(duration: duration, time: time, speed: bobAngularSpeed, offset: bobPhaseOffset)) {
            CATransform3DMakeTranslation(0, bobAmplitude * sin($0) * sign, 0)
        }
    }
}

public final class CoreAnimationOrbitHostView: NSView {
    static let orbitKey = "coreAnimationOrbit.orbit"
    static let bobKey = "coreAnimationOrbit.bob"
    let hostingView = NSHostingView(rootView: AnyView(EmptyView()))
    var path: CoreAnimationOrbitPath?
    var isRunning = false
    private var animatedSize: CGSize = .zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        hostingView.sizingOptions = []
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func reinstall() {
        guard let target = hostingView.layer else { return }
        target.removeAnimation(forKey: Self.orbitKey)
        target.removeAnimation(forKey: Self.bobKey)
        animatedSize = bounds.size
        guard isRunning, let path, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        let sign: CGFloat = (target.superlayer?.contentsAreFlipped() ?? false) ? 1 : -1
        let time = Date().timeIntervalSinceReferenceDate
        target.add(path.orbitAnimation(time: time, sign: sign), forKey: Self.orbitKey)
        target.add(path.bobAnimation(time: time, sign: sign), forKey: Self.bobKey)
    }

    func ensure() {
        guard isRunning, window != nil, let target = hostingView.layer else { return }
        if target.animation(forKey: Self.orbitKey) == nil || target.animation(forKey: Self.bobKey) == nil { reinstall() }
    }

    public override func layout() {
        super.layout()
        hostingView.frame = bounds
        bounds.size != animatedSize ? reinstall() : ensure()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ensure()
    }
}

public struct CoreAnimationOrbitLoop<Content: View>: NSViewRepresentable {
    var size: CGSize
    var path: CoreAnimationOrbitPath
    var isRunning: Bool
    let content: AnyView

    public init(size: CGSize, path: CoreAnimationOrbitPath, isRunning: Bool, @ViewBuilder content: () -> Content) {
        self.size = size
        self.path = path
        self.isRunning = isRunning
        self.content = AnyView(content())
    }

    public func makeNSView(context: Context) -> CoreAnimationOrbitHostView {
        let view = CoreAnimationOrbitHostView(frame: NSRect(origin: .zero, size: size))
        view.hostingView.rootView = AnyView(content.environment(\.self, context.environment))
        view.path = path
        view.isRunning = isRunning
        return view
    }

    public func updateNSView(_ view: CoreAnimationOrbitHostView, context: Context) {
        view.hostingView.rootView = AnyView(content.environment(\.self, context.environment))
        if view.path != path || view.isRunning != isRunning {
            view.path = path
            view.isRunning = isRunning
            view.reinstall()
        } else {
            view.ensure()
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: CoreAnimationOrbitHostView, context: Context) -> CGSize? { size }
}

// MARK: Phase bars and dots

public enum PillPhaseMotion {
    public static let barRest: [CGFloat] = [7, 12, 9, 11]
    public static let barSamples: [CGFloat] = (0...36).map { 5 + 8 * abs(sin(.pi * CGFloat($0) / 36)) }
    public static let dotSamples: [Float] = (0...48).map { Float((0.5 * sin(2 * .pi * Double($0) / 48) + 0.5) * 0.65 + 0.35) }
    public static let dotRest: Float = 0.7

    public static func barRate(isEnergetic: Bool) -> Double { isEnergetic ? 7.0 : 4.2 }

    public static func timeOffset(rate: Double, phase: Double, period: Double, time: Double) -> Double {
        var value = (rate * time + phase).truncatingRemainder(dividingBy: period)
        if value < 0 { value += period }
        return value / rate
    }

    public static func barAnimation(index: Int, isEnergetic: Bool, time: Double) -> CAKeyframeAnimation {
        let rate = barRate(isEnergetic: isEnergetic)
        let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
        animation.values = barSamples.map { NSNumber(value: Double($0)) }
        animation.keyTimes = (0...36).map { NSNumber(value: Double($0) / 36) }
        animation.calculationMode = .linear
        animation.duration = .pi / rate
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = timeOffset(rate: rate, phase: 0.9 * Double(index), period: .pi, time: time)
        return animation
    }

    public static func dotAnimation(index: Int, time: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = dotSamples.map { NSNumber(value: $0) }
        animation.keyTimes = (0...48).map { NSNumber(value: Double($0) / 48) }
        animation.calculationMode = .linear
        animation.duration = 2 * .pi / 3.4
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = timeOffset(rate: 3.4, phase: -0.8 * Double(index), period: 2 * .pi, time: time)
        return animation
    }
}

final class PillPhaseLayerView: NSView {
    enum Kind: Equatable {
        case bars(isEnergetic: Bool)
        case dots
    }

    var kind: Kind = .dots
    var isStatic = false
    var color: CGColor = .white { didSet { noActions { pieces.forEach { $0.backgroundColor = color } } } }
    private(set) var pieces: [CALayer] = []
    private var lastSize: CGSize = .zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func rebuild() {
        noActions {
            pieces.forEach { $0.removeFromSuperlayer() }
            let count: Int
            if case .bars = kind { count = 4 } else { count = 3 }
            pieces = (0..<count).map { _ in
                let piece = CALayer()
                piece.backgroundColor = color
                layer?.addSublayer(piece)
                return piece
            }
            layoutPieces()
        }
        start()
    }

    private func layoutPieces() {
        let scale = window?.backingScaleFactor ?? 2
        for (index, piece) in pieces.enumerated() {
            piece.contentsScale = scale
            switch kind {
            case .bars:
                piece.bounds = CGRect(x: 0, y: 0, width: 2.5, height: PillPhaseMotion.barRest[index])
                piece.cornerRadius = 1.25
                piece.position = CGPoint(x: (bounds.width - 17.5) / 2 + 1.25 + 5 * CGFloat(index), y: bounds.midY)
            case .dots:
                piece.bounds = CGRect(x: 0, y: 0, width: 4.5, height: 4.5)
                piece.cornerRadius = 2.25
                piece.position = CGPoint(x: (bounds.width - 20.5) / 2 + 2.25 + 8 * CGFloat(index), y: bounds.midY)
                piece.opacity = PillPhaseMotion.dotRest
            }
        }
    }

    func start() {
        let time = Date().timeIntervalSinceReferenceDate
        for (index, piece) in pieces.enumerated() {
            piece.removeAllAnimations()
            guard !isStatic, window != nil else { continue }
            switch kind {
            case .bars(let energetic): piece.add(PillPhaseMotion.barAnimation(index: index, isEnergetic: energetic, time: time), forKey: "phaseBars")
            case .dots: piece.add(PillPhaseMotion.dotAnimation(index: index, time: time), forKey: "phaseDots")
            }
        }
    }

    override func layout() {
        super.layout()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        noActions(layoutPieces)
        start()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { start() }
    }
}

private struct PillPhaseRepresentable: NSViewRepresentable {
    var kind: PillPhaseLayerView.Kind
    var color: Color
    var isStatic: Bool
    var size: CGSize

    func makeNSView(context: Context) -> PillPhaseLayerView {
        let view = PillPhaseLayerView(frame: NSRect(origin: .zero, size: size))
        view.kind = kind
        view.isStatic = isStatic
        view.color = color.resolve(in: context.environment).cgColor
        view.rebuild()
        return view
    }

    func updateNSView(_ view: PillPhaseLayerView, context: Context) {
        view.color = color.resolve(in: context.environment).cgColor
        guard view.kind != kind || view.isStatic != isStatic else { return }
        view.kind = kind
        view.isStatic = isStatic
        view.rebuild()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PillPhaseLayerView, context: Context) -> CGSize? { size }
}

public struct PillPhaseBarsView: View {
    var barColor: Color
    var isEnergetic: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(barColor: Color, isEnergetic: Bool) {
        self.barColor = barColor
        self.isEnergetic = isEnergetic
    }

    public var body: some View {
        PillPhaseRepresentable(kind: .bars(isEnergetic: isEnergetic), color: barColor, isStatic: reduceMotion, size: CGSize(width: 17.5, height: 16))
    }
}

public struct PillPhaseDotsView: View {
    var dotColor: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(dotColor: Color) { self.dotColor = dotColor }

    public var body: some View {
        PillPhaseRepresentable(kind: .dots, color: dotColor, isStatic: reduceMotion, size: CGSize(width: 20.5, height: 16))
    }
}

// MARK: Breathing text

public enum HelpiiBreathingMotion {
    public static let key = "helpiiBreathingText.locations"
    public static let fromLocations: [NSNumber] = [-0.45, -0.22, 0]
    public static let toLocations: [NSNumber] = [1, 1.22, 1.45]

    public static func animation() -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "locations")
        animation.fromValue = fromLocations
        animation.toValue = toLocations
        animation.duration = 1.7
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.isRemovedOnCompletion = false
        return animation
    }

    public static func font(size: CGFloat, italic: Bool) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .medium)
        return italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
    }

    public static func size(text: String, font: NSFont, proposedWidth: CGFloat?) -> CGSize {
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        return CGSize(
            width: max(0, min(ceil(width) + 1, proposedWidth ?? .greatestFiniteMagnitude)),
            height: ceil(font.ascender - font.descender + font.leading) + 1)
    }
}

public final class HelpiiBreathingTextView: NSView {
    let restLayer = CATextLayer()
    let lightLayer = CATextLayer()
    let lightMask = CAGradientLayer()
    var isBreathing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        for text in [restLayer, lightLayer] {
            text.truncationMode = .end
            text.isWrapped = false
            text.alignmentMode = .left
            text.contentsScale = 2
            layer?.addSublayer(text)
        }
        lightMask.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        lightMask.startPoint = CGPoint(x: 0, y: 0.5)
        lightMask.endPoint = CGPoint(x: 1, y: 0.5)
        lightMask.locations = HelpiiBreathingMotion.fromLocations
        lightLayer.mask = lightMask
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func apply(text: String, font: NSFont, rest: NSColor, light: NSColor, breathes: Bool) {
        noActions {
            restLayer.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: rest])
            lightLayer.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: light])
            lightLayer.isHidden = !breathes
        }
        if breathes != isBreathing {
            isBreathing = breathes
            restart()
        }
    }

    func restart() {
        lightMask.removeAnimation(forKey: HelpiiBreathingMotion.key)
        if isBreathing, window != nil { lightMask.add(HelpiiBreathingMotion.animation(), forKey: HelpiiBreathingMotion.key) }
    }

    public override func layout() {
        super.layout()
        noActions {
            restLayer.frame = bounds
            lightLayer.frame = bounds
            lightMask.frame = bounds
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let scale = window?.backingScaleFactor ?? 2
        restLayer.contentsScale = scale
        lightLayer.contentsScale = scale
        if window != nil { restart() }
    }
}

public struct HelpiiBreathingText: NSViewRepresentable {
    var text: String
    var fontSize: CGFloat
    var isItalic: Bool
    var restColor: Color
    var lightColor: Color
    var breathes: Bool

    public init(text: String, fontSize: CGFloat, isItalic: Bool = false, restColor: Color, lightColor: Color, breathes: Bool) {
        self.text = text
        self.fontSize = fontSize
        self.isItalic = isItalic
        self.restColor = restColor
        self.lightColor = lightColor
        self.breathes = breathes
    }

    public func makeNSView(context: Context) -> HelpiiBreathingTextView { HelpiiBreathingTextView(frame: .zero) }

    public func updateNSView(_ view: HelpiiBreathingTextView, context: Context) {
        view.apply(
            text: text, font: HelpiiBreathingMotion.font(size: fontSize, italic: isItalic), rest: NSColor(restColor), light: NSColor(lightColor), breathes: breathes)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: HelpiiBreathingTextView, context: Context) -> CGSize? {
        HelpiiBreathingMotion.size(text: text, font: HelpiiBreathingMotion.font(size: fontSize, italic: isItalic), proposedWidth: proposal.width)
    }
}

// MARK: Morphing text

public enum HelpiiTextMorphIdentity {
    public struct Token: Hashable, Sendable {
        public var text: String
        public var range: NSRange
    }

    public static func tokens(_ text: String, byWord: Bool) -> [Token] {
        var result: [Token] = []
        var offset = 0
        for character in text {
            let length = String(character).utf16.count
            if byWord, let last = result.last, last.text.allSatisfy(\.isWhitespace) == character.isWhitespace {
                result[result.count - 1].text.append(character)
                result[result.count - 1].range.length += length
            } else {
                result.append(Token(text: String(character), range: NSRange(location: offset, length: length)))
            }
            offset += length
        }
        return result
    }

    public static func match(old: [String], new: [String]) -> [Int: Int] {
        var map: [Int: Int] = [:]
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] {
            map[prefix] = prefix
            prefix += 1
        }
        var oldEnd = old.count, newEnd = new.count
        while oldEnd > prefix, newEnd > prefix, old[oldEnd - 1] == new[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
            map[newEnd] = oldEnd
        }
        let m = oldEnd - prefix, n = newEnd - prefix
        guard m >= 1, n >= 1, m * n <= 4096 else { return map }
        var table = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: m + 1)
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                table[i][j] = old[prefix + i] == new[prefix + j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var i = 0, j = 0
        var used = Set<Int>()
        while i < m, j < n {
            if old[prefix + i] == new[prefix + j] {
                map[prefix + j] = prefix + i
                used.insert(prefix + i)
                i += 1
                j += 1
            } else if table[i + 1][j] < table[i][j + 1] {
                j += 1
            } else {
                i += 1
            }
        }
        for index in 0..<n where map[prefix + index] == nil {
            if let found = (0..<m).first(where: { !used.contains(prefix + $0) && old[prefix + $0] == new[prefix + index] }) {
                map[prefix + index] = prefix + found
                used.insert(prefix + found)
            }
        }
        return map
    }
}

public final class HelpiiTextMorphView: NSView {
    struct Fragment {
        var token: Int
        var offset: Int
        var frame: CGRect
        var image: CGImage
    }

    struct Painted {
        var token: Int
        var offset: Int
        var layer: CALayer
    }

    var text = ""
    var font = NSFont.systemFont(ofSize: 13)
    var color = NSColor.labelColor
    var duration = 0.28
    var animated = true
    var animatesReflow = true
    var byWord = false
    private var dirty = true
    private var previousWidth: CGFloat = -1
    private var tokens: [HelpiiTextMorphIdentity.Token] = []
    private(set) var painted: [Painted] = []
    private var exiting: [CALayer] = []
    private var generation = UUID()
    private var hasPainted = false
    private var contentChanged = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { false }

    func update(text: String, font: NSFont, color: NSColor, duration: Double, animated: Bool, animatesReflow: Bool, byWord: Bool) {
        let changed = text != self.text || font != self.font || color != self.color || byWord != self.byWord
        if self.animated, !animated { cancel() }
        self.animated = animated
        self.animatesReflow = animatesReflow
        self.byWord = byWord
        self.duration = min(0.5, max(0, duration))
        guard changed else { return }
        contentChanged = text != self.text
        self.text = text
        self.font = font
        self.color = color
        dirty = true
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    func cancel() {
        generation = UUID()
        painted.forEach { $0.layer.removeAllAnimations() }
        exiting.forEach { $0.removeFromSuperlayer() }
        exiting = []
    }

    private var attributed: NSAttributedString { NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]) }

    /// A 2 pt inset on every side.
    public func measure(width proposed: CGFloat?) -> CGSize {
        let w = max(1, proposed ?? 100000)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil, CGSize(width: max(1, w - 4), height: 100000), nil)
        return CGSize(width: min(w, ceil(suggested.width) + 4), height: max(ceil(font.ascender - font.descender), ceil(suggested.height)) + 4)
    }

    public override var intrinsicContentSize: NSSize { measure(width: nil) }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        dirty = true
        needsLayout = true
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        dirty = true
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        guard bounds.width > 0, dirty || abs(previousWidth - bounds.width) > 0.25 else { return }
        let animate = animated && hasPainted && window != nil && window?.inLiveResize != true && (contentChanged || animatesReflow)
        dirty = false
        previousWidth = bounds.width
        let newTokens = HelpiiTextMorphIdentity.tokens(text, byWord: byWord)
        let map = HelpiiTextMorphIdentity.match(old: tokens.map(\.text), new: newTokens.map(\.text))
        apply(rasterize(newTokens), map: map, animate: animate)
        tokens = newTokens
        hasPainted = true
        contentChanged = false
    }

    func rasterize(_ tokens: [HelpiiTextMorphIdentity.Token]) -> [Fragment] {
        let size = measure(width: bounds.width)
        let scale = min(window?.backingScaleFactor ?? 2, sqrt(3_900_000 / max(1, size.width * size.height)))
        let pixelW = Int(ceil(size.width * scale)), pixelH = Int(ceil(size.height * scale))
        guard pixelW > 0, pixelH > 0, pixelW * pixelH < 4_000_001,
            let context = CGContext(
                data: nil, width: pixelW, height: pixelH, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        context.scaleBy(x: scale, y: scale)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(x: 2, y: 2, width: max(1, size.width - 4), height: size.height - 4), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, context)
        guard let image = context.makeImage() else { return [] }
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let isRTL = lines.contains { line in
            (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).contains { CTRunGetStatus($0).contains(.rightToLeft) }
        }
        if isRTL { return [Fragment(token: -1, offset: 0, frame: CGRect(origin: .zero, size: size), image: image)] }
        var fragments: [Fragment] = []
        for (line, rawOrigin) in zip(lines, origins) {
            let lineRange = CTLineGetStringRange(line)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let origin = CGPoint(x: rawOrigin.x + 2, y: rawOrigin.y + 2)
            for (index, token) in tokens.enumerated() where !token.text.allSatisfy(\.isWhitespace) {
                let start = max(token.range.location, lineRange.location)
                let end = min(NSMaxRange(token.range), lineRange.location + lineRange.length)
                guard start < end else { continue }
                let x0 = CTLineGetOffsetForStringIndex(line, start, nil), x1 = CTLineGetOffsetForStringIndex(line, end, nil)
                let left = floor((origin.x + min(x0, x1)) * scale), right = floor((origin.x + max(x0, x1)) * scale)
                let top = floor((size.height - origin.y - ascent) * scale), bottom = ceil((size.height - origin.y + descent + leading) * scale)
                let crop = CGRect(x: left, y: top, width: max(1, right - left), height: bottom - top).intersection(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
                guard !crop.isEmpty, let piece = image.cropping(to: crop) else { continue }
                fragments.append(
                    Fragment(token: index, offset: start - token.range.location, frame: CGRect(x: crop.minX / scale, y: crop.minY / scale, width: crop.width / scale, height: crop.height / scale), image: piece))
            }
        }
        return fragments
    }

    func apply(_ fragments: [Fragment], map: [Int: Int], animate: Bool) {
        let current = UUID()
        generation = current
        exiting.forEach { $0.removeFromSuperlayer() }
        exiting = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var next: [Painted] = []
        var remaining = painted
        let scale = window?.backingScaleFactor ?? 2
        let curve = CAMediaTimingFunction(controlPoints: 0.19, 1, 0.22, 1)
        for fragment in fragments {
            let found = remaining.firstIndex { map[fragment.token] == $0.token && fragment.offset == $0.offset }
            let piece = found.map { remaining.remove(at: $0).layer } ?? CALayer()
            let reused = found != nil
            let oldPosition = (piece.presentation()?.position ?? piece.position)
            let oldOpacity = piece.presentation()?.opacity ?? piece.opacity
            piece.removeAllAnimations()
            piece.contents = fragment.image
            piece.contentsScale = scale
            piece.frame = fragment.frame
            piece.opacity = 1
            if piece.superlayer == nil { layer?.addSublayer(piece) }
            if animate {
                let position = CABasicAnimation(keyPath: "position")
                position.fromValue = NSValue(point: reused ? oldPosition : CGPoint(x: piece.position.x, y: piece.position.y + 3))
                position.toValue = NSValue(point: piece.position)
                position.duration = duration
                position.timingFunction = curve
                piece.add(position, forKey: "position")
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = reused ? oldOpacity : 0
                fade.toValue = 1
                fade.duration = duration * 0.5
                piece.add(fade, forKey: "opacity")
            }
            next.append(Painted(token: fragment.token, offset: fragment.offset, layer: piece))
        }
        for old in remaining {
            guard animate else {
                old.layer.removeFromSuperlayer()
                continue
            }
            let position = old.layer.presentation()?.position ?? old.layer.position
            let opacity = old.layer.presentation()?.opacity ?? old.layer.opacity
            old.layer.removeAllAnimations()
            old.layer.position = position
            old.layer.opacity = 0
            let exit = CABasicAnimation(keyPath: "opacity")
            exit.fromValue = opacity
            exit.toValue = 0
            exit.duration = duration * 0.25
            old.layer.add(exit, forKey: "exit")
            exiting.append(old.layer)
        }
        painted = next
        CATransaction.setCompletionBlock { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.exiting.forEach { $0.removeFromSuperlayer() }
                self.exiting = []
            }
        }
        CATransaction.commit()
    }
}

private struct HelpiiMorphNativeText: NSViewRepresentable {
    var text: String
    var font: NSFont
    var color: NSColor
    var duration: Double
    var animated: Bool
    var animatesReflow: Bool
    var byWord: Bool

    func makeNSView(context: Context) -> HelpiiTextMorphView { HelpiiTextMorphView(frame: .zero) }

    func updateNSView(_ view: HelpiiTextMorphView, context: Context) {
        view.update(text: text, font: font, color: color, duration: duration, animated: animated, animatesReflow: animatesReflow, byWord: byWord)
    }

    static func dismantleNSView(_ view: HelpiiTextMorphView, coordinator: ()) { view.cancel() }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HelpiiTextMorphView, context: Context) -> CGSize? {
        nsView.update(text: text, font: font, color: color, duration: duration, animated: animated, animatesReflow: animatesReflow, byWord: byWord)
        return nsView.measure(width: proposal.width)
    }
}

public struct HelpiiMorphingText: View {
    public enum Granularity: Sendable { case characters, words }

    var text: String
    var font: NSFont
    var color: NSColor
    var duration: Double
    var animatesReflow: Bool
    var animationsEnabled: Bool
    var granularity: Granularity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    public init(
        text: String, font: NSFont, color: NSColor, duration: Double = 0.28, animatesReflow: Bool = true, animationsEnabled: Bool = true, granularity: Granularity = .characters
    ) {
        self.text = text
        self.font = font
        self.color = color
        self.duration = duration
        self.animatesReflow = animatesReflow
        self.animationsEnabled = animationsEnabled
        self.granularity = granularity
    }

    /// Long or right-to-left text is plain.
    public static func usesPlainText(count: Int, layoutDirection: LayoutDirection) -> Bool { count > 512 || layoutDirection == .rightToLeft }

    public var body: some View {
        Group {
            if Self.usesPlainText(count: text.count, layoutDirection: layoutDirection) {
                Text(verbatim: text).font(Font(font)).foregroundStyle(Color(nsColor: color))
            } else {
                HelpiiMorphNativeText(
                    text: text, font: font, color: color, duration: duration, animated: animationsEnabled && !reduceMotion, animatesReflow: animatesReflow,
                    byWord: granularity == .words)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .allowsHitTesting(false)
    }
}
