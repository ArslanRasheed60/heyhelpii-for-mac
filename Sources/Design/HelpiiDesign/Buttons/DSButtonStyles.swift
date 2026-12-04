import AppKit
import SwiftUI

/// Fills, strokes and text colors of the `DS*` button styles by state, as numbers.
public enum DSButtonPaint {
    public static func primaryFill(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        if isPressed { return DS.Values.accentHover.lightened(by: 0.12) }
        return isHovered ? DS.Values.accentHover : DS.Values.accent
    }

    public static func secondaryFill(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        if isPressed { return DS.Values.surface4 }
        return isHovered ? DS.Values.surface3 : DS.Values.surface2
    }

    public static func tertiaryFill(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        if isPressed { return DS.Values.surface3 }
        return isHovered ? DS.Values.surface2 : .clear
    }

    public static func tertiaryText(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        if isPressed { return DS.Values.accentHover }
        return isHovered ? DS.Values.accentText : DS.Values.textSecondary
    }

    /// The dim color is the resting state, not a disabled state.
    public static func textStyleColor(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        isPressed || isHovered ? DS.Values.textPrimary : DS.Values.textTertiary
    }

    public static func outlinedFill(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        if isPressed { return DS.Values.surface3 }
        return isHovered ? DS.Values.surface2 : DS.Values.surface1
    }

    public static func outlinedStroke(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        isPressed || isHovered ? DS.Values.borderStrong : DS.Values.borderSubtle
    }

    public static func destructiveFill(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        DS.Values.destructive.opacity(isPressed ? 0.4 : (isHovered ? 0.3 : 0.1))
    }

    public static func destructiveStroke(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        DS.Values.destructive.opacity(isPressed || isHovered ? 0.4 : 0.15)
    }

    public static func destructiveText(isPressed: Bool, isHovered: Bool) -> HelpiiColorValue {
        isPressed || isHovered ? .white : DS.Values.destructiveText
    }

    public static func iconForeground(isPressed: Bool, isHovered: Bool, isDestructiveOnHover: Bool) -> HelpiiColorValue {
        if isDestructiveOnHover && (isPressed || isHovered) { return .white }
        return isPressed || isHovered ? DS.Values.textPrimary : DS.Values.textSecondary
    }

    public static func iconFill(isPressed: Bool, isHovered: Bool, isDestructiveOnHover: Bool) -> HelpiiColorValue {
        if isDestructiveOnHover {
            if isPressed { return DS.Values.destructive.opacity(0.4) }
            return isHovered ? DS.Values.destructive.opacity(0.3) : DS.Values.surface2
        }
        if isPressed { return DS.Values.surface4 }
        return isHovered ? DS.Values.surface3 : DS.Values.surface2
    }

    public static func iconStroke(isPressed: Bool, isHovered: Bool, isDestructiveOnHover: Bool) -> HelpiiColorValue {
        if isDestructiveOnHover && (isPressed || isHovered) { return DS.Values.destructive.opacity(0.3) }
        return isPressed || isHovered ? DS.Values.borderStrong : DS.Values.borderSubtle.opacity(0.5)
    }
}

/// Pushes the pointing hand while hovered, as the `DS*` styles do with `NSCursor.push`/`pop`.
private func dsUpdateCursor(hovering: Bool) {
    if hovering {
        NSCursor.pointingHand.push()
    } else {
        NSCursor.pop()
    }
}

public struct DSPrimaryButtonStyle: ButtonStyle {
    public var isFullWidth: Bool

    public init(isFullWidth: Bool = false) {
        self.isFullWidth = isFullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        DSPrimaryButtonBody(configuration: configuration, isFullWidth: isFullWidth)
    }
}

private struct DSPrimaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isFullWidth: Bool

    @ViewState private var isHovered = false
    @ViewState private var isHoverScaleExpanded = false
    @ViewState private var isHoverGlowActive = false
    @ViewState private var isGlowBreathingIn = false

    var body: some View {
        configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(DS.Colors.textOnAccent)
            .frame(maxWidth: isFullWidth ? .infinity : nil)
            .padding(.vertical, 14)
            .padding(.horizontal, isFullWidth ? 0 : 20)
            .background {
                Capsule().fill(DSButtonPaint.primaryFill(isPressed: configuration.isPressed, isHovered: isHovered).color)
            }
            .shadow(
                color: DS.Colors.accent.opacity(isHoverGlowActive ? (isGlowBreathingIn ? 0.32 : 0.18) : 0),
                radius: isHoverGlowActive ? (isGlowBreathingIn ? 16 : 10) : 0
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isHoverScaleExpanded ? 1.03 : 1))
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .onHover(perform: updateHover)
    }

    private func updateHover(_ hovering: Bool) {
        withAnimation(.easeOut(duration: DS.Animation.fast)) { isHovered = hovering }
        let growth = hovering ? 0.6 : 0.3
        withAnimation(.easeInOut(duration: growth)) { isHoverScaleExpanded = hovering }
        withAnimation(.easeInOut(duration: growth)) { isHoverGlowActive = hovering }
        if hovering {
            withAnimation(.easeInOut(duration: 2.5).repeatForever(autoreverses: true)) { isGlowBreathingIn = true }
        } else {
            withAnimation(.easeOut(duration: 0.3)) { isGlowBreathingIn = false }
        }
        dsUpdateCursor(hovering: hovering)
    }
}

public struct DSSecondaryButtonStyle: ButtonStyle {
    public var isFullWidth: Bool

    public init(isFullWidth: Bool = false) {
        self.isFullWidth = isFullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        DSCapsuleButtonBody(
            configuration: configuration,
            verticalPadding: 12,
            horizontalPadding: isFullWidth ? 0 : 16,
            fillsWidth: isFullWidth,
            pushesCursor: true,
            text: { _, _ in DS.Values.textPrimary },
            fill: DSButtonPaint.secondaryFill,
            stroke: nil
        )
    }
}

public struct DSTertiaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        DSCapsuleButtonBody(
            configuration: configuration,
            verticalPadding: 8,
            horizontalPadding: 12,
            fillsWidth: false,
            pushesCursor: true,
            text: DSButtonPaint.tertiaryText,
            fill: DSButtonPaint.tertiaryFill,
            stroke: nil
        )
    }
}

public struct DSOutlinedButtonStyle: ButtonStyle {
    public var isFullWidth: Bool

    public init(isFullWidth: Bool = false) {
        self.isFullWidth = isFullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        DSCapsuleButtonBody(
            configuration: configuration,
            verticalPadding: 12,
            horizontalPadding: isFullWidth ? 0 : 16,
            fillsWidth: isFullWidth,
            pushesCursor: true,
            text: { _, _ in DS.Values.textPrimary },
            fill: DSButtonPaint.outlinedFill,
            stroke: DSButtonPaint.outlinedStroke
        )
    }
}

public struct DSDestructiveButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        DSCapsuleButtonBody(
            configuration: configuration,
            verticalPadding: 10,
            horizontalPadding: 16,
            fillsWidth: false,
            pushesCursor: false,
            text: DSButtonPaint.destructiveText,
            fill: DSButtonPaint.destructiveFill,
            stroke: DSButtonPaint.destructiveStroke
        )
    }
}

/// The shared shape of the capsule styles: 16 medium, press scale 0.97, `easeOut(0.15)` on press and hover.
private struct DSCapsuleButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let verticalPadding: CGFloat
    let horizontalPadding: CGFloat
    let fillsWidth: Bool
    let pushesCursor: Bool
    let text: (_ isPressed: Bool, _ isHovered: Bool) -> HelpiiColorValue
    let fill: (_ isPressed: Bool, _ isHovered: Bool) -> HelpiiColorValue
    let stroke: ((_ isPressed: Bool, _ isHovered: Bool) -> HelpiiColorValue)?

    @ViewState private var isHovered = false

    var body: some View {
        let isPressed = configuration.isPressed
        configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(text(isPressed, isHovered).color)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .padding(.vertical, verticalPadding)
            .padding(.horizontal, horizontalPadding)
            .background { Capsule().fill(fill(isPressed, isHovered).color) }
            .overlay {
                if let stroke {
                    Capsule().stroke(stroke(isPressed, isHovered).color, lineWidth: 1)
                }
            }
            .scaleEffect(isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: DS.Animation.fast), value: isPressed)
            .animation(.easeOut(duration: DS.Animation.fast), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
                if pushesCursor {
                    dsUpdateCursor(hovering: hovering)
                }
            }
    }
}

/// A bare text button.
public struct DSTextButtonStyle: ButtonStyle {
    public var fontSize: CGFloat

    public init(fontSize: CGFloat) {
        self.fontSize = fontSize
    }

    public func makeBody(configuration: Configuration) -> some View {
        DSTextButtonBody(configuration: configuration, fontSize: fontSize)
    }
}

private struct DSTextButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let fontSize: CGFloat

    @ViewState private var isHovered = false

    var body: some View {
        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(DSButtonPaint.textStyleColor(isPressed: configuration.isPressed, isHovered: isHovered).color)
            .animation(.easeOut(duration: DS.Animation.fast), value: configuration.isPressed)
            .animation(.easeOut(duration: DS.Animation.fast), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
                dsUpdateCursor(hovering: hovering)
            }
    }
}

/// A round icon button with an optional delayed tooltip.
public struct DSIconButtonStyle: ButtonStyle {
    public var size: CGFloat
    public var isDestructiveOnHover: Bool
    public var tooltipText: String?
    /// Where the tooltip's overlay is anchored. `.center` with the fixed vertical offset puts the bubble above the
    /// button.
    public var tooltipAlignment: Alignment

    public init(
        size: CGFloat,
        isDestructiveOnHover: Bool = false,
        tooltipText: String? = nil,
        tooltipAlignment: Alignment = .center
    ) {
        self.size = size
        self.isDestructiveOnHover = isDestructiveOnHover
        self.tooltipText = tooltipText
        self.tooltipAlignment = tooltipAlignment
    }

    public func makeBody(configuration: Configuration) -> some View {
        DSIconButtonBody(configuration: configuration, style: self)
    }

    public static let iconFontScale: CGFloat = 0.43
    public static let pressedScale: CGFloat = 0.93
    public static let tooltipShowDelay: Double = 0.6
    public static let tooltipShowDuration: Double = 0.15
    public static let tooltipHideDuration: Double = 0.1

    /// The tooltip sits this far above its anchor.
    public static func tooltipOffsetY(size: CGFloat) -> CGFloat {
        -(size / 2 + 20)
    }
}

private struct DSIconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: DSIconButtonStyle

    @ViewState private var isHovered = false
    @ViewState private var isTooltipVisible = false
    @ViewState private var tooltipShowWorkItem: DispatchWorkItem?

    var body: some View {
        let isPressed = configuration.isPressed
        let destructive = style.isDestructiveOnHover
        configuration.label
            .font(.system(size: style.size * DSIconButtonStyle.iconFontScale, weight: .semibold))
            .foregroundStyle(
                DSButtonPaint.iconForeground(isPressed: isPressed, isHovered: isHovered, isDestructiveOnHover: destructive).color
            )
            .frame(width: style.size, height: style.size)
            .background {
                Circle().fill(
                    DSButtonPaint.iconFill(isPressed: isPressed, isHovered: isHovered, isDestructiveOnHover: destructive).color
                )
            }
            .overlay {
                Circle().stroke(
                    DSButtonPaint.iconStroke(isPressed: isPressed, isHovered: isHovered, isDestructiveOnHover: destructive).color,
                    lineWidth: 1
                )
            }
            .scaleEffect(isPressed ? DSIconButtonStyle.pressedScale : 1)
            .animation(.easeOut(duration: DS.Animation.fast), value: isPressed)
            .animation(.easeOut(duration: DS.Animation.fast), value: isHovered)
            .contentShape(Circle())
            .pointerCursor()
            .onHover(perform: updateHover)
            .overlay(alignment: style.tooltipAlignment) {
                if isTooltipVisible, let text = style.tooltipText {
                    DSIconTooltip(text: text, buttonSize: style.size)
                }
            }
    }

    private func updateHover(_ hovering: Bool) {
        isHovered = hovering
        tooltipShowWorkItem?.cancel()
        if hovering {
            let item = DispatchWorkItem {
                withAnimation(.easeOut(duration: DSIconButtonStyle.tooltipShowDuration)) { isTooltipVisible = true }
            }
            tooltipShowWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + DSIconButtonStyle.tooltipShowDelay, execute: item)
        } else {
            withAnimation(.easeOut(duration: DSIconButtonStyle.tooltipHideDuration)) { isTooltipVisible = false }
        }
    }
}

private struct DSIconTooltip: View {
    let text: String
    let buttonSize: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DS.Colors.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background { shape.fill(DS.Colors.surface3.opacity(0.85)) }
            .overlay {
                ZStack {
                    shape.stroke(Color.white.opacity(0.2), lineWidth: 0.8)
                    shape
                        .trim(from: 0, to: 0.5)
                        .stroke(
                            LinearGradient(
                                colors: [Color.white.opacity(0.1), Color.white.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.8
                        )
                }
            }
            .shadow(color: Color.black.opacity(0.42), radius: 14, x: 0, y: 8)
            .shadow(color: Color.black.opacity(0.26), radius: 4, x: 0, y: 2)
            .fixedSize()
            .offset(y: DSIconButtonStyle.tooltipOffsetY(size: buttonSize))
            .allowsHitTesting(false)
    }
}
