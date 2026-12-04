import SwiftUI

public enum HelpiiSettingsHoverRole: Hashable, Sendable, CaseIterable {
    case surface
    case selector
    case primary
    case destructive
    case icon
}

/// What the hover treatment paints, as numbers. `isActive` means hovered and enabled.
public struct HelpiiSettingsHoverStyle: Hashable, Sendable {
    public let fill: HelpiiColorValue
    public let stroke: HelpiiColorValue
    public let strokeWidth: CGFloat
    public let shadowColor: HelpiiColorValue
    public let shadowRadius: CGFloat
    public let shadowY: CGFloat
    public let scale: CGFloat

    public init(role: HelpiiSettingsHoverRole, isActive: Bool, reduceMotion: Bool) {
        strokeWidth = isActive ? 0.8 : 0
        scale = isActive && !reduceMotion ? (role == .icon ? 1.025 : 1.004) : 1
        guard isActive else {
            fill = .clear
            stroke = .clear
            shadowColor = .clear
            shadowRadius = 0
            shadowY = 0
            return
        }
        switch role {
        case .surface:
            fill = HelpiiColorValue.white.opacity(0.045)
            stroke = HelpiiColorValue.white.opacity(0.12)
            shadowColor = HelpiiColorValue.black.opacity(0.18)
            shadowRadius = 6
            shadowY = 2
        case .selector:
            fill = DS.Values.accentSubtle.opacity(0.75)
            stroke = DS.Values.accent.opacity(0.28)
            shadowColor = HelpiiColorValue.black.opacity(0.18)
            shadowRadius = 6
            shadowY = 2
        case .primary:
            fill = HelpiiColorValue.white.opacity(0.075)
            stroke = HelpiiColorValue.white.opacity(0.24)
            shadowColor = DS.Values.accent.opacity(0.22)
            shadowRadius = 8
            shadowY = 2
        case .destructive:
            fill = DS.Values.destructive.opacity(0.08)
            stroke = DS.Values.destructive.opacity(0.38)
            shadowColor = DS.Values.destructive.opacity(0.12)
            shadowRadius = 6
            shadowY = 2
        case .icon:
            fill = HelpiiColorValue.white.opacity(0.06)
            stroke = HelpiiColorValue.white.opacity(0.14)
            shadowColor = HelpiiColorValue.black.opacity(0.18)
            shadowRadius = 5
            shadowY = 1
        }
    }

    /// `easeOut(0.01)` under Reduce Motion, otherwise `easeOut(0.15)`.
    public static func animationDuration(reduceMotion: Bool) -> Double {
        reduceMotion ? 0.01 : 0.15
    }
}

private struct HelpiiSettingsHoverModifier: ViewModifier {
    let cornerRadius: CGFloat
    let role: HelpiiSettingsHoverRole
    let isEnabled: Bool
    let showsPointer: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovered = false

    func body(content: Content) -> some View {
        let style = HelpiiSettingsHoverStyle(role: role, isActive: isEnabled && isHovered, reduceMotion: reduceMotion)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .contentShape(shape)
            .overlay { shape.fill(style.fill.color).allowsHitTesting(false) }
            .overlay { shape.strokeBorder(style.stroke.color, lineWidth: style.strokeWidth).allowsHitTesting(false) }
            .shadow(color: style.shadowColor.color, radius: style.shadowRadius, x: 0, y: style.shadowY)
            .scaleEffect(style.scale)
            .animation(
                .easeOut(duration: HelpiiSettingsHoverStyle.animationDuration(reduceMotion: reduceMotion)),
                value: isHovered
            )
            .onHover { isHovered = $0 }
            .pointerCursor(showsPointer && isEnabled)
    }
}

extension View {
    /// The hover treatment of settings and notch chrome controls.
    public func helpiiSettingsHover(
        cornerRadius: CGFloat,
        role: HelpiiSettingsHoverRole = .surface,
        isEnabled: Bool = true,
        showsPointer: Bool = true
    ) -> some View {
        modifier(
            HelpiiSettingsHoverModifier(
                cornerRadius: cornerRadius,
                role: role,
                isEnabled: isEnabled,
                showsPointer: showsPointer
            )
        )
    }
}
