import Foundation
import SwiftUI
import Testing
@testable import HelpiiDesign

@MainActor
@Suite struct HexColorTests {
    // `Color(hex:)` trims whitespace, removes `#`, parses to sRGB over 255, opacity 1.
    @Test(arguments: ["#2563eb", "2563eb", "#2563EB", "  #2563eb\n", "\t2563EB ", "##2563eb"])
    func parsesTheAccentInEveryAcceptedSpelling(_ text: String) {
        #expect(sameColor(HelpiiColorValue(hex: text), rgb(0x25, 0x63, 0xEB)))
    }

    @Test func unparseableTextIsOpaqueBlack() {
        #expect(sameColor(HelpiiColorValue(hex: "not a color"), rgb(0, 0, 0)))
        #expect(sameColor(HelpiiColorValue(hex: ""), rgb(0, 0, 0)))
    }

    @Test func scansTheLeadingHexDigitsOnly() {
        #expect(sameColor(HelpiiColorValue(hex: "#12Gfff"), rgb(0, 0, 0x12)))
    }

    @Test func onlyTheLow24BitsAreRead() {
        #expect(sameColor(HelpiiColorValue(hex: "#11223344"), rgb(0x22, 0x33, 0x44)))
    }

    @Test func colorInitializerUsesTheSameParser() {
        #expect(sameColor(Color(hex: "#E5484D").resolvedValue(.dark), rgb(0xE5, 0x48, 0x4D), tolerance: 0.002))
    }

    // C + (1 - c) * amount per channel, opacity 1.
    @Test func lightenMixesTowardWhiteAndDropsOpacity() {
        let base = HelpiiColorValue(red: 0.2, green: 0.4, blue: 1, opacity: 0.5)
        let lightened = base.lightened(by: 0.5)
        #expect(close(lightened.red, 0.6))
        #expect(close(lightened.green, 0.7))
        #expect(close(lightened.blue, 1))
        #expect(lightened.opacity == 1)
    }

    @Test func opacityMultiplies() {
        #expect(close(HelpiiColorValue.white.opacity(0.5).opacity(0.5).opacity, 0.25))
    }
}

@MainActor
@Suite struct DSTokenTests {
    @Test func spacingScale() {
        #expect([DS.Spacing.xs, DS.Spacing.sm, DS.Spacing.md, DS.Spacing.lg, DS.Spacing.xl, DS.Spacing.xxl, DS.Spacing.xxxl]
            == [4, 8, 12, 16, 20, 24, 32])
    }

    @Test func cornerRadiusScale() {
        #expect([DS.CornerRadius.small, DS.CornerRadius.medium, DS.CornerRadius.large, DS.CornerRadius.extraLarge]
            == [6, 8, 10, 12])
        #expect(DS.CornerRadius.pill.isInfinite)
    }

    @Test func animationDurations() {
        #expect([DS.Animation.fast, DS.Animation.normal, DS.Animation.slow] == [0.15, 0.25, 0.4])
    }

    @Test func stateLayerOpacities() {
        #expect([DS.StateLayer.hover, DS.StateLayer.focus, DS.StateLayer.pressed, DS.StateLayer.dragged]
            == [0.08, 0.12, 0.12, 0.16])
    }

    @Test(arguments: [
        (DS.Values.background, "#191A1F"), (DS.Values.surface1, "#1F2025"), (DS.Values.surface2, "#26272D"),
        (DS.Values.surface3, "#2E2F36"), (DS.Values.unmapped1A1A1A, "#1A1A1A"), (DS.Values.surface4, "#36373F"),
        (DS.Values.textPrimary, "#ECECEF"), (DS.Values.textSecondary, "#9093A0"), (DS.Values.textTertiary, "#5C5E6A"),
        (DS.Values.textOnAccent, "#FFFFFF"), (DS.Values.blue50, "#eff6ff"), (DS.Values.blue100, "#dbeafe"),
        (DS.Values.blue200, "#bfdbfe"), (DS.Values.blue300, "#93c5fd"), (DS.Values.blue400, "#60a5fa"),
        (DS.Values.blue500, "#3b82f6"), (DS.Values.blue600, "#2563eb"), (DS.Values.blue700, "#1d4ed8"),
        (DS.Values.blue800, "#1e40af"), (DS.Values.blue900, "#1e3a8a"), (DS.Values.blue950, "#172554"),
        (DS.Values.accent, "#2563eb"), (DS.Values.accentHover, "#1d4ed8"), (DS.Values.accentText, "#60a5fa"),
        (DS.Values.destructive, "#E5484D"), (DS.Values.destructiveHover, "#F2555A"), (DS.Values.destructiveText, "#FF6369"),
        (DS.Values.success, "#059669"), (DS.Values.warning, "#FFB224"), (DS.Values.warningAlt, "#F1A10D"),
        (DS.Values.info, "#70B8FF"), (DS.Values.infoAlt, "#9DC2FF"), (DS.Values.purple, "#8F46EB"),
        (DS.Values.pink, "#E84D9E"), (DS.Values.orange, "#FF8C33"), (DS.Values.aliasBlue800, "#1e40af"),
        (DS.Values.aliasBlue700, "#1d4ed8"), (DS.Values.unmapped22232A, "#22232A"),
    ])
    func opaqueColor(_ value: HelpiiColorValue, _ hex: String) {
        let digits = hex.dropFirst()
        let number = Int(digits, radix: 16)!
        #expect(sameColor(value, rgb((number >> 16) & 255, (number >> 8) & 255, number & 255)), "\(hex)")
    }

    @Test func translucentColors() {
        #expect(sameColor(DS.Values.borderSubtle, HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.08)))
        #expect(sameColor(DS.Values.borderStrong, HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.14)))
        #expect(sameColor(DS.Values.accentSubtle, rgb(0x3B, 0x82, 0xF6, opacity: 0.1)))
        #expect(sameColor(DS.Values.unmappedTextPrimary12, rgb(0xEC, 0xEC, 0xEF, opacity: 0.12)))
        #expect(sameColor(DS.Values.unmappedTextPrimary38, rgb(0xEC, 0xEC, 0xEF, opacity: 0.38)))
    }

    @Test func colorAccessorsMatchTheirValues() {
        #expect(sameColor(DS.Colors.accent.resolvedValue(.dark), rgb(0x25, 0x63, 0xEB), tolerance: 0.002))
        #expect(sameColor(DS.Colors.borderSubtle.resolvedValue(.light), HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.08), tolerance: 0.002))
    }

    // Plus settings "Cursor": the stored hex, or blue `#3380FF` when the key is missing.
    @Test func overlayCursorColorReadsItsDefaultsKey() throws {
        let suiteName = "helpii-design-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(sameColor(DS.Colors.overlayCursorColorValue(defaults: defaults), rgb(0x33, 0x80, 0xFF)))
        defaults.set("#FF4C4C", forKey: "overlayCursorColorHex")
        #expect(sameColor(DS.Colors.overlayCursorColorValue(defaults: defaults), rgb(0xFF, 0x4C, 0x4C)))
    }
}

@MainActor
@Suite struct HomeSpaceThemeTests {
    @Test func settingsTokensByAppearance() {
        func check(_ color: Color, light: HelpiiColorValue, dark: HelpiiColorValue) {
            #expect(sameColor(color.resolvedValue(.light), light, tolerance: 0.002))
            #expect(sameColor(color.resolvedValue(.dark), dark, tolerance: 0.002))
        }
        check(HomeSpaceTheme.ink, light: HelpiiColorValue(red: 0, green: 0, blue: 0), dark: HelpiiColorValue(red: 1, green: 1, blue: 1))
        check(
            HomeSpaceTheme.primary,
            light: HelpiiColorValue(red: 0.106, green: 0.11, blue: 0.122),
            dark: HelpiiColorValue(red: 0.925, green: 0.925, blue: 0.937)
        )
        check(
            HomeSpaceTheme.secondary,
            light: HelpiiColorValue(red: 0.353, green: 0.365, blue: 0.4),
            dark: HelpiiColorValue(red: 0.565, green: 0.576, blue: 0.627)
        )
        check(
            HomeSpaceTheme.tertiary,
            light: HelpiiColorValue(red: 0.557, green: 0.565, blue: 0.6),
            dark: HelpiiColorValue(red: 0.361, green: 0.369, blue: 0.416)
        )
        check(
            HomeSpaceTheme.canvas,
            light: HelpiiColorValue(red: 0.956, green: 0.956, blue: 0.964),
            dark: HelpiiColorValue(red: 0, green: 0, blue: 0)
        )
        check(
            HomeSpaceTheme.card,
            light: HelpiiColorValue(red: 1, green: 1, blue: 1),
            dark: HelpiiColorValue(red: 0.094, green: 0.098, blue: 0.114)
        )
    }

    // settings "HomeSpaceSettingsPalette", sRGB static.
    @Test func settingsPaletteIsStatic() {
        for scheme in [ColorScheme.light, .dark] {
            #expect(sameColor(HomeSpaceSettingsPalette.dangerRed.resolvedValue(scheme), HelpiiColorValue(red: 1, green: 0.47, blue: 0.44), tolerance: 0.002))
            #expect(sameColor(HomeSpaceSettingsPalette.successGreen.resolvedValue(scheme), HelpiiColorValue(red: 0.3, green: 0.83, blue: 0.55), tolerance: 0.002))
            #expect(sameColor(HomeSpaceSettingsPalette.warnAmber.resolvedValue(scheme), HelpiiColorValue(red: 1, green: 0.75, blue: 0.35), tolerance: 0.002))
        }
    }

    @Test func windowBackground() {
        #expect(sameColor(HomeSpaceWindowTheme.windowBackground.resolvedValue(.light), HelpiiColorValue(red: 0.905, green: 0.905, blue: 0.912), tolerance: 0.002))
        #expect(sameColor(HomeSpaceWindowTheme.windowBackground.resolvedValue(.dark), HelpiiColorValue(red: 0.075, green: 0.075, blue: 0.078), tolerance: 0.002))
    }

    @Test func unmappedWash() {
        let token = HomeSpaceWindowTheme.Token.unmappedWash
        #expect(sameColor(token.dark, HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.11)))
        #expect(sameColor(token.light, HelpiiColorValue(red: 0, green: 0, blue: 0, opacity: 0.07)))
    }

    @Test(arguments: [
        (HomeSpaceWindowTheme.Token.mainCardSurface, (30, 30, 30), (255, 255, 255)),
        (HomeSpaceWindowTheme.Token.documentColumnSurface, (28, 28, 27), (243, 243, 242)),
        (HomeSpaceWindowTheme.Token.surfaceD34L230, (34, 34, 33), (230, 230, 230)),
        (HomeSpaceWindowTheme.Token.surfaceD59L226, (59, 59, 59), (226, 226, 226)),
        (HomeSpaceWindowTheme.Token.link, (0, 145, 255), (0, 122, 255)),
        (HomeSpaceWindowTheme.Token.accent41, (41, 151, 255), (41, 151, 255)),
        (HomeSpaceWindowTheme.Token.receivedBubble, (59, 59, 61), (233, 233, 235)),
        (HomeSpaceWindowTheme.Token.inkD255L20, (255, 255, 255), (20, 20, 22)),
        (HomeSpaceWindowTheme.Token.surfaceD35L255, (35, 35, 35), (255, 255, 255)),
        (HomeSpaceWindowTheme.Token.surfaceD65L214, (65, 65, 65), (214, 214, 214)),
        (HomeSpaceWindowTheme.Token.surfaceD34L242, (34, 34, 34), (242, 242, 242)),
        (HomeSpaceWindowTheme.Token.surfaceD62L218, (62, 62, 62), (218, 218, 218)),
        (HomeSpaceWindowTheme.Token.surfaceD41L236, (41, 41, 41), (236, 236, 236)),
        (HomeSpaceWindowTheme.Token.surfaceD58L210, (58, 58, 60), (210, 210, 214)),
        (HomeSpaceWindowTheme.Token.primaryText, (244, 244, 244), (24, 24, 26)),
        (HomeSpaceWindowTheme.Token.secondaryText, (164, 164, 164), (110, 110, 115)),
        (HomeSpaceWindowTheme.Token.tertiaryText, (153, 153, 153), (128, 128, 133)),
        (HomeSpaceWindowTheme.Token.textD133L140, (133, 133, 133), (140, 140, 145)),
        (HomeSpaceWindowTheme.Token.textD220L60, (220, 220, 220), (60, 60, 64)),
        (HomeSpaceWindowTheme.Token.textD120L140, (120, 120, 122), (140, 140, 145)),
        (HomeSpaceWindowTheme.Token.destructive, (255, 69, 58), (255, 59, 48)),
        (HomeSpaceWindowTheme.Token.hairline, (255, 255, 255), (0, 0, 0)),
    ] as [(HomeSpaceDynamicToken, (Int, Int, Int), (Int, Int, Int))])
    func windowTokenTable(_ token: HomeSpaceDynamicToken, _ dark: (Int, Int, Int), _ light: (Int, Int, Int)) {
        #expect(sameColor(token.dark, rgb(dark.0, dark.1, dark.2)))
        #expect(sameColor(token.light, rgb(light.0, light.1, light.2)))
        #expect(sameColor(token.color.resolvedValue(.dark), rgb(dark.0, dark.1, dark.2), tolerance: 0.002))
        #expect(sameColor(token.color.resolvedValue(.light), rgb(light.0, light.1, light.2), tolerance: 0.002))
    }

    @Test func dynamicTokenFollowsAppKitAppearanceToo() {
        let token = HomeSpaceTheme.Token.ink
        let dark = NSAppearance(named: .darkAqua)!
        let aqua = NSAppearance(named: .aqua)!
        var darkWhite: CGFloat = -1
        var aquaWhite: CGFloat = -1
        dark.performAsCurrentDrawingAppearance {
            darkWhite = token.nsColor.usingColorSpace(.sRGB)!.redComponent
        }
        aqua.performAsCurrentDrawingAppearance {
            aquaWhite = token.nsColor.usingColorSpace(.sRGB)!.redComponent
        }
        #expect(darkWhite == 1)
        #expect(aquaWhite == 0)
    }

    @Test func dynamicTokenResolvesForANamedAppearance() {
        let token = HomeSpaceWindowTheme.Token.windowBackground
        let dark = NSAppearance(named: .darkAqua)!
        let aqua = NSAppearance(named: .aqua)!
        #expect(token.value(in: aqua) == token.light)
        #expect(token.value(in: dark) == token.dark)
        // Inside a dark drawing context, asking for aqua still gives the light value.
        var underDark: CGColor?
        dark.performAsCurrentDrawingAppearance { underDark = token.cgColor(in: aqua) }
        let light = NSColor(cgColor: underDark!)!.usingColorSpace(.sRGB)!
        #expect(abs(light.redComponent - 0.905) < 0.002 && abs(light.blueComponent - 0.912) < 0.002)
        var underAqua: CGColor?
        aqua.performAsCurrentDrawingAppearance { underAqua = token.cgColor(in: dark) }
        let darkColor = NSColor(cgColor: underAqua!)!.usingColorSpace(.sRGB)!
        #expect(abs(darkColor.redComponent - 0.075) < 0.002 && abs(darkColor.blueComponent - 0.078) < 0.002)
    }
}

@Suite struct NotchAnimationTests {
    @Test func bounceToDampingTable() {
        #expect(HelpiiGelSpring.dampingFraction(forBounce: -1) == .infinity)
        #expect(HelpiiGelSpring.dampingFraction(forBounce: -2) == .infinity)
        #expect(close(HelpiiGelSpring.dampingFraction(forBounce: -0.5), 2))
        #expect(HelpiiGelSpring.dampingFraction(forBounce: 0) == 1)
        #expect(close(HelpiiGelSpring.dampingFraction(forBounce: 0.3), 0.7))
        #expect(HelpiiGelSpring.dampingFraction(forBounce: 1) == 0)
        #expect(HelpiiGelSpring.dampingFraction(forBounce: 3) == 0)
    }

    // SwiftUI's `Animation` compares by value, so these pin the arguments.
    @Test func springStatics() {
        #expect(NotchAnimation.standard == .spring(response: 0.42, dampingFraction: 0.82, blendDuration: 0))
        #expect(NotchAnimation.idle == .spring(response: 0.45, dampingFraction: 1, blendDuration: 0))
        #expect(NotchAnimation.surface == .spring(response: 0.34, dampingFraction: 0.86, blendDuration: 0))
        #expect(NotchAnimation.composer == .spring(response: 0.2, dampingFraction: 0.9, blendDuration: 0))
    }

    @Test func timingCurves() {
        #expect(NotchAnimation.decelerate(duration: 0.3) == .timingCurve(0.23, 1, 0.32, 1, duration: 0.3))
        #expect(NotchAnimation.accelerate(duration: 0.3) == .timingCurve(0.55, 0, 0.65, 0.6, duration: 0.3))
        #expect(NotchAnimation.standardCurve(duration: 0.3) == .timingCurve(0.32, 0.72, 0, 1, duration: 0.3))
    }
}
