import CoreGraphics
import CursorMotionKit
import Foundation
import Testing
@testable import GuidanceKit

private let display = CGRect(x: 0, y: 0, width: 1000, height: 500)
private let mapping = GuidedCoordinateMapping(imageSize: display.size, displayFrame: display)
private let inside = CGPoint(x: 500, y: 250)
private let outside = CGPoint(x: 800, y: 100)

private final class Clock: GuidanceClock, @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1000)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    func sleep(seconds: TimeInterval) async throws { advance(seconds) }
}

private final class Settler: GuidedScreenSettling, @unchecked Sendable {
    let clock: Clock
    var calls: [TimeInterval] = []
    var onSettle: (@MainActor (Int) -> Void)?
    init(clock: Clock) { self.clock = clock }

    func settle(around point: CGPoint, fallbackDelay: TimeInterval) async throws -> GuidedSettleResult {
        calls.append(fallbackDelay)
        clock.advance(fallbackDelay)
        if let onSettle { let n = calls.count; await onSettle(n) }
        return GuidedSettleResult(samples: 2, changed: true, elapsed: fallbackDelay, hitCap: false)
    }
}

private struct Failure: Error {}

private final class Requester: GuidedNextStepRequesting, @unchecked Sendable {
    var requests: [GuidedNextStepRequest] = []
    var realtime: [GuidedNextStepRequest] = []
    var realtimeAvailable = false
    var visuals = 1
    var fails = false
    var onAsk: (@MainActor (Int) async -> Void)?

    func realtimeNextStep(_ request: GuidedNextStepRequest) async throws -> GuidedNextStepResponse? {
        guard realtimeAvailable else { return nil }
        realtime.append(request)
        if let onAsk { let n = realtime.count; await onAsk(n) }
        return GuidedNextStepResponse(beats: 1, visuals: visuals)
    }

    func plainNextStep(_ request: GuidedNextStepRequest) async throws -> GuidedNextStepResponse {
        requests.append(request)
        if let onAsk { let n = requests.count; await onAsk(n) }
        try Task.checkCancellation()
        if fails { throw Failure() }
        return GuidedNextStepResponse(beats: 1, visuals: visuals)
    }
}

@MainActor
private final class Host: GuidanceHost {
    var frontmostApplicationBundleIdentifier: String? = "com.app"
    var ownBundleIdentifier: String? = "com.example.app"
    var mouseLocation: CGPoint = .zero
    var isCanvasUp = false
    var targets: [GuidedClickTarget?] = []
    var visualsCleared = 0
    var canvasRetired = 0
    var began = 0
    var ended = 0
    var notes: [String] = []
    var synced: [String] = []
    var allowsAfterSpeech = true
    var presented: [GuidedNextStepRequest] = []
    var logs: [String] = []
    var events: [GuidanceAnalyticsEvent] = []

    func guidedTargetDidChange(_ target: GuidedClickTarget?) { targets.append(target) }
    func clearGuidanceVisuals() { visualsCleared += 1 }
    func retireCanvasForNextStep() { canvasRetired += 1 }
    func followUpDidBegin() { began += 1 }
    var ends: [GuidedFollowUpEnd] = []
    func followUpDidEnd(_ end: GuidedFollowUpEnd) {
        ended += 1
        ends.append(end)
    }
    func addConversationNote(_ note: String) { notes.append(note) }
    func syncCompletedStep(_ text: String) { synced.append(text) }
    func allowsVisualAfterSpeechEnded() -> Bool { allowsAfterSpeech }
    func presentNextStep(_ response: GuidedNextStepResponse, for request: GuidedNextStepRequest) async {
        presented.append(request)
    }
    func guidanceLog(_ line: String) { logs.append(line) }
    func guidanceAnalytics(_ event: GuidanceAnalyticsEvent) { events.append(event) }
    func logged(_ text: String) -> Bool { logs.contains { $0.contains(text) } }
}

@MainActor
private struct Fixture {
    let host = Host()
    let clock = Clock()
    let settler: Settler
    let requester = Requester()
    let scheduler = ManualCursorScheduler()
    let coordinator: GuidanceCoordinator

    init() {
        settler = Settler(clock: clock)
        coordinator = GuidanceCoordinator(
            host: host, requester: requester, settler: settler, clock: clock, scheduler: scheduler)
    }

    func request(
        hover: Bool = false, round: Int = 0, source: GuidedTargetSource = .legacyTag, label: String? = "Save"
    ) -> GuidedTargetRequest {
        GuidedTargetRequest(
            modelPoint: inside, modelRadius: 40, label: label, spokenInstruction: "Press Save", isHover: hover,
            followUpRound: round, mapping: mapping, source: source)
    }

    @discardableResult
    func armAndHit(source: GuidedTargetSource = .legacyTag, round: Int = 0) -> GuidedClickTarget? {
        coordinator.arm(request(round: round, source: source))
        let armed = coordinator.target
        coordinator.leftMouseDown(at: inside)
        return armed
    }

    func finish() async { await coordinator.waitForFollowUp() }
}

@MainActor @Suite struct ArmTests {
    @Test func armPublishesTarget() {
        let f = Fixture()
        #expect(f.coordinator.arm(f.request()))
        #expect(f.coordinator.target?.screenLocation == inside)
        #expect(f.host.targets.count == 1)
        #expect(f.host.events == [.targetArmed])
        #expect(f.host.logged("guided target arm label=Save"))
    }

    @Test func roundAtMaximumSuppressesAndDisarms() {
        let f = Fixture()
        f.coordinator.arm(f.request(round: 0))
        #expect(!f.coordinator.arm(f.request(round: 5)))
        #expect(f.coordinator.target == nil)
        #expect(f.host.logged("guided target skipped at round limit label=Save round=5"))
        #expect(f.coordinator.arm(f.request(round: 4)))
    }

    @Test func maximumRoundsAcceptsOnlyAboveZero() {
        let f = Fixture()
        f.coordinator.updateMaximumRounds(0)
        f.coordinator.updateMaximumRounds(-1)
        #expect(f.coordinator.maximumRounds == 5)
        f.coordinator.updateMaximumRounds(9)
        #expect(f.coordinator.maximumRounds == 9)
        #expect(f.host.logged("guided round limit changed by server 5 → 9"))
    }

    @Test func speechEndedGuardDropsVisual() {
        let f = Fixture()
        f.coordinator.annotationWalkthroughSpeechEnded = true
        f.host.allowsAfterSpeech = false
        #expect(!f.coordinator.arm(f.request()))
        #expect(f.coordinator.target == nil)
        f.host.allowsAfterSpeech = true
        #expect(f.coordinator.arm(f.request()))
    }

    @Test func otherAnnotationDisarms() {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.coordinator.otherAnnotationShown()
        #expect(f.coordinator.target == nil)
        #expect(f.host.targets.last! == nil)
        #expect(f.host.logged("guided target disarm label=Save round=0"))
    }

    @Test func disarmKeepsTheLog() {
        let f = Fixture()
        f.coordinator.recordStep(line: "a", task: nil, fallbackTask: nil, countsAsStep: true)
        f.coordinator.arm(f.request())
        f.coordinator.disarm()
        #expect(f.coordinator.log.entries.count == 1)
    }

    @Test func drawingArmRecordsLineAndIdlesNarration() {
        let f = Fixture()
        f.coordinator.setNarration(active: true, foregroundBundleIdentifier: "com.app")
        #expect(f.coordinator.armFromDrawing(f.request(source: .screenDrawing), line: "Click it", task: "Export"))
        #expect(!f.coordinator.isNarrationActive)
        #expect(f.coordinator.log.entries.last?.line == "Helpii said (task: Export): Click it")
    }
}

@MainActor @Suite struct ClickTests {
    @Test func hitStartsFollowUpAndNeverExecutes() async {
        let f = Fixture()
        f.host.isCanvasUp = true
        f.armAndHit()
        #expect(f.coordinator.target == nil)
        #expect(f.coordinator.followUp.isInFlight)
        #expect(f.host.began == 1 && f.host.canvasRetired == 1)
        #expect(f.host.synced == ["Clicked Save: Press Save"])
        #expect(f.host.events == [.targetArmed, .targetHit, .followUpStarted])
        await f.finish()
        #expect(f.settler.calls == [0.9])
        #expect(f.requester.requests.count == 1)
        let request = f.requester.requests[0]
        #expect(request.turnText == "Clicked guided target: Save")
        #expect(request.context.followUpRound == 1)
        #expect(request.context.remainingTurns == 4)
        #expect(request.context.completedSteps == "Clicked Save: Press Save")
        #expect(f.host.presented.count == 1 && f.host.ended == 1)
        #expect(f.host.ends == [.finished])
        #expect(!f.coordinator.followUp.isInFlight)
    }

    @Test func offTargetEndsQuietlyWithNoteAndNoRequest() async {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.coordinator.leftMouseDown(at: outside)
        await f.finish()
        #expect(f.coordinator.target == nil)
        #expect(f.requester.requests.isEmpty && f.host.began == 0)
        #expect(f.host.visualsCleared == 1)
        #expect(f.host.notes.count == 1 && f.host.notes[0].contains("pointed at \"Save\""))
        #expect(f.host.events.contains(.targetMissed))
        #expect(f.host.logged("off-target click"))
    }

    @Test func clickOnOtherDisplayIsAlsoOffTarget() {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.coordinator.leftMouseDown(at: CGPoint(x: 5000, y: 250))
        #expect(f.coordinator.target == nil && f.host.notes.count == 1)
    }

    @Test func expiryIsStrictlyAboveSixHundred() async {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.clock.advance(600)
        f.coordinator.leftMouseDown(at: inside)
        #expect(f.coordinator.followUp.isInFlight)
        await f.finish()

        let g = Fixture()
        g.coordinator.arm(g.request())
        g.clock.advance(600.1)
        g.coordinator.leftMouseDown(at: inside)
        #expect(g.coordinator.target == nil && !g.coordinator.followUp.isInFlight)
        #expect(g.host.logged("expired or maxed out"))
        #expect(g.host.events.contains(.targetIdleTimeout))
        #expect(g.host.notes.isEmpty)
    }

    @Test func loweredMaximumExpiresAtEvaluation() {
        let f = Fixture()
        f.coordinator.arm(f.request(round: 3))
        f.coordinator.updateMaximumRounds(3)
        f.coordinator.leftMouseDown(at: inside)
        #expect(f.coordinator.target == nil && !f.coordinator.followUp.isInFlight)
    }

    @Test func clickWithNothingArmedDoesNothing() {
        let f = Fixture()
        f.coordinator.leftMouseDown(at: inside)
        #expect(f.host.logs.isEmpty)
    }

    @Test func noVisualStillDeliversAndEnds() async {
        let f = Fixture()
        f.requester.visuals = 0
        f.armAndHit()
        await f.finish()
        #expect(f.host.logged("complete/no-visual"))
        #expect(f.host.presented.count == 1 && f.host.ended == 1)
    }

    @Test func failureEndsWithoutPresenting() async {
        let f = Fixture()
        f.requester.fails = true
        f.armAndHit()
        await f.finish()
        #expect(f.host.logged("⚠️ Guided target follow-up failed"))
        #expect(f.host.presented.isEmpty && f.host.ended == 1)
        #expect(f.host.ends == [.failed])
    }

    @Test func realtimeIsTriedFirst() async {
        let f = Fixture()
        f.requester.realtimeAvailable = true
        f.armAndHit()
        await f.finish()
        #expect(f.requester.realtime.count == 1 && f.requester.requests.isEmpty)
        #expect(f.requester.realtime[0].realtimeMessage.hasPrefix("[App] The user clicked \"Save\""))
    }

    @Test func cancelEndsWithoutPresenting() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.requester.onAsk = { _ in coordinator.cancelFollowUp() }
        f.armAndHit()
        await f.finish()
        #expect(f.host.logged("guided target follow-up stopped"))
        #expect(f.host.presented.isEmpty && f.host.ended == 1)
    }

    @Test func newHitReplacesInFlightRequest() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.requester.onAsk = { n in
            guard n == 1 else { return }
            coordinator.arm(f.request(round: 1))
            coordinator.leftMouseDown(at: inside)
        }
        f.armAndHit()
        await Task.yield()
        for _ in 0..<50 where f.requester.requests.count < 2 { await Task.yield() }
        await f.finish()
        #expect(f.host.logged("replacing in-flight request"))
        #expect(f.requester.requests.last?.context.followUpRound == 2)
        #expect(f.host.presented.count == 1)
        #expect(f.host.presented[0].context.followUpRound == 2)
        #expect(f.host.ended == 1)
    }
}

@MainActor @Suite struct HoverTests {
    @Test func seventeenTicksOfRestAdvance() async {
        let f = Fixture()
        f.host.mouseLocation = inside
        f.coordinator.arm(f.request(hover: true))
        f.scheduler.advance(by: 0.12 * 16 + 0.001)
        #expect(f.coordinator.target != nil)
        f.scheduler.advance(by: 0.12)
        #expect(f.coordinator.target == nil)
        #expect(f.host.logged("🎯 Guided hover-rest complete — advancing"))
        #expect(f.host.synced == ["Hovered Save: Press Save"])
        await f.finish()
        #expect(f.requester.requests[0].turnText == "Hovered guided target: Save")
        #expect(f.requester.requests[0].context.completedByHoverRest)
    }

    @Test func movingOutResets() {
        let f = Fixture()
        f.host.mouseLocation = inside
        f.coordinator.arm(f.request(hover: true))
        f.scheduler.advance(by: 0.12 * 16 + 0.001)
        f.host.mouseLocation = outside
        f.scheduler.advance(by: 0.12)
        f.host.mouseLocation = inside
        f.scheduler.advance(by: 0.12 * 16)
        #expect(f.coordinator.target != nil)
    }

    @Test func expiryIsOnlyJudgedAtCompletion() {
        let f = Fixture()
        f.host.mouseLocation = outside
        f.coordinator.arm(f.request(hover: true))
        f.clock.advance(601)
        f.scheduler.advance(by: 1)
        #expect(f.coordinator.target != nil)
        f.host.mouseLocation = inside
        f.scheduler.advance(by: 2.1)
        #expect(f.coordinator.target == nil && !f.coordinator.followUp.isInFlight)
        #expect(f.host.logged("expired or maxed out"))
    }

    @Test func disarmStopsWatcher() {
        let f = Fixture()
        f.host.mouseLocation = inside
        f.coordinator.arm(f.request(hover: true))
        f.coordinator.disarm()
        f.scheduler.advance(by: 5)
        #expect(f.host.synced.isEmpty)
    }

    @Test func clickTargetHasNoWatcher() {
        let f = Fixture()
        f.host.mouseLocation = inside
        f.coordinator.arm(f.request())
        f.scheduler.advance(by: 5)
        #expect(f.coordinator.target != nil)
    }

    @Test func hoverTargetAlsoAnswersClicks() {
        let f = Fixture()
        f.coordinator.arm(f.request(hover: true))
        f.coordinator.leftMouseDown(at: inside)
        #expect(f.coordinator.followUp.isInFlight)
        #expect(f.host.synced == ["Clicked Save: Press Save"])
    }
}

@MainActor @Suite struct ActivityTests {
    @Test func clickInsideGraceIsIgnored() async {
        let f = Fixture()
        f.armAndHit()
        f.clock.advance(1.0)
        f.coordinator.leftMouseDown(at: outside)
        #expect(f.host.logged("ignored activity during post-target grace reason=click"))
        await f.finish()
        #expect(f.settler.calls.count == 1 && f.requester.requests.count == 1)
    }

    @Test func clickAfterGraceRefreshesOnce() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.requester.onAsk = { _ in
            f.clock.advance(1)
            coordinator.leftMouseDown(at: outside)
        }
        f.armAndHit()
        await f.finish()
        #expect(f.host.logged("saw user activity while waiting"))
        #expect(f.host.logged("capturing again after user activity"))
        #expect(f.host.logged("activity merged after refresh"))
        #expect(f.settler.calls == [0.9, 0.9])
        #expect(f.requester.requests.count == 2)
        #expect(!f.requester.requests[0].context.userActedWhileWaiting)
        #expect(f.requester.requests[1].context.userActedWhileWaiting)
        #expect(f.host.presented.count == 1)
    }

    /// Seen live: an app recorded in a past narration (a Keychain prompt) stayed the guided one, so a later switch cleared the new
    /// turn's visuals. A narration that starts with this app in front starts afresh: the next app to come forward is the guided one.
    @Test func aNarrationStartedFromThisAppForgetsThePastGuidedApp() {
        let f = Fixture()
        f.coordinator.setNarration(active: true, foregroundBundleIdentifier: "com.apple.SecurityAgent")
        f.coordinator.setNarration(active: false)
        f.coordinator.setNarration(active: true, foregroundBundleIdentifier: "com.example.app")
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.apple.finder", name: "Finder")
        #expect(f.host.visualsCleared == 0)
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.other", name: "Other")
        #expect(f.host.visualsCleared == 1)  // Leaving the guided app (Finder) is still a step-away.
    }

    @Test func appSwitchInsideGraceIsIgnored() async {
        let f = Fixture()
        f.armAndHit()
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.other", name: "Other")
        #expect(f.host.logged("during post-target grace — step caused it"))
        await f.finish()
        #expect(f.host.presented.count == 1)
    }

    @Test func appSwitchToSourceDoesNotExit() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.requester.onAsk = { _ in
            f.clock.advance(2)
            coordinator.applicationDidSwitch(toBundleIdentifier: "com.app")
        }
        f.armAndHit()
        await f.finish()
        #expect(f.host.presented.count == 1)
    }

    @Test func appSwitchDuringRequestExitsQuietlyBeforeRender() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.requester.onAsk = { _ in
            f.clock.advance(2)
            coordinator.applicationDidSwitch(toBundleIdentifier: "com.other", name: "Other")
        }
        f.armAndHit()
        await f.finish()
        #expect(f.host.logged("guided follow-up app switch to Other (com.other) from com.app"))
        #expect(f.host.logged("🎯 Guided follow-up passive exit (app_switch) — staying quiet"))
        #expect(f.host.logged("quiet exit stage=before_render reason=app_switch"))
        #expect(f.host.presented.isEmpty && f.host.ended == 1)
        #expect(f.host.visualsCleared >= 1)
    }

    @Test func switchDuringSettleExitsAfterCaptureWithoutAsking() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.settler.onSettle = { _ in
            f.clock.advance(2)
            coordinator.activeSpaceDidChange()
        }
        f.armAndHit()
        await f.finish()
        #expect(f.host.logged("quiet exit stage=after_capture reason=space_change"))
        #expect(f.requester.requests.isEmpty && f.host.presented.isEmpty)
    }
}

@MainActor @Suite struct DrawingVariantTests {
    @Test func appSwitchBackToSourceReasksOnFreshScreen() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.settler.onSettle = { n in
            guard n == 1 else { return }
            f.clock.advance(2)
            coordinator.applicationDidSwitch(toBundleIdentifier: "com.other")
        }
        f.armAndHit(source: .screenDrawing)
        await f.finish()
        #expect(f.host.logged("asking again on a new screen label=Save reason=app switch"))
        #expect(f.settler.calls == [0.9, 0.9])
        #expect(f.requester.requests.count == 1 && f.host.presented.count == 1)
    }

    @Test func frontmostOwnAppAlsoReasks() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.settler.onSettle = { n in
            guard n == 1 else { return }
            f.clock.advance(2)
            coordinator.activeSpaceDidChange()
            f.host.frontmostApplicationBundleIdentifier = "com.example.app"
        }
        f.armAndHit(source: .screenDrawing)
        await f.finish()
        #expect(f.host.logged("reason=space change"))
        #expect(f.host.presented.count == 1)
    }

    @Test func leftAppExitsQuietly() async {
        let f = Fixture()
        let coordinator = f.coordinator
        f.settler.onSettle = { _ in
            f.clock.advance(2)
            f.host.frontmostApplicationBundleIdentifier = "com.other"
            coordinator.applicationDidSwitch(toBundleIdentifier: "com.other")
        }
        f.armAndHit(source: .screenDrawing)
        await f.finish()
        #expect(f.host.logged("quiet stop label=Save reason=left_app frontmost=com.other"))
        #expect(f.requester.requests.isEmpty && f.host.presented.isEmpty && f.host.ended == 1)
    }
}

@MainActor @Suite struct StaleTests {
    @Test func narrationStepAwayClearsAndDisarms() {
        let f = Fixture()
        f.coordinator.setNarration(active: true, foregroundBundleIdentifier: "com.app")
        f.coordinator.arm(f.request())
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.other")
        #expect(f.host.logged("step-away to  (com.other) from com.app — clearing visuals, narration keeps going"))
        #expect(f.coordinator.target == nil && f.host.visualsCleared == 1)
        #expect(f.coordinator.isNarrationActive)
    }

    /// The talk key or the notch can put this app in front as narration starts; coming back to the guided app is no step-away.
    @Test func returningFromThisAppToTheGuidedAppKeepsTheDrawing() {
        let f = Fixture()
        f.host.frontmostApplicationBundleIdentifier = "com.example.app"
        f.coordinator.setNarration(active: true, foregroundBundleIdentifier: "com.example.app")
        f.coordinator.arm(f.request())
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.app")
        #expect(f.coordinator.target != nil)
        #expect(f.host.visualsCleared == 0)
        // From then on, leaving the guided app is a step-away as before.
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.other")
        #expect(f.host.visualsCleared == 1)
    }

    @Test func activatingThisAppTouchesNothing() async {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.example.app")
        #expect(f.coordinator.target != nil)
        #expect(f.host.visualsCleared == 0)
    }

    @Test func aParkedTargetSurvivesAnAppSwitchWhileAFollowUpIsInFlight() async {
        let f = Fixture()
        f.armAndHit()
        f.coordinator.arm(f.request(round: 1))
        f.clock.advance(5)  // Past the grace.
        let cleared = f.host.visualsCleared
        f.coordinator.setNarration(active: false, foregroundBundleIdentifier: "com.app")
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.other")
        #expect(f.coordinator.target != nil)
        #expect(f.host.visualsCleared == cleared + 1)  // The passive exit's clear, not the parked end's disarm.
        f.coordinator.cancelFollowUp()
        await f.finish()
    }

    @Test func anUnlabelledOffTargetNoteSaysTheTarget() async {
        let f = Fixture()
        f.coordinator.arm(f.request(label: nil))
        f.coordinator.leftMouseDown(at: CGPoint(x: 900, y: 900))
        #expect(f.host.notes.first?.contains("pointed at \"the target\"") == true)
    }

    @Test func parkedTargetEndsOnAppSwitch() {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.other")
        #expect(f.host.logged("🎯 Guided parked target — ending on app_switch; cursor stays parked"))
        #expect(f.coordinator.target == nil)
    }

    @Test func sameAppKeepsTarget() {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.coordinator.applicationDidSwitch(toBundleIdentifier: "com.app")
        #expect(f.coordinator.target != nil)
    }

    @Test func spaceChangeClears() {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.coordinator.activeSpaceDidChange()
        #expect(f.coordinator.target == nil && f.host.visualsCleared == 1)
    }

    @Test func clearDisarms() {
        let f = Fixture()
        f.coordinator.arm(f.request())
        f.coordinator.clear()
        #expect(f.coordinator.target == nil && f.host.visualsCleared == 1)
    }
}

private final class Receiver: GuidedFlightReceiving {
    var received: [GuidedTargetFlight?] = []
    func guidedTargetChanged(_ target: GuidedTargetFlight?) { received.append(target) }
}

@MainActor @Suite struct RouterTests {
    @Test func armedTargetGoesToItsDisplayOnly() {
        let f = Fixture()
        let a = Receiver(), b = Receiver()
        let router = GuidedFlightRouter()
        router.setDisplays([(display, a), (CGRect(x: 1000, y: 0, width: 800, height: 600), b)])
        f.coordinator.arm(f.request())
        let armed = f.coordinator.target!
        router.route(armed)
        #expect(a.received.last! == GuidedTargetFlight(id: armed.id, globalPoint: inside))
        #expect(b.received.last! == nil)
        router.route(nil)
        #expect(a.received.last! == nil)
    }
}
