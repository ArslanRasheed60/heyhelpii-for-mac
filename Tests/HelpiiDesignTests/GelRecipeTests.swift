import CoreGraphics
import Testing
@testable import HelpiiDesign

private func stops(_ recipe: HelpiiGelRecipe) -> [(HelpiiColorValue, Double)] {
    recipe.fill.map { ($0.color, $0.location) }
}

private func expectStops(_ actual: [HelpiiGelStop], _ expected: [(HelpiiColorValue, Double)], tolerance: Double = 0.0005) {
    #expect(actual.count == expected.count)
    for (stop, want) in zip(actual, expected) {
        #expect(sameColor(stop.color, want.0, tolerance: tolerance), "\(stop.color) vs \(want.0)")
        #expect(close(stop.location, want.1))
    }
}

@Suite struct GelFillTests {
    @Test func primaryEnabled() {
        for hovered in [false, true] {
            let recipe = HelpiiGelRecipe(appearance: .primaryBlue, isHovered: hovered, isEnabled: true)
            expectStops(recipe.fill, [
                (rgb(0xED, 0xF4, 0xFF), 0),
                (rgb(0xD6, 0xE7, 0xFF), 0.18),
                (rgb(0xA2, 0xC7, 0xFF), 0.5),
                (rgb(0x99, 0xCB, 0xF8), 0.8),
                (rgb(0xA2, 0xD2, 0xF7), 1),
            ])
        }
    }

    @Test func primaryDisabled() {
        let recipe = HelpiiGelRecipe(appearance: .primaryBlue, isHovered: false, isEnabled: false)
        expectStops(recipe.fill, [
            (rgb(0xB8, 0xC8, 0xDC), 0),
            (rgb(0x9F, 0xB5, 0xD0), 0.5),
            (rgb(0x8F, 0xAA, 0xC4), 1),
        ])
    }

    @Test func secondaryWhiteEnabled() {
        let recipe = HelpiiGelRecipe(appearance: .secondaryWhite, isHovered: false, isEnabled: true)
        expectStops(recipe.fill, [
            (rgb(0xFB, 0xFB, 0xFB), 0),
            (rgb(0xED, 0xED, 0xED), 0.42),
            (rgb(0xE4, 0xE4, 0xE4), 1),
        ])
    }

    @Test func secondaryWhiteDisabled() {
        let recipe = HelpiiGelRecipe(appearance: .secondaryWhite, isHovered: false, isEnabled: false)
        expectStops(recipe.fill, [
            (rgb(0xD4, 0xD7, 0xDC), 0),
            (rgb(0xC5, 0xCA, 0xD1), 0.42),
            (rgb(0xBB, 0xC2, 0xCA), 1),
        ])
    }

    // Locations are unchanged.
    @Test(arguments: [(true, true, 0.16), (false, true, 0.08), (false, false, 0.04), (true, false, 0.04)])
    func secondaryOutlineTintsThePrimaryStops(hovered: Bool, enabled: Bool, opacity: Double) {
        let recipe = HelpiiGelRecipe(appearance: .secondaryOutline, isHovered: hovered, isEnabled: enabled)
        expectStops(recipe.fill, [
            (rgb(0xED, 0xF4, 0xFF, opacity: opacity), 0),
            (rgb(0xD6, 0xE7, 0xFF, opacity: opacity), 0.18),
            (rgb(0xA2, 0xC7, 0xFF, opacity: opacity), 0.5),
            (rgb(0x99, 0xCB, 0xF8, opacity: opacity), 0.8),
            (rgb(0xA2, 0xD2, 0xF7, opacity: opacity), 1),
        ])
    }

    @Test func customTintRamp() {
        let tint = HelpiiColorValue(red: 0.2, green: 0.4, blue: 0.6)
        let recipe = HelpiiGelRecipe(appearance: .primaryBlue, isHovered: false, isEnabled: true, tint: tint)
        expectStops(recipe.fill, [
            (HelpiiColorValue(red: 0.76, green: 0.82, blue: 0.88), 0),
            (HelpiiColorValue(red: 0.44, green: 0.58, blue: 0.72), 0.18),
            (tint, 0.5),
            (tint, 0.82),
            (HelpiiColorValue(red: 0.28, green: 0.46, blue: 0.64), 1),
        ])
    }

    // Base is lighten(0.4) when disabled.
    @Test func customTintDisabledLightensTheBase() {
        let tint = HelpiiColorValue(red: 0.2, green: 0.4, blue: 0.6)
        let recipe = HelpiiGelRecipe(appearance: .secondaryWhite, isHovered: false, isEnabled: false, tint: tint)
        let base = HelpiiColorValue(red: 0.52, green: 0.64, blue: 0.76)
        expectStops(recipe.fill, [
            (HelpiiColorValue(red: 0.856, green: 0.892, blue: 0.928), 0),
            (HelpiiColorValue(red: 0.664, green: 0.748, blue: 0.832), 0.18),
            (base, 0.5),
            (base, 0.82),
            (HelpiiColorValue(red: 0.568, green: 0.676, blue: 0.784), 1),
        ])
    }
}

@Suite struct GelStrokeTests {
    // Only secondaryOutline builds the white pair.
    @Test func primaryBlue() {
        let enabled = HelpiiGelRecipe(appearance: .primaryBlue, isHovered: true, isEnabled: true).stroke
        #expect(enabled == [rgb(0x22, 0x18, 0x98), rgb(0x22, 0x18, 0x98)])
        let disabled = HelpiiGelRecipe(appearance: .primaryBlue, isHovered: false, isEnabled: false).stroke
        #expect(disabled == [rgb(0x70, 0x87, 0xA3), rgb(0x70, 0x87, 0xA3)])
    }

    @Test func secondaryWhite() {
        let enabled = HelpiiGelRecipe(appearance: .secondaryWhite, isHovered: false, isEnabled: true).stroke
        #expect(enabled == [rgb(0x62, 0x62, 0x62), rgb(0x62, 0x62, 0x62)])
        let disabled = HelpiiGelRecipe(appearance: .secondaryWhite, isHovered: true, isEnabled: false).stroke
        #expect(disabled == [rgb(0x8C, 0x94, 0x9F), rgb(0x8C, 0x94, 0x9F)])
    }

    @Test(arguments: [(true, true, 0.38, 0.22), (false, true, 0.24, 0.12), (false, false, 0.12, 0.06), (true, false, 0.12, 0.06)])
    func secondaryOutline(hovered: Bool, enabled: Bool, top: Double, bottom: Double) {
        let stroke = HelpiiGelRecipe(appearance: .secondaryOutline, isHovered: hovered, isEnabled: enabled).stroke
        #expect(stroke.count == 2)
        #expect(sameColor(stroke[0], HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: top)))
        #expect(sameColor(stroke[1], HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: bottom)))
    }

    @Test func customTintTakesPrecedence() {
        let tint = HelpiiColorValue(red: 1, green: 0, blue: 0)
        let enabled = HelpiiGelRecipe(appearance: .primaryBlue, isHovered: false, isEnabled: true, tint: tint).stroke
        #expect(sameColor(enabled[0], HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.9)))
        #expect(sameColor(enabled[1], HelpiiColorValue(red: 0, green: 0, blue: 0, opacity: 0.22)))
        let disabled = HelpiiGelRecipe(appearance: .secondaryOutline, isHovered: true, isEnabled: false, tint: tint).stroke
        #expect(sameColor(disabled[0], HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.5)))
        #expect(sameColor(disabled[1], HelpiiColorValue(red: 0, green: 0, blue: 0, opacity: 0.22)))
    }

    @Test func strokeWidthIsOnePoint() {
        #expect(HelpiiGelRecipe.strokeWidth == 1)
    }
}

@Suite struct GelOverlayTests {
    // Items 2, 3 and 6.
    @Test func glazeOpacity() {
        #expect(HelpiiGelRecipe(appearance: .primaryBlue, isHovered: false, isEnabled: true).glazeOpacity == 1)
        #expect(HelpiiGelRecipe(appearance: .primaryBlue, isHovered: false, isEnabled: false).glazeOpacity == 0.2)
        #expect(HelpiiGelRecipe(appearance: .secondaryWhite, isHovered: true, isEnabled: true).glazeOpacity == 1)
        #expect(HelpiiGelRecipe(appearance: .secondaryOutline, isHovered: false, isEnabled: true).glazeOpacity == 0)
        #expect(HelpiiGelRecipe(appearance: .secondaryOutline, isHovered: false, isEnabled: false).glazeOpacity == 0)
    }

    @Test func sheenTopOpacity() {
        #expect(HelpiiGelRecipe(appearance: .primaryBlue, isHovered: true, isEnabled: true).sheenTopOpacity == 0.95)
        #expect(HelpiiGelRecipe(appearance: .primaryBlue, isHovered: false, isEnabled: true).sheenTopOpacity == 0.85)
        #expect(HelpiiGelRecipe(appearance: .primaryBlue, isHovered: true, isEnabled: false).sheenTopOpacity == 0.12)
    }

    @Test func sheenOverlayOpacity() {
        #expect(HelpiiGelRecipe(appearance: .primaryBlue, isHovered: false, isEnabled: true).sheenOverlayOpacity == 1)
        #expect(HelpiiGelRecipe(appearance: .secondaryWhite, isHovered: false, isEnabled: false).sheenOverlayOpacity == 1)
        #expect(HelpiiGelRecipe(appearance: .secondaryOutline, isHovered: false, isEnabled: true).sheenOverlayOpacity == 0.12)
    }

    @Test func surfaceOpacity() {
        for appearance in HelpiiGelButtonAppearance.allCases {
            #expect(HelpiiGelRecipe(appearance: appearance, isHovered: false, isEnabled: true).surfaceOpacity == 1)
            #expect(HelpiiGelRecipe(appearance: appearance, isHovered: false, isEnabled: false).surfaceOpacity == 0.8)
        }
    }
}

@Suite struct GelButtonTableTests {
    // Padding by size flag, compact wins over large.
    @Test func paddingBySize() {
        let regular = HelpiiGelButtonMetrics(isCompact: false, isLarge: false, labelFontSize: nil)
        #expect(regular.horizontalPadding == 15)
        #expect(regular.verticalPadding == 8)
        let large = HelpiiGelButtonMetrics(isCompact: false, isLarge: true, labelFontSize: nil)
        #expect(large.horizontalPadding == 22)
        #expect(large.verticalPadding == 12)
        let compact = HelpiiGelButtonMetrics(isCompact: true, isLarge: false, labelFontSize: nil)
        #expect(compact.horizontalPadding == 11)
        #expect(compact.verticalPadding == 4.5)
        let both = HelpiiGelButtonMetrics(isCompact: true, isLarge: true, labelFontSize: nil)
        #expect(both.horizontalPadding == 11)
    }

    @Test func fontSizes() {
        let regular = HelpiiGelButtonMetrics(isCompact: false, isLarge: false, labelFontSize: nil)
        #expect(regular.textFontSize == 12.5)
        #expect(regular.iconFontSize == 10.5)
        let large = HelpiiGelButtonMetrics(isCompact: false, isLarge: true, labelFontSize: nil)
        #expect(large.textFontSize == 14)
        #expect(large.iconFontSize == 13)
        let compact = HelpiiGelButtonMetrics(isCompact: true, isLarge: false, labelFontSize: nil)
        #expect(compact.textFontSize == 11)
        #expect(compact.iconFontSize == 8.5)
        let custom = HelpiiGelButtonMetrics(isCompact: true, isLarge: true, labelFontSize: 20)
        #expect(custom.textFontSize == 20)
        #expect(close(custom.iconFontSize, 18.6, tolerance: 0.001))
    }

    @Test func defaultCornerRadius() {
        #expect(HelpiiGelButton.defaultCornerRadius == 15)
    }

    // Home-window lists #221898 and #626262 as label colors; in the code they are the stroke colors above.
    @Test func labelPaint() {
        for appearance in [HelpiiGelButtonAppearance.primaryBlue, .secondaryWhite] {
            let enabled = HelpiiGelButtonLabelPaint(appearance: appearance, isEnabled: true)
            #expect(enabled.label == rgb(0, 0, 0))
            #expect(enabled.labelShadowOpacity == 0.8)
            #expect(enabled.dropShadowOpacity == 0.11)
            let disabled = HelpiiGelButtonLabelPaint(appearance: appearance, isEnabled: false)
            #expect(disabled.label == rgb(0x34, 0x45, 0x5A))
            #expect(disabled.labelShadowOpacity == 0.18)
            #expect(disabled.dropShadowOpacity == 0.03)
        }
        let outline = HelpiiGelButtonLabelPaint(appearance: .secondaryOutline, isEnabled: true)
        #expect(sameColor(outline.label, HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.86)))
        #expect(outline.labelShadowOpacity == 0)
        #expect(outline.dropShadowOpacity == 0)
        let outlineDisabled = HelpiiGelButtonLabelPaint(appearance: .secondaryOutline, isEnabled: false)
        #expect(sameColor(outlineDisabled.label, HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.4)))
    }
}

@Suite struct GelSwitchTableTests {
    @Test func constants() {
        #expect(HelpiiGelSwitchMetrics.trackWidth == 46)
        #expect(HelpiiGelSwitchMetrics.trackHeight == 24)
        #expect(HelpiiGelSwitchMetrics.knobInset == 3)
        #expect(HelpiiGelSwitchMetrics.knobDiameter == 18)
        #expect(HelpiiGelSwitchMetrics.pressedKnobWidth == 23)
        #expect(HelpiiGelSwitchMetrics.toggleSpringResponse == 0.28)
        #expect(HelpiiGelSwitchMetrics.pressSpringResponse == 0.18)
    }

    // Travel = track - knob - 2*inset, offset only when on.
    @Test func knobGeometry() {
        let onRest = HelpiiGelSwitchMetrics(isOn: true, isHovered: false, isPressed: false, isEnabled: true)
        #expect(onRest.knobWidth == 18)
        #expect(onRest.knobTravel == 22)
        #expect(onRest.knobOffset == 22)
        let onPressed = HelpiiGelSwitchMetrics(isOn: true, isHovered: false, isPressed: true, isEnabled: true)
        #expect(onPressed.knobWidth == 23)
        #expect(onPressed.knobOffset == 17)
        let offPressed = HelpiiGelSwitchMetrics(isOn: false, isHovered: false, isPressed: true, isEnabled: true)
        #expect(offPressed.knobWidth == 23)
        #expect(offPressed.knobOffset == 0)
    }

    @Test func paintValues() {
        let on = HelpiiGelSwitchMetrics(isOn: true, isHovered: false, isPressed: false, isEnabled: true)
        #expect(on.trackOpacityOfInk == 1)
        #expect(on.gelOpacity == 1)
        #expect(on.borderOpacityOfInk == 0)
        #expect(on.knobShadowOpacity == 0.18)
        #expect(on.glowOpacityOfInk == 0)
        #expect(on.overallOpacity == 1)
        let off = HelpiiGelSwitchMetrics(isOn: false, isHovered: true, isPressed: false, isEnabled: false)
        #expect(off.trackOpacityOfInk == 0.16)
        #expect(off.gelOpacity == 0.16)
        #expect(off.borderOpacityOfInk == 0.1)
        #expect(off.knobShadowOpacity == 0.08)
        #expect(off.glowOpacityOfInk == 0)
        #expect(off.overallOpacity == 0.45)
        let hoveredOn = HelpiiGelSwitchMetrics(isOn: true, isHovered: true, isPressed: false, isEnabled: true)
        #expect(hoveredOn.glowOpacityOfInk == 0.25)
    }
}
