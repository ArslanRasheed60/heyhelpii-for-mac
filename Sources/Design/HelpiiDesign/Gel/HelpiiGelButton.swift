import SwiftUI

/// The gel push button of the HomeSpace pages.
///
/// The press state draws nothing: its button style returns the label unchanged. The visible motion is a 1.03 hover
/// scale while enabled.
public struct HelpiiGelButton: View {
    public static let defaultCornerRadius: CGFloat = 15

    public var title: String
    public var systemImageName: String?
    public var appearance: HelpiiGelButtonAppearance
    public var tint: Color?
    public var cornerRadius: CGFloat
    public var fillsWidth: Bool
    public var isCompact: Bool
    public var isLarge: Bool
    public var isLoading: Bool
    public var minimumHeight: CGFloat?
    public var labelFontSize: CGFloat?
    public var action: () -> Void

    @ViewState private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    public init(
        _ title: String,
        systemImageName: String? = nil,
        appearance: HelpiiGelButtonAppearance = .primaryBlue,
        tint: Color? = nil,
        cornerRadius: CGFloat = HelpiiGelButton.defaultCornerRadius,
        fillsWidth: Bool = false,
        isCompact: Bool = false,
        isLarge: Bool = false,
        isLoading: Bool = false,
        minimumHeight: CGFloat? = nil,
        labelFontSize: CGFloat? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImageName = systemImageName
        self.appearance = appearance
        self.tint = tint
        self.cornerRadius = cornerRadius
        self.fillsWidth = fillsWidth
        self.isCompact = isCompact
        self.isLarge = isLarge
        self.isLoading = isLoading
        self.minimumHeight = minimumHeight
        self.labelFontSize = labelFontSize
        self.action = action
    }

    public var body: some View {
        Button(action: action) { styledLabel }
            .buttonStyle(HelpiiGelButtonStyle())
            .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered, isEnabled: isEnabled))
    }

    private var metrics: HelpiiGelButtonMetrics {
        HelpiiGelButtonMetrics(isCompact: isCompact, isLarge: isLarge, labelFontSize: labelFontSize)
    }

    private var styledLabel: some View {
        let paint = HelpiiGelButtonLabelPaint(appearance: appearance, isEnabled: isEnabled)
        return HStack(spacing: title.isEmpty ? 0 : 6) {
            if let systemImageName {
                Image(systemName: systemImageName)
                    .font(.system(size: metrics.iconFontSize, weight: .bold))
                    .frame(height: metrics.textFontSize)
            }
            Text(title).font(.system(size: metrics.textFontSize, weight: .semibold))
        }
        .opacity(isLoading ? 0 : 1)
        .overlay {
            if isLoading {
                ProgressView("Setting up your space")
                    .labelsHidden()
                    .controlSize(.small)
                    .environment(\.colorScheme, appearance == .secondaryOutline ? .dark : .light)
            }
        }
        .foregroundStyle(paint.label.color)
        .shadow(color: Color.white.opacity(paint.labelShadowOpacity), radius: 1, x: 0, y: 1.5)
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.vertical, metrics.verticalPadding)
        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: minimumHeight)
        .background {
            HelpiiGelSurface(
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                appearance: appearance,
                isHovered: isHovered && isEnabled,
                tint: tint
            )
            .shadow(color: Color.black.opacity(paint.dropShadowOpacity), radius: 5, x: 0, y: 4)
        }
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .scaleEffect(isHovered && isEnabled ? 1.03 : 1)
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}

/// Returns the label unchanged, so the press state draws nothing.
private struct HelpiiGelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// Sizes of a `HelpiiGelButton` by its size flags. `isCompact` wins over `isLarge`.
public struct HelpiiGelButtonMetrics: Hashable, Sendable {
    public let isCompact: Bool
    public let isLarge: Bool
    public let labelFontSize: CGFloat?

    public init(isCompact: Bool, isLarge: Bool, labelFontSize: CGFloat?) {
        self.isCompact = isCompact
        self.isLarge = isLarge
        self.labelFontSize = labelFontSize
    }

    private func bySize(compact: CGFloat, large: CGFloat, regular: CGFloat) -> CGFloat {
        isCompact ? compact : (isLarge ? large : regular)
    }

    public var horizontalPadding: CGFloat { bySize(compact: 11, large: 22, regular: 15) }
    public var verticalPadding: CGFloat { bySize(compact: 4.5, large: 12, regular: 8) }
    public var textFontSize: CGFloat { labelFontSize ?? bySize(compact: 11, large: 14, regular: 12.5) }
    public var iconFontSize: CGFloat {
        labelFontSize.map { $0 * 0.93 } ?? bySize(compact: 8.5, large: 13, regular: 10.5)
    }
}

/// Label colors and shadows of a `HelpiiGelButton`.
public struct HelpiiGelButtonLabelPaint: Hashable, Sendable {
    public let label: HelpiiColorValue
    public let labelShadowOpacity: Double
    public let dropShadowOpacity: Double

    public init(appearance: HelpiiGelButtonAppearance, isEnabled: Bool) {
        if appearance == .secondaryOutline {
            label = HelpiiColorValue.white.opacity(isEnabled ? 0.86 : 0.4)
            labelShadowOpacity = 0
            dropShadowOpacity = 0
        } else {
            label = isEnabled ? .black : HelpiiColorValue(hex: "#34455A")
            labelShadowOpacity = isEnabled ? 0.8 : 0.18
            dropShadowOpacity = isEnabled ? 0.11 : 0.03
        }
    }
}
