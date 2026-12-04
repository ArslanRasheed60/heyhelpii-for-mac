import SwiftUI

/// A row of chips.
public struct HomeSpaceSettingsChipPicker<Option: Hashable>: View {
    public var options: [Option]
    public var selectedOption: Option?
    public var chipLabel: (Option) -> String
    public var usesGelSelection: Bool
    public var onSelect: (Option) -> Void

    public init(
        options: [Option],
        selectedOption: Option?,
        usesGelSelection: Bool = false,
        chipLabel: @escaping (Option) -> String,
        onSelect: @escaping (Option) -> Void
    ) {
        self.options = options
        self.selectedOption = selectedOption
        self.usesGelSelection = usesGelSelection
        self.chipLabel = chipLabel
        self.onSelect = onSelect
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { option in
                HomeSpaceSettingsChip(
                    chipLabel(option),
                    isSelected: option == selectedOption,
                    usesGelSelection: usesGelSelection
                ) {
                    onSelect(option)
                }
            }
        }
    }
}

/// A selectable capsule. A selected gel chip fills with `HelpiiGelSurface`.
public struct HomeSpaceSettingsChip: View {
    public var labelText: String
    public var isSelected: Bool
    public var usesGelSelection: Bool
    public var action: () -> Void

    @ViewState private var isHovered = false

    public init(
        _ labelText: String,
        isSelected: Bool,
        usesGelSelection: Bool = false,
        action: @escaping () -> Void
    ) {
        self.labelText = labelText
        self.isSelected = isSelected
        self.usesGelSelection = usesGelSelection
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(labelText)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(textColor)
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background { background }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var textColor: Color {
        guard isSelected else { return HomeSpaceTheme.secondary }
        return usesGelSelection ? Color.black : HomeSpaceTheme.canvas
    }

    @ViewBuilder
    private var background: some View {
        if isSelected && usesGelSelection {
            HelpiiGelSurface(shape: Capsule(), isHovered: isHovered)
        } else {
            Capsule().fill(
                isSelected ? HomeSpaceTheme.ink : HomeSpaceTheme.ink.opacity(HomeSpaceSettingsChip.restingInkOpacity(isHovered: isHovered))
            )
        }
    }

    /// Opacity of the ink fill of an unselected chip.
    public static func restingInkOpacity(isHovered: Bool) -> Double {
        isHovered ? 0.13 : 0.07
    }
}

/// A small capsule button.
public struct HomeSpaceSettingsPillButton: View {
    public var labelText: String
    public var isProminent: Bool
    public var isDestructive: Bool
    public var isWarning: Bool
    public var action: () -> Void

    @ViewState private var isHovered = false

    public init(
        _ labelText: String,
        isProminent: Bool = false,
        isDestructive: Bool = false,
        isWarning: Bool = false,
        action: @escaping () -> Void
    ) {
        self.labelText = labelText
        self.isProminent = isProminent
        self.isDestructive = isDestructive
        self.isWarning = isWarning
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(labelText)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(textColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background { Capsule().fill(fillColor) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered))
    }

    private var textColor: Color {
        if isProminent { return HomeSpaceTheme.canvas }
        if isDestructive { return HomeSpaceSettingsPalette.dangerRed }
        return isWarning ? HomeSpaceSettingsPalette.warnAmber : HomeSpaceTheme.primary
    }

    private var fillColor: Color {
        if isProminent { return HomeSpaceTheme.ink }
        let base = isWarning ? HomeSpaceSettingsPalette.warnAmber : HomeSpaceTheme.ink
        return base.opacity(Self.fillOpacity(isHovered: isHovered, isWarning: isWarning))
    }

    /// Opacity of the fill when not prominent: 0.18 hovered; at rest 0.12 for warning, 0.08 otherwise.
    public static func fillOpacity(isHovered: Bool, isWarning: Bool) -> Double {
        if isHovered { return 0.18 }
        return isWarning ? 0.12 : 0.08
    }
}

/// A round account avatar with an initial underneath.
public struct HomeSpaceAccountAvatarDisc: View {
    public var size: CGFloat
    public var initial: String
    public var avatarURL: URL?

    public init(size: CGFloat, initial: String, avatarURL: URL? = nil) {
        self.size = size
        self.initial = initial
        self.avatarURL = avatarURL
    }

    public var body: some View {
        ZStack {
            Circle().fill(HomeSpaceTheme.ink.opacity(0.12))
            Text(initial)
                .font(.system(size: size * 0.43, weight: .semibold))
                .foregroundStyle(HomeSpaceTheme.primary)
            if let avatarURL {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.clear
                }
                .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
    }
}

/// The search field shared by the Voice and Dictation pages.
public struct HomeSpaceSettingsSearchField: View {
    public var placeholder: String
    @Binding public var text: String

    public init(_ placeholder: String, text: Binding<String>) {
        self.placeholder = placeholder
        _text = text
    }

    public var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(HomeSpaceTheme.tertiary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(HomeSpaceTheme.primary)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(HomeSpaceTheme.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HomeSpaceTheme.ink.opacity(0.07))
        }
    }
}

/// The open menu is the system's, with a tick on the chosen item.
public struct HomeSpaceSettingsDropdown: View {
    public struct Option: Identifiable, Hashable, Sendable {
        public var id: String
        public var label: String

        public init(id: String, label: String) {
            self.id = id
            self.label = label
        }
    }

    public var title: String?
    public var options: [Option]
    public var selectedID: String?
    /// Shown when nothing in `options` is chosen.
    public var placeholder: String
    public var onSelect: (String) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var isHovered = false

    public init(_ title: String? = nil, options: [Option], selectedID: String?, placeholder: String = "", onSelect: @escaping (String) -> Void) {
        self.title = title
        self.options = options
        self.selectedID = selectedID
        self.placeholder = placeholder
        self.onSelect = onSelect
    }

    /// The words on the closed control.
    public static func shownLabel(options: [Option], selectedID: String?, placeholder: String) -> String {
        options.first { $0.id == selectedID }?.label ?? placeholder
    }

    /// Opacity of the capsule's ink fill, the same numbers as an unselected chip's.
    public static func fillOpacity(isHovered: Bool, isEnabled: Bool) -> Double {
        isEnabled ? HomeSpaceSettingsChip.restingInkOpacity(isHovered: isHovered) : 0.04
    }

    public var body: some View {
        let shown = Self.shownLabel(options: options, selectedID: selectedID, placeholder: placeholder)
        HStack(spacing: 10) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HomeSpaceTheme.secondary)
            }
            Menu {
                ForEach(options) { option in
                    Toggle(option.label, isOn: Binding(get: { option.id == selectedID }, set: { _ in onSelect(option.id) }))
                }
            } label: {
                HStack(spacing: 7) {
                    Text(shown)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isEnabled ? HomeSpaceTheme.primary : HomeSpaceTheme.tertiary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(HomeSpaceTheme.tertiary)
                }
                .padding(.leading, 13)
                .padding(.trailing, 11)
                .padding(.vertical, 6)
                .background { Capsule().fill(HomeSpaceTheme.ink.opacity(Self.fillOpacity(isHovered: isHovered, isEnabled: isEnabled))) }
                .overlay { Capsule().strokeBorder(HomeSpaceTheme.ink.opacity(0.08), lineWidth: 1) }
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered, isEnabled: isEnabled))
            .accessibilityLabel(title ?? placeholder)
            .accessibilityValue(shown)
        }
    }
}
