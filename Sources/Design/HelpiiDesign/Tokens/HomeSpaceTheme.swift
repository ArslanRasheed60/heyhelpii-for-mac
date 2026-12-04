import AppKit
import SwiftUI

/// A token with one sRGB value per appearance. SwiftUI resolves it against the environment's color scheme, so
/// `.environment(\.colorScheme, .dark)` applies.
public struct HomeSpaceDynamicToken: Hashable, Sendable {
    public let light: HelpiiColorValue
    public let dark: HelpiiColorValue
    /// The dark value while the glass look is drawn, for dim text. Nil keeps `dark`.
    public let glassDark: HelpiiColorValue?

    public init(light: HelpiiColorValue, dark: HelpiiColorValue, glassDark: HelpiiColorValue? = nil) {
        self.light = light
        self.dark = dark
        self.glassDark = glassDark
    }

    public func value(isDark: Bool) -> HelpiiColorValue {
        isDark ? dark : light
    }

    /// The value drawn: `glassDark` in dark with glass on, when the token has one.
    public func value(isDark: Bool, glassIsDrawn: Bool) -> HelpiiColorValue {
        isDark && glassIsDrawn ? glassDark ?? dark : value(isDark: isDark)
    }

    public var nsColor: NSColor {
        let lightColor = light.nsColor
        let darkColor = dark.nsColor
        let glassColor = (glassDark ?? dark).nsColor
        return NSColor(name: nil) { appearance in
            guard appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua else { return lightColor }
            return HelpiiGlass.isDrawnNow ? glassColor : darkColor
        }
    }

    public var color: Color {
        Color(nsColor: nsColor)
    }

    /// The value for one appearance, by the same `bestMatch` rule as `nsColor`.
    public func value(in appearance: NSAppearance) -> HelpiiColorValue {
        value(isDark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    /// A Core Animation color resolved for a given appearance, whatever the current drawing appearance is. The opening
    /// flight resolves the window color this way under `NSApp.effectiveAppearance`, so a flight started from the
    /// always-dark notch still lands on the window's light color in light mode.
    public func cgColor(in appearance: NSAppearance) -> CGColor {
        var resolved = value(in: appearance).nsColor.cgColor
        appearance.performAsCurrentDrawingAppearance { resolved = nsColor.cgColor }
        return resolved
    }
}

public enum HomeSpaceTheme {
    public enum Token {
        /// Black in light, white in dark: the base of every `ink@x` fill.
        public static let ink = HomeSpaceDynamicToken(light: .black, dark: .white)
        public static let primary = HomeSpaceDynamicToken(
            light: HelpiiColorValue(red: 0.106, green: 0.11, blue: 0.122),
            dark: HelpiiColorValue(red: 0.925, green: 0.925, blue: 0.937)
        )
        public static let secondary = HomeSpaceDynamicToken(
            light: HelpiiColorValue(red: 0.353, green: 0.365, blue: 0.4),
            dark: HelpiiColorValue(red: 0.565, green: 0.576, blue: 0.627),
            glassDark: HelpiiColorValue(red: 0.8, green: 0.808, blue: 0.851)
        )
        public static let tertiary = HomeSpaceDynamicToken(
            light: HelpiiColorValue(red: 0.557, green: 0.565, blue: 0.6),
            dark: HelpiiColorValue(red: 0.361, green: 0.369, blue: 0.416),
            glassDark: HelpiiColorValue(red: 0.68, green: 0.69, blue: 0.741)
        )
        public static let canvas = HomeSpaceDynamicToken(
            light: HelpiiColorValue(red: 0.956, green: 0.956, blue: 0.964),
            dark: .black
        )
        public static let card = HomeSpaceDynamicToken(
            light: .white,
            dark: HelpiiColorValue(red: 0.094, green: 0.098, blue: 0.114)
        )
    }

    public static let ink = Token.ink.color
    public static let primary = Token.primary.color
    public static let secondary = Token.secondary.color
    public static let tertiary = Token.tertiary.color
    public static let canvas = Token.canvas.color
    public static let card = Token.card.color
}

/// Static sRGB colors of the settings pages.
public enum HomeSpaceSettingsPalette {
    public enum Value {
        public static let dangerRed = HelpiiColorValue(red: 1, green: 0.47, blue: 0.44)
        public static let successGreen = HelpiiColorValue(red: 0.3, green: 0.83, blue: 0.55)
        public static let warnAmber = HelpiiColorValue(red: 1, green: 0.75, blue: 0.35)
    }

    public static let dangerRed = Value.dangerRed.color
    public static let successGreen = Value.successGreen.color
    public static let warnAmber = Value.warnAmber.color
}

/// The others keep their gray values in the name so the table maps straight onto them.
public enum HomeSpaceWindowTheme {
    private static func token(
        dark: (Double, Double, Double),
        light: (Double, Double, Double),
        glassGray: Double? = nil
    ) -> HomeSpaceDynamicToken {
        HomeSpaceDynamicToken(
            light: HelpiiColorValue(red255: light.0, green255: light.1, blue255: light.2),
            dark: HelpiiColorValue(red255: dark.0, green255: dark.1, blue255: dark.2),
            glassDark: glassGray.map { HelpiiColorValue(red255: $0, green255: $0, blue255: $0) }
        )
    }

    public enum Token {
        /// Window background, SwiftUI root background and the opening flight's final fill.
        public static let windowBackground = HomeSpaceDynamicToken(
            light: HelpiiColorValue(red: 0.905, green: 0.905, blue: 0.912),
            dark: HelpiiColorValue(red: 0.075, green: 0.075, blue: 0.078)
        )
        public static let unmappedWash = HomeSpaceDynamicToken(
            light: HelpiiColorValue.black.opacity(0.07),
            dark: HelpiiColorValue.white.opacity(0.11)
        )
        public static let mainCardSurface = token(dark: (30, 30, 30), light: (255, 255, 255))
        public static let documentColumnSurface = token(dark: (28, 28, 27), light: (243, 243, 242))
        public static let surfaceD34L230 = token(dark: (34, 34, 33), light: (230, 230, 230))
        public static let surfaceD59L226 = token(dark: (59, 59, 59), light: (226, 226, 226))
        public static let link = token(dark: (0, 145, 255), light: (0, 122, 255))
        public static let accent41 = token(dark: (41, 151, 255), light: (41, 151, 255))
        /// Received bubble and usage card.
        public static let receivedBubble = token(dark: (59, 59, 61), light: (233, 233, 235))
        public static let inkD255L20 = token(dark: (255, 255, 255), light: (20, 20, 22))
        public static let surfaceD35L255 = token(dark: (35, 35, 35), light: (255, 255, 255))
        public static let surfaceD65L214 = token(dark: (65, 65, 65), light: (214, 214, 214))
        public static let surfaceD34L242 = token(dark: (34, 34, 34), light: (242, 242, 242))
        public static let surfaceD62L218 = token(dark: (62, 62, 62), light: (218, 218, 218))
        public static let surfaceD41L236 = token(dark: (41, 41, 41), light: (236, 236, 236))
        public static let surfaceD58L210 = token(dark: (58, 58, 60), light: (210, 210, 214))
        public static let primaryText = token(dark: (244, 244, 244), light: (24, 24, 26))
        public static let secondaryText = token(dark: (164, 164, 164), light: (110, 110, 115), glassGray: 208)
        public static let tertiaryText = token(dark: (153, 153, 153), light: (128, 128, 133), glassGray: 196)
        public static let textD133L140 = token(dark: (133, 133, 133), light: (140, 140, 145), glassGray: 182)
        public static let textD220L60 = token(dark: (220, 220, 220), light: (60, 60, 64))
        public static let textD120L140 = token(dark: (120, 120, 122), light: (140, 140, 145), glassGray: 172)
        public static let destructive = token(dark: (255, 69, 58), light: (255, 59, 48))
        /// Used with an opacity for hairlines.
        public static let hairline = token(dark: (255, 255, 255), light: (0, 0, 0))
    }

    public static let windowBackground = Token.windowBackground.color
    public static let mainCardSurface = Token.mainCardSurface.color
    public static let documentColumnSurface = Token.documentColumnSurface.color
    public static let link = Token.link.color
    public static let receivedBubble = Token.receivedBubble.color
    public static let primaryText = Token.primaryText.color
    public static let secondaryText = Token.secondaryText.color
    public static let tertiaryText = Token.tertiaryText.color
    public static let destructive = Token.destructive.color
    public static let hairline = Token.hairline.color
}
