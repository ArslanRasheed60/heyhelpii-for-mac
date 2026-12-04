import CoreGraphics
import Foundation
import Testing
@testable import OnboardingKit

@Suite struct FinalePrefetchLogicTests {
    private let open = DrawnTourFinalePrefetch.GateInputs(
        runningStep: .finale, sendOffInProgress: false, debugInterviewOnlyRun: false, signedIn: true, transcriptHasUserLine: true,
        planBuilt: false, planInFlight: false, activeVoiceTurn: false)

    @Test func theStartGateNeedsEveryCondition() {
        #expect(DrawnTourFinalePrefetch.canStart(open))
        var g = open
        g.runningStep = .dictation
        #expect(!DrawnTourFinalePrefetch.canStart(g))
        g = open; g.sendOffInProgress = true
        #expect(!DrawnTourFinalePrefetch.canStart(g))
        g = open; g.debugInterviewOnlyRun = true
        #expect(!DrawnTourFinalePrefetch.canStart(g))
        g = open; g.signedIn = false
        #expect(!DrawnTourFinalePrefetch.canStart(g))
        g = open; g.transcriptHasUserLine = false
        #expect(!DrawnTourFinalePrefetch.canStart(g))
        g = open; g.activeVoiceTurn = true
        #expect(!DrawnTourFinalePrefetch.canStart(g))
        // Built or not in flight.
        g = open; g.planInFlight = true
        #expect(!DrawnTourFinalePrefetch.canStart(g))
        g.planBuilt = true
        #expect(DrawnTourFinalePrefetch.canStart(g))
    }

    @Test func oneTurnPerGenerationAndAdoptionClearsIt() {
        var p = DrawnTourFinalePrefetch()
        let t = Date(timeIntervalSince1970: 0)
        let first = p.begin(now: t)
        let whileStarting = p.begin(now: t)
        #expect(first && !whileStarting)
        p.started(true)
        let whileLive = p.begin(now: t)
        #expect(p.isLive && !whileLive)
        let adopted = p.adopt()
        let again = p.adopt()
        #expect(adopted && !again && !p.isLive)
        let later = p.begin(now: t)
        #expect(later)  // A later run may prefetch again.
    }

    @Test func aLaneThatCannotHoldFailsAndDiscardOnlyCancelsALiveTurn() {
        var p = DrawnTourFinalePrefetch()
        _ = p.begin(now: Date())
        p.started(false)
        let adoptedFailed = p.adopt()
        let cancelledFailed = p.discard()
        #expect(!adoptedFailed && !cancelledFailed)
        _ = p.begin(now: Date())
        p.started(true)
        let generation = p.generation
        let cancelled = p.discard()
        #expect(cancelled)
        #expect(p.generation == generation + 1 && !p.isLive)
    }
}

@Suite struct TutorialDrawCardTests {
    private let display = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func cardRectIsInScreenshotPixelsFromTheTopLeft() throws {
        let panel = CGRect(x: 470, y: 160, width: 500, height: 571)  // AppKit, bottom-left origin.
        let rect = try #require(TutorialDrawCard.rectInScreenshot(panelFrame: panel, panelVisible: true, displayFrame: display, imagePixelSize: CGSize(width: 2880, height: 1800)))
        #expect(rect == CGRect(x: 940, y: 338, width: 1000, height: 1142))
        #expect(TutorialDrawCard.cardRectNote(rect) == " note: the onboarding tour card sits at roughly x=940-1940, y=338-1480 in this screenshot — both your pick AND your ring have to fall completely outside that area.")
    }

    @Test func noRectWhenHiddenOffDisplayOrEmpty() {
        let panel = CGRect(x: 470, y: 160, width: 500, height: 571)
        let size = CGSize(width: 1440, height: 900)
        #expect(TutorialDrawCard.rectInScreenshot(panelFrame: nil, panelVisible: true, displayFrame: display, imagePixelSize: size) == nil)
        #expect(TutorialDrawCard.rectInScreenshot(panelFrame: panel, panelVisible: false, displayFrame: display, imagePixelSize: size) == nil)
        #expect(TutorialDrawCard.rectInScreenshot(panelFrame: panel.offsetBy(dx: 3000, dy: 0), panelVisible: true, displayFrame: display, imagePixelSize: size) == nil)
        #expect(TutorialDrawCard.rectInScreenshot(panelFrame: panel, panelVisible: true, displayFrame: display, imagePixelSize: .zero) == nil)
    }

    @Test func aSecondDisplayIsMeasuredFromItsOwnEdges() throws {
        let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let panel = CGRect(x: 1440 + 100, y: 1080 - 200 - 50, width: 500, height: 200)
        let rect = try #require(TutorialDrawCard.rectInScreenshot(panelFrame: panel, panelVisible: true, displayFrame: second, imagePixelSize: CGSize(width: 1920, height: 1080)))
        #expect(rect == CGRect(x: 100, y: 50, width: 500, height: 200))
    }

    @Test func highlightTestUsesItsCentreAndNeedsAVisibleCard() {
        let panel = CGRect(x: 100, y: 100, width: 200, height: 200)
        // Overlapping the card, centre outside: off the card.
        #expect(TutorialDrawCard.highlightIsOnCard(highlight: CGRect(x: 250, y: 250, width: 200, height: 200), panelFrame: panel, panelVisible: true) == false)
        #expect(TutorialDrawCard.highlightIsOnCard(highlight: CGRect(x: 150, y: 150, width: 40, height: 40), panelFrame: panel, panelVisible: true) == true)
        #expect(TutorialDrawCard.highlightIsOnCard(highlight: CGRect(x: 150, y: 150, width: 40, height: 40), panelFrame: panel, panelVisible: false) == nil)
        #expect(TutorialDrawCard.highlightIsOnCard(highlight: nil, panelFrame: panel, panelVisible: true) == nil)
    }
}

@Suite struct TourEndDeckTests {
    @Test func theTuckRoleKeepsJobsAndParksTheUnstarted() {
        var deck = TourJobDeck()
        let a = TourJob(title: "A"), b = TourJob(title: "B")
        _ = deck.place(a)
        _ = deck.place(b)
        let didStart = deck.start(key: a.key)
        #expect(didStart)
        let tucked = deck.takeShownForTuck()
        #expect(tucked == [a, b] && deck.shown.isEmpty)
        let toPark = deck.tuckedByRole(tucked)
        #expect(toPark == [b])
        #expect(deck.tuckedJobs == [a, b])
    }

    @Test func theTourEndParksWhatWasNeitherStartedNorParkedThenClears() {
        var deck = TourJobDeck()
        let a = TourJob(title: "A"), b = TourJob(title: "B"), c = TourJob(title: "C")
        _ = deck.place(a)
        _ = deck.place(b)
        _ = deck.start(key: a.key)
        let roleTucked = deck.takeShownForTuck()
        let roleParked = deck.park(deck.tuckedByRole(roleTucked))
        #expect(roleParked == [b])  // `tuck_jobs` parked B.
        _ = deck.place(c)
        let keep = deck.tuckedAtTourEnd(deck.takeShownForTuck())
        #expect(keep == [c])
        #expect(deck.tuckedJobs.isEmpty && deck.startedKeys.isEmpty && deck.parkedKeys.isEmpty)
        let endParked = deck.park(keep)
        let count = deck.finishTourEndPark()
        #expect(endParked == [c] && count == 2)
        #expect(deck.parkedKeys.isEmpty && deck.parkedCountThisTour == 0)
    }
}

@MainActor @Suite struct FinalePrefetchControllerTests {
    private static var keptHosts: [TourHost] = []

    private func make() -> (OnboardingTourController, TourHost) {
        let host = TourHost()
        Self.keptHosts.append(host)
        let tour = OnboardingTourController(host: host, defaults: MemoryDefaults(), clock: TestClock(), planBuilder: StubPlanBuilder())
        return (tour, host)
    }

    /// Mic, voice hello, then one typed interview answer, so the transcript has a user line.
    private func answered(_ tour: OnboardingTourController) {
        tour.presentInvite()
        tour.start()
        tour.advance(from: .micCheck)
        tour.advance(from: .voiceHello)
        tour.interview.typedText = "hello"
        tour.submitTypedAnswer()
    }

    @Test func reachingTheFinalePrefetchesAndShowMeAdoptsInsteadOfAFreshTurn() async {
        let (tour, host) = make()
        host.prefetchSignedIn = true
        answered(tour)
        _ = tour.jumpForTest(.finale)
        await tour.settle()
        #expect(host.prefetchNotes.count == 1)
        #expect(host.prefetchNotes.first?.contains("tour_finale") == true)
        #expect(tour.finalePrefetch.isLive)
        tour.continuePressed()
        await tour.settle()
        #expect(host.drawnBegins == [true])
        #expect(!tour.finalePrefetch.isLive)
        #expect(host.discardedPrefetches.isEmpty)
    }

    @Test func showMeStartsFreshWhenTheLaneCouldNotHoldTheTurn() async {
        let (tour, host) = make()
        host.prefetchSignedIn = true
        host.prefetchAccepts = false
        answered(tour)
        _ = tour.jumpForTest(.finale)
        await tour.settle()
        tour.continuePressed()
        await tour.settle()
        #expect(host.drawnBegins == [false])
    }

    @Test func noPrefetchWithoutAKeyOrWhileAVoiceTurnRuns() async {
        let (tour, host) = make()
        answered(tour)
        _ = tour.jumpForTest(.finale)
        #expect(host.prefetchNotes.isEmpty)
        let (busy, busyHost) = make()
        busyHost.prefetchSignedIn = true
        busyHost.prefetchActiveTurn = true
        answered(busy)
        _ = busy.jumpForTest(.finale)
        #expect(busyHost.prefetchNotes.isEmpty)
        await tour.settle()
        await busy.settle()
    }

    @Test func endingTheTourWithoutShowMeCancelsTheHeldTurn() async {
        let (tour, host) = make()
        host.prefetchSignedIn = true
        answered(tour)
        _ = tour.jumpForTest(.finale)
        await tour.settle()
        tour.skip()
        #expect(host.discardedPrefetches == ["the tour ended"])
        #expect(!tour.finalePrefetch.isLive)
    }
}
