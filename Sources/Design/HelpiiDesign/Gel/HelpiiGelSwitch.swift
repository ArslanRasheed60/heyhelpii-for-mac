import SwiftUI

/// The 46×24 gel toggle.
public struct HelpiiGelSwitch: View {
    @Binding public var isOn: Bool
    public var appearance: HelpiiGelButtonAppearance

    @ViewState private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    public init(isOn: Binding<Bool>, appearance: HelpiiGelButtonAppearance = .primaryBlue) {
        _isOn = isOn
        self.appearance = appearance
    }

    public var body: some View {
        Button { isOn.toggle() } label: { Color.clear }
            .buttonStyle(HelpiiGelSwitchStyle(isOn: isOn, isHovered: isHovered, appearance: appearance))
            .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered, isEnabled: isEnabled))
            .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Geometry and paint of the switch, as numbers.
public struct HelpiiGelSwitchMetrics: Hashable, Sendable {
    public static let trackWidth: CGFloat = 46
    public static let trackHeight: CGFloat = 24
    public static let knobInset: CGFloat = 3
    public static let knobDiameter: CGFloat = 18
    public static let pressedKnobWidth: CGFloat = 23
    public static let toggleSpringResponse: Double = 0.28
    public static let pressSpringResponse: Double = 0.18

    public let isOn: Bool
    public let isHovered: Bool
    public let isPressed: Bool
    public let isEnabled: Bool

    public init(isOn: Bool, isHovered: Bool, isPressed: Bool, isEnabled: Bool) {
        self.isOn = isOn
        self.isHovered = isHovered
        self.isPressed = isPressed
        self.isEnabled = isEnabled
    }

    public var knobWidth: CGFloat { isPressed ? Self.pressedKnobWidth : Self.knobDiameter }
    /// The knob's distance from its off position when on.
    public var knobTravel: CGFloat { Self.trackWidth - knobWidth - 2 * Self.knobInset }
    public var knobOffset: CGFloat { isOn ? knobTravel : 0 }
    public var knobShadowOpacity: Double { isOn ? 0.18 : 0.08 }
    public var trackOpacityOfInk: Double { isOn ? 1 : 0.16 }
    public var gelOpacity: Double { isOn ? 1 : 0.16 }
    public var borderOpacityOfInk: Double { isOn ? 0 : 0.1 }
    public var glowOpacityOfInk: Double { isOn && isHovered ? 0.25 : 0 }
    public var overallOpacity: Double { isEnabled ? 1 : 0.45 }
}

private struct HelpiiGelSwitchStyle: ButtonStyle {
    let isOn: Bool
    let isHovered: Bool
    let appearance: HelpiiGelButtonAppearance

    func makeBody(configuration: Configuration) -> some View {
        HelpiiGelSwitchBody(isOn: isOn, isHovered: isHovered, isPressed: configuration.isPressed, appearance: appearance)
    }
}

private struct HelpiiGelSwitchBody: View {
    let isOn: Bool
    let isHovered: Bool
    let isPressed: Bool
    let appearance: HelpiiGelButtonAppearance

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let metrics = HelpiiGelSwitchMetrics(isOn: isOn, isHovered: isHovered, isPressed: isPressed, isEnabled: isEnabled)
        Capsule()
            .fill(HomeSpaceTheme.ink.opacity(metrics.trackOpacityOfInk))
            .frame(width: HelpiiGelSwitchMetrics.trackWidth, height: HelpiiGelSwitchMetrics.trackHeight)
            .overlay {
                HelpiiGelSurface(shape: Capsule(), appearance: appearance, isHovered: isHovered && isEnabled)
                    .opacity(metrics.gelOpacity)
            }
            .overlay(alignment: .leading) { knob(metrics) }
            .overlay { Capsule().strokeBorder(HomeSpaceTheme.ink.opacity(metrics.borderOpacityOfInk), lineWidth: 1) }
            .shadow(color: HomeSpaceTheme.ink.opacity(metrics.glowOpacityOfInk), radius: 5)
            .opacity(metrics.overallOpacity)
            .contentShape(Capsule())
            .animation(motion(response: HelpiiGelSwitchMetrics.toggleSpringResponse), value: isOn)
            .animation(motion(response: HelpiiGelSwitchMetrics.pressSpringResponse), value: isPressed)
    }

    private func knob(_ metrics: HelpiiGelSwitchMetrics) -> some View {
        Capsule()
            .fill(isOn ? HomeSpaceTheme.canvas : HomeSpaceTheme.ink.opacity(0.65))
            .frame(width: metrics.knobWidth, height: HelpiiGelSwitchMetrics.knobDiameter)
            .shadow(color: Color.black.opacity(metrics.knobShadowOpacity), radius: 1.5, x: 0, y: 0.5)
            .padding(.horizontal, HelpiiGelSwitchMetrics.knobInset)
            .offset(x: metrics.knobOffset, y: 0)
    }

    private func motion(response: Double) -> Animation {
        reduceMotion ? .linear(duration: 0) : HelpiiGelSpring.animation(response: response)
    }
}
