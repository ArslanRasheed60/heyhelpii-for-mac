import AppKit
import ShortcutsKit
import SwiftUI

/// Tokens the rows use. A theme package can pass its own.
public struct ShortcutRowStyle {
    public var primary: Color
    public var tertiary: Color
    public var danger: Color
    public var chipFill: Color
    public var chipText: Color

    public init(primary: Color, tertiary: Color, danger: Color, chipFill: Color, chipText: Color) {
        self.primary = primary
        self.tertiary = tertiary
        self.danger = danger
        self.chipFill = chipFill
        self.chipText = chipText
    }

    /// settings "Color tokens"; chip fill `#404040`; chip text `#ECECEF`.
    public static let standard = ShortcutRowStyle(
        primary: dynamic(light: (0.106, 0.11, 0.122), dark: (0.925, 0.925, 0.937)),
        tertiary: dynamic(light: (0.557, 0.565, 0.6), dark: (0.361, 0.369, 0.416)),
        danger: Color(.sRGB, red: 1, green: 0.47, blue: 0.44),
        chipFill: Color(.sRGB, red: 0x40 / 255, green: 0x40 / 255, blue: 0x40 / 255),
        chipText: Color(.sRGB, red: 0xEC / 255, green: 0xEC / 255, blue: 0xEF / 255)
    )

    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let value = isDark ? dark : light
            return NSColor(srgbRed: value.0, green: value.1, blue: value.2, alpha: 1)
        })
    }
}

public struct KeyCapChipRow: View {
    private let layout: KeyCapChipLayout
    private let style: ShortcutRowStyle

    public init(shortcut: VoiceHoldShortcut, rendersDoubleTapAsPair: Bool = true, style: ShortcutRowStyle = .standard) {
        layout = KeyCapChipLayout(shortcut: shortcut, rendersDoubleTapAsPair: rendersDoubleTapAsPair)
        self.style = style
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(layout.chips.enumerated()), id: \.offset) { _, chip in
                chipView(chip)
            }
        }
        .help(layout.accessibilityLabel)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(layout.accessibilityLabel)
    }

    private func chipView(_ chip: KeyCapChipLayout.Chip) -> some View {
        HStack(spacing: 4) {
            Text(chip.symbol).font(.system(size: 11, weight: .semibold))
            if let name = chip.name {
                Text(name).font(.system(size: 10, weight: .medium))
            }
        }
        .lineLimit(1)
        .foregroundStyle(style.chipText)
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(style.chipFill))
    }
}

/// `actionButton` builds the row's buttons so the row can use `HelpiiGelButton` without depending on its package; map
/// `ShortcutRowAction.usesPrimaryAppearance` to the gel appearance.
public struct ShortcutRecorderRow<ActionButton: View>: View {
    @ObservedObject private var configuration: HelpiiHotkeyConfiguration
    @ObservedObject private var recorder: HelpiiHotkeyRecorder
    @StateObject private var controller: ShortcutRowController

    private let copy: ShortcutSettingsCopy
    private let style: ShortcutRowStyle
    private let actionButton: (ShortcutRowAction, String, @escaping () -> Void) -> ActionButton

    public init(
        slot: HelpiiShortcutSlot,
        configuration: HelpiiHotkeyConfiguration,
        recorder: HelpiiHotkeyRecorder,
        copy: ShortcutSettingsCopy = ShortcutSettingsCopy(),
        style: ShortcutRowStyle = .standard,
        @ViewBuilder actionButton: @escaping (ShortcutRowAction, String, @escaping () -> Void) -> ActionButton
    ) {
        self.configuration = configuration
        self.recorder = recorder
        _controller = StateObject(wrappedValue: ShortcutRowController(slot: slot, configuration: configuration, recorder: recorder))
        self.copy = copy
        self.style = style
        self.actionButton = actionButton
    }

    public var body: some View {
        let presentation = controller.presentation(copy: copy)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(presentation.slot.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(style.primary)
                    Text(copy.subtitle(for: presentation.slot))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(style.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if presentation.isRecording {
                    recordingControls(presentation)
                } else {
                    idleControls(presentation)
                }
            }
            if let message = presentation.conflictMessage { notice(message) }
            if let hint = presentation.hint { notice(hint) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func recordingControls(_ presentation: ShortcutRowPresentation) -> some View {
        HStack(spacing: 8) {
            if presentation.showsPressYourKeys {
                Text(copy.pressYourKeys)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(style.tertiary)
            }
            if let shortcut = presentation.shownShortcut {
                KeyCapChipRow(shortcut: shortcut, style: style)
            }
            if presentation.showsSave {
                actionButton(.save, copy.save, controller.save)
            }
            actionButton(.cancel, copy.cancel, controller.cancel)
        }
    }

    private func idleControls(_ presentation: ShortcutRowPresentation) -> some View {
        HStack(spacing: 10) {
            if let shortcut = presentation.shownShortcut {
                KeyCapChipRow(shortcut: shortcut, style: style)
            }
            actionButton(.change, copy.change, controller.change)
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(style.danger)
            .fixedSize(horizontal: false, vertical: true)
    }
}
