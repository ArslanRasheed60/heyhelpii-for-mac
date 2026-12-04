import HelpiiDesign
import SettingsKit
import SwiftUI

/// The intro window's measurements: the step list on the left, then the page.
public enum IntroWindowMetrics {
    public static let railWidth: CGFloat = OnboardingStyle.railWidth
    public static let pageWidth: CGFloat = 450
    public static let width: CGFloat = railWidth + pageWidth
}

/// View state of the intro. Timelines run on the injected clock.
@MainActor public final class PreSignInIntroViewModel: ObservableObject {
    @Published public var flow: PreSignInIntroFlow
    @Published public var isConnected: Bool
    @Published public var displayName: String?
    @Published public private(set) var hatchProgress = HatchTimeline.initialProgress
    @Published public private(set) var hatchRotation = 0.0
    @Published public private(set) var hatchGlyphOpacity = 0.0
    @Published public private(set) var hatchGlowOpacity = 0.0
    @Published public private(set) var hatchFlightOpacity = 1.0
    @Published public private(set) var hatchPowerUpWiggle = 0
    @Published public private(set) var titleReveal = 0.0
    @Published public private(set) var bodyReveal = 0.0
    @Published public private(set) var ctaReveal = 0.0
    @Published public private(set) var colorReveal = 0.0
    @Published public var pickedColorIndex: Int?
    @Published public var pickedLanguages: [String] = []
    @Published public var languageLimitReached = false
    @Published public var languageQuery = ""
    public var languages: [(code: String, name: String)] = []

    /// The models behind the model page and the voice page. Nil in tests and previews, where those pages show only
    /// their header and footer and count as ready.
    public var setup: OnboardingSetupModels?
    /// Asked once, when the person leaves the welcome page, to fill `setup`. Making those models can look at a saved
    /// key, and that should follow something the person did, not the window opening.
    public var loadSetup: () -> OnboardingSetupModels? = { nil }
    public var onChime: (OnboardingChime, Float) -> Void = { _, _ in }
    public var onEvent: (OnboardingEvent) -> Void = { _ in }
    public var onPickColor: (Int) -> Void = { _ in }
    public var onSaveDiscovery: (DiscoveryChannel, String) -> Void = { _, _ in }
    public var onSaveLanguages: ([String]) -> Void = { _ in }
    /// Starts the mark's flight to the notch. Whoever sets this must call `onLanded` when the flight lands.
    public var requestFlight: (_ onLanded: @escaping @MainActor () -> Void) -> Void = { landed in landed() }
    public var onHandoffToNotch: () -> Void = {}
    public var reducesMotion: () -> Bool = { false }

    public let clock: OnboardingClock
    private var hatchTask: Task<Void, Never>?
    private var advanceTask: Task<Void, Never>?

    public init(flow: PreSignInIntroFlow = PreSignInIntroFlow(), isConnected: Bool = false, clock: OnboardingClock = SystemOnboardingClock()) {
        self.flow = flow
        self.isConnected = isConnected
        self.clock = clock
    }

    public var step: PreSignInIntroStep { flow.step }

    /// "Get started" on the welcome page: on to the model page, whether or not a key is already saved.
    public func continueFromWelcome() {
        guard flow.step == .whatIsHelpii else { return }
        onEvent(.init("intro_cta", ["action": "start"]))
        if setup == nil { setup = loadSetup() }
        flow.begin()
        stepChanged()
    }

    /// Records whether a model provider is connected. The step stays where it is: the person walks the model page and
    /// the voice page themselves.
    public func connectionChanged(_ connected: Bool) {
        isConnected = connected
    }

    /// Whether the model page lets the person move on. Without setup models there is nothing to wait for.
    var isModelSetupReady: Bool {
        guard let card = setup?.modelKeys else { return true }
        return SetupReadiness.model(card)
    }

    /// The model page's Continue. Refused until the page is ready (`SetupReadiness.model`): a provider connected and a
    /// model chosen, or a saved key whose model list could not be loaded. The event names the provider and nothing
    /// else.
    public func continueFromModel() {
        guard flow.step == .modelSetup, isModelSetupReady else { return }
        onEvent(.init("continue_model_setup", setup.map { ["provider": $0.modelKeys.providerID] } ?? [:]))
        flow.continueFromModel()
        stepChanged()
    }

    /// The voice page's Continue, or with `skipped` its skip button. Continue is refused while the chosen provider has
    /// no key; the skip asks for nothing. The event names who will speak: the chosen provider once it has its key,
    /// `system` for the Mac's own voice, or `saved_key` when the person skips while another saved key can speak.
    public func continueFromVoice(skipped: Bool) {
        guard flow.step == .voiceSetup else { return }
        var provider = SetupCopy.systemVoiceProvider
        if let card = setup?.voiceKeys {
            if let skip = SetupReadiness.voiceSkip(card) {
                guard skipped else { return }
                provider = skip.eventProvider
            } else {
                provider = card.providerID
            }
        }
        onEvent(.init("continue_voice_setup", ["provider": provider]))
        // A sample still playing stops with the page.
        setup?.voices.pageDisappeared()
        flow.continueFromVoice()
        stepChanged()
    }

    public func pick(_ channel: DiscoveryChannel) {
        onChime(.skillUp, 0.3)
        advanceTask?.cancel()
        let autoAdvance = flow.pick(channel)
        onSaveDiscovery(channel, "")
        guard autoAdvance else { return }
        advanceTask = Task { [weak self] in
            guard let self, (try? await self.clock.sleep(seconds: PreSignInIntroFlow.channelAdvanceDelay)) != nil, !Task.isCancelled else { return }
            self.flow.channelAdvanceFired()
            self.stepChanged()
        }
    }

    public func submitOther() {
        let kind = flow.submitOther()
        onSaveDiscovery(.other, flow.otherDetail)
        onEvent(.init("submit_discovery_channel_other", ["detail": kind]))
        stepChanged()
    }

    public func toggleLanguage(_ code: String) {
        let result = PreSignInIntroFlow.toggleLanguage(code, in: pickedLanguages)
        pickedLanguages = result.picked
        languageLimitReached = result.limitReached
    }

    public func continueFromLanguage() {
        advanceTask?.cancel()
        onEvent(.init("continue_voice_language", ["languages": PreSignInIntroFlow.languageAnalyticsValue(pickedLanguages)]))
        onSaveLanguages(pickedLanguages)
        flow.continueFromLanguage()
        stepChanged()
    }

    public func pickColor(_ index: Int) {
        pickedColorIndex = index
        onPickColor(index)
        onEvent(.init("pick_color"))
        flow.colorPicked()
        stepChanged()
    }

    public func goBack() {
        // Back from the voice page: a sample still playing stops with the page.
        if flow.step == .voiceSetup { setup?.voices.pageDisappeared() }
        flow.goBack()
        stepChanged()
    }

    public func stepChanged(reduceMotion explicit: Bool? = nil) {
        let reduceMotion = explicit ?? reducesMotion()
        hatchTask?.cancel()
        switch flow.step {
        case .modelSetup:
            // Settings may have changed the key since this page was last shown.
            setup?.modelKeys.refresh()
        case .voiceSetup:
            setup?.voiceKeys.refresh()
            setup?.voices.pageAppeared()
        case .openHelpii:
            colorReveal = 0
        case .hatched:
            hatchTask = Task { [weak self] in await self?.runHatch(reduceMotion: reduceMotion) }
        default:
            break
        }
    }

    /// Brings the colour swatches in. The step change left them hidden and this runs in a later update, so they
    /// animate in from nothing.
    public func revealColors(reduceMotion: Bool) {
        guard flow.step == .openHelpii else { return }
        withAnimation(HatchTimeline.colorRevealAnimation(reduceMotion: reduceMotion).animation) { colorReveal = 1 }
    }

    public func waitForHatch() async { await hatchTask?.value }

    private func resetHatch() {
        hatchProgress = HatchTimeline.initialProgress
        hatchRotation = 0
        hatchGlyphOpacity = 0
        hatchGlowOpacity = 0
        hatchFlightOpacity = 1
        titleReveal = 0
        bodyReveal = 0
        ctaReveal = 0
    }

    private func runHatch(reduceMotion: Bool) async {
        resetHatch()
        onChime(.hatching, 0.85)
        for stage in HatchTimeline.stages(reduceMotion: reduceMotion) {
            guard flow.step == .hatched, !Task.isCancelled else { return }
            withAnimation(stage.animation?.animation) {
                if let v = stage.progress { hatchProgress = v }
                if let v = stage.rotation { hatchRotation = v }
                if let v = stage.glyph { hatchGlyphOpacity = v }
                if let v = stage.glow { hatchGlowOpacity = v }
            }
            if stage.sleep > 0, (try? await clock.sleep(seconds: stage.sleep)) == nil { return }
        }
        let reveal = HatchTimeline.revealAnimation(reduceMotion: reduceMotion).animation
        let gap = HatchTimeline.revealGap(reduceMotion: reduceMotion)
        let setters: [(PreSignInIntroViewModel) -> Void] = [{ $0.titleReveal = 1 }, { $0.bodyReveal = 1 }, { $0.ctaReveal = 1 }]
        for (index, set) in setters.enumerated() {
            guard flow.step == .hatched, !Task.isCancelled else { return }
            withAnimation(reveal) { set(self) }
            if index < 2, (try? await clock.sleep(seconds: gap)) == nil { return }
        }
    }

    public func giveHome(reduceMotion: Bool = false) async {
        guard hatchFlightOpacity == 1, flow.step == .hatched else { return }
        onEvent(.init("give_helpii_a_home"))
        onChime(.helpiiQuestion, 0.95)
        if !reduceMotion {
            try? await clock.sleep(seconds: HatchTimeline.powerUpLeadIn)
            hatchPowerUpWiggle += 1
            try? await clock.sleep(seconds: HatchTimeline.powerUpHold)
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            requestFlight { [weak self] in
                self?.onChime(.helpiiSurprised, 0.95)
                continuation.resume()
            }
            withAnimation(.easeIn(duration: 0.18)) { hatchFlightOpacity = 0 }
        }
        try? await clock.sleep(seconds: HatchTimeline.postLandingWait)
        if flow.step == .hatched { onHandoffToNotch() }
    }
}

/// The intro window: the step list on the left and the current page on the right. Every page is a header, its working
/// area, then a footer row with Back on the left and the page's one main action on the right.
public struct PreSignInIntroModalView: View {
    @ObservedObject var model: PreSignInIntroViewModel
    var colors: [Color]
    var accent: Color
    var onHeightChange: (CGFloat) -> Void
    @AppStorage(HelpiiPanelStylePreference.transparentPanesKey) private var transparentPanes = HelpiiPanelStylePreference.defaultTransparentPanes
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var shake = 0
    @FocusState private var otherFocused: Bool
    @FocusState private var searchFocused: Bool

    public init(model: PreSignInIntroViewModel, colors: [Color], accent: Color, onHeightChange: @escaping (CGFloat) -> Void = { _ in }) {
        self.model = model
        self.colors = colors
        self.accent = accent
        self.onHeightChange = onHeightChange
    }

    static let chipSpacing: CGFloat = 8
    /// A short page still fills the window the panel opens at, so the rail never looks cut off.
    static let minimumHeight = OnboardingPanelSpec.intro.contentSize.height
    /// Header to working area, and working area to footer.
    static let groupSpacing: CGFloat = 14
    /// The framed area the mark sits in on the welcome page and when it first appears.
    static let stageHeight: CGFloat = 110

    /// The step's place in the rail, from zero.
    static func position(in flow: PreSignInIntroFlow) -> Int { flow.railSteps.firstIndex(of: flow.step) ?? 0 }

    /// The rail's rows. They show progress only: a step is reached by its page's own buttons.
    static func railItems(for flow: PreSignInIntroFlow) -> [OnboardingRailItem] {
        OnboardingRailItem.rows(titles: flow.railSteps.map { IntroCopy.railTitles[$0] ?? "" }, currentIndex: position(in: flow))
    }

    /// "Step 2 of 6", above the page's title.
    static func eyebrow(for flow: PreSignInIntroFlow) -> String { "Step \(position(in: flow) + 1) of \(flow.railSteps.count)" }

    /// The person's colour: the one they just picked here, or the one they came in with.
    private var tint: Color {
        model.pickedColorIndex.flatMap { colors.indices.contains($0) ? colors[$0] : nil } ?? accent
    }

    public var body: some View {
        let step = model.step
        OnboardingShell(usesTransparentPanes: transparentPanes) {
            OnboardingRail(items: Self.railItems(for: model.flow), accent: tint)
        } page: {
            page(step)
                .id(step)
                .transition(.asymmetric(
                    insertion: .offset(y: 12).combined(with: .scale(scale: 0.985)).combined(with: .opacity),
                    removal: .offset(y: -8).combined(with: .scale(scale: 0.985)).combined(with: .opacity)
                ))
                .animation(OnboardingAnimationSpec.stepChange(reduceMotion: reduceMotion).animation, value: step)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: IntroWindowMetrics.width)
        .onPreferenceChange(IntroHeightKey.self) { onHeightChange($0) }
        .onHover { hovering in
            if hovering, step == .whatIsHelpii, !reduceMotion { shake += 1 }
        }
    }

    /// One page at its own height, never the window's: the rail stretches to whatever height the window has, so the
    /// height the window should take is read here, off the page alone.
    private func page(_ step: PreSignInIntroStep) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            OnboardingPageHeader(
                eyebrow: Self.eyebrow(for: model.flow), title: IntroCopy.title(step, name: model.displayName), message: IntroCopy.subtitle(step),
                info: IntroCopy.info(step), titleOpacity: step == .hatched ? model.titleReveal : 1, messageOpacity: step == .hatched ? model.bodyReveal : 1)
            content.padding(.top, Self.groupSpacing)
            Spacer(minLength: Self.groupSpacing)
            footer
        }
        .padding(OnboardingStyle.pagePadding)
        .frame(width: IntroWindowMetrics.pageWidth, alignment: .topLeading)
        .frame(minHeight: Self.minimumHeight, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { Color.clear.preference(key: IntroHeightKey.self, value: $0.size.height) })
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .whatIsHelpii: welcome
        case .modelSetup:
            if let setup = model.setup { ModelSetupPage(card: setup.modelKeys, accent: tint) }
        case .voiceSetup:
            if let setup = model.setup { VoiceSetupPage(card: setup.voiceKeys, voices: setup.voices, accent: tint) }
        case .whereHeardAbout: discovery
        case .pickLanguage: languages
        case .openHelpii: colorRow
        case .hatched: OnboardingStage { hatchGlyph }.frame(height: Self.stageHeight)
        default: EmptyView()
        }
    }

    /// Back on the left whenever the step has somewhere to go back to; the step's main action on the right, on the
    /// steps the flow gives one (`hasFooter`): the colour step has none, and the discovery step only once Other is
    /// picked. The row keeps its height when either is missing, so a page does not jump when its action appears.
    private var footer: some View {
        HStack(spacing: 8) {
            if model.flow.backTarget != nil {
                // The button's own inset is taken back, so its arrow lines up with the page's left edge.
                OnboardingGhostButton("Back", systemImage: "chevron.left") { model.goBack() }.padding(.leading, -8)
            }
            Spacer(minLength: 0)
            if model.flow.hasFooter { mainAction }
        }
        .frame(height: OnboardingStyle.controlHeight)
    }

    @ViewBuilder private var mainAction: some View {
        switch model.step {
        case .whatIsHelpii:
            OnboardingPrimaryButton(IntroCopy.startTitle, accent: tint) { model.continueFromWelcome() }
        case .modelSetup:
            if let setup = model.setup {
                ModelSetupContinue(card: setup.modelKeys, accent: tint) { model.continueFromModel() }
            } else {
                OnboardingPrimaryButton(IntroCopy.continueTitle, accent: tint) { model.continueFromModel() }
            }
        case .voiceSetup:
            if let setup = model.setup {
                VoiceSetupActions(
                    card: setup.voiceKeys, check: setup.voices.voiceCheck, accent: tint,
                    onSkip: { model.continueFromVoice(skipped: true) }, onContinue: { model.continueFromVoice(skipped: false) })
            } else {
                OnboardingPrimaryButton(IntroCopy.continueTitle, accent: tint) { model.continueFromVoice(skipped: false) }
            }
        case .whereHeardAbout:
            // Picking any other chip moves on by itself; only Other waits for what is typed.
            OnboardingPrimaryButton(IntroCopy.continueTitle, accent: tint) { model.submitOther() }
        case .pickLanguage:
            OnboardingPrimaryButton(IntroCopy.continueTitle, accent: tint) { model.continueFromLanguage() }
        case .hatched:
            OnboardingPrimaryButton(IntroCopy.giveHome, accent: tint) {
                Task { await model.giveHome(reduceMotion: reduceMotion) }
            }
            .opacity(model.ctaReveal)
        default: EmptyView()
        }
    }

    private var welcome: some View {
        OnboardingStage {
            OnboardingLogoTile(side: 64)
                .shadow(color: tint.opacity(0.55), radius: 18)
                .shadow(color: tint.opacity(0.35), radius: 36)
                .keyframeAnimator(initialValue: 0.0, trigger: shake) { view, angle in
                    view.rotationEffect(.degrees(angle))
                } keyframes: { _ in
                    KeyframeTrack(\.self) {
                        for (value, duration) in zip(HatchTimeline.enterShakeAngles, HatchTimeline.enterShakeDurations) {
                            CubicKeyframe(value, duration: duration)
                        }
                    }
                }
        }
        .frame(height: Self.stageHeight)
        .accessibilityHidden(true)
    }

    private var discovery: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlexWrapHStackLayout(horizontalSpacing: Self.chipSpacing, verticalSpacing: Self.chipSpacing) {
                ForEach(DiscoveryChannel.allCases, id: \.self) { channel in
                    IntroTextChip(title: channel.title, isSelected: model.flow.pickedChannel == channel, accent: tint) {
                        model.pick(channel)
                        if channel == .other { otherFocused = true }
                    }
                }
            }
            if model.flow.pickedChannel == .other {
                TextField(
                    "", text: Binding(get: { model.flow.otherDetail }, set: { model.flow.setOtherDetail($0) }),
                    prompt: Text(IntroCopy.otherPrompt).foregroundStyle(OnboardingStyle.secondaryText)
                )
                    .focused($otherFocused)
                    .onSubmit { model.submitOther() }
                    .onboardingFieldBox(isFocused: otherFocused, accent: tint)
                    .accessibilityLabel(IntroCopy.otherPrompt)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var languages: some View {
        let query = model.languageQuery.trimmingCharacters(in: .whitespaces)
        let sections = PreSignInIntroFlow.languageSections(model.languages, preferredCodes: Locale.preferredLanguages, query: query)
        return VStack(alignment: .leading, spacing: 10) {
            TextField(
                "", text: $model.languageQuery,
                prompt: Text(IntroCopy.searchPrompt(count: model.languages.count)).foregroundStyle(OnboardingStyle.secondaryText)
            )
            .focused($searchFocused)
            .onboardingFieldBox(isFocused: searchFocused, accent: tint)
            .accessibilityLabel(IntroCopy.searchPrompt(count: model.languages.count))
            if sections.allSatisfy({ $0.languages.isEmpty }) {
                Text(IntroCopy.noMatch(query)).font(OnboardingStyle.labelFont).foregroundStyle(OnboardingStyle.secondaryText)
            }
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                if let title = section.title {
                    Text(title).font(OnboardingStyle.labelFont).foregroundStyle(OnboardingStyle.secondaryText)
                }
                FlexWrapHStackLayout(horizontalSpacing: Self.chipSpacing, verticalSpacing: Self.chipSpacing) {
                    ForEach(section.languages, id: \.code) { language in
                        IntroTextChip(title: language.name, isSelected: model.pickedLanguages.contains(language.code), accent: tint) {
                            model.toggleLanguage(language.code)
                        }
                    }
                }
            }
            if model.languageLimitReached {
                Text(IntroCopy.limitReached(PreSignInIntroFlow.languageLimit)).font(OnboardingStyle.labelFont).foregroundStyle(SetupStyle.warning)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var colorRow: some View {
        FlexWrapHStackLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(colors.enumerated()), id: \.offset) { index, color in
                let r = HatchTimeline.swatchReveal(amount: model.colorReveal, index: index)
                IntroColorSwatch(color: color, isSelected: model.pickedColorIndex == index) { model.pickColor(index) }
                    .opacity(r)
                    .offset(y: 10 * (1 - r))
                    .accessibilityLabel("Color \(index + 1) of \(colors.count)")
            }
        }
        // The swatch's own margin is taken back, so the first one lines up with the page's left edge.
        .padding(.leading, -IntroColorSwatch.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            guard !Task.isCancelled else { return }
            model.revealColors(reduceMotion: reduceMotion)
        }
    }

    private var hatchGlyph: some View {
        ZStack {
            Circle().fill(tint.opacity(0.55)).frame(width: 88, height: 88).blur(radius: 26).opacity(model.hatchGlowOpacity)
            // The mark grows as it hatches: `hatchProgress` is its scale.
            OnboardingLogoFace(width: 78, color: tint)
                .shadow(color: tint.opacity(0.55), radius: 16)
                .shadow(color: tint.opacity(0.35), radius: 32)
                .scaleEffect(model.hatchProgress)
                .rotationEffect(.degrees(model.hatchRotation))
                .opacity(model.hatchGlyphOpacity)
                .keyframeAnimator(initialValue: IntroPowerUp(), trigger: model.hatchPowerUpWiggle) { view, value in
                    view.scaleEffect(value.scale).rotationEffect(.degrees(value.angle))
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        for key in HatchTimeline.powerUpScale { CubicKeyframe(key.value, duration: key.duration) }
                    }
                    KeyframeTrack(\.angle) {
                        for key in HatchTimeline.powerUpAngle { CubicKeyframe(key.value, duration: key.duration) }
                    }
                }
        }
        .frame(width: 96, height: 96)
        .opacity(model.hatchFlightOpacity)
        .accessibilityHidden(true)
    }
}

private struct IntroPowerUp {
    var scale = 1.0
    var angle = 0.0
}

/// The tallest page on screen. While one page leaves and the next arrives both report, and the window keeps the
/// taller until the old one is gone.
private struct IntroHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A choice shown as a small tag: where the person heard about the app, a language. Chosen, it takes the person's
/// colour and a tick.
struct IntroTextChip: View {
    var title: String
    var isSelected: Bool
    var accent: Color = .white
    var action: () -> Void
    @ViewState private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: 5) {
                if isSelected {
                    Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(accent).accessibilityHidden(true)
                }
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(OnboardingStyle.primaryText).lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(shape.fill(isSelected ? accent.opacity(0.18) : (hovered ? Color.white.opacity(0.1) : OnboardingStyle.fieldFill)))
            .overlay(shape.strokeBorder(isSelected ? accent.opacity(0.75) : OnboardingStyle.fieldStroke, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One colour to pick, as a rounded square. The chosen one wears a white ring.
struct IntroColorSwatch: View {
    var color: Color
    var isSelected: Bool
    var action: () -> Void
    @ViewState private var hovered = false

    static let side: CGFloat = 30
    /// Room around the swatch for the ring and the hover growth.
    static let margin: CGFloat = 2

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(color)
                .frame(width: Self.side, height: Self.side)
                .shadow(color: color.opacity(0.35), radius: 5)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).inset(by: -3).stroke(.white.opacity(0.95), lineWidth: 1.5)
                    }
                }
                .scaleEffect(hovered ? 1.08 : 1)
                .animation(.timingCurve(0.23, OnboardingAnimationSpec.settleCurveControlY, 0.32, 1, duration: 0.16), value: hovered)
                .frame(width: Self.side + Self.margin * 2, height: Self.side + Self.margin * 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Flight overlay state.
@MainActor public final class IntroHatchFlightViewModel: ObservableObject {
    @Published public private(set) var pose: HatchFlight.Pose
    private let start: CGPoint
    private let landing: CGPoint
    private let clock: OnboardingClock

    public init(start: CGPoint, landing: CGPoint, clock: OnboardingClock = SystemOnboardingClock()) {
        self.start = start
        self.landing = landing
        self.clock = clock
        pose = HatchFlight.start(start)
    }

    /// Runs the whole timeline.
    public func run(onEvent: @escaping @MainActor (HatchFlight.Event) -> Void) async {
        let mid = HatchFlight.mid(start: start, landing: landing)
        let end = HatchFlight.end(start: start, landing: landing)
        withAnimation(HatchFlight.firstLeg.animation) { pose = mid }
        try? await clock.sleep(seconds: HatchFlight.firstLegDuration)
        withAnimation(HatchFlight.secondLeg.animation) { pose = end }
        var elapsed = HatchFlight.firstLegDuration
        for entry in HatchFlight.events {
            try? await clock.sleep(seconds: entry.time - elapsed)
            elapsed = entry.time
            onEvent(entry.event)
        }
    }
}

public struct IntroHatchFlightView: View {
    @ObservedObject var model: IntroHatchFlightViewModel
    var color: Color

    public init(model: IntroHatchFlightViewModel, color: Color) {
        self.model = model
        self.color = color
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.32))
                .frame(width: 74, height: 74)
                .blur(radius: 22)
                .opacity(model.pose.glow * 0.62)
                .scaleEffect(1.06)
                .position(model.pose.position)
            OnboardingLogoFace(width: 78, color: color)
                .shadow(color: color.opacity(model.pose.glow * 0.55), radius: 10)
                .shadow(color: color.opacity(model.pose.glow * 0.35), radius: 22)
                .scaleEffect(model.pose.scale)
                .rotationEffect(.degrees(model.pose.rotation))
                .opacity(model.pose.opacity)
                .position(model.pose.position)
        }
        .ignoresSafeArea()
    }
}
