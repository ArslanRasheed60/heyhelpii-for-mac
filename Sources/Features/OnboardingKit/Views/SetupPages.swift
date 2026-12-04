import AppKit
import HelpiiDesign
import SettingsKit
import SwiftUI

/// Sizes and colours the two setup pages share.
enum SetupStyle {
    /// A warm amber for a line that says something went wrong. Red would read as an alarm on the dark panel.
    static let warning = Color(red: 1, green: 0.74, blue: 0.42)
    /// The green of a check that found the key working.
    static let working = Color(red: 0.3, green: 0.83, blue: 0.55)
    /// The column the row labels sit in, wide enough for "Speech model".
    static let labelWidth: CGFloat = 84
    static let rowSpacing: CGFloat = 8
    static let smallFont = Font.system(size: 11.5)
    /// The height of a page's working area. Rows that need more scroll inside it. With the header and footer the
    /// window is about 555 points high, which fits a small laptop screen.
    static let areaHeight: CGFloat = 360
    /// The room kept beside the voice menu for the spinner shown while a sample is made.
    static let spinnerSide: CGFloat = 16
    /// How much of a scrolling area's bottom edge fades out, to show there is more below.
    static let fadeHeight: CGFloat = 18
    /// How many times an empty voice list is asked for again, and how long between asks.
    static let voiceAskLimit = 4
    static let voiceAskGap: UInt64 = 1_500_000_000
    /// The most search results the voice page shows. Settings > Voice shows them all.
    static let searchResultLimit = 6
}

/// What the person has typed on a setup page and not yet saved. The key text lives here only until Save, which hands
/// it to the card and clears it at once.
struct SetupDraft: Equatable {
    var key = ""
    var replacingKey = false
    var address = ""
    var changingAddress = false
    var typedModel = ""

    /// Another provider starts clean. Nothing typed for the last one carries over, a key least of all: it must never
    /// be saved under, or sent to, a provider it was not typed for.
    mutating func providerChanged() { self = SetupDraft() }

    /// The card stored the key: the typed text is dropped at once.
    mutating func keySaved() {
        key = ""
        replacingKey = false
    }

    mutating func addressSaved() {
        address = ""
        changingAddress = false
    }
}

/// What a setup area watches to keep new rows in view: rows are added at the bottom when a key is saved or a list
/// arrives, and a scrolling area then shows its last row. Picking another provider changes the rows too, but the
/// person is looking at the cards then, so the area stays where it is.
struct SetupAreaRows: Equatable {
    var provider: String
    var rows: String
}

/// A setup page's working area. It is always `SetupStyle.areaHeight` high, with its rows at the top: picking another
/// provider or saving a key changes the rows, and a window that grew and shrank with them would move the cards under
/// the pointer. Rows that need more room scroll, so a provider with a long note never makes the window taller than a
/// small screen. While it scrolls its bottom edge fades, and rows added at the bottom are brought into view.
struct SetupArea<Content: View>: View {
    var rows: SetupAreaRows
    @ViewBuilder var content: Content
    @ViewState private var contentHeight: CGFloat = 0

    private static var bottom: String { "setup-area-bottom" }

    var body: some View {
        let scrolls = contentHeight > SetupStyle.areaHeight + 0.5
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: SetupStyle.rowSpacing) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(GeometryReader { Color.clear.preference(key: SetupAreaHeightKey.self, value: $0.size.height) })
                    // Room for the last row to scroll clear of the faded edge.
                    Color.clear.frame(height: scrolls ? SetupStyle.fadeHeight : 0).id(Self.bottom)
                }
            }
            .onPreferenceChange(SetupAreaHeightKey.self) { contentHeight = $0 }
            .onChange(of: rows) { old, new in
                guard old.provider == new.provider else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(trigger: scrolls)
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: scrolls ? SetupStyle.fadeHeight : 0)
            }
        }
        .frame(height: SetupStyle.areaHeight)
    }
}

private struct SetupAreaHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Greyed text for an empty field, so a hint never reads as something already typed.
private func setupPrompt(_ text: String) -> Text {
    Text(text).foregroundStyle(OnboardingStyle.secondaryText)
}

/// One row of a setup page: a small label on the left, its control on the right.
struct SetupRow<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(label)
                .font(OnboardingStyle.labelFont)
                .foregroundStyle(OnboardingStyle.secondaryText)
                .frame(width: SetupStyle.labelWidth, alignment: .leading)
                .accessibilityHidden(label.isEmpty)
            content
        }
        .frame(minHeight: OnboardingStyle.controlHeight)
    }
}

/// A line under a row, lined up with the controls.
private struct SetupNote: View {
    var text: String
    var color = OnboardingStyle.secondaryText

    var body: some View {
        Text(text)
            .font(SetupStyle.smallFont)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, SetupStyle.labelWidth + 8)
    }
}

/// The status line of a tiny test request, under the Model or Voice row: a spinner while it runs, a green check when
/// the key works, and what went wrong otherwise. What it costs and the provider's own words are behind the info
/// button; Retry shows only when the provider could not be reached.
struct SetupCheckLine: View {
    @ObservedObject var check: KeyCheckModel

    var body: some View {
        if let line = check.line, let status = check.status {
            HStack(spacing: 5) {
                symbol(status)
                Text(line)
                    .font(SetupStyle.smallFont)
                    .foregroundStyle(status.blocksSetup || status == .noCredit ? SetupStyle.warning : OnboardingStyle.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                OnboardingInfoButton(check.info, topic: line)
                if check.offersRetry { OnboardingGhostButton(KeyCheckCopy.retry) { check.retry() } }
                Spacer(minLength: 0)
            }
            .padding(.leading, SetupStyle.labelWidth + 8)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private func symbol(_ status: KeyCheckStatus) -> some View {
        switch status {
        case .checking:
            ProgressView().controlSize(.mini)
        case .working, .rateLimited:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(SetupStyle.working).accessibilityHidden(true)
        case .keyRefused, .modelUnavailable, .noCredit:
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11)).foregroundStyle(SetupStyle.warning).accessibilityHidden(true)
        case .unreachable, .unknown:
            Image(systemName: "wifi.exclamationmark").font(.system(size: 10)).foregroundStyle(OnboardingStyle.secondaryText).accessibilityHidden(true)
        }
    }
}

/// The top of a setup page, the same for the model and for the voice: the provider cards (the chosen provider's own
/// note behind an info button beside their label), its address when it is reached at one, its API key, and a line
/// when saving went wrong. It acts through the card Settings uses, so both always show the same key.
struct SetupKeyRows: View {
    @ObservedObject var card: KeyRingCardModel
    var accent: Color
    /// The few words under a provider's name.
    var line: (String) -> String
    /// The small tag beside a provider's name, if it has one.
    var tag: (String) -> String? = { _ in nil }
    @Binding var draft: SetupDraft
    @FocusState private var keyFocused: Bool
    @FocusState private var addressFocused: Bool

    var body: some View {
        providers
            // The provider can also change from outside this page: Settings shows the same card and can be open
            // beside the intro. Whoever changed it, what was typed for the last provider goes.
            .onChange(of: card.providerID) { _, _ in draft.providerChanged() }
        if card.usesEndpoint { addressRow }
        keyRow
        if SetupKeyLink.isShown(isConnected: card.isConnected), let link = SetupCopy.keyLink(provider: card.providerID) {
            SetupKeyLinkRow(link: link, accent: accent)
        }
        if let failure = card.failureLine { SetupNote(text: failure, color: SetupStyle.warning) }
    }

    /// The chosen provider's note, shown only behind the info button. Nil when it has none.
    static func providerNote(_ provider: KeyRingProviderOption?) -> String? {
        guard let detail = provider?.detail, !detail.isEmpty else { return nil }
        return detail
    }

    /// The label, with the chosen provider's note behind an info button, then two cards to a row.
    private var providers: some View {
        let options = card.providers
        let rows = stride(from: 0, to: options.count, by: 2).map { Array(options[$0..<min($0 + 2, options.count)]) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(KeyRingCopy.providerLabel).font(OnboardingStyle.labelFont).foregroundStyle(OnboardingStyle.secondaryText)
                if let note = Self.providerNote(card.selectedProvider) {
                    OnboardingInfoButton(note, topic: card.selectedProvider?.name ?? KeyRingCopy.providerLabel)
                }
            }
            // The info button is a little taller than the label: the row keeps one height with or without it.
            .frame(height: 16, alignment: .leading)
            ForEach(rows, id: \.first?.id) { row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(row) { option in
                        OnboardingChoiceCard(title: option.name, detail: line(option.id), isSelected: option.id == card.providerID, accent: accent, tag: tag(option.id)) {
                            select(option.id)
                        }
                    }
                    // An odd last card keeps its half of the row.
                    if row.count == 1 { Color.clear.frame(maxWidth: .infinity).frame(height: 1) }
                }
                // The row is as tall as its taller card, and both cards fill it.
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 2)
    }

    /// Cleared here as well as on the change itself, so the old text is gone in the same update as the new provider
    /// appears.
    private func select(_ id: String) {
        draft.providerChanged()
        card.selectProvider(id)
    }

    /// The address of a provider reached at one. An address is not a secret, so a saved one stays readable, with
    /// Change beside it.
    private var addressRow: some View {
        SetupRow(label: KeyRingCopy.endpointLabel) {
            if let saved = card.endpoint, !draft.changingAddress {
                HStack(spacing: 8) {
                    Image(systemName: "network").font(.system(size: 11)).foregroundStyle(OnboardingStyle.secondaryText).accessibilityHidden(true)
                    Text(saved)
                        .font(.system(size: 12.5))
                        .foregroundStyle(OnboardingStyle.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    OnboardingSecondaryButton(KeyRingCopy.change) {
                        draft.address = saved
                        draft.changingAddress = true
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(KeyRingCopy.endpointLabel), \(saved)")
            } else {
                TextField("", text: $draft.address, prompt: setupPrompt(card.selectedProvider?.endpointPlaceholder ?? KeyRingCopy.endpointLabel))
                    .focused($addressFocused)
                    .onSubmit(saveAddress)
                    .onboardingFieldBox(isFocused: addressFocused, accent: accent)
                    .accessibilityLabel(KeyRingCopy.endpointLabel)
                OnboardingSecondaryButton(KeyRingCopy.save, action: saveAddress)
                    .disabled(Self.isBlank(draft.address))
                if draft.changingAddress {
                    OnboardingGhostButton(KeyRingCopy.cancel) {
                        draft.address = ""
                        draft.changingAddress = false
                    }
                }
            }
        }
    }

    private func saveAddress() {
        guard !Self.isBlank(draft.address), card.saveEndpoint(draft.address) else { return }
        draft.addressSaved()
    }

    /// A saved key shows only its ending, with Replace. Taking a key away is left to Settings. For a provider reached
    /// at an address the key is optional, as its placeholder says.
    private var keyRow: some View {
        SetupRow(label: KeyRingCopy.keyLabel) {
            if let saved = card.saved, !draft.replacingKey {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill").font(.system(size: 11)).foregroundStyle(accent).accessibilityHidden(true)
                    Text(KeyRingCopy.saved(hint: saved.hint)).font(.system(size: 12.5)).foregroundStyle(OnboardingStyle.primaryText).lineLimit(1)
                    Spacer(minLength: 0)
                    OnboardingSecondaryButton(KeyRingCopy.replace) { draft.replacingKey = true }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(card.selectedProvider?.name ?? "") \(KeyRingCopy.keyLabel), \(KeyRingCopy.saved(hint: saved.hint))")
            } else {
                SecureField("", text: $draft.key, prompt: setupPrompt(card.selectedProvider?.placeholder ?? KeyRingCopy.keyLabel))
                    .focused($keyFocused)
                    .onSubmit(saveKey)
                    .onboardingFieldBox(isFocused: keyFocused, accent: accent)
                    .accessibilityLabel("\(card.selectedProvider?.name ?? "") \(KeyRingCopy.keyLabel)")
                OnboardingSecondaryButton(KeyRingCopy.save, action: saveKey)
                    .disabled(Self.isBlank(draft.key))
                if draft.replacingKey {
                    OnboardingGhostButton(KeyRingCopy.cancel) {
                        draft.key = ""
                        draft.replacingKey = false
                    }
                }
            }
        }
    }

    /// Straight to the card, which trims and stores it. Once it is stored the typed text is dropped; if storing fails
    /// the text stays so the person can correct it, and the card's line says what happened.
    private func saveKey() {
        guard !Self.isBlank(draft.key), card.saveKey(draft.key) else { return }
        draft.keySaved()
    }

    static func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Under the key row: where that provider's key is made, opened in the browser, with any more about it behind an info
/// button.
struct SetupKeyLinkRow: View {
    var link: SetupKeyLink
    var accent: Color
    @ViewState private var hovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button { NSWorkspace.shared.open(link.url) } label: {
                HStack(spacing: 3) {
                    Text(link.title)
                    Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(accent.opacity(hovered ? 1 : 0.85))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .pointerCursor()
            .help(link.url.absoluteString)
            .accessibilityAddTraits(.isLink)
            if let info = link.info { OnboardingInfoButton(info, topic: link.title) }
        }
        .padding(.leading, SetupStyle.labelWidth + 8)
    }
}

/// On the voice page while lines would be spoken in the Mac's own plain voice: a button to the Mac's voice settings,
/// with the tip behind an info button.
struct SetupMacVoiceRow: View {
    var body: some View {
        SetupRow(label: MacVoiceTip.title) {
            OnboardingSecondaryButton(MacVoiceTip.openTitle) { MacVoiceTip.openVoiceSettings() }
            OnboardingInfoButton(MacVoiceTip.text, topic: MacVoiceTip.title)
            Spacer(minLength: 0)
        }
    }
}

/// The model page: who answers. Provider, key, then one of the models that key reaches.
struct ModelSetupPage: View {
    @ObservedObject var card: KeyRingCardModel
    var accent: Color
    @ViewState private var draft = SetupDraft()

    var body: some View {
        SetupArea(rows: rows) {
            SetupKeyRows(card: card, accent: accent, line: SetupCopy.modelProviderLine, tag: SetupCopy.modelProviderTag, draft: $draft)
            if card.services.offersModels { modelRows }
            if let check = card.modelCheck, card.isConnected { SetupCheckLine(check: check) }
        }
        .onAppear { card.refresh() }
    }

    /// The rows under the cards change with the key, the address, the state of the model list and a failure line.
    private var rows: SetupAreaRows {
        SetupAreaRows(
            provider: card.providerID,
            rows: [
                card.saved?.revision ?? "", card.endpoint ?? "", String(describing: card.modelsState), card.failureLine ?? "", card.chosenModelID ?? "",
                card.modelCheck?.line ?? "",
            ].joined(separator: "|"))
    }

    /// The menu shows a chosen model only when the provider listed it; a typed one has its own line below.
    private var listedChoice: String? {
        card.chosenModelID.flatMap { chosen in card.models.contains { $0.id == chosen } ? chosen : nil }
    }

    @ViewBuilder private var modelRows: some View {
        if !card.isConnected {
            SetupRow(label: KeyRingCopy.modelLabel) {
                OnboardingMenuField(
                    options: [], selectedID: nil, placeholder: card.usesEndpoint ? KeyRingCopy.needsEndpoint : KeyRingCopy.needsKey, onSelect: { _ in }
                )
                .disabled(true)
                .opacity(0.6)
            }
        } else {
            switch card.modelsState {
            case .hidden:
                EmptyView()
            case .loading:
                SetupRow(label: KeyRingCopy.modelLabel) {
                    ProgressView().controlSize(.small)
                    Text(KeyRingCopy.loadingModels).font(SetupStyle.smallFont).foregroundStyle(OnboardingStyle.secondaryText)
                    Spacer(minLength: 0)
                }
            case .failed:
                SetupRow(label: KeyRingCopy.modelLabel) {
                    Text(card.usesEndpoint ? KeyRingCopy.endpointModelsFailed : KeyRingCopy.modelsFailed)
                        .font(SetupStyle.smallFont)
                        .foregroundStyle(OnboardingStyle.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    OnboardingSecondaryButton(SetupCopy.tryAgain) { card.retryModels() }
                }
                // A saved key is enough to move on. A server at an address needs its model's name typed instead.
                if card.usesEndpoint { typedModelRows } else { SetupNote(text: SetupCopy.modelLater) }
            case .loaded:
                if card.models.isEmpty {
                    SetupRow(label: KeyRingCopy.modelLabel) {
                        Text(card.usesEndpoint ? KeyRingCopy.endpointNoModels : KeyRingCopy.noModels)
                            .font(SetupStyle.smallFont)
                            .foregroundStyle(OnboardingStyle.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                } else {
                    SetupRow(label: KeyRingCopy.modelLabel) {
                        OnboardingMenuField(
                            options: card.models.map { .init(id: $0.id, label: $0.label) }, selectedID: listedChoice,
                            placeholder: KeyRingCopy.chooseModel, onSelect: { card.chooseModel($0) }
                        )
                        .spoken(as: KeyRingCopy.modelLabel)
                    }
                }
                if card.usesEndpoint { typedModelRows }
            }
        }
    }

    /// A model's name typed by hand, for a server that lists none or lists it under another name.
    @ViewBuilder private var typedModelRows: some View {
        SetupRow(label: "") {
            TextField("", text: $draft.typedModel, prompt: setupPrompt(KeyRingCopy.typedModelPlaceholder))
                .onSubmit(useTypedModel)
                .onboardingFieldBox()
                .accessibilityLabel(KeyRingCopy.typedModelPlaceholder)
            OnboardingSecondaryButton(KeyRingCopy.useModel, action: useTypedModel)
                .disabled(SetupKeyRows.isBlank(draft.typedModel))
        }
        if let chosen = card.chosenModelID, !card.models.contains(where: { $0.id == chosen }) {
            SetupNote(text: KeyRingCopy.usingModel(chosen))
        }
    }

    private func useTypedModel() {
        if card.chooseTypedModel(draft.typedModel) { draft.typedModel = "" }
    }
}

/// The model page's main action. It watches the card, so it wakes the moment a key is saved and a model chosen.
struct ModelSetupContinue: View {
    @ObservedObject var card: KeyRingCardModel
    var accent: Color
    var action: () -> Void

    var body: some View {
        let ready = SetupReadiness.model(card)
        OnboardingPrimaryButton(IntroCopy.continueTitle, accent: accent, action: action)
            .disabled(!ready)
            .accessibilityHint(ready ? "" : SetupReadiness.holds(card.modelCheck?.status) ? card.modelCheck?.line ?? "" : SetupCopy.needsModel(usesEndpoint: card.usesEndpoint))
    }
}

/// The voice page: who speaks. Provider and key, then that provider's speech model where it offers a choice, and one
/// of its voices. Picking a voice plays a short sample of it.
struct VoiceSetupPage: View {
    @ObservedObject var card: KeyRingCardModel
    @ObservedObject var voices: VoiceSettingsModel
    var accent: Color
    @ViewState private var draft = SetupDraft()
    /// How often an empty voice list has been asked for again since the provider or key last changed.
    @ViewState private var asks = 0

    var body: some View {
        SetupArea(rows: SetupAreaRows(provider: card.providerID, rows: rows)) {
            SetupKeyRows(card: card, accent: accent, line: SetupCopy.voiceProviderLine, tag: SetupCopy.voiceProviderTag, draft: $draft)
            if card.saved != nil {
                if !card.speechModels.isEmpty { speechModelRow }
                voiceRow
                if let finder = Self.finder(provider: card.providerID, voices: voices) { VoiceSearchRows(voices: voices, info: finder, accent: accent) }
            }
            if SetupReadiness.showsMacVoiceTip(skip: SetupReadiness.voiceSkip(card), hasNaturalVoice: voices.hasNaturalMacVoice) {
                SetupMacVoiceRow()
            }
        }
        // Arriving with a key already saved checks the speaking voice, or shows the answer kept for it.
        .onAppear { voices.syncVoiceCheck() }
        // The list follows the provider and its key: another provider or a new key means other voices. A search made
        // for the last provider goes with it.
        .onChange(of: card.providerID) { old, _ in
            voices.clearFinder(provider: old)
            reloadVoices()
        }
        .onChange(of: card.saved) { _, _ in reloadVoices() }
    }

    /// The rows under the cards change with the key, a failure line, a sample that failed and what a search found.
    private var rows: String {
        let provider = card.providerID
        let found = (voices.finderResults[provider] ?? []).map(\.id).joined(separator: ",")
        return [
            card.saved?.revision ?? "", card.failureLine ?? "", voices.previewFailedID ?? "", found, voices.finderMessages[provider] ?? "", voices.voiceCheck.line ?? "",
        ].joined(separator: "|")
    }

    /// The search for a provider whose voices Settings > Voice can search (Fish Audio, ElevenLabs): its section's.
    /// Nil for any other provider, and when there is nothing to search with.
    static func finder(provider: String, voices: VoiceSettingsModel) -> VoiceFinderInfo? {
        guard voices.finder != nil else { return nil }
        return voices.sections.lazy.compactMap(\.finder).first { $0.providerID == provider }
    }

    private func reloadVoices() {
        asks = 0
        voices.pageAppeared()
    }

    private var speechModelRow: some View {
        SetupRow(label: KeyRingCopy.speechModelLabel) {
            OnboardingMenuField(
                options: card.speechModels.map { .init(id: $0.id, label: $0.label) }, selectedID: card.chosenSpeechModelID ?? card.speechModels[0].id,
                placeholder: KeyRingCopy.speechModelLabel, onSelect: { card.chooseSpeechModel($0) }
            )
            .spoken(as: KeyRingCopy.speechModelLabel)
        }
    }

    private var voiceOptions: [OnboardingMenuField.Option] {
        voices.sections.flatMap(\.voices).map { .init(id: $0.id, label: Self.menuLabel(name: $0.displayName, subtitle: $0.subtitle)) }
    }

    /// The menu shows names only, so a voice whose subtitle starts with its gender says it after the name.
    static func menuLabel(name: String, subtitle: String) -> String {
        let first = subtitle.split(separator: "·").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return ["Female", "Male"].contains(first) ? "\(name) · \(first)" : name
    }

    /// The provider's voices and a button that plays the current one. Some providers list an account's voices over the
    /// network, so the list can arrive a moment after the key is saved: while it is empty the row says so and asks
    /// again a few times, then offers Try again. A sample that could not be made is said under the row: that is how a
    /// wrong key shows on this page.
    @ViewBuilder private var voiceRow: some View {
        let options = voiceOptions
        let current = voices.effectiveVoiceID
        SetupRow(label: SetupCopy.voiceLabel) {
            if !options.isEmpty {
                OnboardingMenuField(options: options, selectedID: current, placeholder: SetupCopy.chooseVoice, onSelect: { voices.selectVoice($0) })
                    .spoken(as: SetupCopy.voiceLabel)
                // The spinner keeps its place while there is nothing to wait for, so the menu beside it does not
                // change width each time a sample is made.
                ZStack {
                    if let current, voices.previewLoadingIDs.contains(current) { ProgressView().controlSize(.small) }
                }
                .frame(width: SetupStyle.spinnerSide, height: SetupStyle.spinnerSide)
                OnboardingSecondaryButton(SetupCopy.playSample) {
                    if let current { voices.selectVoice(current) }
                }
            } else if asks < SetupStyle.voiceAskLimit {
                ProgressView().controlSize(.small)
                Text(SetupCopy.loadingVoices).font(SetupStyle.smallFont).foregroundStyle(OnboardingStyle.secondaryText)
                Spacer(minLength: 0)
            } else {
                Text(SetupCopy.noVoices).font(SetupStyle.smallFont).foregroundStyle(OnboardingStyle.secondaryText).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                OnboardingSecondaryButton(SetupCopy.tryAgain) { reloadVoices() }
            }
        }
        .task(id: VoiceAsk(isWaiting: options.isEmpty, count: asks)) {
            guard options.isEmpty, asks < SetupStyle.voiceAskLimit else { return }
            try? await Task.sleep(nanoseconds: SetupStyle.voiceAskGap)
            guard !Task.isCancelled else { return }
            voices.pageAppeared()
            asks += 1
        }
        if let current, voices.previewFailedID == current {
            SetupNote(text: SetupCopy.sampleFailed, color: SetupStyle.warning)
        }
        // The tiny spoken test of the chosen voice, once there is one to choose.
        if !options.isEmpty { SetupCheckLine(check: voices.voiceCheck) }
    }

    /// One wait for the voice list: it starts over when the list empties or the last ask came back empty.
    private struct VoiceAsk: Equatable {
        var isWaiting: Bool
        var count: Int
    }
}

/// Under the Voice row, for a provider whose voices can be searched: words, a pasted voice ID or a link find more
/// voices, and Use keeps one and makes it the speaking voice, as Add does in Settings > Voice. The menu then shows it
/// chosen and its sample plays. Only the first few results show here; Settings has the full search.
struct VoiceSearchRows: View {
    @ObservedObject var voices: VoiceSettingsModel
    var info: VoiceFinderInfo
    var accent: Color
    @FocusState private var focused: Bool

    private var provider: String { info.providerID }

    private var query: Binding<String> {
        Binding(get: { voices.finderQueries[provider] ?? "" }, set: { voices.finderQueries[provider] = $0 })
    }

    /// The results shown here: the first few.
    var shownResults: [VoiceTileOption] { Array((voices.finderResults[provider] ?? []).prefix(SetupStyle.searchResultLimit)) }

    var body: some View {
        let busy = voices.finderBusy.contains(provider)
        SetupRow(label: "") {
            TextField("", text: query, prompt: setupPrompt(info.placeholder))
                .focused($focused)
                .onSubmit(search)
                .onboardingFieldBox(isFocused: focused, accent: accent)
                // The field is narrow here, so its prompt can be cut short: the whole of it on hover and to VoiceOver.
                .help(info.placeholder)
                .accessibilityLabel(SetupCopy.voiceSearchLabel)
                .accessibilityHint(info.placeholder)
            // The same room as beside the voice menu, so the two buttons line up.
            ZStack {
                if busy { ProgressView().controlSize(.small) }
            }
            .frame(width: SetupStyle.spinnerSide, height: SetupStyle.spinnerSide)
            OnboardingSecondaryButton(VoiceFinderCopy.search, action: search)
                .disabled(SetupKeyRows.isBlank(query.wrappedValue))
                .accessibilityLabel(SetupCopy.searchVoices)
            // The provider's note on its voices, behind an info button rather than under the row.
            if let notice = info.notice { OnboardingInfoButton(notice, topic: SetupCopy.voiceSearchLabel) }
        }
        if let message = voices.finderMessages[provider] {
            SetupNote(text: message, color: message == VoiceFinderCopy.failed ? SetupStyle.warning : OnboardingStyle.secondaryText)
        }
        let results = shownResults
        if !results.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(results) { voice in resultRow(voice) }
            }
            .padding(.leading, SetupStyle.labelWidth + 8)
        }
    }

    private func resultRow(_ voice: VoiceTileOption) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                // A long name is cut to one line; the whole of it shows on hover.
                Text(voice.displayName).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(OnboardingStyle.primaryText).lineLimit(1)
                    .help(voice.displayName)
                if !voice.subtitle.isEmpty {
                    Text(voice.subtitle).font(SetupStyle.smallFont).foregroundStyle(OnboardingStyle.secondaryText).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            OnboardingSecondaryButton(SetupCopy.useVoice) { voices.keepVoice(voice, provider: provider) }
                .accessibilityLabel(SetupCopy.useVoiceLabel(voice.displayName))
        }
    }

    private func search() {
        guard !SetupKeyRows.isBlank(query.wrappedValue) else { return }
        voices.findVoices(provider: provider)
    }
}

/// The voice page's actions. Until the chosen provider has a key the person can skip: to the Mac's own voice when no
/// saved key can speak, or simply on when one already can. Once the provider has its key, Continue is all there is to
/// press.
struct VoiceSetupActions: View {
    @ObservedObject var card: KeyRingCardModel
    /// The speaking voice's check: a key it found refused, or a voice out of its reach, holds Continue.
    @ObservedObject var check: KeyCheckModel
    var accent: Color
    var onSkip: () -> Void
    var onContinue: () -> Void

    var body: some View {
        let skip = SetupReadiness.voiceSkip(card)
        let ready = SetupReadiness.voiceContinue(skip: skip, check: check.status)
        HStack(spacing: 8) {
            if let skip { OnboardingGhostButton(skip.title, action: onSkip) }
            OnboardingPrimaryButton(IntroCopy.continueTitle, accent: accent, action: onContinue)
                .disabled(!ready)
                .accessibilityHint(skip?.hint ?? (ready ? "" : check.line ?? ""))
        }
    }
}

extension OnboardingMenuField {
    /// What the menu shows: the chosen entry, or its hint when none is chosen.
    var shownLabel: String { options.first { $0.id == selectedID }?.label ?? placeholder }

    /// The menu named for VoiceOver, with what it shows as its value. A name alone would replace the chosen entry,
    /// and the choice would go unheard.
    func spoken(as name: String) -> some View {
        accessibilityLabel(name).accessibilityValue(shownLabel)
    }
}
