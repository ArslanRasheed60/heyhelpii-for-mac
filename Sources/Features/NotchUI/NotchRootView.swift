import HelpiiDesign
import NotchCore
import SwiftUI

/// The notch root. Reactive: no timers at this level.
public struct NotchRootView: View {
    @ObservedObject private var panel: NotchPanelViewStore
    @ObservedObject private var root: NotchRootModel
    @ObservedObject private var activity: NotchActivityModel
    @ObservedObject private var notices: NotchNoticeModel
    private let actions: NotchSurfaceActions
    private let external: NotchExternalSurfaces
    private let hardwareNotchTopInset: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var glass = HelpiiGlass.shared

    public init(
        panel: NotchPanelViewStore, root: NotchRootModel, activity: NotchActivityModel, notices: NotchNoticeModel,
        actions: NotchSurfaceActions = NotchSurfaceActions(), external: NotchExternalSurfaces = NotchExternalSurfaces(),
        hardwareNotchTopInset: CGFloat
    ) {
        self.panel = panel
        self.root = root
        self.activity = activity
        self.notices = notices
        self.actions = actions
        self.external = external
        self.hardwareNotchTopInset = hardwareNotchTopInset
    }

    struct AnimationKey: Equatable {
        var presentation: NotchPresentation
        var width, height: CGFloat
    }

    private var state: NotchPanelViewState { panel.state }
    private var presentation: NotchPresentation { state.presentationOverride ?? root.presentation }
    private var hw: CGFloat { hardwareNotchTopInset }
    private var size: CGSize { state.visibleSize }
    private var curve: NotchAnimationCurve? {
        CoreCurves.curve(for: presentation, reduceMotion: reduceMotion, isChatBeingResized: root.isChatBeingResized)
    }

    public var body: some View {
        notchBodyContent
            .scaleEffect(state.contentScale, anchor: .top)
            .opacity(state.isSuppressedForFullscreen ? 0 : 1)
            .allowsHitTesting(!state.isSuppressedForFullscreen)
            .environment(\.colorScheme, .dark)
    }

    private var notchBodyContent: some View {
        ZStack(alignment: .top) {
            silhouette
            if presentation == .liveEvent(.introSkillPing) {
                external.introSkillPing(context)
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                    .zIndex(1)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .padding(.top, Self.topGap(isFloatingSliver: state.isFloatingSliver, presentation: presentation))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.controlActiveState, .active)
        .animation(curve?.animation, value: AnimationKey(presentation: presentation, width: size.width, height: size.height))
    }

    static func bodyFillOpacity(isFloatingSliver: Bool) -> Double { isFloatingSliver ? 0.22 : 1 }

    static func topGap(isFloatingSliver: Bool, presentation: NotchPresentation) -> CGFloat {
        isFloatingSliver && presentation == .idle ? 4 : 0
    }

    private var shape: AnyShape {
        Self.shape(for: NotchSilhouette.shape(hw: hw, isFloatingSliver: state.isFloatingSliver, presentation: presentation))
    }

    static func shape(for choice: NotchShapeChoice) -> AnyShape {
        switch choice {
        case .silhouette(let top, let bottom):
            AnyShape(NotchSilhouetteShape(topCornerRadius: top, bottomCornerRadius: bottom))
        case .pill(let top, let bottom, let concavity):
            AnyShape(NotchPillShape(topCornerRadius: top, bottomCornerRadius: bottom, topConcavity: concavity))
        }
    }

    /// Only a dark veil is drawn on the open panel (`glassVeilOpacity`): the housing is hardware and hides its own
    /// patch of screen. The resting notch and the status wings sit at the housing's height and stay black so they blend
    /// into it; the sliver and the pinned intro keep their own bodies.
    static func usesGlass(isActive: Bool, isFloatingSliver: Bool, presentation: NotchPresentation, height: CGFloat, hw: CGFloat) -> Bool {
        hasGlassLayer(isActive: isActive, isFloatingSliver: isFloatingSliver) && presentation != .onboardingPinned && height > hw + glassMinimumDrop
    }

    /// The glass layer stays in place under the black body whenever glass is on, so opening and closing only fades the black:
    /// no view is swapped in the middle of the notch's own animation.
    static func hasGlassLayer(isActive: Bool, isFloatingSliver: Bool) -> Bool { isActive && !isFloatingSliver }

    /// The black body's opacity.
    static func bodyFillOpacity(isFloatingSliver: Bool, usesGlass: Bool) -> Double {
        usesGlass ? glassVeilOpacity : bodyFillOpacity(isFloatingSliver: isFloatingSliver)
    }

    /// The dark veil between the open glass and the content. The veil darkens a bright backdrop enough for white text
    /// and gives every point of the panel something of its own, so it takes the scroll.
    static let glassVeilOpacity: Double = 0.6

    static let glassMinimumDrop: CGFloat = 14

    private var usesGlass: Bool {
        Self.usesGlass(isActive: glass.isActive, isFloatingSliver: state.isFloatingSliver, presentation: presentation, height: size.height, hw: hw)
    }

    private var silhouette: some View {
        ZStack(alignment: .top) {
            shape.fill(Color.black.opacity(Self.bodyFillOpacity(isFloatingSliver: state.isFloatingSliver, usesGlass: usesGlass)))
            // Sits between fill and content: lights the black, never the text.
            NotchLiveEventCornerGlow(presentation: presentation, agentTint: root.glowTint(for: presentation), curve: curve)
                .frame(width: size.width, height: size.height)
                .blendMode(.screen)
                .allowsHitTesting(false)
            if presentation == .onboardingPinned { shape.fill(Color.black) }
            content
                .padding(.horizontal, NotchSilhouette.horizontalInset)
                .padding(.top, NotchRootLayout.topPadding(hw: hw, presentation: presentation))
                .padding(.bottom, NotchRootLayout.bottomPadding(hw: hw, presentation: presentation))
                .frame(width: size.width, height: size.height, alignment: contentAlignment)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if presentation == .textInput {
                NotchComposerChrome(
                    hw: hw, isTutorialTextModeStep: root.isTutorialTextModeStep,
                    countdownArmedAt: root.tutorialComposerCountdownArmedAt, actions: actions
                )
            }
        }
        .compositingGroup()
        .clipShape(shape)
        .background {
            if Self.hasGlassLayer(isActive: glass.isActive, isFloatingSliver: state.isFloatingSliver) { NotchGlassBody(shape: shape) }
        }
        .overlay(alignment: .top) {
            if NotchRootLayout.showsTopSeam(isFloatingSliver: state.isFloatingSliver), !usesGlass {
                Rectangle().fill(Color.black).frame(height: 1).padding(.horizontal, NotchSilhouette.topCornerRadius)
            }
        }
        .overlay {
            if NotchRootLayout.showsSliverOutline(isFloatingSliver: state.isFloatingSliver) {
                Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1)
            }
        }
    }

    private var contentAlignment: Alignment {
        NotchRootLayout.contentAlignment(hw: hw, presentation: presentation) == .top ? .top : .center
    }

    private var context: NotchExternalSurfaces.Context {
        NotchExternalSurfaces.Context(
            availableWidth: max(NotchRootLayout.availableWidth(frameWidth: size.width), 0),
            hardwareNotchTopInset: hw,
            presentation: presentation
        )
    }

    // MARK: Surface switch

    private var kind: NotchSurfaceKind {
        NotchSurfaceRouter.surface(for: presentation, isOnboardingIntroSequenceActive: root.isOnboardingIntroSequenceActive)
    }

    private var transition: AnyTransition {
        Self.anyTransition(NotchSurfaceRouter.transition(for: presentation, reduceMotion: reduceMotion))
    }

    static func anyTransition(_ transition: NotchSurfaceTransition) -> AnyTransition {
        switch transition {
        case .none: .identity
        case .opacity: .opacity
        case .fadeScale(let scale, let curve):
            AnyTransition.opacity.combined(with: .scale(scale: scale, anchor: .top)).animation(curve.animation)
        }
    }

    /// Phases share one identity: the strip keeps `phaseStartedAt` through `.onChange(of: phase)`, so it outlives a phase change.
    static func identity(of kind: NotchSurfaceKind) -> String {
        if case .activity = kind { return "activity" }
        return String(describing: kind)
    }

    @ViewBuilder private var content: some View {
        let kind = kind
        if kind == .clear {
            Color.clear
        } else {
            surface(kind).id(Self.identity(of: kind)).transition(transition)
        }
    }

    @ViewBuilder private func surface(_ kind: NotchSurfaceKind) -> some View {
        switch kind {
        case .clear:
            Color.clear
        case .onboarding:
            NotchOnboardingContent(introHomeWelcomeActive: root.introHomeWelcomeActive, isSignedIn: root.isSignedIn, actions: actions) {
                external.onboardingCard(context)
            }
        case .textInput:
            external.textInput(context)
        case .textResponse:
            external.textResponse(context)
        case .agentPeek:
            external.agentPeek(context)
                .overlay(alignment: .top) {
                    external.voicePill(context).padding(.top, NotchRootLayout.voicePillTopPadding(hw: hw))
                }
        case .activity(let phase):
            NotchActivitySurface(phase: phase, model: activity, leadingTaskTint: root.leadingTaskTint, external: external)
        case .agent:
            NotchAgentSurface(model: activity, leadingTaskTint: root.leadingTaskTint, external: external)
        case .restingMark:
            NotchRestingMarkSurface(model: activity)
        case .handoff:
            if let event = presentation.liveEvent { NotchHandoffSurface(event: event) }
        case .dictionaryLearned:
            if case .dictionaryWordLearned(let word)? = presentation.liveEvent {
                NotchDictionaryLearnedSurface(word: word, top: hw, actions: actions)
            }
        case .dictationClipboard:
            if case .dictationCopiedToClipboard(let title)? = presentation.liveEvent {
                NotchDictationClipboardSurface(title: title, subtitle: notices.clipboardSubtitle, top: hw, actions: actions)
            }
        case .microphoneTrouble:
            if case .microphoneTrouble(let title, let subtitle, let settings)? = presentation.liveEvent {
                NotchMicrophoneTroubleSurface(
                    notice: MicrophoneTroubleNotice(title: title, subtitle: subtitle, showsMicrophoneSettingsAction: settings),
                    top: hw, actions: actions
                )
            }
        case .meetingCountdown:
            if case .meetingCountdown(let title, let startsAt, let join)? = presentation.liveEvent {
                NotchMeetingCountdownSurface(title: title, startsAt: startsAt, hasJoinAction: join, top: hw, notices: notices, actions: actions)
            }
        case .skillPinned, .sidecarLearningSuggestion, .mutedSpeakerVoiceReply, .documentAccess,
             .helpiiUpdate, .helpiiDrive, .morningSuggestions, .tutorialInvite:
            external.other(kind, context)
        }
    }
}

/// The system's glass in the notch's own outline: the regular, untinted glass Control Center uses. The notch is always in the
/// dark scheme, so the glass dims what is behind it enough for white text.
struct NotchGlassBody: View {
    var shape: AnyShape

    var body: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        }
    }
}
