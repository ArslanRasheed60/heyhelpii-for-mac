import CoreGraphics
import Foundation
import NotchCore
import Testing
@testable import SurfacesApp

/// Notch activity and chat wiring over the harness.
@MainActor @Suite(.serialized) struct NotchActivityWiringTests {
    @Test func aToolLabelEndsWhenVoiceLeavesProcessing() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        h.environment.companionState.voiceState = .processing
        notch.refresh()
        notch.ownInputs.customStatusLabel = "Searching the web…"
        #expect(notch.shell.presenter.presentation.liveEvent == .activityCustomStatus(label: "Searching the web…"))
        h.environment.companionState.voiceState = .responding
        notch.refresh()
        #expect(notch.ownInputs.customStatusLabel == nil)
        // Back to processing: the stale label does not return.
        h.environment.companionState.voiceState = .processing
        notch.refresh()
        #expect(notch.shell.presenter.presentation.liveEvent == .activityThinking)
    }

    /// The typed route keeps voice idle, so its label is untouched by refreshes.
    @Test func aTypedRouteLabelSurvivesRefreshesWhileVoiceStaysIdle() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.ownInputs.customStatusLabel = "Reading your apps…"
        notch.refresh()
        notch.refresh()
        #expect(notch.ownInputs.customStatusLabel == "Reading your apps…")
    }

    /// "Reading your document…" shows while the turn waits, and the label it replaced comes back only if nothing else
    /// wrote the status meanwhile.
    @Test func readingYourDocumentShowsAndHandsBack() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        h.environment.companionState.voiceState = .processing
        notch.refresh()
        notch.ownInputs.customStatusLabel = "Looking at your screen…"
        notch.readingDocument(true)
        #expect(notch.shell.presenter.presentation.liveEvent == .activityCustomStatus(label: "Reading your document…"))
        notch.readingDocument(false)
        #expect(notch.ownInputs.customStatusLabel == "Looking at your screen…")

        notch.readingDocument(true)
        notch.ownInputs.customStatusLabel = "Searching the web…"
        notch.readingDocument(false)
        #expect(notch.ownInputs.customStatusLabel == "Searching the web…")
    }

    /// The plate names the voice hold shortcut.
    @Test func theVoicePlateNamesTheHoldShortcut() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.noticeActions.holdKeysLabel = { "Control + Option" }
        notch.refresh()
        #expect(notch.chatComposer.shortcutName == "Control + Option")
    }

    /// A notice's timer starts once; recomputes while it shows never restart it, and a new notice gets its own.
    @Test func aMicrophoneNoticeTimerIsNotRestartedByRecomputes() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        let lifetime = NotchNotices.microphoneLifetime
        notch.ownInputs.microphoneNotice = MicrophoneTroubleNotice(title: "Mic", subtitle: "Quiet", showsMicrophoneSettingsAction: false)
        notch.refresh()
        h.advance(lifetime - 1)
        notch.refresh()
        notch.refresh()
        #expect(notch.ownInputs.microphoneNotice != nil)
        h.advance(1.2)
        #expect(notch.ownInputs.microphoneNotice == nil)  // Not pushed back by the recomputes.
    }
}
