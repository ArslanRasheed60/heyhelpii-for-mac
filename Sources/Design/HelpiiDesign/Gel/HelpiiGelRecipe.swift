import CoreGraphics
import Foundation

public enum HelpiiGelButtonAppearance: Hashable, Sendable, CaseIterable {
    case primaryBlue
    case secondaryWhite
    case secondaryOutline
}

public struct HelpiiGelStop: Hashable, Sendable {
    public let color: HelpiiColorValue
    public let location: Double

    public init(_ color: HelpiiColorValue, at location: Double) {
        self.color = color
        self.location = location
    }
}

/// Everything `HelpiiGelSurface` draws for one state, as numbers.
public struct HelpiiGelRecipe: Hashable, Sendable {
    /// Top to bottom.
    public let fill: [HelpiiGelStop]
    /// Evenly spaced colors, top to bottom, stroked at `strokeWidth`.
    public let stroke: [HelpiiColorValue]
    /// Opacity of the inner rim glaze.
    public let glazeOpacity: Double
    /// Opacity of the white at the top of the sheen capsule, which fades to white 0.02.
    public let sheenTopOpacity: Double
    /// Opacity of the whole sheen overlay.
    public let sheenOverlayOpacity: Double
    /// Opacity of the finished surface.
    public let surfaceOpacity: Double

    public static let strokeWidth: CGFloat = 1

    // Primary locations 0.18.5.8, 1.
    public static let primaryStops = [
        HelpiiGelStop(HelpiiColorValue(hex: "#EDF4FF"), at: 0),
        HelpiiGelStop(HelpiiColorValue(hex: "#D6E7FF"), at: 0.18),
        HelpiiGelStop(HelpiiColorValue(hex: "#A2C7FF"), at: 0.5),
        HelpiiGelStop(HelpiiColorValue(hex: "#99CBF8"), at: 0.8),
        HelpiiGelStop(HelpiiColorValue(hex: "#A2D2F7"), at: 1),
    ]
    private static let primaryDisabledStops = [
        HelpiiGelStop(HelpiiColorValue(hex: "#B8C8DC"), at: 0),
        HelpiiGelStop(HelpiiColorValue(hex: "#9FB5D0"), at: 0.5),
        HelpiiGelStop(HelpiiColorValue(hex: "#8FAAC4"), at: 1),
    ]
    private static let whiteStops = [
        HelpiiGelStop(HelpiiColorValue(hex: "#FBFBFB"), at: 0),
        HelpiiGelStop(HelpiiColorValue(hex: "#EDEDED"), at: 0.42),
        HelpiiGelStop(HelpiiColorValue(hex: "#E4E4E4"), at: 1),
    ]
    private static let whiteDisabledStops = [
        HelpiiGelStop(HelpiiColorValue(hex: "#D4D7DC"), at: 0),
        HelpiiGelStop(HelpiiColorValue(hex: "#C5CAD1"), at: 0.42),
        HelpiiGelStop(HelpiiColorValue(hex: "#BBC2CA"), at: 1),
    ]

    /// `#221898`: the primary stroke and the hairline of `HelpiiGelSelection`.
    public static let primaryRim = HelpiiColorValue(hex: "#221898")

    public init(
        appearance: HelpiiGelButtonAppearance,
        isHovered: Bool,
        isEnabled: Bool,
        tint: HelpiiColorValue? = nil
    ) {
        fill = Self.fillStops(appearance: appearance, isHovered: isHovered, isEnabled: isEnabled, tint: tint)
        stroke = Self.strokeColors(
            appearance: appearance,
            isHovered: isHovered,
            isEnabled: isEnabled,
            hasTint: tint != nil
        )
        let isOutline = appearance == .secondaryOutline
        glazeOpacity = isOutline ? 0 : (isEnabled ? 1 : 0.2)
        sheenTopOpacity = isEnabled ? (isHovered ? 0.95 : 0.85) : 0.12
        sheenOverlayOpacity = isOutline ? 0.12 : 1
        surfaceOpacity = isEnabled ? 1 : 0.8
    }

    private static func fillStops(
        appearance: HelpiiGelButtonAppearance,
        isHovered: Bool,
        isEnabled: Bool,
        tint: HelpiiColorValue?
    ) -> [HelpiiGelStop] {
        if let tint {
            let base = isEnabled ? tint : tint.lightened(by: 0.4)
            return [
                HelpiiGelStop(base.lightened(by: 0.7), at: 0),
                HelpiiGelStop(base.lightened(by: 0.3), at: 0.18),
                HelpiiGelStop(base, at: 0.5),
                HelpiiGelStop(base, at: 0.82),
                HelpiiGelStop(base.lightened(by: 0.1), at: 1),
            ]
        }
        switch appearance {
        case .primaryBlue:
            return isEnabled ? primaryStops : primaryDisabledStops
        case .secondaryWhite:
            return isEnabled ? whiteStops : whiteDisabledStops
        case .secondaryOutline:
            // Each primary stop keeps its own color and location at a reduced opacity.
            let opacity = isEnabled ? (isHovered ? 0.16 : 0.08) : 0.04
            return primaryStops.map { HelpiiGelStop($0.color.opacity(opacity), at: $0.location) }
        }
    }

    private static func strokeColors(
        appearance: HelpiiGelButtonAppearance,
        isHovered: Bool,
        isEnabled: Bool,
        hasTint: Bool
    ) -> [HelpiiColorValue] {
        if hasTint {
            return [HelpiiColorValue.white.opacity(isEnabled ? 0.9 : 0.5), HelpiiColorValue.black.opacity(0.22)]
        }
        switch appearance {
        case .primaryBlue:
            let color = isEnabled ? primaryRim : HelpiiColorValue(hex: "#7087A3")
            return [color, color]
        case .secondaryWhite:
            let color = HelpiiColorValue(hex: isEnabled ? "#626262" : "#8C949F")
            return [color, color]
        case .secondaryOutline:
            return [
                HelpiiColorValue.white.opacity(isEnabled ? (isHovered ? 0.38 : 0.24) : 0.12),
                HelpiiColorValue.white.opacity(isEnabled ? (isHovered ? 0.22 : 0.12) : 0.06),
            ]
        }
    }
}
