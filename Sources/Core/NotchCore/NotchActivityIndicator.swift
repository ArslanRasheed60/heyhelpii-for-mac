import CoreGraphics
import Foundation

/// `NotchActivityIndicatorLayerView` kinds and formulas. Layers belong to the app shell.
public enum NotchIndicatorKind: Hashable, Sendable {
    case dictationDashes(isRecording: Bool) // kinds 0, 1
    case listeningBars
    case thinkingDots
    case agentDots
    case speakingBars
    case dockedCursor

    public var intrinsicSize: CGSize {
        switch self {
        case .listeningBars, .speakingBars, .dockedCursor: CGSize(width: 14, height: 14)
        case .thinkingDots: CGSize(width: 18, height: 14)
        case .agentDots: CGSize(width: 23, height: 18)
        case .dictationDashes: CGSize(width: 27.5, height: 14)
        }
    }
}

public enum NotchIndicatorLifecycle: Equatable, Sendable {
    case rebuild
    case dictationModeTransition
    case nothing
    case tintUpdate
}

public struct NotchDotSpec: Hashable, Sendable {
    public var diameter, spacing, rowHeight, omega, phi, scaleBase, scaleRange, opacityBase, opacityRange: Double

    public static let thinking = NotchDotSpec(
        diameter: 4, spacing: 3, rowHeight: 14, omega: 2.8, phi: 0.85, scaleBase: 0.55, scaleRange: 0.45, opacityBase: 0.4, opacityRange: 0.6)
    public static let agent = NotchDotSpec(
        diameter: 5, spacing: 4, rowHeight: 18, omega: 3.4, phi: 1.05, scaleBase: 0.6, scaleRange: 0.6, opacityBase: 0.3, opacityRange: 0.7)

    public var period: Double { 2 * Double.pi / omega }
    public func position(index i: Int) -> CGPoint {
        CGPoint(x: Double(i) * (diameter + spacing) + diameter / 2, y: rowHeight / 2)
    }
    public func wave(t: Double, index i: Int) -> Double { (sin(omega * t + phi * Double(i)) + 1) / 2 }
    public func opacity(t: Double, index i: Int) -> Double { opacityBase + opacityRange * wave(t: t, index: i) }
    public func haloOpacity(t: Double, index i: Int) -> Double { 0.55 * opacity(t: t, index: i) }
    public func scale(t: Double, index i: Int) -> Double { scaleBase + scaleRange * wave(t: t, index: i) }
}

public enum NotchIndicatorMath {
    /// And the rebuild table of the lifecycle.
    public static func lifecycle(
        previous: NotchIndicatorKind?, previousTint: NotchRGBA?, new: NotchIndicatorKind, newTint: NotchRGBA
    ) -> NotchIndicatorLifecycle {
        guard let previous else { return .rebuild }
        if case .dictationDashes(let a) = previous, case .dictationDashes(let b) = new, a != b {
            return .dictationModeTransition
        }
        guard previous == new else { return .rebuild }
        return previousTint == newTint ? .nothing : .tintUpdate
    }

    /// 49 samples, `f(k/48·period)`, key times `k/48`, phase-locked to the wall clock.
    public static func keyframes(period: Double, _ f: (Double) -> Double) -> [(keyTime: Double, value: Double)] {
        (0...48).map { k in
            let keyTime = Double(k) / 48
            return (keyTime, f(keyTime * period))
        }
    }

    public static func timeOffset(now: Date, period: Double) -> Double {
        fmod(now.timeIntervalSinceReferenceDate, period)
    }

    // Listening, kind 2.
    public static let listeningPeriod = 2 * Double.pi / 3.6
    public static func barPosition(index i: Int) -> CGPoint { CGPoint(x: Double(i) * 4 + 1, y: 7) }
    public static func clampedMicLevel(_ level: Double?) -> Double { min(max(level ?? 0, 0.15), 1) }
    public static func listeningWave(t: Double, index i: Int) -> Double { 0.5 * sin(3.6 * t + 0.85 * Double(i)) + 0.5 }
    public static func listeningHeight(t: Double, index i: Int, level: Double) -> Double {
        12 * level * listeningWave(t: t, index: i) + 3
    }
    public static func listeningOpacity(t: Double, index i: Int) -> Double { 0.3 * listeningWave(t: t, index: i) + 0.7 }
    public static func shouldApplyMicLevel(_ level: Double, applied: Double) -> Bool { abs(level - applied) > 0.0005 }

    // Speaking, kind 5.
    public static let speakingPeriod = 2 * Double.pi / 4.2
    public static func speakingHeight(t: Double, index i: Int) -> Double { 11 * (0.5 * sin(4.2 * t + 1.7 * Double(i)) + 0.5) + 3 }

    // Docked, kind 6.
    public static let dockedRotationRadians = -0.6108652
    public static let dockedPeriod = 2 * Double.pi / 2.4
    public static func dockedGlowRadius(t: Double) -> Double { 1.5 * (sin(2.4 * t) + 1) + 3 }

    // Dictation dashes, kinds 0 and 1.
    public static func dashY(scale: Double) -> Double { (5.75 * scale).rounded() / scale }
    public static func dashPosition(index i: Int, scale: Double) -> CGPoint {
        CGPoint(x: Double(i) * 7.5, y: dashY(scale: scale) + 1.25)
    }
    public static let typingPeriod = 1.6
    public static let recordingInnerOpacity = 0.9

    /// Dash `i ≥ 1`; dash 0 stays static. Values for `typing.opacity`.
    public static func typingKeyframes(index i: Int) -> (values: [Double], keyTimes: [Double])? {
        guard i >= 1 else { return nil }
        let start = Double(i) / 4 * typingPeriod
        return ([1, 0, 0, 1, 1], [0, 0.1, start / typingPeriod, (start + 0.16) / typingPeriod, 1])
    }
    public static func typingScale(_ v: Double) -> Double { 0.6 * v + 0.4 }
    public static func shimmerWave(t: Double, index i: Int) -> Double { 0.5 * sin(3.6 * t - Double(i) * Double.pi / 2) + 0.5 }
    public static func shimmerOpacity(t: Double, index i: Int) -> Double { 0.75 * shimmerWave(t: t, index: i) + 0.25 }
    public static func shimmerScaleY(t: Double, index i: Int) -> Double { 0.45 * shimmerWave(t: t, index: i) + 0.85 }
    public static let modeSettleDuration = 0.25
}

/// At most one mic apply per 1/30 s, with a single trailing apply.
public struct NotchMicLevelThrottle: Equatable, Sendable {
    public enum Decision: Equatable, Sendable {
        case applyNow
        case scheduleTrailing(at: Date)
    }

    public static let interval: TimeInterval = 1.0 / 30
    public private(set) var lastApply: Date?

    public init() {}

    public mutating func levelChanged(now: Date) -> Decision {
        if let lastApply {
            let elapsed = now.timeIntervalSince(lastApply)
            if elapsed < Self.interval {
                return .scheduleTrailing(at: now.addingTimeInterval(Self.interval - elapsed))
            }
        }
        lastApply = now
        return .applyNow
    }

    public mutating func trailingApplied(now: Date) {
        lastApply = now
    }
}

public enum NotchActivityStrip {
    public struct Trailing: Hashable, Sendable {
        public var kind: NotchIndicatorKind
        public var tint: NotchRGBA
        public var usesAudioModel: Bool
    }

    public static let dictationTint = NotchRGBA(0.129, 0.773, 0.369)
    public static let listeningTint = NotchRGBA(0.4, 0.95, 1)
    public static let thinkingTint = NotchRGBA(1, 0.5, 0.9)
    public static let speakingTint = NotchRGBA(1, 0.65, 0.35)
    /// `_overlayCursorColorChoice` 0…3, then the added colours 4…9 (purple, pink, orange, teal, indigo, graphite).
    public static let cursorColorChoices = [
        NotchRGBA(1, 0.298, 0.298), NotchRGBA(0.2, 0.502, 1), NotchRGBA(0.831, 0.627, 0.09), NotchRGBA(0.149, 0.761, 0.506),
        NotchRGBA(0.557, 0.361, 0.969), NotchRGBA(1, 0.361, 0.659), NotchRGBA(1, 0.541, 0.169),
        NotchRGBA(0.078, 0.722, 0.769), NotchRGBA(0.345, 0.337, 0.839), NotchRGBA(0.431, 0.431, 0.451),
    ]

    /// Custom status shows dots; the label is the only tool signal on the default path.
    public static func trailing(
        for phase: NotchActivityPhase, leadingTaskColor: NotchRGBA? = nil, cursorColorChoice: Int = 0
    ) -> Trailing {
        switch phase {
        case .dictation(_, let isRecording):
            Trailing(kind: .dictationDashes(isRecording: isRecording), tint: dictationTint, usesAudioModel: false)
        case .listening:
            Trailing(kind: .listeningBars, tint: listeningTint, usesAudioModel: true)
        case .thinking, .custom, .agentMulti:
            Trailing(kind: .thinkingDots, tint: leadingTaskColor ?? thinkingTint, usesAudioModel: false)
        case .speaking:
            Trailing(kind: .speakingBars, tint: speakingTint, usesAudioModel: false)
        case .docked:
            Trailing(
                kind: .dockedCursor,
                tint: cursorColorChoices[min(max(cursorColorChoice, 0), cursorColorChoices.count - 1)],
                usesAudioModel: false
            )
        }
    }

    public struct Layout: Hashable, Sendable {
        public var spacing, horizontalPadding: CGFloat
        public var hasSpacer, fillsWidth: Bool
    }

    /// `compactGap` is nil for live events and 12 from `NotchVoicePill`.
    public static func layout(compactGap: CGFloat?) -> Layout {
        Layout(
            spacing: compactGap ?? 8,
            horizontalPadding: compactGap == nil ? 14 : 12,
            hasSpacer: compactGap == nil,
            fillsWidth: compactGap == nil
        )
    }

    public static let voicePillCompactGap: CGFloat = 12
    public static let labelFontSize: CGFloat = 11
    public static let labelMaxWidthWithBadge: CGFloat = 200
    public static let faceBadgeSize: CGFloat = 26

    /// With the task predicate result supplied by the caller.
    public static func hasBadge(phase: NotchActivityPhase, runningCount: Int, runningTaskPredicateMatches: Bool = false) -> Bool {
        if case .custom = phase, runningCount >= 1 { return true }
        return runningTaskPredicateMatches
    }

    public static func leadingSpacing(hasBadge: Bool, phase: NotchActivityPhase) -> CGFloat {
        if case .agentMulti = phase { return 10 }
        return hasBadge ? 10 : 6
    }

    public static func multiAgentLabel(titles: [String], cursor: Int) -> String {
        guard !titles.isEmpty else { return NotchActivityLabels.agentFallbackTitle }
        return NotchActivityLabels.normalizedTitle(titles[cursor % titles.count])
    }
}

/// `NotchRestingMarkSurface` copy and symbols.
public enum NotchRestingMark {
    public enum AlertPhase: Int, Hashable, Sendable, CaseIterable {
        case idle, working, needsYou, finished, failed

        public var attentionSymbol: String? {
            switch self {
            case .needsYou: "hand.raised.fill"
            case .failed: "exclamationmark.triangle.fill"
            default: nil
            }
        }
    }

    public static func label(workingCount: Int) -> String {
        workingCount < 2 ? "Working" : "\(workingCount) working"
    }

    public static func accessibilityLabel(workingCount: Int) -> String {
        workingCount > 0 ? "HeyHelpii, \(workingCount) working" : "HeyHelpii"
    }

    public static let markSize = CGSize(width: 27, height: 24)
    public static let markAnimation = NotchAnimationCurve.spring(response: 0.32, dampingFraction: 0.7)
}
