import CoreGraphics
import Foundation

public struct NotchRGBA: Hashable, Sendable {
    public var red, green, blue, alpha: Double

    public init(_ red: Double, _ green: Double, _ blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let clear = NotchRGBA(0, 0, 0, alpha: 0)

    public func withAlpha(_ alpha: Double) -> NotchRGBA {
        NotchRGBA(red, green, blue, alpha: alpha)
    }

    /// `Color(hex:)`: trims whitespace, drops `#`, sRGB over 255, opacity 1.
    public init?(hex: String, alpha: Double = 1) {
        let digits = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(
            Double((value >> 16) & 0xff) / 255,
            Double((value >> 8) & 0xff) / 255,
            Double(value & 0xff) / 255,
            alpha: alpha
        )
    }
}

public enum NotchGlowMotionStyle: Hashable, Sendable {
    case wave, orbit, pulse
}

public struct NotchGlowEdges: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let leading = NotchGlowEdges(rawValue: 1)
    public static let trailing = NotchGlowEdges(rawValue: 2)
}

/// Appearance per event.
public struct NotchGlowAppearance: Hashable, Sendable {
    public var primary, secondary, tertiary: NotchRGBA
    public var overallOpacity: Double
    public var style: NotchGlowMotionStyle
    public var motionCycleSeconds, motionAmplitude, pulseCycleSeconds, pulseCenter, pulseAmplitude: Double

    public var palette: [NotchRGBA] { [primary, secondary, tertiary] }

    /// Compares these to decide whether to reinstall motion.
    public func hasSameMotion(as other: NotchGlowAppearance) -> Bool {
        style == other.style && motionCycleSeconds == other.motionCycleSeconds
            && motionAmplitude == other.motionAmplitude && pulseCycleSeconds == other.pulseCycleSeconds
            && pulseCenter == other.pulseCenter && pulseAmplitude == other.pulseAmplitude
    }

    private init(
        _ colors: (NotchRGBA, NotchRGBA, NotchRGBA),
        opacity: Double = 1,
        _ style: NotchGlowMotionStyle,
        _ cycle: Double, _ amplitude: Double, _ pulseCycle: Double, _ center: Double, _ pulseAmplitude: Double
    ) {
        (primary, secondary, tertiary) = colors
        overallOpacity = opacity
        self.style = style
        motionCycleSeconds = cycle
        motionAmplitude = amplitude
        pulseCycleSeconds = pulseCycle
        pulseCenter = center
        self.pulseAmplitude = pulseAmplitude
    }

    private static let invisible = (NotchRGBA.clear, NotchRGBA.clear, NotchRGBA.clear)

    /// The same color at opacity 1, 0.85 and 0.95. Opacities, not channel multipliers (`Color.opacity` calls).
    static func overridePalette(_ color: NotchRGBA) -> (NotchRGBA, NotchRGBA, NotchRGBA) {
        (color, color.withAlpha(color.alpha * 0.85), color.withAlpha(color.alpha * 0.95))
    }

    /// The override `restingMark` always takes.
    static let restingAccent = NotchRGBA(hex: "#1ACB4B")!

    public static func appearance(for presentation: NotchPresentation, agentTintOverride: NotchRGBA? = nil) -> NotchGlowAppearance {
        guard case .liveEvent(let event) = presentation else {
            return NotchGlowAppearance(invisible, opacity: 0, .orbit, 12, 8, 6, 0.95, 0.15)
        }
        switch event {
        case .activityListening:
            return NotchGlowAppearance(
                (NotchRGBA(0.1, 0.92, 1), NotchRGBA(0.2, 0.5, 1), NotchRGBA(0.55, 1, 1)), .wave, 6, 8, 3, 0.92, 0.18)
        case .activityThinking, .activityCustomStatus, .agentMultiActivity:
            let colors = agentTintOverride.map(overridePalette)
                ?? (NotchRGBA(0.85, 0.15, 1), NotchRGBA(1, 0.2, 0.7), NotchRGBA(0.55, 0.35, 1))
            return NotchGlowAppearance(colors, .orbit, 11, 10, 5.5, 0.92, 0.18)
        case .activitySpeaking:
            return NotchGlowAppearance(
                (NotchRGBA(1, 0.5, 0.2), NotchRGBA(1, 0.25, 0.45), NotchRGBA(1, 0.75, 0.35)), .pulse, 6, 10, 3, 0.92, 0.14)
        case .dictation:
            return NotchGlowAppearance(
                (NotchRGBA(0.129, 0.773, 0.369), NotchRGBA(0.05, 0.6, 0.4), NotchRGBA(0.55, 0.95, 0.65)),
                .wave, 5, 8, 2.6, 0.92, 0.18)
        case .agentTask:
            let colors = agentTintOverride.map(overridePalette)
                ?? (NotchRGBA(0.2, 0.95, 0.55), NotchRGBA(0.3, 0.85, 1), NotchRGBA(0.65, 1, 0.4))
            return NotchGlowAppearance(colors, .orbit, 9, 10, 4.5, 0.93, 0.16)
        case .restingMark:
            return NotchGlowAppearance(overridePalette(restingAccent), .orbit, 11, 10, 5.5, 0.92, 0.18)
        case .handoffSent, .handoffQueued:
            return NotchGlowAppearance(
                (NotchRGBA(0.35, 0.95, 0.35), NotchRGBA(0.65, 1, 0.4), NotchRGBA(0.3, 0.9, 0.55)), .pulse, 5, 7, 2.5, 0.9, 0.18)
        case .sidecarLearningSuggestion, .spotifyVoiceTip:
            return NotchGlowAppearance(
                (NotchRGBA(0.25, 0.75, 1), NotchRGBA(0.25, 0.75, 1), NotchRGBA(0.7, 0.9, 1)), opacity: 0.85, .orbit, 12, 6, 6, 0.9, 0.12)
        case .skillPinned, .dockedIdle:
            return NotchGlowAppearance(invisible, opacity: 0, .orbit, 16, 0, 8, 1, 0)
        case .introHatchPeek:
            return NotchGlowAppearance(invisible, opacity: 0, .orbit, 10, 0, 5, 1, 0)
        case .introSkillPing:
            return NotchGlowAppearance(invisible, opacity: 0, .orbit, 12, 8, 6, 0.95, 0.15)
        default:
            return NotchGlowAppearance(invisible, opacity: 0, .pulse, 12, 0, 6, 0, 0)
        }
    }
}

/// Layer geometry and motion math. Layers themselves belong to the app shell.
public enum NotchGlowGeometry {
    public struct Blob: Hashable, Sendable {
        public var anchorX, anchorY, radiusScale, intensity: Double
    }

    public static let gradientLocations: [Double] = [0, 0.35, 0.65, 0.85, 1]
    public static let gradientStopAlphas: [Double] = [1, 0.95, 0.7, 0.3, 0]
    public static let gradientBlurRadius: Double = 16
    public static let maskLocations: [Double] = [0, 0.42, 0.55, 0.68, 0.8, 0.9, 0.97, 1]
    public static let maskAlphas: [Double] = [1, 1, 0.88, 0.65, 0.38, 0.18, 0.05, 0]
    public static let blobs = [
        Blob(anchorX: 0.05, anchorY: 1, radiusScale: 1.05, intensity: 1),
        Blob(anchorX: 0.22, anchorY: 0.95, radiusScale: 0.85, intensity: 1),
        Blob(anchorX: 0.42, anchorY: 0.92, radiusScale: 0.65, intensity: 0.9),
    ]

    /// Stop alphas for gradient `index`: color alpha × stop alpha × blob intensity.
    public static func stopAlphas(index: Int, colorAlpha: Double) -> [Double] {
        gradientStopAlphas.map { colorAlpha * $0 * blobs[index].intensity }
    }

    public struct GradientPoints: Equatable, Sendable {
        public var start, end: CGPoint
    }

    public static func gradientPoints(
        index: Int, isLeading: Bool, size: CGSize, contentsAreFlipped: Bool
    ) -> GradientPoints? {
        guard size.width > 0, size.height > 0 else { return nil }
        let blob = blobs[index]
        let reach = max(size.height, 40) * blob.radiusScale
        let x = isLeading ? blob.anchorX : 1 - blob.anchorX
        let y = contentsAreFlipped ? blob.anchorY : 1 - blob.anchorY
        return GradientPoints(
            start: CGPoint(x: x, y: y),
            end: CGPoint(x: x + reach / size.width, y: y + reach / size.height)
        )
    }

    public static func maskPoints(isLeading: Bool, size: CGSize, contentsAreFlipped: Bool) -> GradientPoints? {
        guard size.width > 0, size.height > 0 else { return nil }
        let reach = size.height * 1.6
        let x: CGFloat = isLeading ? 0 : 1
        let y: CGFloat = contentsAreFlipped ? 1 : 0
        return GradientPoints(
            start: CGPoint(x: x, y: y),
            end: CGPoint(x: x + reach / size.width, y: y + reach / size.height)
        )
    }

    public struct MotionCircle: Hashable, Sendable {
        public var key: String
        public var period, phase, xAmplitude, yAmplitude: Double

        public func offset(at time: Double) -> (dx: Double, dy: Double) {
            let angle = 2 * Double.pi * time / period + phase
            return (xAmplitude * cos(angle), yAmplitude * sin(angle))
        }
    }

    /// Empty when amplitude is 0 or the cycle is not positive.
    public static func motionCircles(for appearance: NotchGlowAppearance, gradientIndex: Int, isLeading: Bool) -> [MotionCircle] {
        let a = appearance.motionAmplitude
        let c = appearance.motionCycleSeconds
        guard a != 0, c > 0 else { return [] }
        let base = Double(gradientIndex) * Double.pi / 2
        let sign: Double = isLeading ? 1 : -1
        switch appearance.style {
        case .wave:
            return [MotionCircle(key: "motion.primary", period: c, phase: base - Double.pi / 2, xAmplitude: a * sign, yAmplitude: -a * 0.18)]
        case .orbit:
            return [
                MotionCircle(key: "motion.primary", period: c, phase: base, xAmplitude: a * sign, yAmplitude: a),
                MotionCircle(key: "motion.secondary", period: c / 0.27, phase: base * 1.3, xAmplitude: a * 0.35 * sign, yAmplitude: a * 0.35),
            ]
        case .pulse:
            return [MotionCircle(key: "motion.primary", period: c, phase: base, xAmplitude: a * 0.45 * sign, yAmplitude: a * 0.45)]
        }
    }

    public static let keyframeSampleCount = 65

    /// Keyframe `k` of 0…64: key time `k/64`, `t = k/64·period`, translation `(dx, dy·f)`, `f` 1 if flipped else −1.
    public static func motionKeyframes(_ circle: MotionCircle, contentsAreFlipped: Bool) -> [(keyTime: Double, dx: Double, dy: Double)] {
        let f: Double = contentsAreFlipped ? 1 : -1
        return (0...64).map { k in
            let keyTime = Double(k) / 64
            let offset = circle.offset(at: keyTime * circle.period)
            return (keyTime, offset.dx, offset.dy * f)
        }
    }

    /// `pulseLayer.opacity` rest value.
    public static func pulseRest(_ appearance: NotchGlowAppearance) -> Double {
        min(max(appearance.pulseCenter, 0), 1)
    }

    /// Key `pulse`; nil when `pulseAmplitude == 0`. Not additive.
    public static func pulseKeyframes(_ appearance: NotchGlowAppearance) -> [(keyTime: Double, opacity: Double)]? {
        guard appearance.pulseAmplitude != 0 else { return nil }
        let period = appearance.pulseCycleSeconds
        return (0...64).map { k in
            let keyTime = Double(k) / 64
            let t = keyTime * period
            let value = appearance.pulseCenter + appearance.pulseAmplitude * sin(2 * Double.pi * t / period)
            return (keyTime, min(max(value, 0), 1))
        }
    }

    /// `timeOffset = elapsed mod period`, from one process-wide epoch, so loops stay phase-locked across panels.
    public static func timeOffset(elapsed: Double, period: Double) -> Double {
        fmod(elapsed, period)
    }
}

/// Glow timing bridge and update decisions.
public enum NotchGlowTiming {
    /// Nil means `instant`; recognized curves pass through, anything else becomes `spring(.42,.82)`.
    public static func bridged(_ animation: NotchAnimationCurve?) -> NotchAnimationCurve? {
        guard let animation else { return nil }
        switch animation {
        case NotchAnimation.collapse, NotchAnimation.textInput, NotchAnimation.surface, NotchAnimation.emphasized(duration: 0.34):
            return animation
        default:
            return NotchAnimation.expand
        }
    }

    public static func effective(
        reduceMotion: Bool,
        presentationChanged: Bool,
        animation: NotchAnimationCurve?
    ) -> NotchAnimationCurve? {
        if reduceMotion { return nil }
        if presentationChanged { return NotchAnimation.expand }
        return bridged(animation)
    }
}

public struct NotchCornerGlowConfiguration: Hashable, Sendable {
    public var presentation: NotchPresentation
    public var appearance: NotchGlowAppearance
    public var edges: NotchGlowEdges
    public var reduceMotion: Bool

    public init(presentation: NotchPresentation, appearance: NotchGlowAppearance, edges: NotchGlowEdges, reduceMotion: Bool) {
        self.presentation = presentation
        self.appearance = appearance
        self.edges = edges
        self.reduceMotion = reduceMotion
    }
}

/// The state machine behind `NotchCornerGlowLayerView`; the shell's layer view performs the effects.
public struct NotchCornerGlowState: Equatable, Sendable {
    public enum Effect: Equatable, Sendable {
        case rebuildLayers
        /// After `duration + 0.05` s, clean up only if `fadeGeneration` is unchanged.
        case fadeOut(generation: Int, timing: NotchAnimationCurve?)
        case setPalette(animated: Bool, timing: NotchAnimationCurve?)
        case installMotion
        case installStaticState
        case fadeIn(opacity: Double, timing: NotchAnimationCurve?)
        case animateOpacity(Double, timing: NotchAnimationCurve?)
        case repairCheck
    }

    public private(set) var configuration: NotchCornerGlowConfiguration?
    public private(set) var isShowingGlow = false
    public private(set) var fadeGeneration = 0
    public private(set) var installedMotionAppearance: NotchGlowAppearance?

    public init() {}

    /// Call when a window or positive bounds are missing: install did not happen.
    public mutating func clearInstalledMotion() {
        installedMotionAppearance = nil
    }

    public mutating func update(_ new: NotchCornerGlowConfiguration, animation: NotchAnimationCurve?) -> [Effect] {
        let old = configuration
        configuration = new
        var effects: [Effect] = []
        if old?.edges != new.edges {
            effects.append(.rebuildLayers)
            installedMotionAppearance = nil
            isShowingGlow = false
        }
        let timing = NotchGlowTiming.effective(
            reduceMotion: new.reduceMotion,
            presentationChanged: old?.presentation != new.presentation,
            animation: animation
        )
        let appearance = new.appearance
        if appearance.overallOpacity <= 0 {
            if isShowingGlow {
                isShowingGlow = false
                fadeGeneration += 1
                effects.append(.fadeOut(generation: fadeGeneration, timing: timing))
            }
            return effects
        }
        if !isShowingGlow {
            fadeGeneration += 1
            isShowingGlow = true
            effects.append(.setPalette(animated: false, timing: nil))
            effects.append(installEffect(appearance, reduceMotion: new.reduceMotion))
            effects.append(.fadeIn(opacity: appearance.overallOpacity, timing: timing))
            return effects
        }
        let previous = old?.appearance
        if previous?.palette != appearance.palette {
            effects.append(.setPalette(animated: true, timing: timing))
        }
        if previous?.overallOpacity != appearance.overallOpacity {
            effects.append(.animateOpacity(appearance.overallOpacity, timing: timing))
        }
        if new.reduceMotion {
            effects.append(installEffect(appearance, reduceMotion: true))
        } else if installedMotionAppearance.map({ !$0.hasSameMotion(as: appearance) }) ?? true {
            effects.append(installEffect(appearance, reduceMotion: false))
        } else {
            effects.append(.repairCheck)
        }
        return effects
    }

    /// `firstLayerHasMotion` tests a corner's first gradient layer for `motion.primary`.
    public func needsMotionRepair(firstLayerHasMotion: Bool) -> Bool {
        guard isShowingGlow, let configuration, !configuration.reduceMotion else { return false }
        if installedMotionAppearance.map({ !$0.hasSameMotion(as: configuration.appearance) }) ?? true { return true }
        return !firstLayerHasMotion
    }

    private mutating func installEffect(_ appearance: NotchGlowAppearance, reduceMotion: Bool) -> Effect {
        if reduceMotion {
            installedMotionAppearance = nil
            return .installStaticState
        }
        installedMotionAppearance = appearance
        return .installMotion
    }
}
