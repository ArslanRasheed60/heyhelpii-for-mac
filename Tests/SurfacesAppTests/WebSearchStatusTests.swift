import Foundation
import NotchCore
import Testing

@testable import SurfacesApp

/// "Searching the web…" in the notch while the model searches: the turn's stream state and its label written through
/// the lane rules of.
@MainActor @Suite struct WebSearchStatusTests {
    @Test func aVoiceTurnShowsTheSearchWhileProcessing() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        h.environment.companionState.voiceState = .processing
        notch.refresh()
        notch.toolStreamStatus("searching")
        #expect(notch.ownInputs.customStatusLabel == "Searching the web…")
        #expect(notch.shell.presenter.world.notchActivityCustomStatusLabel == "Searching the web…")
        // The search's result is the next status: the label goes.
        notch.toolStreamStatus("")
        #expect(notch.ownInputs.customStatusLabel == nil)
    }

    @Test func aVoiceTurnSkipsWhileListening() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        h.environment.companionState.voiceState = .listening
        notch.refresh()
        notch.toolStreamStatus("searching")
        #expect(notch.ownInputs.customStatusLabel == nil)
        #expect(notch.toolStatusStream.isSearchingTheWeb)
    }

    /// The typed route takes the label only while no text has streamed yet.
    @Test func aTypedAnswerShowsItOnlyBeforeTextStreams() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        h.environment.companionState.isTextResponseInProgress = true
        notch.refresh()
        notch.toolStreamStatus("searching")
        #expect(notch.ownInputs.customStatusLabel == "Searching the web…")
        notch.toolStreamStatus("")
        h.environment.companionState.textResponseStreamingText = "Here is"
        notch.refresh()
        notch.toolStreamStatus("searching")
        #expect(notch.ownInputs.customStatusLabel == nil)
    }

    /// Tool statuses only move the running tool; the dispatcher writes the tool's own label.
    @Test func toolStatusesDoNotWriteTheLabel() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        h.environment.companionState.voiceState = .processing
        notch.refresh()
        notch.toolStreamStatus("tool:capture_screen")
        #expect(notch.ownInputs.customStatusLabel == nil)
        #expect(notch.toolStatusStream.runningToolName == "capture_screen")
        notch.resetToolStatusStream()
        #expect(notch.toolStatusStream == NotchToolStatusStreamState())
    }
}
