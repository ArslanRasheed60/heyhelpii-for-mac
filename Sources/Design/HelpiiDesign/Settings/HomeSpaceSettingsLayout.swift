import SwiftUI

/// A settings page: scrolling column with a title block and the page's groups. The page title and subtitle come from
/// the caller, since the section model belongs to the settings package. Density comes from `\.homeSpaceSurfaceMetrics`.
public struct HomeSpaceSettingsScaffold<Content: View>: View {
    /// The anchor `scrollToTopRequestCount` scrolls to.
    public static var topAnchorID: String { "home-space-settings-top" }
    public static var contentMaxWidth: CGFloat { 620 }
    public static var topPadding: CGFloat { 10 }

    public var title: String
    public var subtitle: String?
    public var scrollToTopRequestCount: Int?
    public var extraSectionSpacing: CGFloat
    public var content: Content

    @Environment(\.homeSpaceSurfaceMetrics) private var metrics

    public init(
        title: String,
        subtitle: String? = nil,
        scrollToTopRequestCount: Int? = nil,
        extraSectionSpacing: CGFloat = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.scrollToTopRequestCount = scrollToTopRequestCount
        self.extraSectionSpacing = extraSectionSpacing
        self.content = content()
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: metrics.settingsSectionSpacing + extraSectionSpacing) {
                    header
                    content
                }
                .frame(maxWidth: Self.contentMaxWidth, alignment: .leading)
                .padding(.horizontal, metrics.settingsPageInset)
                .padding(.top, Self.topPadding)
                .padding(.bottom, metrics.settingsPageInset)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .onChange(of: scrollToTopRequestCount) { _, _ in
                withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) {
                    proxy.scrollTo(Self.topAnchorID, anchor: .top)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: metrics.heroGreetingFontSize, weight: .semibold))
                .foregroundStyle(HomeSpaceTheme.primary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HomeSpaceTheme.tertiary)
            }
        }
        .id(Self.topAnchorID)
    }
}

/// A labelled card of rows. The card has no padding of its own: rows supply it. The label is uppercased here.
public struct HomeSpaceSettingsGroup<Content: View>: View {
    public static var cardCornerRadius: CGFloat { 14 }

    public var label: String?
    public var caption: String?
    public var footnote: String?
    /// More about the whole group, behind an info button beside its label.
    public var info: String?
    public var isLazy: Bool
    public var content: Content

    public init(
        _ label: String? = nil,
        caption: String? = nil,
        footnote: String? = nil,
        info: String? = nil,
        isLazy: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.label = label
        self.caption = caption
        self.footnote = footnote
        self.info = info
        self.isLazy = isLazy
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cardCornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            if label != nil || caption != nil {
                HStack(alignment: .center, spacing: 8) {
                    if let label {
                        Text(label.uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .kerning(1)
                            .foregroundStyle(HomeSpaceTheme.tertiary)
                    }
                    if let info { HomeSpaceSettingsInfoButton(info, topic: label ?? "") }
                    if let caption {
                        Text(caption)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(HomeSpaceTheme.secondary)
                    }
                }
                .padding(.horizontal, 4)
            }
            Group {
                if isLazy {
                    LazyVStack(alignment: .leading, spacing: 0) { content }
                } else {
                    VStack(alignment: .leading, spacing: 0) { content }
                }
            }
            .background { shape.fill(HomeSpaceTheme.ink.opacity(0.05)) }
            .overlay { shape.strokeBorder(HomeSpaceTheme.ink.opacity(0.06), lineWidth: 1) }
            .clipShape(shape)
            if let footnote {
                Text(footnote)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(HomeSpaceTheme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A 1 pt line between rows.
public struct HomeSpaceSettingsRowDivider: View {
    public static var defaultLeadingInset: CGFloat { 14 }

    public var leadingInset: CGFloat

    public init(leadingInset: CGFloat = HomeSpaceSettingsRowDivider.defaultLeadingInset) {
        self.leadingInset = leadingInset
    }

    public var body: some View {
        Rectangle()
            .fill(HomeSpaceTheme.ink.opacity(0.06))
            .frame(height: 1)
            .padding(.leading, leadingInset)
    }
}

/// Title, optional subtitle and a trailing control.
public struct HomeSpaceSettingsRow<Trailing: View>: View {
    public var title: String
    public var subtitle: String?
    /// The longer explanation, behind an info button beside the title. Keep `subtitle` to a few words, or none.
    public var info: String?
    public var titleColor: Color
    public var trailing: Trailing

    public init(
        _ title: String,
        subtitle: String? = nil,
        info: String? = nil,
        titleColor: Color = HomeSpaceTheme.primary,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.info = info
        self.titleColor = titleColor
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(titleColor)
                    if let info { HomeSpaceSettingsInfoButton(info, topic: title) }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(HomeSpaceTheme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

/// A row with a gel switch. The setter also reports `analyticsKey` to `\.helpiiSettingChangeHandler`, inert unless the
/// app installs one.
public struct HomeSpaceSettingsToggleRow: View {
    public var title: String
    public var analyticsKey: String?
    public var subtitle: String?
    public var info: String?
    @Binding public var isOn: Bool

    @Environment(\.helpiiSettingChangeHandler) private var settingChangeHandler

    public init(_ title: String, analyticsKey: String? = nil, subtitle: String? = nil, info: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.analyticsKey = analyticsKey
        self.subtitle = subtitle
        self.info = info
        _isOn = isOn
    }

    public var body: some View {
        HomeSpaceSettingsRow(title, subtitle: subtitle, info: info) {
            HelpiiGelSwitch(
                isOn: Binding(
                    get: { isOn },
                    set: { newValue in
                        isOn = newValue
                        if let analyticsKey {
                            settingChangeHandler?(analyticsKey, newValue)
                        }
                    }
                )
            )
            .accessibilityLabel(title)
        }
    }
}

extension EnvironmentValues {
    /// Called with `(analyticsKey, newValue)` when a toggle row changes.
    public var helpiiSettingChangeHandler: (@Sendable (String, Bool) -> Void)? {
        get { self[HelpiiSettingChangeHandlerKey.self] }
        set { self[HelpiiSettingChangeHandlerKey.self] = newValue }
    }
}

private struct HelpiiSettingChangeHandlerKey: EnvironmentKey {
    static let defaultValue: (@Sendable (String, Bool) -> Void)? = nil
}

public struct HomeSpaceSettingsActionRow: View {
    public static var trailingTextMaxWidth: CGFloat { 220 }

    public var title: String
    public var subtitle: String?
    public var info: String?
    public var trailingText: String?
    public var trailingSystemImage: String?
    public var isDestructive: Bool
    public var action: () -> Void

    @ViewState private var isHovered = false

    public init(
        _ title: String,
        subtitle: String? = nil,
        info: String? = nil,
        trailingText: String? = nil,
        trailingSystemImage: String? = nil,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.info = info
        self.trailingText = trailingText
        self.trailingSystemImage = trailingSystemImage
        self.isDestructive = isDestructive
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HomeSpaceSettingsRow(
                title,
                subtitle: subtitle,
                info: info,
                titleColor: isDestructive ? HomeSpaceSettingsPalette.dangerRed : HomeSpaceTheme.primary
            ) {
                HStack(spacing: 7) {
                    if let trailingText {
                        Text(trailingText)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(HomeSpaceTheme.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: Self.trailingTextMaxWidth, alignment: .trailing)
                    }
                    if let trailingSystemImage {
                        Image(systemName: trailingSystemImage)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(HomeSpaceTheme.tertiary)
                    }
                }
            }
            .background(HomeSpaceTheme.ink.opacity(isHovered ? 0.05 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered))
    }
}

/// When an info button's popover opens and closes. Hovering opens it after a short pause, so a pointer passing over
/// the button does not flash it; leaving closes it after a shorter one. A click opens it at once and keeps it open
/// until the next click, wherever the pointer goes.
public struct HelpiiInfoPopoverTiming: Equatable, Sendable {
    public var openAfter: Double
    public var closeAfter: Double

    public static let standard = HelpiiInfoPopoverTiming(openAfter: 0.15, closeAfter: 0.1)

    public init(openAfter: Double, closeAfter: Double) {
        self.openAfter = openAfter
        self.closeAfter = closeAfter
    }
}

/// The open and pinned state of an info popover, kept apart from the view so it can be tested.
public struct HelpiiInfoPopoverState: Equatable, Sendable {
    public private(set) var isShown = false
    public private(set) var isPinned = false
    /// Counts hover changes, so a pause that started before a later change does nothing.
    public private(set) var generation = 0

    public init() {}

    /// The pointer entered or left. Returns the generation the pause after it belongs to.
    public mutating func hoverChanged() -> Int {
        generation += 1
        return generation
    }

    /// The pause after a hover change ended. Only the latest one counts, and a pinned popover stays as it is.
    public mutating func pauseEnded(generation: Int, hovering: Bool) {
        guard generation == self.generation, !isPinned else { return }
        isShown = hovering
    }

    public mutating func clicked() {
        isPinned.toggle()
        isShown = isPinned
    }

    /// The popover was closed from outside (a click elsewhere).
    public mutating func dismissed() {
        isPinned = false
        isShown = false
    }
}

/// Shows `text` in a popover on hover (after a short pause) and on click. Used by every info button.
public struct HelpiiInfoPopover: ViewModifier {
    public var text: String
    public var width: CGFloat
    public var timing: HelpiiInfoPopoverTiming
    @ViewState private var state = HelpiiInfoPopoverState()

    public init(text: String, width: CGFloat = 260, timing: HelpiiInfoPopoverTiming = .standard) {
        self.text = text
        self.width = width
        self.timing = timing
    }

    public func body(content: Content) -> some View {
        content
            .simultaneousGesture(TapGesture().onEnded { state.clicked() })
            .onHover { hovering in
                let generation = state.hoverChanged()
                let delay = hovering ? timing.openAfter : timing.closeAfter
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    state.pauseEnded(generation: generation, hovering: hovering)
                }
            }
            .popover(isPresented: Binding(get: { state.isShown }, set: { if !$0 { state.dismissed() } }), arrowEdge: .bottom) {
                Text(text)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: width, alignment: .leading)
                    .padding(12)
            }
    }
}

extension View {
    /// An info popover that opens on hover and on click.
    public func helpiiInfoPopover(_ text: String, width: CGFloat = 260) -> some View {
        modifier(HelpiiInfoPopover(text: text, width: width))
    }
}

/// A small ⓘ that shows a longer explanation in a popover as soon as the pointer rests on it, or on click. Settings
/// rows keep their own text to a title and at most a few words; anything more goes here.
public struct HomeSpaceSettingsInfoButton: View {
    public var text: String
    public var topic: String
    @ViewState private var isHovered = false

    public init(_ text: String, topic: String = "") {
        self.text = text
        self.topic = topic
    }

    public var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isHovered ? HomeSpaceTheme.secondary : HomeSpaceTheme.tertiary)
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .helpiiInfoPopover(text)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(topic.isEmpty ? "More info" : "More about \(topic)")
            .accessibilityHint(text)
    }
}
