import SwiftUI

/// A gel selection ring: the primary gel ramp as a 3 pt border, an outer `#221898` hairline and an inner white
/// hairline. Takes no hits and is hidden from accessibility.
public struct HelpiiGelSelection<S: InsettableShape>: View {
    public var shape: S

    public init(shape: S) {
        self.shape = shape
    }

    public var body: some View {
        shape
            .strokeBorder(
                LinearGradient(
                    stops: HelpiiGelRecipe.primaryStops.map { Gradient.Stop(color: $0.color.color, location: $0.location) },
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 3
            )
            .overlay { shape.strokeBorder(HelpiiGelRecipe.primaryRim.color, lineWidth: 0.6) }
            .overlay { shape.inset(by: 2.4).strokeBorder(Color.white.opacity(0.6), lineWidth: 0.6) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A black check on a gel disc. The glyph is 0.45 of `size`.
public struct HelpiiGelCheckmark: View {
    public var size: CGFloat

    public init(size: CGFloat) {
        self.size = size
    }

    public var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(Color.black)
            .shadow(color: Color.white.opacity(0.8), radius: 1, x: 0, y: 1)
            .frame(width: size, height: size)
            .background { HelpiiGelSurface(shape: Circle()) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
