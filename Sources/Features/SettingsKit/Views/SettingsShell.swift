import HelpiiDesign
import SwiftUI

public enum ShortcutPageSlot: CaseIterable, Sendable {
    case voiceHold, textTrigger, dictationHold, handsFreeDictation
}

/// The models the page reads. The app builds each with its store and services.
@MainActor
public struct SettingsPageModels {
    public var account: AccountSettingsModel
    public var general: GeneralSettingsModel
    public var voice: VoiceSettingsModel
    public var microphone: MicrophoneSettingsModel
    public var dictation: DictationPageModel
    public var cursor: CursorSettingsModel
    public var agents: AgentsSettingsModel
    public var developer: DeveloperSettingsModel

    public init(account: AccountSettingsModel, general: GeneralSettingsModel, voice: VoiceSettingsModel, microphone: MicrophoneSettingsModel, dictation: DictationPageModel, cursor: CursorSettingsModel, agents: AgentsSettingsModel, developer: DeveloperSettingsModel) {
        self.account = account
        self.general = general
        self.voice = voice
        self.microphone = microphone
        self.dictation = dictation
        self.cursor = cursor
        self.agents = agents
        self.developer = developer
    }
}

/// Views other packages own. Each comes in as a view so this package does not depend on them.
@MainActor
public struct SettingsPageSlots {
    /// ShortcutsKit's `ShortcutRecorderRow` for a slot.
    public var shortcutRow: (ShortcutPageSlot) -> AnyView
    public var resetShortcuts: () -> Void
    public var shortcutsPageDisappeared: () -> Void
    /// ShortcutsKit's `KeyCapChipRow` for the push-to-talk shortcut.
    public var routineShortcutCaps: AnyView
    public var routines: [RoutineSettingsItem]
    public var routineServices: RoutinesSettingsServices?
    /// The cursor shape filled with a color (CursorLayers' `CursorTriangleFill`).
    public var cursorGlyph: (CursorColorChoice) -> AnyView
    public var accountProviderContent: AnyView?
    public var apiKeysContent: AnyView?
    public var modelsContent: AnyView?
    public var cursorLookContent: AnyView?
    public var agentsExtraContent: AnyView?

    public init(
        shortcutRow: @escaping (ShortcutPageSlot) -> AnyView = { _ in AnyView(EmptyView()) },
        resetShortcuts: @escaping () -> Void = {},
        shortcutsPageDisappeared: @escaping () -> Void = {},
        routineShortcutCaps: AnyView = AnyView(EmptyView()),
        routines: [RoutineSettingsItem] = [],
        routineServices: RoutinesSettingsServices? = nil,
        cursorGlyph: ((CursorColorChoice) -> AnyView)? = nil,
        accountProviderContent: AnyView? = nil,
        agentsExtraContent: AnyView? = nil,
        apiKeysContent: AnyView? = nil,
        modelsContent: AnyView? = nil,
        cursorLookContent: AnyView? = nil
    ) {
        self.shortcutRow = shortcutRow
        self.resetShortcuts = resetShortcuts
        self.shortcutsPageDisappeared = shortcutsPageDisappeared
        self.routineShortcutCaps = routineShortcutCaps
        self.routines = routines
        self.routineServices = routineServices
        self.cursorGlyph = cursorGlyph ?? { AnyView(FallbackCursorGlyph(color: $0)) }
        self.accountProviderContent = accountProviderContent
        self.agentsExtraContent = agentsExtraContent
        self.apiKeysContent = apiKeysContent
        self.modelsContent = modelsContent
        self.cursorLookContent = cursorLookContent
    }
}

/// `HomeSpaceSettingsPage` (settings "Layout values", Shell).
public struct HomeSpaceSettingsPage: View {
    @Binding private var selection: SettingsSection
    private let groups: [SettingsSidebarGroup]
    private let footerText: String
    private let avatarURL: URL?
    private let models: SettingsPageModels
    private let slots: SettingsPageSlots
    private let sidebarLeadingInset: CGFloat
    private let footerBottomInset: CGFloat
    private let sidebarWidthOverride: CGFloat?

    @Environment(\.homeSpaceSurfaceMetrics) private var metrics

    public init(
        selection: Binding<SettingsSection>,
        developerVisible: Bool,
        footerText: String,
        avatarURL: URL? = nil,
        models: SettingsPageModels,
        slots: SettingsPageSlots,
        sidebarLeadingInset: CGFloat = 0,
        footerBottomInset: CGFloat = 0,
        sidebarWidthOverride: CGFloat? = nil
    ) {
        _selection = selection
        groups = SettingsSidebar.groups(developerVisible: developerVisible)
        self.footerText = footerText
        self.avatarURL = avatarURL
        self.models = models
        self.slots = slots
        self.sidebarLeadingInset = sidebarLeadingInset
        self.footerBottomInset = footerBottomInset
        self.sidebarWidthOverride = sidebarWidthOverride
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 0) {
            sidebar
            Rectangle()
                .fill(HomeSpaceTheme.ink.opacity(0.07))
                .frame(width: 1)
                .padding(.bottom, -12)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.leading, sidebarLeadingInset)
        .padding(.top, 4)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(groups, id: \.sections) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            if let header = group.headerText {
                                Text(header)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .kerning(1)
                                    .foregroundStyle(HomeSpaceTheme.tertiary)
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 4)
                            }
                            ForEach(group.sections) { section in
                                HomeSpaceSettingsSidebarRow(
                                    section: section,
                                    isSelected: selection == section,
                                    avatarURL: section == .account ? avatarURL : nil,
                                    action: { selection = section }
                                )
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Text(footerText)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(HomeSpaceTheme.tertiary.opacity(0.8))
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, footerBottomInset)
        }
        .padding(.top, 6)
        .padding(.trailing, 16)
        .frame(width: sidebarWidthOverride ?? metrics.settingsSidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .account: AccountSettingsContent(model: models.account, providerContent: slots.accountProviderContent)
        case .general: GeneralSettingsContent(model: models.general)
        case .voice: VoiceSettingsContent(model: models.voice)
        case .microphone: MicrophoneSettingsContent(model: models.microphone)
        case .dictation: DictationSettingsPageContent(model: models.dictation)
        case .shortcuts: ShortcutsSettingsContent(slots: slots)
        case .cursor: CursorSettingsContent(model: models.cursor, glyph: slots.cursorGlyph, lookContent: slots.cursorLookContent)
        case .agents: AgentsSettingsContent(model: models.agents, extraContent: slots.agentsExtraContent)
        case .routines: RoutinesSettingsContent(items: slots.routines, services: slots.routineServices, shortcutCaps: slots.routineShortcutCaps)
        case .developer: DeveloperSettingsContent(model: models.developer)
        case .apiKeys: APIKeysSettingsContent(content: slots.apiKeysContent)
        case .models: APIKeysSettingsContent(section: .models, content: slots.modelsContent)
        }
    }
}

struct HomeSpaceSettingsSidebarRow: View {
    let section: SettingsSection
    let isSelected: Bool
    let avatarURL: URL?
    let action: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                icon
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text(section.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? HomeSpaceTheme.primary : HomeSpaceTheme.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 8).fill(HomeSpaceTheme.ink.opacity(isSelected ? 0.12 : isHovered ? 0.07 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered))
    }

    @ViewBuilder
    private var icon: some View {
        if let avatarURL {
            AsyncImage(url: avatarURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                symbol
            }
            .frame(width: 18, height: 18)
            .clipShape(Circle())
        } else {
            symbol
        }
    }

    private var symbol: some View {
        Image(systemName: section.systemImage)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(isSelected ? HomeSpaceTheme.primary : HomeSpaceTheme.secondary)
    }
}

/// Used only until the app passes the real cursor shape.
public struct FallbackCursorGlyph: View {
    let color: CursorColorChoice

    public init(color: CursorColorChoice) {
        self.color = color
    }

    public var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 15, y: 2))
            path.addLine(to: CGPoint(x: 27, y: 27))
            path.addLine(to: CGPoint(x: 3, y: 27))
            path.closeSubpath()
        }
        .fill(CursorSwatchMetrics.color(color))
    }
}

/// Settings text and helper styles shared by pages.
enum SettingsText {
    static func errorLabel(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(HomeSpaceSettingsPalette.dangerRed)
    }
}

/// Divider-separated rows.
struct DividedRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var leadingInset: CGFloat = HomeSpaceSettingsRowDivider.defaultLeadingInset
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if index > 0 { HomeSpaceSettingsRowDivider(leadingInset: leadingInset) }
            row(item)
        }
    }
}

/// Selection overlay and check shared by tiles and cells (settings voice tile, language cell, swatch).
struct SelectableSurface: ViewModifier {
    let cornerRadius: CGFloat
    let isSelected: Bool
    let isHovered: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        content
            .background(shape.fill(HomeSpaceTheme.ink.opacity(Self.fillOpacity(isSelected: isSelected, isHovered: isHovered))))
            .overlay {
                ZStack {
                    shape.strokeBorder(HomeSpaceTheme.ink.opacity(0.12), lineWidth: 1)
                    if isSelected { HelpiiGelSelection(shape: shape) }
                }
                .allowsHitTesting(false)
            }
    }

    static func fillOpacity(isSelected: Bool, isHovered: Bool) -> Double {
        isSelected ? 0.09 : isHovered ? 0.07 : 0.04
    }
}

struct APIKeysSettingsContent: View {
    var section: SettingsSection = .apiKeys
    let content: AnyView?

    var body: some View {
        HomeSpaceSettingsScaffold(title: section.title) {
            if let content { content }
        }
    }
}
