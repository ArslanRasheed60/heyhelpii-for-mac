import Foundation
import Testing
@testable import HelpiiDesign

@Suite struct SettingsHoverTests {
    private func white(_ opacity: Double) -> HelpiiColorValue {
        HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: opacity)
    }

    private func black(_ opacity: Double) -> HelpiiColorValue {
        HelpiiColorValue(red: 0, green: 0, blue: 0, opacity: opacity)
    }

    // Hover role table.
    @Test func surfaceRole() {
        let style = HelpiiSettingsHoverStyle(role: .surface, isActive: true, reduceMotion: false)
        #expect(sameColor(style.fill, white(0.045)))
        #expect(sameColor(style.stroke, white(0.12)))
        #expect(sameColor(style.shadowColor, black(0.18)))
        #expect(style.shadowRadius == 6)
        #expect(style.shadowY == 2)
        #expect(close(Double(style.scale), 1.004))
    }

    @Test func selectorRole() {
        let style = HelpiiSettingsHoverStyle(role: .selector, isActive: true, reduceMotion: false)
        #expect(sameColor(style.fill, rgb(0x3B, 0x82, 0xF6, opacity: 0.075)))
        #expect(sameColor(style.stroke, rgb(0x25, 0x63, 0xEB, opacity: 0.28)))
        #expect(sameColor(style.shadowColor, black(0.18)))
        #expect(style.shadowRadius == 6)
        #expect(style.shadowY == 2)
        #expect(close(Double(style.scale), 1.004))
    }

    @Test func primaryRole() {
        let style = HelpiiSettingsHoverStyle(role: .primary, isActive: true, reduceMotion: false)
        #expect(sameColor(style.fill, white(0.075)))
        #expect(sameColor(style.stroke, white(0.24)))
        #expect(sameColor(style.shadowColor, rgb(0x25, 0x63, 0xEB, opacity: 0.22)))
        #expect(style.shadowRadius == 8)
        #expect(style.shadowY == 2)
        #expect(close(Double(style.scale), 1.004))
    }

    @Test func destructiveRole() {
        let style = HelpiiSettingsHoverStyle(role: .destructive, isActive: true, reduceMotion: false)
        #expect(sameColor(style.fill, rgb(0xE5, 0x48, 0x4D, opacity: 0.08)))
        #expect(sameColor(style.stroke, rgb(0xE5, 0x48, 0x4D, opacity: 0.38)))
        #expect(sameColor(style.shadowColor, rgb(0xE5, 0x48, 0x4D, opacity: 0.12)))
        #expect(style.shadowRadius == 6)
        #expect(style.shadowY == 2)
        #expect(close(Double(style.scale), 1.004))
    }

    @Test func iconRole() {
        let style = HelpiiSettingsHoverStyle(role: .icon, isActive: true, reduceMotion: false)
        #expect(sameColor(style.fill, white(0.06)))
        #expect(sameColor(style.stroke, white(0.14)))
        #expect(sameColor(style.shadowColor, black(0.18)))
        #expect(style.shadowRadius == 5)
        #expect(style.shadowY == 1)
        #expect(close(Double(style.scale), 1.025))
    }

    @Test(arguments: HelpiiSettingsHoverRole.allCases)
    func inactiveIsInvisible(_ role: HelpiiSettingsHoverRole) {
        let style = HelpiiSettingsHoverStyle(role: role, isActive: false, reduceMotion: false)
        #expect(style.fill.opacity == 0)
        #expect(style.stroke.opacity == 0)
        #expect(style.shadowColor.opacity == 0)
        #expect(style.strokeWidth == 0)
        #expect(style.scale == 1)
        #expect(HelpiiSettingsHoverStyle(role: role, isActive: true, reduceMotion: false).strokeWidth == 0.8)
    }

    @Test(arguments: HelpiiSettingsHoverRole.allCases)
    func reduceMotionSuppressesScaleOnly(_ role: HelpiiSettingsHoverRole) {
        let moving = HelpiiSettingsHoverStyle(role: role, isActive: true, reduceMotion: false)
        let still = HelpiiSettingsHoverStyle(role: role, isActive: true, reduceMotion: true)
        #expect(still.scale == 1)
        #expect(still.fill == moving.fill)
        #expect(still.stroke == moving.stroke)
        #expect(still.shadowColor == moving.shadowColor)
    }

    @Test func animationDuration() {
        #expect(HelpiiSettingsHoverStyle.animationDuration(reduceMotion: false) == 0.15)
        #expect(HelpiiSettingsHoverStyle.animationDuration(reduceMotion: true) == 0.01)
    }
}

@Suite struct PointerCursorStateTests {
    // The hand shows while any control is active, the arrow returns when the set empties.
    @Test func handStaysWhileAnyControlIsActive() {
        var state = HomeSpacePointerCursorState()
        let first = UUID()
        let second = UUID()
        #expect(state.update(active: true, controlID: first) == .pointingHand)
        #expect(state.update(active: true, controlID: second) == .pointingHand)
        #expect(state.update(active: false, controlID: first) == .pointingHand)
        #expect(state.update(active: false, controlID: second) == .arrow)
    }

    @Test func releasingAnUnknownControlShowsTheArrow() {
        var state = HomeSpacePointerCursorState()
        #expect(state.update(active: false, controlID: UUID()) == .arrow)
    }

    @Test func aControlRegistersOnce() {
        var state = HomeSpacePointerCursorState()
        let control = UUID()
        _ = state.update(active: true, controlID: control)
        _ = state.update(active: true, controlID: control)
        #expect(state.update(active: false, controlID: control) == .arrow)
    }
}

@Suite struct DSButtonPaintTests {
    // Button table and.
    @Test func primaryFill() {
        #expect(sameColor(DSButtonPaint.primaryFill(isPressed: false, isHovered: false), rgb(0x25, 0x63, 0xEB)))
        #expect(sameColor(DSButtonPaint.primaryFill(isPressed: false, isHovered: true), rgb(0x1D, 0x4E, 0xD8)))
        // Press: accent hover with a 0.12 mix toward white, whether hovered or not.
        let mixed = HelpiiColorValue(
            red: Double(0x1D) / 255 + (1 - Double(0x1D) / 255) * 0.12,
            green: Double(0x4E) / 255 + (1 - Double(0x4E) / 255) * 0.12,
            blue: Double(0xD8) / 255 + (1 - Double(0xD8) / 255) * 0.12
        )
        #expect(sameColor(DSButtonPaint.primaryFill(isPressed: true, isHovered: false), mixed))
        #expect(sameColor(DSButtonPaint.primaryFill(isPressed: true, isHovered: true), mixed))
    }

    @Test func secondaryFill() {
        #expect(sameColor(DSButtonPaint.secondaryFill(isPressed: true, isHovered: false), rgb(0x36, 0x37, 0x3F)))
        #expect(sameColor(DSButtonPaint.secondaryFill(isPressed: false, isHovered: true), rgb(0x2E, 0x2F, 0x36)))
        #expect(sameColor(DSButtonPaint.secondaryFill(isPressed: false, isHovered: false), rgb(0x26, 0x27, 0x2D)))
    }

    @Test func tertiary() {
        #expect(sameColor(DSButtonPaint.tertiaryFill(isPressed: true, isHovered: false), rgb(0x2E, 0x2F, 0x36)))
        #expect(sameColor(DSButtonPaint.tertiaryFill(isPressed: false, isHovered: true), rgb(0x26, 0x27, 0x2D)))
        #expect(DSButtonPaint.tertiaryFill(isPressed: false, isHovered: false).opacity == 0)
        #expect(sameColor(DSButtonPaint.tertiaryText(isPressed: true, isHovered: false), rgb(0x1D, 0x4E, 0xD8)))
        #expect(sameColor(DSButtonPaint.tertiaryText(isPressed: false, isHovered: true), rgb(0x60, 0xA5, 0xFA)))
        #expect(sameColor(DSButtonPaint.tertiaryText(isPressed: false, isHovered: false), rgb(0x90, 0x93, 0xA0)))
    }

    @Test func textStyle() {
        #expect(sameColor(DSButtonPaint.textStyleColor(isPressed: false, isHovered: false), rgb(0x5C, 0x5E, 0x6A)))
        #expect(sameColor(DSButtonPaint.textStyleColor(isPressed: false, isHovered: true), rgb(0xEC, 0xEC, 0xEF)))
        #expect(sameColor(DSButtonPaint.textStyleColor(isPressed: true, isHovered: false), rgb(0xEC, 0xEC, 0xEF)))
    }

    @Test func outlined() {
        #expect(sameColor(DSButtonPaint.outlinedFill(isPressed: true, isHovered: false), rgb(0x2E, 0x2F, 0x36)))
        #expect(sameColor(DSButtonPaint.outlinedFill(isPressed: false, isHovered: true), rgb(0x26, 0x27, 0x2D)))
        #expect(sameColor(DSButtonPaint.outlinedFill(isPressed: false, isHovered: false), rgb(0x1F, 0x20, 0x25)))
        let strong = HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.14)
        let subtle = HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.08)
        #expect(sameColor(DSButtonPaint.outlinedStroke(isPressed: false, isHovered: true), strong))
        #expect(sameColor(DSButtonPaint.outlinedStroke(isPressed: true, isHovered: false), strong))
        #expect(sameColor(DSButtonPaint.outlinedStroke(isPressed: false, isHovered: false), subtle))
    }

    @Test func destructive() {
        #expect(sameColor(DSButtonPaint.destructiveFill(isPressed: true, isHovered: false), rgb(0xE5, 0x48, 0x4D, opacity: 0.4)))
        #expect(sameColor(DSButtonPaint.destructiveFill(isPressed: false, isHovered: true), rgb(0xE5, 0x48, 0x4D, opacity: 0.3)))
        #expect(sameColor(DSButtonPaint.destructiveFill(isPressed: false, isHovered: false), rgb(0xE5, 0x48, 0x4D, opacity: 0.1)))
        #expect(sameColor(DSButtonPaint.destructiveStroke(isPressed: true, isHovered: false), rgb(0xE5, 0x48, 0x4D, opacity: 0.4)))
        #expect(sameColor(DSButtonPaint.destructiveStroke(isPressed: false, isHovered: true), rgb(0xE5, 0x48, 0x4D, opacity: 0.4)))
        #expect(sameColor(DSButtonPaint.destructiveStroke(isPressed: false, isHovered: false), rgb(0xE5, 0x48, 0x4D, opacity: 0.15)))
        #expect(sameColor(DSButtonPaint.destructiveText(isPressed: false, isHovered: false), rgb(0xFF, 0x63, 0x69)))
        #expect(sameColor(DSButtonPaint.destructiveText(isPressed: true, isHovered: false), rgb(255, 255, 255)))
        #expect(sameColor(DSButtonPaint.destructiveText(isPressed: false, isHovered: true), rgb(255, 255, 255)))
    }

    @Test func iconPlain() {
        #expect(sameColor(DSButtonPaint.iconForeground(isPressed: false, isHovered: false, isDestructiveOnHover: false), rgb(0x90, 0x93, 0xA0)))
        #expect(sameColor(DSButtonPaint.iconForeground(isPressed: false, isHovered: true, isDestructiveOnHover: false), rgb(0xEC, 0xEC, 0xEF)))
        #expect(sameColor(DSButtonPaint.iconForeground(isPressed: true, isHovered: false, isDestructiveOnHover: false), rgb(0xEC, 0xEC, 0xEF)))
        #expect(sameColor(DSButtonPaint.iconFill(isPressed: true, isHovered: false, isDestructiveOnHover: false), rgb(0x36, 0x37, 0x3F)))
        #expect(sameColor(DSButtonPaint.iconFill(isPressed: false, isHovered: true, isDestructiveOnHover: false), rgb(0x2E, 0x2F, 0x36)))
        #expect(sameColor(DSButtonPaint.iconFill(isPressed: false, isHovered: false, isDestructiveOnHover: false), rgb(0x26, 0x27, 0x2D)))
        #expect(sameColor(
            DSButtonPaint.iconStroke(isPressed: false, isHovered: true, isDestructiveOnHover: false),
            HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.14)
        ))
        #expect(sameColor(
            DSButtonPaint.iconStroke(isPressed: false, isHovered: false, isDestructiveOnHover: false),
            HelpiiColorValue(red: 1, green: 1, blue: 1, opacity: 0.04)
        ))
    }

    @Test func iconDestructiveOnHover() {
        #expect(sameColor(DSButtonPaint.iconForeground(isPressed: false, isHovered: true, isDestructiveOnHover: true), rgb(255, 255, 255)))
        #expect(sameColor(DSButtonPaint.iconForeground(isPressed: false, isHovered: false, isDestructiveOnHover: true), rgb(0x90, 0x93, 0xA0)))
        #expect(sameColor(DSButtonPaint.iconFill(isPressed: true, isHovered: true, isDestructiveOnHover: true), rgb(0xE5, 0x48, 0x4D, opacity: 0.4)))
        #expect(sameColor(DSButtonPaint.iconFill(isPressed: false, isHovered: true, isDestructiveOnHover: true), rgb(0xE5, 0x48, 0x4D, opacity: 0.3)))
        #expect(sameColor(DSButtonPaint.iconFill(isPressed: false, isHovered: false, isDestructiveOnHover: true), rgb(0x26, 0x27, 0x2D)))
        #expect(sameColor(DSButtonPaint.iconStroke(isPressed: false, isHovered: true, isDestructiveOnHover: true), rgb(0xE5, 0x48, 0x4D, opacity: 0.3)))
    }

    @Test func iconTooltipTiming() {
        #expect(DSIconButtonStyle.tooltipShowDelay == 0.6)
        #expect(DSIconButtonStyle.tooltipShowDuration == 0.15)
        #expect(DSIconButtonStyle.tooltipHideDuration == 0.1)
        #expect(DSIconButtonStyle.tooltipOffsetY(size: 32) == -36)
    }

    @Test func iconConstants() {
        #expect(DSIconButtonStyle.iconFontScale == 0.43)
        #expect(DSIconButtonStyle.pressedScale == 0.93)
    }
}

@Suite struct NotchPressStyleTests {
    @Test func chromePress() {
        #expect(NotchChromePressButtonStyle.pressedScale == 0.96)
        #expect(NotchChromePressButtonStyle.pressedOpacity == 0.85)
        #expect(NotchChromePressButtonStyle.animationDuration == 0.12)
    }

    // And defaults at.
    @Test func gelAction() {
        #expect(NotchGelActionButtonStyle.pressedScale == 0.97)
        #expect(NotchGelActionButtonStyle.pressAnimationDuration == 0.12)
        #expect(NotchGelActionButtonStyle.defaultHorizontalPadding == 14)
        #expect(NotchGelActionButtonStyle.defaultMinimumWidth == 0)
        #expect(sameColor(NotchGelActionButtonStyle.labelColor(isEnabled: true), HelpiiColorValue(red: 0, green: 0, blue: 0, opacity: 0.85)))
        #expect(sameColor(NotchGelActionButtonStyle.labelColor(isEnabled: false), rgb(0x34, 0x45, 0x5A)))
        #expect(NotchGelActionButtonStyle.labelHighlightOpacity(isEnabled: true) == 0.65)
        #expect(NotchGelActionButtonStyle.labelHighlightOpacity(isEnabled: false) == 0.18)
    }
}

@Suite struct SettingsControlTableTests {
    // settings "Chip".
    @Test func chipFill() {
        #expect(HomeSpaceSettingsChip.restingInkOpacity(isHovered: true) == 0.13)
        #expect(HomeSpaceSettingsChip.restingInkOpacity(isHovered: false) == 0.07)
    }

    @Test func pillFill() {
        #expect(HomeSpaceSettingsPillButton.fillOpacity(isHovered: true, isWarning: false) == 0.18)
        #expect(HomeSpaceSettingsPillButton.fillOpacity(isHovered: true, isWarning: true) == 0.18)
        #expect(HomeSpaceSettingsPillButton.fillOpacity(isHovered: false, isWarning: true) == 0.12)
        #expect(HomeSpaceSettingsPillButton.fillOpacity(isHovered: false, isWarning: false) == 0.08)
    }
}
