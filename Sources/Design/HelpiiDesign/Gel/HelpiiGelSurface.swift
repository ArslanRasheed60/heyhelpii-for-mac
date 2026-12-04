import AppKit
import SwiftUI

/// The glossy gel fill behind every gel control. Reads `isEnabled` from the environment. `tint` replaces the
/// appearance's fill with a ramp of that color.
public struct HelpiiGelSurface<S: Shape>: View {
    public var shape: S
    public var appearance: HelpiiGelButtonAppearance
    public var isHovered: Bool
    public var tint: Color?

    @Environment(\.isEnabled) private var isEnabled

    public init(
        shape: S,
        appearance: HelpiiGelButtonAppearance = .primaryBlue,
        isHovered: Bool = false,
        tint: Color? = nil
    ) {
        self.shape = shape
        self.appearance = appearance
        self.isHovered = isHovered
        self.tint = tint
    }

    public var body: some View {
        let tintValue = tint.flatMap(HelpiiColorValue.init(resolving:))
        let recipe = HelpiiGelRecipe(
            appearance: appearance,
            isHovered: isHovered,
            isEnabled: isEnabled,
            tint: tintValue
        )
        shape
            .fill(LinearGradient(stops: fillStops(recipe, tintValue: tintValue), startPoint: .top, endPoint: .bottom))
            .overlay { HelpiiGelGlaze().opacity(recipe.glazeOpacity) }
            .overlay { HelpiiGelSheen(topOpacity: recipe.sheenTopOpacity).opacity(recipe.sheenOverlayOpacity) }
            .clipShape(shape)
            .overlay {
                shape.stroke(
                    LinearGradient(
                        colors: tintedStroke(recipe).map(\.color),
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: HelpiiGelRecipe.strokeWidth
                )
            }
            .opacity(recipe.surfaceOpacity)
    }

    private func fillStops(_ recipe: HelpiiGelRecipe, tintValue: HelpiiColorValue?) -> [Gradient.Stop] {
        if let tint, tintValue == nil {
            return [0, 0.18, 0.5, 0.82, 1].map { Gradient.Stop(color: tint, location: $0) }
        }
        return recipe.fill.map { Gradient.Stop(color: $0.color.color, location: $0.location) }
    }

    private func tintedStroke(_ recipe: HelpiiGelRecipe) -> [HelpiiColorValue] {
        guard tint != nil else { return recipe.stroke }
        return HelpiiGelRecipe(appearance: appearance, isHovered: isHovered, isEnabled: isEnabled, tint: .white).stroke
    }
}

/// Inner rim at the bottom of the surface.
private struct HelpiiGelGlaze: View {
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.clear, HelpiiColorValue(hex: "#435A87").opacity(0.26).color],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 12)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.32), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 3)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 3)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Highlight capsule at the top of the surface.
private struct HelpiiGelSheen: View {
    let topOpacity: Double

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(topOpacity), Color.white.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(height: 7)
                .padding(.horizontal, 12)
                .padding(.top, 3)
            Spacer()
        }
        .allowsHitTesting(false)
    }
}

extension HelpiiColorValue {
    /// Dynamic colors resolve with the current drawing appearance.
    init?(resolving color: Color) {
        guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            opacity: Double(converted.alphaComponent)
        )
    }
}
