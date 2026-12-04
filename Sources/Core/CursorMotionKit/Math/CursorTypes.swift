import CoreGraphics
import Foundation

/// Who moves the companion.
public enum BuddyNavigationMode: Int, Sendable, Hashable {
    case followingCursor = 0
    case navigatingToTarget = 1
    case pointingAtTarget = 2
}

public enum CompanionVoiceState: Int, Sendable, Hashable {
    case idle = 0
    case listening = 1
    case processing = 2
    case responding = 3
}

/// How the current recording began. visual "Types and fields"
public enum RecordingStartSource: Int, Sendable, Hashable {
    case hotkey = 0
    case detachedClick = 1
    case inlineAgentFollowUp = 2
}

/// The three full-screen stages stacked in one overlay.
public enum OverlayCursorStageRole: Int, Sendable, Hashable, CaseIterable {
    case bubble = 0
    case navigation = 1
    case body = 2

    public var canvasSize: CGSize {
        switch self {
        case .bubble: CGSize(width: 820, height: 580)
        case .navigation: CGSize(width: 640, height: 120)
        case .body: CGSize(width: 360, height: 260)
        }
    }

    public var localAnchor: CGPoint {
        switch self {
        case .bubble: CGPoint(x: 420, y: 300)
        case .navigation: CGPoint(x: 40, y: 40)
        case .body: CGPoint(x: 180, y: 110)
        }
    }
}

public enum OverlayCursorColorChoice: Int, Sendable, Hashable, CaseIterable {
    case red = 0
    case blue = 1
    case yellow = 2
    case green = 3
    case purple = 4
    case pink = 5
    case orange = 6
    case teal = 7
    case indigo = 8
    case graphite = 9

    public static let userDefaultsKey = "overlayCursorColorHex"
    public static let fallback = OverlayCursorColorChoice.blue

    public var hex: String {
        switch self {
        case .red: "#FF4C4C"
        case .blue: "#3380FF"
        case .yellow: "#D4A017"
        case .green: "#26C281"
        case .purple: "#8E5CF7"
        case .pink: "#FF5CA8"
        case .orange: "#FF8A2B"
        case .teal: "#14B8C4"
        case .indigo: "#5856D6"
        case .graphite: "#6E6E73"
        }
    }

    public var sRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .red: (1.0, 0.2980, 0.2980)
        case .blue: (0.2, 0.5020, 1.0)
        case .yellow: (0.8314, 0.6275, 0.0902)
        case .green: (0.1490, 0.7608, 0.5059)
        case .purple: (0.5569, 0.3608, 0.9686)
        case .pink: (1.0, 0.3608, 0.6588)
        case .orange: (1.0, 0.5412, 0.1686)
        case .teal: (0.0784, 0.7216, 0.7686)
        case .indigo: (0.3451, 0.3373, 0.8392)
        case .graphite: (0.4314, 0.4314, 0.4510)
        }
    }

    /// A missing or unknown hex falls back to blue.
    public static func matching(hex: String?) -> OverlayCursorColorChoice {
        allCases.first { $0.hex == hex } ?? fallback
    }
}

/// The body position and velocity of a spring at one instant, in points and points per second.
public struct CursorSpringState: Sendable, Hashable {
    public var position: CGPoint
    public var velocity: CGVector

    public init(position: CGPoint, velocity: CGVector = .zero) {
        self.position = position
        self.velocity = velocity
    }
}

public enum CursorAnimationCurve: Sendable, Hashable {
    case linear
    case easeIn
    case easeOut
    case easeInEaseOut
    case spring(CursorSpring)
}

/// A timed value change for a visual layer: what to animate towards and how.
public struct CursorValueAnimation: Sendable, Hashable {
    public var target: Double
    /// Where to start when the flow resets the value first, `nil` to start from the current value.
    public var from: Double?
    /// Ignored for a spring, which runs to rest.
    public var duration: TimeInterval
    public var curve: CursorAnimationCurve

    public init(target: Double, from: Double? = nil, duration: TimeInterval, curve: CursorAnimationCurve) {
        self.target = target
        self.from = from
        self.duration = duration
        self.curve = curve
    }
}
