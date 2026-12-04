import AppKit
import HelpiiDesign
import HelpiiSound
import CompanionApp
import SurfacesApp
import WorkApp
import CursorMotionKit
import DrawingPen
import EdgeDeckKit
import Foundation
import HomeWindowKit
import NotchCore
import OnboardingKit
import AppCore
import SettingsKit
import ShortcutsKit
import SwiftUI
import SystemContext
import TakeoverKit
import VoiceKit

/// `CompanionPenSource` over Surfaces' per-display hand-off.
@MainActor
final class ShellPenSource: CompanionPenSource {
    private let surfaces: SurfacesFeature

    init(surfaces: SurfacesFeature) { self.surfaces = surfaces }

    var penHandoff: PenHandoff { surfaces.penHandoff }
    func publishFollowerStroke(_ message: PenStrokeMessage) { surfaces.publishPenStroke(message) }
}

/// What a press and Escape ask of surfaces and Work. Companion overlays its own flags on `escapeSurfaces()`.
@MainActor
final class ShellSurfaceEffects: CompanionSurfaceEffects {
    private let surfaces: SurfacesFeature
    private let work: WorkFeature
    private let state: CompanionState

    init(surfaces: SurfacesFeature, work: WorkFeature, state: CompanionState) {
        self.surfaces = surfaces
        self.work = work
        self.state = state
    }

    func perform(_ effect: VoicePressEffect) {
        switch effect {
        case .resetNotch:
            surfaces.notch.mutatePresenter { $0.endVoiceTurnEarly(now: $1) }
        case .dismissPanel:
            surfaces.notch.mutatePresenter { $0.dismiss(now: $1) }
        case .notifyNotchSystemOverlay:
            surfaces.notch.localInputEvent()
        case .showOverlayOnAllScreens:
            surfaces.cursor.showOverlay()
        case .onboardingStageHandOff:
            _ = surfaces.onboarding.stageManagerHandoffBeforeScreenshot()
        case .reattachCursor:
            surfaces.cursor.model.reattach()
        case .cancelTransientHide:
            surfaces.cursor.cancelTransientHide()
        case .scheduleTransientHide:
            surfaces.cursor.scheduleTransientHide()
        case .driveScreenRecordingPermissionFlow:
            surfaces.onboarding.driveScreenRecordingPermissionFlow()
        case .hideOnboardingPrompt:
            break
        default:
            break
        }
    }

    func perform(_ effect: EscapeEffect) {
        switch effect {
        case .abortOnboardingReveal:
            surfaces.onboarding.abortReveal()
        case .noteOnboardingVideoEscapePress:
            surfaces.onboarding.escapePressed()
        case .skipOnboardingVideo:
            surfaces.onboarding.skipVideo()
        case .stopLesson:
            work.lessons.stopPlayback()
        case .closeNotchDocument:
            surfaces.notch.mutatePresenter { $0.closeDocument(now: $1) }
        case .collapseExpandedReply:
            surfaces.notch.mutatePresenter { presenter, _ in presenter.tabs.closeFullReply(reason: nil) }
        case .cancelNotchTextResponse, .clearLiveReply, .dismissResponseCard:
            surfaces.notch.dismissResponse(reason: "escape")
        case .closeNotchTextInput:
            surfaces.notch.mutatePresenter { $0.closeTextInput(now: $1) }
        case .closeNotchChatSession:
            surfaces.notch.mutatePresenter { $0.closeChatSession(reason: .escape, now: $1) }
        case .playChime(let kind, let volume):
            if let chime = Chime(rawValue: kind) { ChimePlayer.shared.playThroughA(chime, volume: Float(volume)) }
        case .cancelProactiveAdjustment:
            work.proactive.coordinator.suggestions.cancelAdjustment(source: .escapeKey)
        default:
            break
        }
    }

    func cursorPressState() -> CursorPressState {
        let cursor = surfaces.cursor.model
        return CursorPressState(isDetached: cursor.state.isCursorDetached, isEnabled: cursor.state.isHelpiiCursorEnabled, isOverlayVisible: cursor.isOverlayVisible)
    }

    func escapeSurfaces() -> EscapeSurfaceState {
        var surfaceState = EscapeSurfaceState()
        let presenter = surfaces.notch.shell.presenter
        surfaceState.isSystemOverlayInteractionActive = surfaces.notch.shell.overlay.isEngaged(now: surfaces.platform.now())
        surfaceState.isNotchDocumentTabShown = presenter.tabs.selected == .document
        surfaceState.isExpandedReplyShown = presenter.tabs.expandedReplyEntryID != nil && presenter.presentation.isAgentPeek
        surfaceState.isNotchTextResponseInProgress = state.isTextResponseInProgress
        surfaceState.isResponseCardShowing = state.textResponseHasFinishedStreaming
        surfaceState.isNotchTextInputShowing = presenter.isTextInputActive
        surfaceState.isOnboardingInterviewSendOffInProgress = surfaces.onboarding.isRevealSendOffInProgress
        surfaceState.isOnboardingVideoShowing = surfaces.cursor.content.isOnboardingVideoShown
        surfaceState.isLessonPlaying = work.lessons.isPlaying
        surfaceState.isProactiveAdjustmentListening = work.proactive.coordinator.suggestions.adjustment != nil
        surfaceState.isNotchChatSessionOpen = presenter.isNotchChatSessionOpen
        return surfaceState
    }

    func textTriggerPressed() {
        let presenter = surfaces.notch.shell.presenter
        let isOpen = presenter.isNotchChatSessionOpen
        guard isOpen || presenter.world.routesRepliesToChatWhenOnboarded else {
            // Not onboarded and no chat: `helpiiDismissPanel`, then the text input.
            perform(VoicePressEffect.dismissPanel)
            surfaces.notch.mutatePresenter { $0.openTextInput(agentFollowUp: false, now: $1) }
            showOverlayIfHidden()
            playCue(.controlDoubleTapOpenedTextInput)
            return
        }
        if isOpen, presenter.notchChatComposerIsFocused {
            surfaces.notch.mutatePresenter { $0.closeChatSession(reason: .doubleControl, now: $1) }  // Chime kind 3 at 0.7.
            playCue(.controlDoubleTapClosedTextInput)
        } else if isOpen {
            surfaces.notch.mutatePresenter { presenter, _ in
                presenter.tabs.select(.chat)
                presenter.tabs.requestComposerFocus()
            }
            playCue(.controlDoubleTapOpenedTextInput)
        } else {
            surfaces.notch.mutatePresenter { $0.openChatSession(via: .doubleControl, now: $1) }
            showOverlayIfHidden()
            playCue(.controlDoubleTapOpenedTextInput)
        }
    }

    /// Set by the shell, so cues go through the Companion's chimes.
    var playCue: (ChimeTrigger) -> Void = { _ in }

    private func showOverlayIfHidden() {
        if !surfaces.cursor.model.isOverlayVisible, !state.isCompatibilityModeActive { surfaces.cursor.showOverlay() }
    }

    // Companion's `CompanionCanvasSurfaces` owns the buttons and handles; nothing of theirs lives in Surfaces.
    func tearDownCanvasSurfaces() {}
    func cleanUpCanvasSurfacesForNewTurn() {}
    func reevaluateCanvasCardHandles(allowed: Bool) {}
}

/// The compatibility steps Surfaces owns.
@MainActor
final class ShellCompatibilitySurfaces: CompatibilitySurfaceHost {
    private let surfaces: SurfacesFeature

    init(surfaces: SurfacesFeature) {
        self.surfaces = surfaces
    }

    var isOverlayVisible: Bool {
        get { surfaces.cursor.model.isOverlayVisible }
        set { surfaces.cursor.model.isOverlayVisible = newValue }
    }
    var overlayHasWindows: Bool { !surfaces.cursor.controllers.isEmpty }
    var allPermissionsGranted: Bool {
        [PermissionKind.microphone, .accessibility, .screenRecording].allSatisfy { surfaces.platform.permissions.isGranted($0) }
    }
    var showOnboardingVideo: Bool { surfaces.cursor.content.isOnboardingVideoShown }
    var hasIntroVideoPlayer: Bool { surfaces.onboarding.video != nil }
    var isIntroVideoPlayingOrWaiting: Bool { surfaces.onboarding.video?.isPlaying == true }  // Only a playing or waiting video resumes.

    func perform(_ step: CompatibilityTeardownStep) {
        switch step {
        case .postDismissPanel:
            surfaces.notch.mutatePresenter { $0.dismiss(now: $1) }
        case .hideResponseCards:
            surfaces.notch.dismissResponse(reason: "compatibility")
        case .stopLaunchFlights:
            surfaces.edge.flightPlayer.cancelAll()
        case .hideOverlay:
            surfaces.cursor.hideOverlay()
        case .markOverlayHidden:
            isOverlayVisible = false
        default:
            break  // Handoff is dormant; the rest have no surface yet.
        }
    }

    func showOverlayOnAllScreens() { surfaces.cursor.showOverlay() }
    func startWindowPickerWatch() { surfaces.beginWindowPickerWatch() }
    func pauseIntroVideo() { surfaces.onboarding.video?.pause() }
    func playIntroVideo() { surfaces.onboarding.video?.resume() }
    func tearDownIntroVideo() { surfaces.onboarding.video?.stop() }
}

/// Other features' content for the notch.
@MainActor
final class ShellSurfaceContent: SurfacesContentProviding {
    private let companion: CompanionFeature
    private let work: WorkFeature

    init(companion: CompanionFeature, work: WorkFeature) {
        self.companion = companion
        self.work = work
    }

    private var chip: some View {
        HelpiiHandoffChip()
    }

    static func gelAppearance(_ role: ConsentButtonRole) -> HelpiiGelButtonAppearance {
        switch role {
        case .primary: .primaryBlue
        case .secondary: .secondaryWhite
        case .outline: .secondaryOutline
        }
    }

    func driveSurface(isConsent: Bool, hardwareNotchTopInset: CGFloat) -> AnyView? {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if isConsent {
            return AnyView(
                ConsentNotchSurface(
                    state: companion.driveNotch, hardwareNotchTopInset: hardwareNotchTopInset,
                    chip: { glyph in HelpiiHandoffChip(glyph: HelpiiHandoffGlyph(rawValue: glyph.rawValue) ?? .drive) },
                    stamp: { HelpiiConsentYouStamp() },
                    button: { spec, action in
                        HelpiiGelButton(
                            spec.title, appearance: Self.gelAppearance(spec.role), fillsWidth: spec.fillsWidth, minimumHeight: 34, labelFontSize: 13,
                            action: { action() }
                        )
                        .frame(minWidth: 100, maxWidth: spec.fillsWidth ? .infinity : nil)
                    }))
        }
        return AnyView(DriveNotchSurface(state: companion.driveNotch, hardwareNotchTopInset: hardwareNotchTopInset, reduceMotion: reduce, chip: { self.chip }))
    }

    /// The section lives on the notch tabs, by index into the page's sections.
    func peekSettings(sectionIndex: Binding<Int>) -> AnyView? {
        let sections = SettingsSection.allCases
        let selection = Binding<SettingsSection>(
            get: { sections.indices.contains(sectionIndex.wrappedValue) ? sections[sectionIndex.wrappedValue] : sections[0] },
            set: { sectionIndex.wrappedValue = sections.firstIndex(of: $0) ?? 0 })
        return AnyView(work.settings.page(selection: selection))
    }

    func documentContent(url: URL) -> AnyView? { HomeSpaceDocumentPreviewProvider.preview?(url.path, true) }

    func applyPortraits(_ view: AnyView) -> AnyView { AnyView(work.portraits.apply(to: view)) }
}
