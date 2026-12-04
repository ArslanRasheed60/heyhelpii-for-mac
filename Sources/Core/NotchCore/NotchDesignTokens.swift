import Foundation

/// `DS` design token values.
public enum DS {
    public enum Spacing {
        public static let scale: [Double] = [4, 8, 12, 16, 20, 24, 32]
    }
    public enum CornerRadius {
        public static let scale: [Double] = [6, 8, 10, 12, .infinity]
    }
    public enum Duration {
        public static let scale: [Double] = [0.15, 0.25, 0.4]
    }
    public static let stateLayerOpacities: [Double] = [0.08, 0.12, 0.12, 0.16]

    private static func hex(_ value: String, _ alpha: Double = 1) -> NotchRGBA { NotchRGBA(hex: value, alpha: alpha)! }

    public static let background = hex("#191A1F")
    public static let surface1 = hex("#1F2025")
    public static let surface2 = hex("#26272D")
    public static let surface3 = hex("#2E2F36")
    public static let unknown1A1A1A = hex("#1A1A1A")
    public static let surface4 = hex("#36373F")
    public static let borderSubtle = NotchRGBA(1, 1, 1, alpha: 0.08)
    public static let borderStrong = NotchRGBA(1, 1, 1, alpha: 0.14)
    public static let textPrimary = hex("#ECECEF")
    public static let textSecondary = hex("#9093A0")
    public static let textTertiary = hex("#5C5E6A")
    public static let textOnAccent = NotchRGBA(1, 1, 1)
    public static let blue = ["#eff6ff", "#dbeafe", "#bfdbfe", "#93c5fd", "#60a5fa", "#3b82f6", "#2563eb", "#1d4ed8", "#1e40af", "#1e3a8a", "#172554"].map { hex($0) }
    public static let accent = hex("#2563eb")
    public static let accentHover = hex("#1d4ed8")
    public static let accentText = hex("#60a5fa")
    public static let accentSubtle = hex("#3b82f6", 0.1)
    public static let destructive = hex("#E5484D")
    public static let destructiveHover = hex("#F2555A")
    public static let destructiveText = hex("#FF6369")
    public static let success = hex("#059669")
    public static let warning = hex("#FFB224")
    public static let warningAlt = hex("#F1A10D")
    public static let info = hex("#70B8FF")
    public static let infoAlt = hex("#9DC2FF")
    public static let purple = hex("#8F46EB")
    public static let pink = hex("#E84D9E")
    public static let orange = hex("#FF8C33")
    public static let unknown22232A = hex("#22232A")
    public static let unknownECECEF12 = hex("#ECECEF", 0.12)
    public static let unknownECECEF38 = hex("#ECECEF", 0.38)
}

/// `HelpiiSettingsHoverModifier` values when active.
public enum HelpiiSettingsHoverRole: Hashable, Sendable, CaseIterable {
    case surface, selector, primary, destructive, icon

    public struct Style: Hashable, Sendable {
        public var fill, stroke, shadow: NotchRGBA
        public var shadowRadius, shadowY, scale: Double
    }

    public var activeStyle: Style {
        let black18 = NotchRGBA(0, 0, 0, alpha: 0.18)
        switch self {
        case .surface:
            return Style(fill: NotchRGBA(1, 1, 1, alpha: 0.045), stroke: NotchRGBA(1, 1, 1, alpha: 0.12), shadow: black18, shadowRadius: 6, shadowY: 2, scale: 1.004)
        case .selector:
            return Style(fill: DS.blue[5].withAlpha(0.10 * 0.75), stroke: DS.accent.withAlpha(0.28), shadow: black18, shadowRadius: 6, shadowY: 2, scale: 1.004)
        case .primary:
            return Style(fill: NotchRGBA(1, 1, 1, alpha: 0.075), stroke: NotchRGBA(1, 1, 1, alpha: 0.24), shadow: DS.accent.withAlpha(0.22), shadowRadius: 8, shadowY: 2, scale: 1.004)
        case .destructive:
            return Style(fill: DS.destructive.withAlpha(0.08), stroke: DS.destructive.withAlpha(0.38), shadow: DS.destructive.withAlpha(0.12), shadowRadius: 6, shadowY: 2, scale: 1.004)
        case .icon:
            return Style(fill: NotchRGBA(1, 1, 1, alpha: 0.06), stroke: NotchRGBA(1, 1, 1, alpha: 0.14), shadow: black18, shadowRadius: 5, shadowY: 1, scale: 1.025)
        }
    }

    public static let activeStrokeWidth = 0.8
    /// Reduce Motion suppresses the scale and shortens the animation.
    public static func animation(reduceMotion: Bool) -> NotchAnimationCurve { .easeOut(duration: reduceMotion ? 0.01 : 0.15) }
}

public enum HelpiiGelAppearance: Int, Hashable, Sendable, CaseIterable {
    case primaryBlue, secondaryWhite, secondaryOutline
}

public struct NotchGradientStop: Hashable, Sendable {
    public var location: Double
    public var color: NotchRGBA

    init(_ location: Double, _ hex: String) {
        self.location = location
        color = NotchRGBA(hex: hex)!
    }

    init(_ location: Double, white: Double, opacity: Double) {
        self.location = location
        color = NotchRGBA(white, white, white, alpha: opacity)
    }
}

/// `HelpiiGelSurface` and `NotchGelActionButtonStyle`.
public enum HelpiiGelSurface {
    public static func fillStops(_ appearance: HelpiiGelAppearance, isEnabled: Bool, isHovered: Bool) -> [NotchGradientStop] {
        switch (appearance, isEnabled) {
        case (.primaryBlue, true):
            return [.init(0, "#EDF4FF"), .init(0.18, "#D6E7FF"), .init(0.5, "#A2C7FF"), .init(0.8, "#99CBF8"), .init(1, "#A2D2F7")]
        case (.primaryBlue, false):
            return [.init(0, "#B8C8DC"), .init(0.5, "#9FB5D0"), .init(1, "#8FAAC4")]
        case (.secondaryWhite, true):
            return [.init(0, "#FBFBFB"), .init(0.42, "#EDEDED"), .init(1, "#E4E4E4")]
        case (.secondaryWhite, false):
            return [.init(0, "#D4D7DC"), .init(0.42, "#C5CAD1"), .init(1, "#BBC2CA")]
        case (.secondaryOutline, _):
            let opacity = !isEnabled ? 0.04 : isHovered ? 0.16 : 0.08
            return [0, 0.18, 0.5, 0.8, 1].map { NotchGradientStop($0, white: 1, opacity: opacity) }
        }
    }

    /// Top and bottom stroke colors. Contract gives primary and white only; outline is not listed.
    public static func strokeColors(_ appearance: HelpiiGelAppearance, isEnabled: Bool, isHovered: Bool) -> (top: NotchRGBA, bottom: NotchRGBA)? {
        switch appearance {
        case .primaryBlue:
            let opacity = !isEnabled ? 0.12 : isHovered ? 0.38 : 0.24
            return (NotchRGBA(1, 1, 1, alpha: opacity), NotchRGBA(hex: isEnabled ? "#221898" : "#7087A3")!)
        case .secondaryWhite:
            let opacity = !isEnabled ? 0.06 : isHovered ? 0.22 : 0.12
            return (NotchRGBA(1, 1, 1, alpha: opacity), NotchRGBA(hex: isEnabled ? "#626262" : "#8C949F")!)
        case .secondaryOutline:
            return nil
        }
    }

    /// Sheen `A`: 0.95 hovered, 0.85 not hovered, 0.12 disabled.
    public static func sheenTopOpacity(isEnabled: Bool, isHovered: Bool) -> Double {
        !isEnabled ? 0.12 : isHovered ? 0.95 : 0.85
    }
    public static let sheenBottomOpacity = 0.02
    public static let sheenHeight = 7.0
    public static let sheenHorizontalPadding = 12.0
    public static let sheenTopPadding = 3.0
    public static func overallOpacity(isEnabled: Bool) -> Double { isEnabled ? 1 : 0.8 }

    public static func actionForeground(isEnabled: Bool) -> NotchRGBA {
        isEnabled ? NotchRGBA(0, 0, 0, alpha: 0.85) : NotchRGBA(hex: "#34455A")!
    }
    public static func engravedHighlightOpacity(isEnabled: Bool) -> Double { isEnabled ? 0.65 : 0.18 }
    public static func actionPressScale(isPressed: Bool, isEnabled: Bool) -> Double { isPressed && isEnabled ? 0.97 : 1 }
}

public enum NotchChromePress {
    public static func scale(isPressed: Bool) -> Double { isPressed ? 0.96 : 1 }
    public static func opacity(isPressed: Bool) -> Double { isPressed ? 0.85 : 1 }
    public static let animation = NotchAnimationCurve.easeOut(duration: 0.12)
}
