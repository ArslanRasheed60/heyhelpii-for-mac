import CoreGraphics
import Foundation

/// Sustained-input and meter-decay rule of the mic check.
public struct MicLevelRule: Sendable, Equatable {
    public private(set) var netLoudSeconds = 0.0
    public private(set) var hasHeardSustainedLoudInput = false
    public private(set) var meterLevel = 0.0

    public init() {}

    public static func normalizedLevel(averagePowerDB: Double) -> Double {
        min(1, max(0, (averagePowerDB + 50) / 50))
    }

    /// Non-finite or non-positive falls back to 0.02; capped at 0.5.
    public static func sampleDuration(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return 0.02 }
        return min(raw, 0.5)
    }

    /// One sample on the main actor. Returns the meter value to publish.
    public mutating func ingest(level: Double, duration: Double) -> Double {
        meterLevel = max(level, meterLevel * 0.82)
        guard !hasHeardSustainedLoudInput else { return meterLevel }
        if level > 0.25 {
            netLoudSeconds += duration
            if netLoudSeconds >= 0.25 { hasHeardSustainedLoudInput = true }
        } else {
            netLoudSeconds = max(0, netLoudSeconds - duration * 0.5)
        }
        return meterLevel
    }

    public mutating func reset() { self = MicLevelRule() }
}

/// 16-bar meter geometry.
public enum MicMeterGeometry {
    public static let barCount = 16
    public static let barWidth: CGFloat = 9
    public static let gap: CGFloat = 6
    public static let height: CGFloat = 132
    public static let totalWidth: CGFloat = 234
    public static let cornerRadius: CGFloat = 4.5
    public static let idleBarHeight: CGFloat = 26
    public static let unlitAlpha: CGFloat = 0.14
    public static let redrawThreshold = 0.0005
    public static let transactionDuration = 0.12

    public static func effectiveLevel(_ level: Double) -> Double { max(0, (level - 0.14) / 0.86) }

    public struct Bar: Equatable, Sendable {
        public var isLit: Bool
        public var height: CGFloat
        public var center: CGPoint
    }

    public static func bar(index i: Int, effective: Double) -> Bar {
        let d = abs(Double(i) - 7.5) / 7.5
        let lit = d * 0.85 < effective
        let h = lit ? 30 + effective * (24 + (1 - d) * 56) : Double(idleBarHeight)
        return Bar(isLit: lit, height: h, center: CGPoint(x: CGFloat(i) * 15 + 4.5, y: 66))
    }

    /// Lit colour RGB by `overlayCursorColorChoice`: 0 red, 1 blue, 2 yellow, else green. The added colours 4…9
    /// (purple, pink, orange, teal, indigo, graphite) light in their own colour.
    public static func litColor(choice: Int) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        switch choice {
        case 0: return (1, 0.298, 0.298)
        case 1: return (0.2, 0.502, 1)
        case 2: return (0.831, 0.627, 0.090)
        case 4: return (0.557, 0.361, 0.969)
        case 5: return (1, 0.361, 0.659)
        case 6: return (1, 0.541, 0.169)
        case 7: return (0.078, 0.722, 0.769)
        case 8: return (0.345, 0.337, 0.839)
        case 9: return (0.431, 0.431, 0.451)
        default: return (0.149, 0.761, 0.506)
        }
    }
}

/// Snapshot of what the draw stage loop polls.
public struct DrawStageSnapshot: Sendable, Equatable {
    public var streamingNarration = false
    public var liveDrawingVisible = false
    public var voiceIdle = true
    public var narrationAudioEndsAt: Date?
    public var latestLineReleasedAt: Date?
    public init() {}
}

/// Draw stage loop as a pure stepper. Tick every 0.1 s, up to 240 s.
public struct DrawStageLoop: Sendable, Equatable {
    public static let tick = 0.1
    public static let limit = 240.0
    public static let panelFade = 0.45
    public static let stageManagerFade = 0.2
    public static let stageManagerWait = 0.7

    public enum Action: Equatable, Sendable {
        case keepGoing
        case fadePanel(duration: Double)
        case finish(presented: Bool)
    }

    public let startedAt: Date
    public var steppedAside = false
    public var activatedUsersApp = false
    public private(set) var sawActivity = false
    public private(set) var idleSince: Date?

    public init(startedAt: Date) { self.startedAt = startedAt }

    public mutating func tick(now: Date, snapshot s: DrawStageSnapshot) -> Action {
        let elapsed = now.timeIntervalSince(startedAt)
        if elapsed >= Self.limit { return .finish(presented: false) }
        var action = Action.keepGoing
        if !steppedAside && (s.streamingNarration || s.liveDrawingVisible) {
            steppedAside = true
            action = .fadePanel(duration: Self.panelFade)
        }
        if steppedAside, s.liveDrawingVisible, let end = s.narrationAudioEndsAt, let line = s.latestLineReleasedAt,
           line > startedAt {
            let deadline = max(end.addingTimeInterval(-0.7), line.addingTimeInterval(2.5))
            if now > deadline { return .finish(presented: true) }
        }
        if !s.voiceIdle || s.streamingNarration {
            idleSince = nil
            sawActivity = true
        } else if sawActivity || elapsed >= 2.5 {
            let since = idleSince ?? now
            idleSince = since
            if now.timeIntervalSince(since) >= (steppedAside ? 0.15 : 1.4) { return .finish(presented: false) }
        }
        return action
    }

    /// Returns the wait before the screenshot when the handoff applies, and marks the loop.
    public mutating func stageManagerHandoff(
        stageManagerEnabled: Bool, appActive: Bool, knowsLiveUserApp: Bool
    ) -> Double? {
        guard !steppedAside, stageManagerEnabled, appActive, knowsLiveUserApp else { return nil }
        steppedAside = true
        activatedUsersApp = true
        return Self.stageManagerWait
    }
}

/// Keycap pulse on the text step: t = 0 on, 0.14 off, 0.30 on, 0.44 off, every 2.6 s, each `easeOut(0.08)`.
public enum TextKeycapPulse {
    public static let period = 2.6
    public static let ease = 0.08
    public static let schedule: [(time: Double, pressed: Bool)] = [(0, true), (0.14, false), (0.30, true), (0.44, false)]
}

/// Modifier keys used by the keycaps.
public enum TutorialModifierKey: Int, CaseIterable, Sendable, Hashable {
    case control, option, command, shift, fn

    /// CGEvent flag mask.
    public var flag: UInt64 {
        switch self {
        case .control: return 0x40000
        case .option: return 0x80000
        case .command: return 0x100000
        case .shift: return 0x20000
        case .fn: return 0x800000
        }
    }

    public var symbol: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .command: return "⌘"
        case .shift: return "⇧"
        case .fn: return "fn"
        }
    }

    public var name: String {
        switch self {
        case .control: return "control"
        case .option: return "option"
        case .command: return "command"
        case .shift: return "shift"
        case .fn: return "fn"
        }
    }

    /// Order, filtered to the shortcut.
    public static func keycapOrder(for keys: Set<TutorialModifierKey>) -> [TutorialModifierKey] {
        [.fn, .control, .option, .command, .shift].filter(keys.contains)
    }
}

public struct TutorialModifierKeyState: Equatable, Sendable {
    public var flags: UInt64
    public init(flags: UInt64 = 0) { self.flags = flags }
    public func isPressed(_ key: TutorialModifierKey) -> Bool { flags & key.flag != 0 }
}

public enum TourWindowVisibility {
    public struct Other: Sendable {
        public var frame: CGRect
        public var alpha: Double
        public var layer: Int
        public init(frame: CGRect, alpha: Double, layer: Int) {
            self.frame = frame
            self.alpha = alpha
            self.layer = layer
        }
    }

    public static func isVisible(panelFrame: CGRect, windowsAbove: [Other]?) -> Bool {
        guard let windowsAbove else { return true }
        let area = panelFrame.width * panelFrame.height
        guard area > 0 else { return true }
        let covered = windowsAbove.filter { $0.layer == 0 && $0.alpha >= 0.05 }.reduce(CGFloat(0)) { sum, window in
            let cut = window.frame.intersection(panelFrame)
            return cut.isNull ? sum : sum + cut.width * cut.height
        }
        return covered / area <= 0.15
    }
}

/// Sizes of the tour window: a step list down the left and the page beside it.
public enum TourWindowMetrics {
    /// The whole window, step list included. The interview step is wider to make room for its stage.
    public static func width(step: OnboardingTutorialStep) -> CGFloat { step == .helpiiInterview ? 800 : 650 }
    /// The area a step's page is drawn in, above the footer row.
    public static func pageHeight(step: OnboardingTutorialStep) -> CGFloat { step == .helpiiInterview ? 440 : 416 }
    /// The gap between the page and the footer row.
    public static let footerTop: CGFloat = 22
    /// The space around the page on every side.
    public static let outerPadding: CGFloat = 24
    /// The footer row with Back and Continue. Every step keeps it, so the window does not jump between steps.
    public static let footerHeight: CGFloat = 34

    /// The window's height on a step: 520, and 544 on the interview step.
    public static func totalHeight(step: OnboardingTutorialStep) -> CGFloat {
        outerPadding + pageHeight(step: step) + footerTop + footerHeight + outerPadding
    }

    /// True when the window sits more than half a point off the centre of the screen's visible area.
    public static func needsRecenter(frame: CGRect, visibleFrame: CGRect) -> Bool {
        abs(frame.midX - visibleFrame.midX) > 0.5 || abs(frame.midY - visibleFrame.midY) > 0.5
    }
}
