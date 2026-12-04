import AppKit
import SwiftUI
import Testing
@testable import HelpiiDesign

/// Sizes measured by a real hosting view.
@MainActor
@Suite struct LayoutMeasurementTests {
    private func textSize(_ text: String, size: CGFloat, weight: Font.Weight) -> CGSize {
        fittingSize(Text(text).font(.system(size: size, weight: weight)))
    }

    // settings "gel switch": 46 x 24.
    @Test func gelSwitchSize() {
        let size = fittingSize(HelpiiGelSwitch(isOn: .constant(true)))
        #expect(size == CGSize(width: 46, height: 24))
    }

    @Test func gelCheckmarkAndAvatarAreTheirSize() {
        #expect(fittingSize(HelpiiGelCheckmark(size: 20)) == CGSize(width: 20, height: 20))
        #expect(fittingSize(HomeSpaceAccountAvatarDisc(size: 34, initial: "A")) == CGSize(width: 34, height: 34))
    }

    // settings "Chip": 11.5 semibold, h13 v6.
    @Test func chipPadding() {
        let chip = fittingSize(HomeSpaceSettingsChip("1.25x", isSelected: false) {})
        let text = textSize("1.25x", size: 11.5, weight: .semibold)
        #expect(close(chip.width, text.width + 26, tolerance: 1))
        #expect(close(chip.height, text.height + 12, tolerance: 1))
    }

    // settings "Chip picker": HStack spacing 6.
    @Test func chipPickerSpacing() {
        let one = fittingSize(HomeSpaceSettingsChipPicker(options: ["a"], selectedOption: nil, chipLabel: { $0 }, onSelect: { _ in }))
        let two = fittingSize(HomeSpaceSettingsChipPicker(options: ["a", "a2"], selectedOption: "a", chipLabel: { _ in "a" }, onSelect: { _ in }))
        #expect(close(two.width, one.width * 2 + 6, tolerance: 1))
    }

    // settings "Pill": 11 semibold, h12 v5.5.
    @Test func pillPadding() {
        let pill = fittingSize(HomeSpaceSettingsPillButton("Retry") {})
        let text = textSize("Retry", size: 11, weight: .semibold)
        #expect(close(pill.width, text.width + 24, tolerance: 1))
        #expect(close(pill.height, text.height + 11, tolerance: 1))
    }

    // settings "Row": HStack spacing 12, h14 v11, Spacer(minLength: 12).
    @Test func rowPaddingAndSpacing() {
        let row = fittingSize(HomeSpaceSettingsRow("Title") { Color.clear.frame(width: 30, height: 40) })
        let text = textSize("Title", size: 13, weight: .medium)
        #expect(close(row.height, 40 + 22, tolerance: 0.5))
        #expect(close(row.width, 14 + text.width + 12 + 12 + 12 + 30 + 14, tolerance: 1))
    }

    // Title and subtitle stack at spacing 2.5.
    @Test func rowTitleStack() {
        let row = fittingSize(HomeSpaceSettingsRow("Title", subtitle: "Subtitle") { EmptyView() })
        let title = textSize("Title", size: 13, weight: .medium)
        let subtitle = textSize("Subtitle", size: 11, weight: .regular)
        #expect(close(row.height, 22 + title.height + 2.5 + subtitle.height, tolerance: 1))
    }

    // settings "Action row": trailing text frame capped at 220.
    @Test func actionRowCapsTrailingText() {
        let long = String(repeating: "/very/long/folder/path", count: 40)
        let row = fittingSize(HomeSpaceSettingsActionRow("Agent folder", trailingText: long) {})
        let title = textSize("Agent folder", size: 13, weight: .medium)
        #expect(close(row.width, 14 + title.width + 12 + 12 + 12 + 220 + 14, tolerance: 1))
    }

    // settings "Search field": HStack spacing 7, h10 v7.
    @Test func searchFieldVerticalPadding() {
        let field = fittingSize(HomeSpaceSettingsSearchField("Search languages", text: .constant("")).frame(width: 200))
        let textHeight = fittingSize(
            TextField("Search languages", text: .constant("")).textFieldStyle(.plain).font(.system(size: 12))
        ).height
        #expect(close(field.height, textHeight + 14, tolerance: 1))
    }

    // settings "Row divider": 1 pt high.
    @Test func dividerHeight() {
        #expect(fittingSize(HomeSpaceSettingsRowDivider().frame(width: 100)).height == 1)
    }

    // Padding, minimum width and height all come from the style.
    @Test func gelActionUsesTheStyleSizes() {
        let label = Text("Go").font(.system(size: 12, weight: .semibold))
        let text = fittingSize(label)
        let plain = fittingSize(Button {} label: { label }.buttonStyle(NotchGelActionButtonStyle(appearance: .primaryBlue, height: 30)))
        #expect(close(plain.height, 30, tolerance: 0.5))
        #expect(close(plain.width, text.width + 28, tolerance: 1))
        let wide = fittingSize(
            Button {} label: { label }.buttonStyle(
                NotchGelActionButtonStyle(appearance: .secondaryWhite, height: 34, horizontalPadding: 20, minimumWidth: 100)
            )
        )
        #expect(close(wide.height, 34, tolerance: 0.5))
        #expect(close(wide.width, 100, tolerance: 0.5))
    }

    // Regular, large and compact paddings around the 12.5, 14 and 11 semibold labels.
    @Test(arguments: [
        (false, false, 12.5, 15.0, 8.0),
        (false, true, 14.0, 22.0, 12.0),
        (true, false, 11.0, 11.0, 4.5),
    ] as [(Bool, Bool, CGFloat, CGFloat, CGFloat)])
    func gelButtonSizes(isCompact: Bool, isLarge: Bool, font: CGFloat, horizontal: CGFloat, vertical: CGFloat) {
        let button = fittingSize(HelpiiGelButton("Continue", isCompact: isCompact, isLarge: isLarge) {})
        let text = textSize("Continue", size: font, weight: .semibold)
        #expect(close(button.width, text.width + 2 * horizontal, tolerance: 1))
        #expect(close(button.height, text.height + 2 * vertical, tolerance: 1))
    }

    @Test func gelButtonMinimumHeightAndFontOverride() {
        let tall = fittingSize(HelpiiGelButton("Go", minimumHeight: 44) {})
        #expect(close(tall.height, 44, tolerance: 0.5))
        let custom = fittingSize(HelpiiGelButton("Go", labelFontSize: 18) {})
        let text = textSize("Go", size: 18, weight: .semibold)
        #expect(close(custom.height, text.height + 16, tolerance: 1))
    }

    // Spacing 6 between icon and title, 0 when the title is empty.
    @Test func gelButtonIconSpacing() {
        let iconOnly = fittingSize(HelpiiGelButton("", systemImageName: "xmark") {})
        let withTitle = fittingSize(HelpiiGelButton("Clear", systemImageName: "xmark") {})
        let text = textSize("Clear", size: 12.5, weight: .semibold)
        #expect(close(withTitle.width, iconOnly.width + text.width + 6, tolerance: 1.5))
    }

    // Button table: vertical and horizontal padding around the 16 medium label.
    @Test func dsStylePadding() {
        let label = Text("Save")
        let text = textSize("Save", size: 16, weight: .medium)
        func measure<S: ButtonStyle>(_ style: S) -> CGSize {
            fittingSize(Button {} label: { label }.buttonStyle(style))
        }
        let primary = measure(DSPrimaryButtonStyle())
        #expect(close(primary.width, text.width + 40, tolerance: 1))
        #expect(close(primary.height, text.height + 28, tolerance: 1))
        let secondary = measure(DSSecondaryButtonStyle())
        #expect(close(secondary.width, text.width + 32, tolerance: 1))
        #expect(close(secondary.height, text.height + 24, tolerance: 1))
        let tertiary = measure(DSTertiaryButtonStyle())
        #expect(close(tertiary.width, text.width + 24, tolerance: 1))
        #expect(close(tertiary.height, text.height + 16, tolerance: 1))
        let outlined = measure(DSOutlinedButtonStyle())
        #expect(close(outlined.width, text.width + 32, tolerance: 1))
        #expect(close(outlined.height, text.height + 24, tolerance: 1))
        let destructive = measure(DSDestructiveButtonStyle())
        #expect(close(destructive.width, text.width + 32, tolerance: 1))
        #expect(close(destructive.height, text.height + 20, tolerance: 1))
    }

    // Full width drops the horizontal padding and fills the proposal.
    @Test func dsFullWidthFillsItsContainer() {
        let label = Text("Save")
        let size = fittingSize(Button {} label: { label }.buttonStyle(DSPrimaryButtonStyle(isFullWidth: true)).frame(width: 300))
        #expect(size.width == 300)
    }

    @Test func dsTextStyleHasNoPadding() {
        let button = fittingSize(Button {} label: { Text("Skip") }.buttonStyle(DSTextButtonStyle(fontSize: 13)))
        let text = textSize("Skip", size: 13, weight: .medium)
        #expect(close(button.width, text.width, tolerance: 1))
        #expect(close(button.height, text.height, tolerance: 1))
    }

    @Test func dsIconStyleIsItsSize() {
        let button = fittingSize(Button {} label: { Image(systemName: "xmark") }.buttonStyle(DSIconButtonStyle(size: 32)))
        #expect(button == CGSize(width: 32, height: 32))
    }

    // settings "Group": VStack spacing 7, zero-padding card, footnote after it.
    @Test func groupStack() {
        let label = textSize("VOICE", size: 10, weight: .bold)
        let bare = fittingSize(HomeSpaceSettingsGroup { Color.clear.frame(width: 200, height: 40) })
        #expect(bare == CGSize(width: 200, height: 40))
        let labelled = fittingSize(HomeSpaceSettingsGroup("Voice") { Color.clear.frame(width: 200, height: 40) })
        #expect(close(labelled.height, label.height + 7 + 40, tolerance: 1))
        let footnoted = fittingSize(HomeSpaceSettingsGroup(footnote: "Note") { Color.clear.frame(width: 200, height: 40) })
        let note = textSize("Note", size: 10.5, weight: .medium)
        #expect(close(footnoted.height, 40 + 7 + note.height, tolerance: 1))
    }

    @Test func lazyGroupLaysOutLikeAnEagerOne() {
        let lazy = fittingSize(HomeSpaceSettingsGroup(isLazy: true) { Color.clear.frame(width: 200, height: 40) }.frame(width: 200))
        #expect(lazy.height == 40)
    }

    // settings "Scaffold": max width 620, horizontal inset density*8+24, top 10, section spacing
    // density*8+12+extra, header id. Geometry read from inside a laid-out tree.
    @Test(arguments: [
        (HomeSpaceSurfaceMetrics.compact, CGFloat(0), CGFloat(24), CGFloat(12)),
        (HomeSpaceSurfaceMetrics.expanded, CGFloat(0), CGFloat(32), CGFloat(20)),
        (HomeSpaceSurfaceMetrics.compact, CGFloat(12), CGFloat(24), CGFloat(24)),
    ])
    func scaffoldGeometry(metrics: HomeSpaceSurfaceMetrics, extra: CGFloat, inset: CGFloat, spacing: CGFloat) {
        let recorder = FrameRecorder()
        let layout = OffscreenLayout(
            HomeSpaceSettingsScaffold(title: "General", subtitle: "How HeyHelpii behaves.", extraSectionSpacing: extra) {
                Color.clear.frame(height: 30).reportFrame("first", to: recorder)
                Color.clear.frame(height: 30).reportFrame("second", to: recorder)
            }
            .environment(\.homeSpaceSurfaceMetrics, metrics)
            .probeRoot(),
            size: CGSize(width: 900, height: 600)
        )
        defer { layout.close() }
        layout.settle()
        guard let first = recorder.frames["first"], let second = recorder.frames["second"] else {
            Issue.record("no frames reported")
            return
        }
        #expect(close(first.minX, inset, tolerance: 0.5))
        #expect(close(first.width, 620, tolerance: 0.5))
        #expect(close(second.minY - first.maxY, spacing, tolerance: 0.5))
        // Top padding 10, then the header, then one section spacing.
        let title = textSize("General", size: metrics.heroGreetingFontSize, weight: .semibold)
        let subtitle = textSize("How HeyHelpii behaves.", size: 12, weight: .medium)
        #expect(close(first.minY, 10 + title.height + 5 + subtitle.height + spacing, tolerance: 1))
    }

    @Test func scaffoldShrinksBelowItsMaxWidth() {
        let recorder = FrameRecorder()
        let layout = OffscreenLayout(
            HomeSpaceSettingsScaffold(title: "T", subtitle: "S") {
                Color.clear.frame(height: 30).reportFrame("content", to: recorder)
            }
            .environment(\.homeSpaceSurfaceMetrics, .compact)
            .probeRoot(),
            size: CGSize(width: 500, height: 400)
        )
        defer { layout.close() }
        layout.settle()
        #expect(close(recorder.frames["content"]?.width ?? 0, 500 - 48, tolerance: 0.5))
    }
}
