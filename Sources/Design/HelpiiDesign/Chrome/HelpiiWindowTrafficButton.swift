import SwiftUI

/// The custom close, minimize and full-screen circles.
public struct HelpiiWindowTrafficButton: View {
    public enum Kind: Int, Hashable, Sendable, CaseIterable {
        case close, minimize, fullScreen, exitFullScreen
    }

    public static let defaultDiameter: CGFloat = 12
    /// Grows the hit target to `diameter + 8`.
    public static let hitPadding: CGFloat = 4
    public static let ringLineWidth: CGFloat = 0.5
    public static let glyphLineWidth: CGFloat = 1.4
    public static let glyphMiterLimit: CGFloat = 10

    public var kind: Kind
    public var showsGlyph: Bool
    public var help: String
    public var diameter: CGFloat
    public var isDimmed: Bool
    public var action: () -> Void

    public init(
        kind: Kind,
        showsGlyph: Bool,
        help: String,
        diameter: CGFloat = HelpiiWindowTrafficButton.defaultDiameter,
        isDimmed: Bool = false,
        action: @escaping () -> Void
    ) {
        self.kind = kind
        self.showsGlyph = showsGlyph
        self.help = help
        self.diameter = diameter
        self.isDimmed = isDimmed
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Circle()
                .fill(isDimmed ? Color.primary.opacity(0.18) : kind.fill.color)
                .overlay(Circle().strokeBorder(
                    isDimmed ? Color.primary.opacity(0.12) : kind.ring.color,
                    lineWidth: Self.ringLineWidth
                ))
                .overlay { glyph }
                .frame(width: diameter, height: diameter)
                .padding(Self.hitPadding)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpacePointerModifier(isEnabled: true))
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder private var glyph: some View {
        if showsGlyph {
            switch kind {
            case .close:
                HelpiiTrafficCloseGlyph().stroke(kind.glyphPaint.color, style: Self.glyphStroke)
            case .minimize:
                HelpiiTrafficMinimizeGlyph().stroke(kind.glyphPaint.color, style: Self.glyphStroke)
            case .fullScreen:
                HelpiiTrafficFullScreenGlyph(pointsInward: false).fill(kind.glyphPaint.color)
            case .exitFullScreen:
                HelpiiTrafficFullScreenGlyph(pointsInward: true).fill(kind.glyphPaint.color)
            }
        }
    }

    private static let glyphStroke = StrokeStyle(
        lineWidth: glyphLineWidth,
        lineCap: .round,
        lineJoin: .miter,
        miterLimit: glyphMiterLimit
    )
}

extension HelpiiWindowTrafficButton.Kind {
    public var fill: HelpiiColorValue {
        switch self {
        case .close: HelpiiColorValue(hex: "#FF736A")
        case .minimize: HelpiiColorValue(hex: "#FEBC2E")
        case .fullScreen, .exitFullScreen: HelpiiColorValue(hex: "#19C332")
        }
    }

    /// A 0.5 pt border, not a pressed color.
    public var ring: HelpiiColorValue {
        switch self {
        case .close: HelpiiColorValue(hex: "#C15852")
        case .minimize: HelpiiColorValue(hex: "#DE9F24")
        case .fullScreen, .exitFullScreen: HelpiiColorValue(hex: "#14A02A")
        }
    }

    public var glyphPaint: HelpiiColorValue {
        switch self {
        case .close: HelpiiColorValue(hex: "#4D0000").opacity(0.8)
        case .minimize: HelpiiColorValue(hex: "#995700").opacity(0.85)
        case .fullScreen, .exitFullScreen: HelpiiColorValue(hex: "#004D00").opacity(0.8)
        }
    }
}

public struct HelpiiTrafficCloseGlyph: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let inset = 0.2 * rect.width
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - inset, y: rect.midY - inset))
        path.addLine(to: CGPoint(x: rect.midX + inset, y: rect.midY + inset))
        path.move(to: CGPoint(x: rect.midX - inset, y: rect.midY + inset))
        path.addLine(to: CGPoint(x: rect.midX + inset, y: rect.midY - inset))
        return path
    }
}

public struct HelpiiTrafficMinimizeGlyph: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let inset = 0.26 * rect.width
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - inset, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX + inset, y: rect.midY))
        return path
    }
}

/// Outward: right angles at the outer corners, legs running in. Inward: right angles near the center, legs running out.
public struct HelpiiTrafficFullScreenGlyph: Shape {
    public var pointsInward: Bool

    public init(pointsInward: Bool) {
        self.pointsInward = pointsInward
    }

    public func path(in rect: CGRect) -> Path {
        let leg = 0.3 * rect.width
        let offset = (pointsInward ? 0.06 : 0.27) * rect.width
        var path = Path()
        for sign: CGFloat in [-1, 1] {
            let corner = CGPoint(x: rect.midX + sign * offset, y: rect.midY + sign * offset)
            let delta = (pointsInward ? sign : -sign) * leg
            path.move(to: corner)
            path.addLine(to: CGPoint(x: corner.x + delta, y: corner.y))
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + delta))
            path.closeSubpath()
        }
        return path
    }
}
