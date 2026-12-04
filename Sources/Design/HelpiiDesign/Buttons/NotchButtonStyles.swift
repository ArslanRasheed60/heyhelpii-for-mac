import SwiftUI

/// Press feedback of the notch's chrome controls.
public struct NotchChromePressButtonStyle: ButtonStyle {
    public static let pressedScale: CGFloat = 0.96
    public static let pressedOpacity: Double = 0.85
    public static let animationDuration: Double = 0.12

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? Self.pressedScale : 1)
            .opacity(configuration.isPressed ? Self.pressedOpacity : 1)
            .animation(.easeOut(duration: Self.animationDuration), value: configuration.isPressed)
    }
}

/// A capsule gel action of the notch. The call site sets the label's font. Current call sites pass
/// `height: 30` and leave padding and minimum width at their defaults.
public struct NotchGelActionButtonStyle: ButtonStyle {
    public static let defaultHorizontalPadding: CGFloat = 14
    public static let defaultMinimumWidth: CGFloat = 0
    public static let pressedScale: CGFloat = 0.97
    public static let pressAnimationDuration: Double = 0.12

    public var appearance: HelpiiGelButtonAppearance
    public var height: CGFloat
    public var horizontalPadding: CGFloat
    public var minimumWidth: CGFloat

    public init(
        appearance: HelpiiGelButtonAppearance,
        height: CGFloat,
        horizontalPadding: CGFloat = NotchGelActionButtonStyle.defaultHorizontalPadding,
        minimumWidth: CGFloat = NotchGelActionButtonStyle.defaultMinimumWidth
    ) {
        self.appearance = appearance
        self.height = height
        self.horizontalPadding = horizontalPadding
        self.minimumWidth = minimumWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        NotchGelActionButtonBody(configuration: configuration, style: self)
    }

    /// Label color: black 0.85, or `#34455A` when disabled.
    public static func labelColor(isEnabled: Bool) -> HelpiiColorValue {
        isEnabled ? HelpiiColorValue.black.opacity(0.85) : HelpiiColorValue(hex: "#34455A")
    }

    /// Opacity of the white engraved highlight under the label.
    public static func labelHighlightOpacity(isEnabled: Bool) -> Double {
        isEnabled ? 0.65 : 0.18
    }
}

private struct NotchGelActionButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: NotchGelActionButtonStyle

    @ViewState private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .foregroundStyle(NotchGelActionButtonStyle.labelColor(isEnabled: isEnabled).color)
            .shadow(
                color: Color.white.opacity(NotchGelActionButtonStyle.labelHighlightOpacity(isEnabled: isEnabled)),
                radius: 0.8,
                x: 0,
                y: 1
            )
            .padding(.horizontal, style.horizontalPadding)
            .frame(minWidth: style.minimumWidth)
            .frame(height: style.height)
            .background { HelpiiGelSurface(shape: Capsule(), appearance: style.appearance, isHovered: isHovered) }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && isEnabled ? NotchGelActionButtonStyle.pressedScale : 1)
            .animation(
                reduceMotion ? nil : .easeOut(duration: NotchGelActionButtonStyle.pressAnimationDuration),
                value: configuration.isPressed
            )
            .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered, isEnabled: isEnabled))
    }
}
