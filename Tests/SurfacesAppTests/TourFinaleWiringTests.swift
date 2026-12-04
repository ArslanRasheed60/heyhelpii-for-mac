import CoreGraphics
import Foundation
import OnboardingKit
import Testing
@testable import SurfacesApp

/// The drawn finale's prefetch hand-off and the draw steps' card notes, over a fake backend.
@MainActor @Suite struct TourFinaleWiringTests {
    final class Backend: OnboardingBackend {
        var fresh: [String] = []
        var adopted = 0
        var adoptSucceeds = true
        var prefetched: [String] = []
        var discarded: [String] = []
        var ended: [DrawnTourWaitLoop.Outcome] = []
        func startInterviewSession(opener: String) {}
        func sendInterviewAnswer(_ text: String, note: String) {}
        func endInterviewSession() {}
        func interviewReplyState() -> (replyDone: Bool, quiet: Double) { (true, 9) }
        func buildStarterPlan(_ request: OnboardingStarterPlanRequest) async throws -> OnboardingStarterPlanResponse { .init() }
        func starterPlanRequest(transcript: [OnboardingInterviewTranscriptLine]) -> OnboardingStarterPlanRequest { .init(interview: transcript) }
        func applyStarterPlan(_ plan: OnboardingStarterPlanResponse) -> [String] { [] }
        func hasStarterCast() -> Bool { false }
        func beginDrawnTour(noteJSON: String) { fresh.append(noteJSON) }
        func drawnTourSnapshot() -> (liveDrawing: Bool, streaming: Bool, voiceIdle: Bool) { (false, false, true) }
        func endDrawnTour(outcome: DrawnTourWaitLoop.Outcome) { ended.append(outcome) }
        func revealBeats() -> [RevealBeat] { [] }
        func drawSnapshot() -> DrawStageSnapshot { DrawStageSnapshot() }
        func clearAnnotations() {}
        func clearCanvasIfDrawingVisible() {}
        func voiceEffect(_ effect: TutorialEffect) {}
        var driveHost: (any OnboardingDriveHost)? { nil }
        var firstName: String? { nil }
        func startDrawnTourPrefetch(noteJSON: String) -> Bool {
            prefetched.append(noteJSON)
            return true
        }
        func adoptDrawnTourPrefetch() -> Bool {
            adopted += 1
            return adoptSucceeds
        }
        func discardDrawnTourPrefetch(reason: String) { discarded.append(reason) }
        func hasActiveVoiceTurn() -> Bool? { false }
    }

    @Test func anAdoptedPrefetchStartsNoFreshTurn() async {
        let h = Harness()
        defer { h.cleanUp() }
        let backend = Backend()
        let onboarding = h.surfaces.onboarding
        onboarding.backend = backend
        onboarding.beginDrawnTour(noteJSON: "{\"kind\":\"tour_finale\"}", prefetched: true)
        #expect(backend.adopted == 1 && backend.fresh.isEmpty)
        await onboarding.endDrawnTour(outcome: .finished)
        #expect(backend.ended == [.finished])
    }

    @Test func aPrefetchThatIsGoneFallsBackToAFreshTurn() async {
        let h = Harness()
        defer { h.cleanUp() }
        let backend = Backend()
        backend.adoptSucceeds = false
        let onboarding = h.surfaces.onboarding
        onboarding.backend = backend
        onboarding.beginDrawnTour(noteJSON: "{}", prefetched: true)
        #expect(backend.adopted == 1 && backend.fresh == ["{}"])
        onboarding.beginDrawnTour(noteJSON: "{}", prefetched: false)
        #expect(backend.adopted == 1 && backend.fresh.count == 2)
        await onboarding.endDrawnTour(outcome: .noDrawing)
    }

    @Test func prefetchCallsReachTheBackendAndTheGateReadsTheKey() {
        let h = Harness()
        defer { h.cleanUp() }
        let backend = Backend()
        let onboarding = h.surfaces.onboarding
        onboarding.backend = backend
        #expect(onboarding.startDrawnTourPrefetch(noteJSON: "n"))
        onboarding.discardDrawnTourPrefetch(reason: "the tour ended")
        #expect(backend.prefetched == ["n"] && backend.discarded == ["the tour ended"])
        onboarding.markProviderConnected(false)
        #expect(onboarding.drawnTourPrefetchContext() == (signedIn: false, activeVoiceTurn: false))
        onboarding.markProviderConnected(true)
        #expect(onboarding.drawnTourPrefetchContext().signedIn)
    }

    @Test func cardNotesNeedTheirStepAndAVisibleCard() {
        let h = Harness()
        defer { h.cleanUp() }
        let onboarding = h.surfaces.onboarding
        // Not on the draw steps, and no tour window: both notes are left out.
        #expect(onboarding.tourCardScreenshotNote(displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), imagePixelSize: CGSize(width: 1440, height: 900)) == nil)
        #expect(onboarding.highlightIsOnTourCard(CGRect(x: 0, y: 0, width: 10, height: 10)) == nil)
        #expect(!onboarding.isTourCardVisibleNow())
    }
}
