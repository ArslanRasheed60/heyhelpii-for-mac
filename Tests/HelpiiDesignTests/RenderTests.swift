import AppKit
import SwiftUI
import Testing
@testable import HelpiiDesign

private func opaque(_ red: Int, _ green: Int, _ blue: Int) -> HelpiiColorValue {
    rgb(red, green, blue)
}

/// Composites `color` at `opacity` over `backdrop`, the value a pixel should read.
private func over(_ color: HelpiiColorValue, _ opacity: Double, on backdrop: Double) -> HelpiiColorValue {
    HelpiiColorValue(
        red: color.red * opacity + backdrop * (1 - opacity),
        green: color.green * opacity + backdrop * (1 - opacity),
        blue: color.blue * opacity + backdrop * (1 - opacity)
    )
}

private let pixelTolerance = 0.012

/// Pixels of real SwiftUI renders.
@MainActor
@Suite struct GelSurfaceRenderTests {
    private func surface(
        _ appearance: HelpiiGelButtonAppearance,
        hovered: Bool = false,
        enabled: Bool = true,
        tint: Color? = nil
    ) -> some View {
        HelpiiGelSurface(shape: Rectangle(), appearance: appearance, isHovered: hovered, tint: tint)
            .frame(width: 80, height: 40)
            .environment(\.isEnabled, enabled)
    }

    @Test func primaryFillStopsAppearInOrder() {
        let image = render(surface(.primaryBlue))
        // Location 0.5 at the center, clear of every overlay.
        #expect(sameColor(image.color(x: 40, y: 20), opaque(0xA2, 0xC7, 0xFF), tolerance: pixelTolerance))
        // Location 0.18 beside the sheen, which is inset 12.
        #expect(sameColor(image.color(x: 6, y: 7.2), opaque(0xD6, 0xE7, 0xFF), tolerance: pixelTolerance))
        // Location 0.8 beside the rim, which is inset 4.
        #expect(sameColor(image.color(x: 2, y: 32), opaque(0x99, 0xCB, 0xF8), tolerance: pixelTolerance))
    }

    @Test func secondaryWhiteFill() {
        let image = render(surface(.secondaryWhite))
        // Between 0.42 #EDEDED and 1 #E4E4E4, at 0.5.
        let expected = 237.0 + (228.0 - 237.0) * ((0.5 - 0.42) / 0.58)
        #expect(close(image.color(x: 40, y: 20).red, expected / 255, tolerance: pixelTolerance))
    }

    @Test func primaryStrokeIsTheDarkBlueRim() {
        let image = render(surface(.primaryBlue), scale: 8)
        #expect(sameColor(image.color(x: 40, y: 0.2), opaque(0x22, 0x18, 0x98), tolerance: pixelTolerance))
        #expect(sameColor(image.color(x: 40, y: 39.8), opaque(0x22, 0x18, 0x98), tolerance: pixelTolerance))
    }

    @Test func secondaryWhiteStrokeIsGray() {
        let image = render(surface(.secondaryWhite), scale: 8)
        #expect(sameColor(image.color(x: 40, y: 0.2), opaque(0x62, 0x62, 0x62), tolerance: pixelTolerance))
    }

    @Test func outlineStrokeFadesFromTopToBottom() {
        let image = render(surface(.secondaryOutline), scale: 8)
        let top = image.color(x: 40, y: 0.2).red
        let bottom = image.color(x: 40, y: 39.8).red
        // The hairline lies over the 0.08 fill: #EDF4FF at the top, #A2D2F7 at the bottom.
        #expect(close(top, 0.24 + (1 - 0.24) * (0xED / 255.0) * 0.08, tolerance: pixelTolerance))
        #expect(close(bottom, 0.12 + (1 - 0.12) * (0xA2 / 255.0) * 0.08, tolerance: pixelTolerance))
    }

    // The outline fill keeps the primary colors. White at the same opacity would read gray, with equal channels.
    @Test func outlineFillIsTintedNotWhite() {
        let image = render(surface(.secondaryOutline))
        #expect(sameColor(image.color(x: 40, y: 20), over(opaque(0xA2, 0xC7, 0xFF), 0.08, on: 0), tolerance: 0.006))
        let hovered = render(surface(.secondaryOutline, hovered: true))
        #expect(sameColor(hovered.color(x: 40, y: 20), over(opaque(0xA2, 0xC7, 0xFF), 0.16, on: 0), tolerance: 0.006))
    }

    @Test func disabledSurfaceUsesItsOwnStopsAtEightyPercent() {
        let image = render(surface(.primaryBlue, enabled: false), backdrop: .white)
        #expect(sameColor(image.color(x: 40, y: 20), over(opaque(0x9F, 0xB5, 0xD0), 0.8, on: 1), tolerance: pixelTolerance))
    }

    // Sheen capsule height 7, top 3, inset 12, white A fading to 0.02.
    @Test func sheenSitsWhereTheContractPutsIt() {
        let image = render(surface(.primaryBlue))
        let base = image.color(x: 6, y: 4).red
        #expect(image.color(x: 40, y: 3.5).red > base + 0.05)
        #expect(close(image.color(x: 40, y: 11).red, image.color(x: 6, y: 11).red, tolerance: pixelTolerance))
        #expect(close(image.color(x: 40, y: 2).red, image.color(x: 6, y: 2).red, tolerance: pixelTolerance))
    }

    @Test func hoverBrightensTheSheen() {
        let rest = render(surface(.primaryBlue)).color(x: 40, y: 3.5).red
        let hovered = render(surface(.primaryBlue, hovered: true)).color(x: 40, y: 3.5).red
        #expect(hovered > rest + 0.003)
    }

    // home-window "rim": #435A87 inner line, height 12, inset 4, bottom 2. Absent on outline.
    @Test func rimDarkensTheBottomExceptOnOutline() {
        let primary = render(surface(.primaryBlue))
        #expect(primary.color(x: 40, y: 34).red < primary.color(x: 2, y: 34).red - 0.02)
        let outline = render(surface(.secondaryOutline))
        #expect(close(outline.color(x: 40, y: 34).red, outline.color(x: 2, y: 34).red, tolerance: 0.004))
    }

    // Tint ramp: the base color at 0.5.
    @Test func customTintReplacesTheFill() {
        let image = render(surface(.primaryBlue, tint: Color(.sRGB, red: 0.2, green: 0.4, blue: 0.6)))
        #expect(sameColor(image.color(x: 40, y: 20), HelpiiColorValue(red: 0.2, green: 0.4, blue: 0.6), tolerance: pixelTolerance))
    }

    @Test func clipsToItsShape() {
        let image = render(HelpiiGelSurface(shape: Circle()).frame(width: 40, height: 40), scale: 2)
        #expect(sameColor(image.color(x: 2, y: 2), opaque(0, 0, 0), tolerance: pixelTolerance))
        #expect(image.color(x: 20, y: 20).blue > 0.8)
    }
}

@MainActor
@Suite struct GelMarkRenderTests {
    // Outer #221898 hairline 0.6, primary ring 3, inner white@0.6 hairline at inset 2.4.
    @Test func selectionRingLayers() {
        let image = render(HelpiiGelSelection(shape: Rectangle()).frame(width: 40, height: 40), scale: 10)
        #expect(sameColor(image.color(x: 20, y: 0.3), opaque(0x22, 0x18, 0x98), tolerance: pixelTolerance))
        // Between the hairlines the ring shows the top of the primary ramp.
        let ring = image.color(x: 20, y: 1.5)
        #expect(ring.blue > 0.95 && ring.red > 0.85)
        // The inner hairline brightens the ring.
        #expect(image.color(x: 20, y: 2.7).red > ring.red - 0.01)
        // Inside the 3 pt ring the shape is empty.
        #expect(sameColor(image.color(x: 20, y: 4), opaque(0, 0, 0), tolerance: pixelTolerance))
        #expect(sameColor(image.color(x: 20, y: 20), opaque(0, 0, 0), tolerance: pixelTolerance))
    }

    // A black glyph on a primary gel disc.
    @Test func checkmarkIsBlackOnGel() {
        let image = render(HelpiiGelCheckmark(size: 20), scale: 4)
        var darkest = 1.0
        for x in stride(from: CGFloat(5), to: 15, by: 0.5) {
            for y in stride(from: CGFloat(5), to: 15, by: 0.5) {
                darkest = min(darkest, image.color(x: x, y: y).red)
            }
        }
        #expect(darkest < 0.15)
        #expect(image.color(x: 10, y: 3).blue > 0.8)
        #expect(sameColor(image.color(x: 0.5, y: 0.5), opaque(0, 0, 0), tolerance: pixelTolerance))
    }
}

@MainActor
@Suite struct GelSwitchRenderTests {
    private func gelSwitch(isOn: Bool, enabled: Bool = true) -> some View {
        HelpiiGelSwitch(isOn: .constant(isOn)).environment(\.isEnabled, enabled)
    }

    // The on knob is `canvas`, 18 wide, centered 34 from the left once it has travelled 22.
    @Test func onKnobIsCanvasAtTheTrailingEnd() {
        let dark = render(gelSwitch(isOn: true), colorScheme: .dark, backdrop: .gray)
        #expect(sameColor(dark.color(x: 34, y: 12), opaque(0, 0, 0), tolerance: pixelTolerance))
        let light = render(gelSwitch(isOn: true), colorScheme: .light, backdrop: .gray)
        #expect(sameColor(light.color(x: 34, y: 12), HelpiiColorValue(red: 0.956, green: 0.956, blue: 0.964), tolerance: pixelTolerance))
        // The leading end shows the gel track.
        #expect(dark.color(x: 12, y: 12).blue > 0.8)
        #expect(light.color(x: 12, y: 12).blue > 0.8)
    }

    // The off knob is ink@0.65 at the leading end.
    @Test func offKnobIsInkAtTheLeadingEnd() {
        let dark = render(gelSwitch(isOn: false), colorScheme: .dark)
        #expect(dark.color(x: 12, y: 12).red > 0.65)
        #expect(dark.color(x: 34, y: 12).red < 0.3)
        let light = render(gelSwitch(isOn: false), colorScheme: .light, backdrop: .white)
        #expect(light.color(x: 12, y: 12).red < 0.4)
        #expect(light.color(x: 34, y: 12).red > 0.7)
    }

    @Test func disabledDims() {
        let knob = render(gelSwitch(isOn: true), colorScheme: .light, backdrop: .black).color(x: 34, y: 12).red
        let image = render(gelSwitch(isOn: true, enabled: false), colorScheme: .light, backdrop: .black)
        let track = image.color(x: 12, y: 12).red
        #expect(close(image.color(x: 34, y: 12).red, knob * 0.45 + track * 0.55, tolerance: pixelTolerance))
    }

    // Capsule track: the corners are empty.
    @Test func trackIsACapsule() {
        let image = render(gelSwitch(isOn: true), colorScheme: .dark)
        #expect(sameColor(image.color(x: 0.5, y: 0.5), opaque(0, 0, 0), tolerance: pixelTolerance))
        #expect(image.color(x: 23, y: 0.5).blue > 0.3)
    }
}

@MainActor
@Suite struct SettingsRenderTests {
    // settings "Group": fill ink@.05, stroke ink@.06 width 1, radius 14, both appearances.
    @Test func groupCardInDark() {
        let image = render(HomeSpaceSettingsGroup { Color.clear.frame(width: 100, height: 60) }, colorScheme: .dark)
        #expect(close(image.color(x: 50, y: 30).red, 0.05, tolerance: 0.008))
        // The stroke sits over the fill and inside the shape.
        let stroked = 0.05 + (1 - 0.05) * 0.06
        #expect(close(image.color(x: 50, y: 0.5).red, stroked, tolerance: 0.01))
        #expect(close(image.color(x: 0.5, y: 0.5).red, 0, tolerance: 0.004))
    }

    @Test func groupCardInLight() {
        let image = render(HomeSpaceSettingsGroup { Color.clear.frame(width: 100, height: 60) }, colorScheme: .light, backdrop: .white)
        #expect(close(image.color(x: 50, y: 30).red, 0.95, tolerance: 0.008))
    }

    // settings "Row divider": ink@.06, leading inset 14.
    @Test func dividerInset() {
        let image = render(HomeSpaceSettingsRowDivider().frame(width: 100), colorScheme: .dark)
        #expect(close(image.color(x: 5, y: 0.5).red, 0, tolerance: 0.004))
        #expect(close(image.color(x: 50, y: 0.5).red, 0.06, tolerance: 0.006))
        let custom = render(HomeSpaceSettingsRowDivider(leadingInset: 40).frame(width: 100), colorScheme: .dark)
        #expect(close(custom.color(x: 30, y: 0.5).red, 0, tolerance: 0.004))
    }

    // settings "Chip": selected ink, selected gel, resting ink@.07.
    @Test func chipBackgrounds() {
        let resting = render(HomeSpaceSettingsChip("1x", isSelected: false) {}, colorScheme: .dark)
        #expect(close(resting.color(x: 6, y: resting.pointSize.height / 2).red, 0.07, tolerance: 0.008))
        let selected = render(HomeSpaceSettingsChip("1x", isSelected: true) {}, colorScheme: .dark)
        #expect(selected.color(x: 6, y: selected.pointSize.height / 2).red > 0.98)
        let gel = render(HomeSpaceSettingsChip("1x", isSelected: true, usesGelSelection: true) {}, colorScheme: .dark)
        let gelPixel = gel.color(x: 6, y: gel.pointSize.height / 2)
        #expect(gelPixel.blue > 0.85 && gelPixel.red < 0.85)
    }

    // Pill fill table on black.
    @Test func pillBackgrounds() {
        let plain = render(HomeSpaceSettingsPillButton("Go") {}, colorScheme: .dark)
        #expect(close(plain.color(x: 6, y: plain.pointSize.height / 2).red, 0.08, tolerance: 0.008))
        let prominent = render(HomeSpaceSettingsPillButton("Go", isProminent: true) {}, colorScheme: .dark)
        #expect(prominent.color(x: 6, y: prominent.pointSize.height / 2).red > 0.98)
        let warning = render(HomeSpaceSettingsPillButton("Go", isWarning: true) {}, colorScheme: .dark)
        let pixel = warning.color(x: 6, y: warning.pointSize.height / 2)
        #expect(sameColor(pixel, over(HelpiiColorValue(red: 1, green: 0.75, blue: 0.35), 0.12, on: 0), tolerance: 0.008))
    }

    // settings "Search field": RoundedRectangle(9), ink@.07.
    @Test func searchFieldFill() {
        let renderer = ImageRenderer(
            content: RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(HomeSpaceTheme.ink.opacity(0.07))
                .frame(width: 100, height: 30)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 2
        let image = RenderedImage(bitmap: NSBitmapImageRep(cgImage: renderer.cgImage!), scale: 2)
        #expect(close(image.color(x: 50, y: 15).red, 0.07, tolerance: 0.008))
    }

    // settings "Avatar disc": Circle ink@.12 under the initial.
    @Test func avatarDisc() {
        let image = render(HomeSpaceAccountAvatarDisc(size: 40, initial: ""), colorScheme: .dark)
        #expect(close(image.color(x: 20, y: 4).red, 0.12, tolerance: 0.008))
        #expect(close(image.color(x: 1, y: 1).red, 0, tolerance: 0.004))
    }
}

@MainActor
@Suite struct ButtonRenderTests {
    // Resting fills at a point inside the padding, away from the label.
    @Test func dsRestingFills() {
        func pixel<S: ButtonStyle>(_ style: S) -> HelpiiColorValue {
            let image = render(Button {} label: { Text("Save") }.buttonStyle(style))
            return image.color(x: 8, y: image.pointSize.height / 2)
        }
        #expect(sameColor(pixel(DSPrimaryButtonStyle()), opaque(0x25, 0x63, 0xEB), tolerance: pixelTolerance))
        #expect(sameColor(pixel(DSSecondaryButtonStyle()), opaque(0x26, 0x27, 0x2D), tolerance: pixelTolerance))
        #expect(sameColor(pixel(DSTertiaryButtonStyle()), opaque(0, 0, 0), tolerance: pixelTolerance))
        #expect(sameColor(pixel(DSOutlinedButtonStyle()), opaque(0x1F, 0x20, 0x25), tolerance: pixelTolerance))
        #expect(sameColor(pixel(DSDestructiveButtonStyle()), over(opaque(0xE5, 0x48, 0x4D), 0.1, on: 0), tolerance: 0.008))
    }

    @Test func dsIconRestingFill() {
        let image = renderHosted(Button {} label: { Image(systemName: "xmark") }.buttonStyle(DSIconButtonStyle(size: 32)))
        #expect(sameColor(image.color(x: 6, y: 16), opaque(0x26, 0x27, 0x2D), tolerance: pixelTolerance))
        #expect(sameColor(image.color(x: 1, y: 1), opaque(0, 0, 0), tolerance: pixelTolerance))
    }

    // A capsule gel behind the label, enabled and disabled.
    @Test func gelActionSurface() {
        let style = NotchGelActionButtonStyle(appearance: .secondaryWhite, height: 30, minimumWidth: 100)
        let image = render(Button {} label: { Text("Go") }.buttonStyle(style), backdrop: .black)
        #expect(close(image.color(x: 8, y: 15).red, 236 / 255, tolerance: 0.02))
        #expect(close(image.color(x: 1, y: 1).red, 0, tolerance: 0.01))
    }

    // Drop shadow black@0.11, radius 5, y 4, none on outline.
    @Test func gelButtonDropShadow() {
        func belowButton(_ appearance: HelpiiGelButtonAppearance) -> Double {
            let image = render(
                HelpiiGelButton("Save", appearance: appearance) {}.padding(20),
                backdrop: .white
            )
            let size = image.pointSize
            return image.color(x: size.width / 2, y: size.height - 18).red
        }
        #expect(belowButton(.primaryBlue) < 0.99)
        #expect(belowButton(.secondaryOutline) > 0.995)
    }
}
