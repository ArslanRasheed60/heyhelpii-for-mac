import HelpiiDesign
import SwiftUI

struct VoiceSettingsContent: View {
    @ObservedObject var model: VoiceSettingsModel

    private let tileColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)
    private let languageColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.voice.title, extraSectionSpacing: 12) {
            HomeSpaceSettingsGroup("Captions") {
                HomeSpaceSettingsToggleRow(
                    "Show captions",
                    analyticsKey: "screen_drawing_voice_captions",
                    info: SettingsInfo.captions,
                    isOn: Binding(get: { model.captionsEnabled }, set: { model.setCaptions($0) })
                )
            }
            HomeSpaceSettingsGroup("Language", caption: model.languageCountCaption) {
                disclosureRow
                if model.isLanguageListOpen {
                    VStack(spacing: 0) {
                        HomeSpaceSettingsRowDivider()
                        HomeSpaceSettingsToggleRow(
                            "Automatic",
                            info: SettingsInfo.automaticLanguage,
                            isOn: Binding(get: { model.isAutomatic }, set: { model.setAutomatic($0) })
                        )
                        HomeSpaceSettingsRowDivider()
                        languagePicker
                    }
                    .transition(.opacity)
                }
            }
            HomeSpaceSettingsGroup("Speech speed", info: SettingsInfo.speechSpeed) {
                HomeSpaceSettingsChipPicker(
                    options: VoiceSpeedOption.all,
                    selectedOption: VoiceSpeedOption.all.first { $0.rate == model.selectedSpeed },
                    chipLabel: { $0.label },
                    onSelect: { model.selectSpeed($0.rate) }
                )
                .padding(14)
            }
            if model.showsMacVoiceTip {
                HomeSpaceSettingsGroup {
                    HomeSpaceSettingsActionRow(MacVoiceTip.title, info: MacVoiceTip.text, trailingText: MacVoiceTip.openTitle, trailingSystemImage: "arrow.up.right") {
                        MacVoiceTip.openVoiceSettings()
                    }
                }
            }
            ForEach(model.sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(section.title)
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(1.1)
                            .foregroundStyle(HomeSpaceTheme.tertiary)
                        if let caption = section.caption {
                            Text(caption)
                                .font(.system(size: 11))
                                .foregroundStyle(HomeSpaceTheme.secondary)
                        }
                    }
                    .padding(.horizontal, 4)
                    if let note = section.shownEmptyNote {
                        Text(note)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(HomeSpaceTheme.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                    LazyVGrid(columns: tileColumns, spacing: 12) {
                        ForEach(section.voices) { voice in
                            VoiceTile(
                                voice: voice,
                                isSelected: model.effectiveVoiceID == voice.id,
                                isMakingPreview: model.previewLoadingIDs.contains(voice.id),
                                onSelect: { model.selectVoice(voice.id) }
                            )
                            .contextMenu {
                                // A voice the person added can be taken off their list.
                                if voice.isRemovable, let finder = section.finder {
                                    Button(VoiceFinderCopy.remove) { model.removeVoice(voice, provider: finder.providerID) }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 650, alignment: .leading)
                    // The speaking voice's check, under the tiles it is among.
                    if section.voices.contains(where: { $0.id == model.effectiveVoiceID }) {
                        KeyCheckLine(check: model.voiceCheck).padding(.horizontal, 4)
                    }
                    if let finder = section.finder, model.finder != nil {
                        VoiceFinderBox(model: model, info: finder).frame(maxWidth: 650, alignment: .leading)
                    }
                }
            }
        }
        .onAppear { model.pageAppeared() }
        .onDisappear { model.pageDisappeared() }
    }

    private var disclosureRow: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { model.toggleLanguageList() }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text("Speak to me in")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(HomeSpaceTheme.primary)
                    if let line = model.disclosureLine {
                        Text(line)
                            .font(.system(size: 11.5))
                            .foregroundStyle(HomeSpaceTheme.tertiary)
                    }
                }
                Spacer(minLength: 12)
                HStack(spacing: 5) {
                    Text(model.disclosureValue)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(HomeSpaceTheme.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(HomeSpaceTheme.tertiary)
                        .rotationEffect(.degrees(model.isLanguageListOpen ? 180 : 0))
                }
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private var languagePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSpaceSettingsSearchField(model.searchPlaceholder, text: $model.languageSearchText)
            if model.languageLimitReached {
                Text("Up to 5 languages.")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(HomeSpaceTheme.tertiary)
            }
            if let noMatches = model.noMatchesText {
                Text(noMatches)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(HomeSpaceTheme.tertiary)
                    .padding(.vertical, 4)
            }
            ScrollView(.vertical) {
                LazyVGrid(columns: languageColumns, spacing: 8) {
                    ForEach(model.visibleLanguages) { language in
                        SettingsLanguageCell(
                            title: language.name,
                            subtitle: language.subtitle,
                            isSelected: model.selectedLanguageCodes.contains(language.code),
                            onSelect: { model.toggleLanguage(language.code) }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 260)
        }
        .padding(14)
        .opacity(model.isAutomatic ? 0.35 : 1)
        .allowsHitTesting(!model.isAutomatic)
        .animation(.easeOut(duration: 0.2), value: model.isAutomatic)
    }
}

/// A section's search box. Words search the provider's library; a pasted voice id or link finds that one voice. A found
/// voice is added to the person's list and starts speaking.
struct VoiceFinderBox: View {
    @ObservedObject var model: VoiceSettingsModel
    let info: VoiceFinderInfo

    private var query: Binding<String> {
        Binding(get: { model.finderQueries[info.providerID] ?? "" }, set: { model.finderQueries[info.providerID] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(info.placeholder, text: query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.findVoices(provider: info.providerID) }
                if model.finderBusy.contains(info.providerID) { ProgressView().controlSize(.small) }
                Button(VoiceFinderCopy.search) { model.findVoices(provider: info.providerID) }
                    .disabled(query.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let notice = info.notice { HomeSpaceSettingsInfoButton(notice, topic: "voice library") }
            }
            if let message = model.finderMessages[info.providerID] {
                Text(message).font(.system(size: 11)).foregroundStyle(HomeSpaceTheme.secondary)
            }
            ForEach(model.finderResults[info.providerID] ?? []) { voice in
                HStack(spacing: 10) {
                    Image(systemName: voice.iconSystemName).foregroundStyle(HomeSpaceTheme.tertiary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(voice.displayName).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(HomeSpaceTheme.primary).lineLimit(1)
                        Text(voice.subtitle).font(.system(size: 10.5)).foregroundStyle(HomeSpaceTheme.tertiary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button(VoiceFinderCopy.add) { model.keepVoice(voice, provider: info.providerID) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 4)
    }
}

struct VoiceTile: View {
    let voice: VoiceTileOption
    let isSelected: Bool
    let isMakingPreview: Bool
    let onSelect: () -> Void
    @ViewState private var isHovered = false

    private var iconColor: Color { Color(.sRGB, red: voice.iconRed, green: voice.iconGreen, blue: voice.iconBlue) }

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 8) {
                Image(systemName: voice.iconSystemName)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(height: 28)
                    .shadow(color: iconColor.opacity(0.35), radius: 8)
                VStack(spacing: 3) {
                    Text(voice.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(HomeSpaceTheme.primary)
                        .lineLimit(1)
                    Text(voice.subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(HomeSpaceTheme.tertiary)
                        .lineLimit(2, reservesSpace: true)
                }
                .multilineTextAlignment(.center)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .modifier(SelectableSurface(cornerRadius: 20, isSelected: isSelected, isHovered: isHovered))
            .overlay(alignment: .topTrailing) {
                if isSelected { HelpiiGelCheckmark(size: 20).padding(8) }
            }
            .overlay(alignment: .topLeading) {
                if isMakingPreview { ProgressView().controlSize(.small).padding(9) }
            }
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(voice.displayName), \(voice.subtitle)")
        .accessibilityHint("Select and preview this voice")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct SettingsLanguageCell: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    let onSelect: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? HomeSpaceTheme.primary : HomeSpaceTheme.secondary)
                        .lineLimit(1)
                    // Returns nil when the native name adds nothing.
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(HomeSpaceTheme.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if isSelected { HelpiiGelCheckmark(size: 18) }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .modifier(SelectableSurface(cornerRadius: 9, isSelected: isSelected, isHovered: isHovered))
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subtitle.isEmpty ? title : "\(title), \(subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct MicrophoneSettingsContent: View {
    @ObservedObject var model: MicrophoneSettingsModel

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.microphone.title) {
            HomeSpaceSettingsGroup("Input device") {
                DividedRows(items: model.devices) { device in
                    MicrophoneDeviceRow(device: device, isSelected: model.isSelected(device), onSelect: { model.select(device) })
                }
            }
            HomeSpaceSettingsGroup("Test", info: SettingsInfo.microphoneTest) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        HelpiiGelButton(model.isTesting ? "Stop" : "Test microphone", appearance: .secondaryWhite, cornerRadius: 100) {
                            model.toggleTest()
                        }
                        MicrophoneLevelBarsView(level: model.level)
                        Spacer(minLength: 0)
                    }
                    // 11 medium in the controller's `statusColor`.
                    Text(model.testStatus.rawValue)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Self.color(hex: model.testStatus.statusColorHex))
                }
                .padding(14)
            }
        }
        .onAppear { model.refreshDevices() }
        .onDisappear { model.stopTest() }
    }

    private static func color(hex: String) -> Color {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        return Color(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

struct MicrophoneDeviceRow: View {
    let device: MicrophoneDeviceOption
    let isSelected: Bool
    let onSelect: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                Group {
                    if isSelected {
                        HelpiiGelCheckmark(size: 18)
                    } else {
                        Circle().strokeBorder(HomeSpaceTheme.tertiary, lineWidth: 1)
                    }
                }
                .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(device.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(HomeSpaceTheme.primary)
                    if let subtitle = device.subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(HomeSpaceTheme.tertiary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(HomeSpaceTheme.ink.opacity(isHovered ? 0.05 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered, isEnabled: device.isAvailable))
        .opacity(device.isAvailable ? 1 : 0.45)
        .disabled(!device.isAvailable)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct MicrophoneLevelBarsView: View {
    let level: Double

    var body: some View {
        HStack(spacing: MicrophoneLevelBars.spacing) {
            ForEach(0..<MicrophoneLevelBars.barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: MicrophoneLevelBars.barCornerRadius)
                    .fill(color(MicrophoneLevelBars.paint(index: index, level: level)))
                    .frame(width: MicrophoneLevelBars.barWidth, height: MicrophoneLevelBars.barHeight)
            }
        }
    }

    private func color(_ paint: MicrophoneLevelBars.Paint) -> Color {
        switch paint {
        case .unlit: HomeSpaceTheme.ink.opacity(0.12)
        case .green: HomeSpaceSettingsPalette.successGreen
        case .amber: HomeSpaceSettingsPalette.warnAmber
        case .red: HomeSpaceSettingsPalette.dangerRed
        }
    }
}

struct DictationSettingsPageContent: View {
    @ObservedObject var model: DictationPageModel

    /// This is the page the Settings window shows.
    enum Group: CaseIterable { case dictionary, language }
    static let groupOrder: [Group] = [.dictionary, .language]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.dictation.title) {
            ForEach(Self.groupOrder, id: \.self) { group in
                switch group {
                case .dictionary: dictionaryGroup
                case .language: languageGroup
                }
            }
        }
        .onAppear { model.pageAppeared() }
    }

    private var dictionaryGroup: some View {
        HomeSpaceSettingsGroup("Dictionary", info: SettingsInfo.dictionary) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField("Add a word", text: $model.draftWord)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(HomeSpaceTheme.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(HomeSpaceTheme.ink.opacity(0.07)))
                        .onSubmit { model.addDraftWord() }
                    HelpiiGelButton("Add", cornerRadius: 100) { model.addDraftWord() }
                        .opacity(model.isDraftEmpty ? 0.5 : 1)
                }
                if !model.words.isEmpty {
                    FlexWrapHStackLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(model.words, id: \.self) { word in
                            DictionaryWordChip(word: word, onDelete: { model.removeWord(word) })
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var languageGroup: some View {
        HomeSpaceSettingsGroup("Language", info: SettingsInfo.dictationLanguage) {
            HomeSpaceSettingsToggleRow(
                "Auto-detect language",
                analyticsKey: "auto_detect_language",
                isOn: Binding(get: { model.isAutoDetectEnabled }, set: { model.setAutoDetect($0) })
            )
            HomeSpaceSettingsRowDivider()
            VStack(alignment: .leading, spacing: 10) {
                HomeSpaceSettingsSearchField("Search languages", text: $model.languageSearchText)
                if let noMatches = model.noMatchesText {
                    Text(noMatches)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(HomeSpaceTheme.tertiary)
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(model.visibleLanguages) { language in
                        SettingsLanguageCell(
                            title: language.name,
                            subtitle: language.subtitle,
                            isSelected: model.selectedLanguageCode == language.code,
                            onSelect: { model.selectLanguage(language.code) }
                        )
                    }
                }
            }
            .padding(14)
            .opacity(model.isAutoDetectEnabled ? 0.35 : 1)
            .allowsHitTesting(!model.isAutoDetectEnabled)
            .animation(.easeOut(duration: 0.2), value: model.isAutoDetectEnabled)
        }
    }
}

struct DictionaryWordChip: View {
    let word: String
    let onDelete: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        HStack(spacing: 5) {
            Text(word)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(HomeSpaceTheme.primary)
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(HomeSpaceTheme.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(Capsule().fill(HomeSpaceTheme.ink.opacity(isHovered ? 0.12 : 0.08)))
        .onHover { isHovered = $0 }
    }
}

struct ShortcutsSettingsContent: View {
    let slots: SettingsPageSlots

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.shortcuts.title) {
            HomeSpaceSettingsGroup("Talk to HeyHelpii") {
                slots.shortcutRow(.voiceHold)
                HomeSpaceSettingsRowDivider()
                slots.shortcutRow(.textTrigger)
            }
            HomeSpaceSettingsGroup("Dictation") {
                slots.shortcutRow(.dictationHold)
                HomeSpaceSettingsRowDivider()
                slots.shortcutRow(.handsFreeDictation)
            }
            HomeSpaceSettingsGroup {
                HomeSpaceSettingsActionRow("Reset to defaults") { slots.resetShortcuts() }
            }
        }
        .onDisappear { slots.shortcutsPageDisappeared() }
    }
}

enum CursorSwatchMetrics {
    static func color(_ choice: CursorColorChoice) -> Color {
        switch choice {
        case .red: Color(.sRGB, red: 0xFF / 255, green: 0x4C / 255, blue: 0x4C / 255)
        case .blue: Color(.sRGB, red: 0x33 / 255, green: 0x80 / 255, blue: 1)
        case .yellow: Color(.sRGB, red: 0xD4 / 255, green: 0xA0 / 255, blue: 0x17 / 255)
        case .green: Color(.sRGB, red: 0x26 / 255, green: 0xC2 / 255, blue: 0x81 / 255)
        case .purple: Color(.sRGB, red: 0x8E / 255, green: 0x5C / 255, blue: 0xF7 / 255)
        case .pink: Color(.sRGB, red: 0xFF / 255, green: 0x5C / 255, blue: 0xA8 / 255)
        case .orange: Color(.sRGB, red: 0xFF / 255, green: 0x8A / 255, blue: 0x2B / 255)
        case .teal: Color(.sRGB, red: 0x14 / 255, green: 0xB8 / 255, blue: 0xC4 / 255)
        case .indigo: Color(.sRGB, red: 0x58 / 255, green: 0x56 / 255, blue: 0xD6 / 255)
        case .graphite: Color(.sRGB, red: 0x6E / 255, green: 0x6E / 255, blue: 0x73 / 255)
        }
    }
}

struct CursorSettingsContent: View {
    @ObservedObject var model: CursorSettingsModel
    let glyph: (CursorColorChoice) -> AnyView
    var lookContent: AnyView? = nil

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.cursor.title) {
            if let lookContent { lookContent }
            VStack(alignment: .leading, spacing: 10) {
                Text("COLOR")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(HomeSpaceTheme.tertiary)
                    .padding(.horizontal, 4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                    ForEach(CursorColorChoice.allCases) { choice in
                        CursorColorSwatch(choice: choice, isSelected: model.color == choice, glyph: glyph(choice), onSelect: { model.select(choice) })
                    }
                }
                .frame(maxWidth: 520)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HomeSpaceSettingsGroup("Visibility") {
                HomeSpaceSettingsToggleRow(
                    "Hide floating cursor",
                    analyticsKey: "dock_cursor",
                    info: SettingsInfo.hideCursor,
                    isOn: Binding(get: { model.isDocked }, set: { model.setDocked($0) })
                )
            }
        }
    }
}

struct CursorColorSwatch: View {
    let choice: CursorColorChoice
    let isSelected: Bool
    let glyph: AnyView
    let onSelect: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        let color = CursorSwatchMetrics.color(choice)
        Button(action: onSelect) {
            glyph
                .frame(width: 30, height: 30)
                .rotationEffect(.degrees(-20))
                .shadow(color: color.opacity(0.75), radius: 8)
                .shadow(color: color.opacity(0.3), radius: 18)
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .modifier(SelectableSurface(cornerRadius: 20, isSelected: isSelected, isHovered: isHovered))
                .overlay(alignment: .topTrailing) {
                    if isSelected { HelpiiGelCheckmark(size: 20).padding(8) }
                }
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(choice.accessibilityLabel)
        .accessibilityHint(CursorColorChoice.accessibilityHint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
