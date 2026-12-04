import CoreGraphics
import Foundation
import QuartzCore
import Testing
@testable import TakeoverKit

@Suite("Input hold")
struct InputHoldTests {
    private final class FakeTap: InputHoldTapDriving, @unchecked Sendable {
        var starts: [Int] = []
        var stops = 0
        var ready = true
        var decide: (@Sendable (InputHoldEvent) -> InputHoldDecision)?
        func start(generation: Int, readinessTimeout: TimeInterval, decide: @escaping @Sendable (InputHoldEvent) -> InputHoldDecision) -> Bool {
            starts.append(generation)
            #expect(readinessTimeout == 1.0)
            self.decide = decide
            return ready
        }
        func stop() { stops += 1 }
    }

    private final class Box: @unchecked Sendable {
        var delays: [TimeInterval] = []
        var works: [@Sendable () -> Void] = []
        var logs: [String] = []
    }

    private func blocker(_ tap: FakeTap, _ box: Box, flags: UInt64 = 0) -> UserInputBlocker {
        UserInputBlocker(
            driver: tap, currentModifierFlags: { flags },
            scheduleOnMain: { delay, work in
                box.delays.append(delay)
                box.works.append(work)
                return DispatchWorkItem {}
            },
            log: { box.logs.append($0) })
    }

    @Test func maskIsTheThirteenHeldTypesAndLeavesPointerFree() {
        #expect(InputHoldEventType.held.sorted() == [1, 2, 3, 4, 6, 7, 10, 11, 12, 22, 25, 26, 27])
        #expect(InputHoldEventType.mask & (1 << 5) == 0)
        #expect(InputHoldEventType.mask & (1 << 22) != 0)
    }

    @Test func decisions() {
        func decide(_ event: InputHoldEvent, last: UInt64 = 0, escape: Bool = true) -> InputHoldDecision {
            InputHoldPolicy.decide(event, lastModifierFlags: last, hasEscapeHandler: escape)
        }
        #expect(decide(InputHoldEvent(type: InputHoldEventType.tapDisabledByTimeout)) == .reenableTapAndPass)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.tapDisabledByUserInput)) == .reenableTapAndPass)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.leftMouseDown, isOurs: true)) == .pass)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.leftMouseDown)) == .swallow)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.scrollWheel)) == .swallow)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.keyDown, keyCode: 0)) == .swallow)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.keyDown, keyCode: 53)) == .swallowAndEscape)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.keyDown, keyCode: 53), escape: false) == .swallow)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.keyUp, keyCode: 53)) == .swallow)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.flagsChanged, modifierFlags: 0x100000), last: 0x100000) == .pass)
        #expect(decide(InputHoldEvent(type: InputHoldEventType.flagsChanged, modifierFlags: 0x100000)) == .swallow)
    }

    @Test func startStopsPriorHoldAndBumpsGeneration() {
        let tap = FakeTap(), box = Box()
        let hold = blocker(tap, box)
        hold.start(maxSeconds: 45, onEscape: nil)
        hold.start(maxSeconds: 45, onEscape: nil)
        #expect(tap.starts == [1, 2])
        #expect(tap.stops == 1)
        #expect(box.delays == [45, 45])
        #expect(hold.isActive)
    }

    @Test func noTapLogsAndContinues() {
        let tap = FakeTap(), box = Box()
        tap.ready = false
        let hold = blocker(tap, box)
        hold.start(maxSeconds: 45, onEscape: nil)
        #expect(box.logs.count == 1)
        #expect(hold.isActive)
    }

    @Test func safetyTimerReleasesOnlyItsOwnGeneration() {
        let tap = FakeTap(), box = Box()
        let hold = blocker(tap, box)
        hold.start(maxSeconds: 45, onEscape: nil)
        hold.start(maxSeconds: 45, onEscape: nil)
        box.works[0]()
        #expect(hold.isActive)
        box.works[1]()
        #expect(!hold.isActive)
        hold.stop()
        #expect(tap.stops == 2)  // the replaced hold and the timer; a further stop is a no-op
    }

    @Test func escapeEndsTheHold() {
        let tap = FakeTap(), box = Box()
        let hold = blocker(tap, box)
        hold.start(maxSeconds: 45) {}
        #expect(tap.decide?(InputHoldEvent(type: InputHoldEventType.keyDown, keyCode: 53)) == .swallowAndEscape)
        #expect(!hold.isActive)
    }

    @Test func modifiersHeldAtStartStayAllowed() {
        let tap = FakeTap(), box = Box()
        let hold = blocker(tap, box, flags: 0x20000 | 0x4)  // shift plus a device bit outside the mask
        hold.start(maxSeconds: 45, onEscape: nil)
        #expect(tap.decide?(InputHoldEvent(type: InputHoldEventType.flagsChanged, modifierFlags: 0x20000)) == .pass)
        #expect(tap.decide?(InputHoldEvent(type: InputHoldEventType.flagsChanged, modifierFlags: 0)) == .swallow)
    }
}

@Suite("Background cursor control")
struct BackgroundCursorTests {
    private final class Server: BackgroundCursorControl.WindowServer, @unchecked Sendable {
        var result: Int32?
        var calls = 0
        init(_ result: Int32?) { self.result = result }
        func setsCursorInBackground() -> Int32? {
            calls += 1
            return result
        }
    }

    private final class Log: @unchecked Sendable { var lines: [String] = [] }

    @Test func enablesOnceAndIsIdempotent() {
        let server = Server(0)
        let control = BackgroundCursorControl(windowServer: server, log: { _ in })
        #expect(control.ensureEnabled())
        #expect(control.ensureEnabled())
        #expect(server.calls == 1)
    }

    @Test func refusedAndUnavailableLogTheirLines() {
        let log = Log()
        let refused = BackgroundCursorControl(windowServer: Server(5), log: { log.lines.append($0) })
        #expect(!refused.ensureEnabled())
        let missing = BackgroundCursorControl(windowServer: Server(nil), log: { log.lines.append($0) })
        #expect(!missing.ensureEnabled())
        #expect(log.lines == [
            "The WindowServer turned down cursor control in the background (status 5)",
            "Cursor control in the background is not available on this system",
        ])
    }
}

@MainActor
@Suite("Job steps")
struct JobStepTests {
    private final class Host: MacStepHost {
        var available = true
        var running = true
        var surfaced: [(request: MacStepRequest, notch: String, relay: String)] = []
        func isDriveAvailable(jobID: UUID) -> Bool { available }
        func isJobRunning(jobID: UUID) -> Bool { running }
        func surfaceRequest(_ request: MacStepRequest, notchLine: String, voiceRelayUpdate: String, voiceRelayInstruction: String) {
            surfaced.append((request, notchLine, voiceRelayUpdate))
        }
    }

    private let job = UUID()
    private let retained = Retained()  // the coordinator holds its host weakly

    private final class Retained {
        var host: Host?
    }

    private func setup() -> (Harness, Host, MacStepCoordinator) {
        let h = Harness()
        h.host.holdsTurnOpen = true
        let host = Host()
        retained.host = host
        let coordinator = MacStepCoordinator(controller: h.controller, waiters: MacStepWaiters(clock: h.clock), chimes: h.chimes, host: host)
        return (h, host, coordinator)
    }

    private func request(_ step: String = "save the report", name: String? = "Reports") -> MacStepRequest {
        MacStepRequest(jobID: job, jobName: name, step: step)
    }

    @Test func refusals() async {
        let (_, host, coordinator) = setup()
        #expect(await coordinator.handleCall(nil)["message"]?.stringValue == "No running job for this call.")
        host.running = false
        #expect(await coordinator.handleCall(request())["message"]?.stringValue == "No running job for this call.")
        host.running = true
        host.available = false
        #expect(await coordinator.handleCall(request())["status"] == "unavailable")
    }

    @Test func surfacesWithChimeAndDeclines() async {
        let (h, host, coordinator) = setup()
        var result: TakeoverJSONObject?
        Task { @MainActor in result = await coordinator.handleCall(request()) }
        await h.clock.drain()
        #expect(h.chimes.plays.last?.chime == .agentNeedsYou)
        #expect(h.chimes.plays.last?.volume == 0.8)
        #expect(host.surfaced.first?.notch == "needs a yes so HeyHelpii can drive the Mac for one step")
        #expect(host.surfaced.first?.relay == "Reports needs HeyHelpii to drive the Mac for one step: save the report")
        coordinator.decline(jobID: job)
        await h.clock.drain()
        #expect(result?["status"] == "declined")
    }

    @Test func aNotNowHoldsTheJobsNextAskForThirtyMinutes() async {
        let (h, host, coordinator) = setup()
        var first: TakeoverJSONObject?
        Task { @MainActor in first = await coordinator.handleCall(request()) }
        await h.clock.drain()
        coordinator.decline(jobID: job)
        await h.clock.drain()
        #expect(first?["message"]?.stringValue == MacStepCopy.declined)
        #expect(MacStepCopy.declined.hasSuffix("Only request this step again if they tell you to go ahead with it."))
        let again = await coordinator.handleCall(request())
        #expect(again["status"] == "declined")
        #expect(again["message"]?.stringValue == MacStepCopy.declinedBefore)
        #expect(host.surfaced.count == 1)
        await h.clock.advance(by: 1_799)
        #expect(await coordinator.handleCall(request())["message"]?.stringValue == MacStepCopy.declinedBefore)
        coordinator.liftDecline(jobID: job)
        Task { @MainActor in _ = await coordinator.handleCall(request()) }
        await h.clock.drain()
        #expect(host.surfaced.count == 2)
    }

    @Test func openCallEndsAt240SecondsStayingOnTheCard() async {
        let (h, _, coordinator) = setup()
        var result: TakeoverJSONObject?
        Task { @MainActor in result = await coordinator.handleCall(request()) }
        await h.clock.advance(by: 239)
        #expect(result == nil)
        await h.clock.advance(by: 3)
        #expect(result?["status"] == "waiting")
        #expect(coordinator.waiters.unanswered[job] == "save the report")
        #expect(coordinator.pendingRequest(for: job) != nil)
    }

    @Test func secondDifferentStepIsADuplicate() async {
        let (h, host, coordinator) = setup()
        Task { @MainActor in _ = await coordinator.handleCall(request()) }
        await h.clock.drain()
        let second = await coordinator.handleCall(request("another thing"))
        #expect(second["message"]?.stringValue == "The user still has to answer an earlier Mac step request. Let that one resolve before requesting another.")
        #expect(host.surfaced.count == 1)
        coordinator.decline(jobID: job)
        await h.clock.drain()
    }

    @Test func sameStepSharesOneWait() async {
        let (h, host, coordinator) = setup()
        var results: [TakeoverJSONObject] = []
        Task { @MainActor in results.append(await coordinator.handleCall(request())) }
        await h.clock.drain()
        Task { @MainActor in results.append(await coordinator.handleCall(request())) }
        await h.clock.drain()
        coordinator.decline(jobID: job)
        await h.clock.drain()
        #expect(results.count == 2)
        #expect(host.surfaced.count == 1)
    }

    @Test func jobStoppingEndsTheWaitWithNoAnswer() async {
        let (h, host, coordinator) = setup()
        var result: TakeoverJSONObject?
        Task { @MainActor in result = await coordinator.handleCall(request()) }
        await h.clock.drain()
        host.running = false
        await h.clock.advance(by: 2.1)
        #expect(result?["status"] == "no_answer")
    }

    @Test func approveDrivesAndReturnsComposedResult() async {
        let (h, _, coordinator) = setup()
        var result: TakeoverJSONObject?
        Task { @MainActor in result = await coordinator.handleCall(request()) }
        await h.clock.drain()
        #expect(coordinator.approve(jobID: job))
        #expect(h.controller.isDriving)
        #expect(h.analytics.last("started")?.properties["origin"] == "job_step_approved")
        _ = h.controller.handleTool(name: TakeOverController.endToolName, arguments: ["summary": "Saved it"])
        h.controller.takeBack(.key)
        await h.clock.drain()
        #expect(result?["status"] == "done")
        let text = result?["result"]?.stringValue ?? ""
        #expect(text.hasPrefix("[Helpii handled this step on your screen] For the step you requested, HeyHelpii drove the user's screen: save the report The user took over midway"))
        #expect(text.contains(" Its summary: Saved it"))
    }

    @Test func approveWhileBusyIsCouldNotStart() async {
        let (h, _, coordinator) = setup()
        var result: TakeoverJSONObject?
        Task { @MainActor in result = await coordinator.handleCall(request()) }
        await h.clock.drain()
        _ = h.controller.handleTool(name: TakeOverController.offerToolName, arguments: [:])
        #expect(!coordinator.approve(jobID: job))
        await h.clock.drain()
        #expect(result?["status"] == "busy")
        #expect(result?["message"]?.stringValue == MacStepCopy.couldNotStart)
        #expect(MacStepAnswer.couldNotStart.analyticsStatus == "could_not_start")
    }

    @Test func openCallEndingMidDriveReportsInProgressThenDeliversLater() async {
        let (h, _, coordinator) = setup()
        var result: TakeoverJSONObject?
        var delivered: [String] = []
        Task { @MainActor in result = await coordinator.handleCall(request()) }
        await h.clock.drain()
        _ = coordinator.approve(jobID: job) { delivered.append($0) }
        await h.clock.advance(by: 243)
        #expect(result?["status"] == "in_progress")
        h.controller.takeBack(.key)
        #expect(delivered.count == 1)
        #expect(delivered[0].hasPrefix(MacStepCopy.drovePreface))
    }

    @Test func spokenStartAdoptsAPendingStep() async {
        let (h, _, coordinator) = setup()
        var result: TakeoverJSONObject?
        Task { @MainActor in result = await coordinator.handleCall(request("save the quarterly report")) }
        await h.clock.drain()
        #expect(coordinator.adoptPendingStep(matching: "unrelated") == nil)
        let adoption = try? #require(coordinator.adoptPendingStep(matching: "save the quarterly report"))
        adoption?.onEnded(AgentDriveOutcome(ending: .finished, summary: nil, actions: ["drag"]))
        await h.clock.drain()
        #expect(result?["status"] == "done")
        #expect(coordinator.pendingRequest(for: job) == nil)
    }

    @Test func compositionByEnding() {
        func sentence(_ ending: TakeOverEnding, actions: [String] = ["a"]) -> String {
            MacStepResultComposer.endingSentence(for: AgentDriveOutcome(ending: ending, summary: nil, actions: actions))
        }
        #expect(sentence(.finished) == "It finished.")
        #expect(sentence(.finished, actions: []) == "No screen actions were taken, so this step might not be done.")
        #expect(Set(TakeOverEnding.allCases.map { sentence($0) }).count == 6)
        let full = MacStepResultComposer.compose(step: "S", outcome: AgentDriveOutcome(ending: .finished, summary: "Sum", actions: ["a", "b"]))
        #expect(full.contains(" What it did on screen: a, b."))
        #expect(full.contains("don't repeat a step that succeeded"))
    }

    @Test func cardTextJoinsLabelAndReason() {
        #expect(MacStepRequest(jobID: job, jobName: nil, step: " Step. ").cardText == "Step")
        #expect(MacStepRequest(jobID: job, jobName: nil, step: "S", label: "Open the file.", reason: " to read it ").cardText == "Open the file, to read it")
    }

    @Test func stepMatching() {
        #expect(JobStepMatching.significantWords(in: "Save the Quarterly report file, then 123") == ["quarterly", "report"])
        #expect(JobStepMatching.sharesWords("quarterly report now", "the report quarterly"))
        #expect(!JobStepMatching.sharesWords("report only", "report here"))
        #expect(JobStepMatching.contains("SAVE the file", step: "save"))
        #expect(!JobStepMatching.contains(" ", step: "save"))
        let candidates = ["open the numbers budget table", "send mail"]
        #expect(JobStepMatching.match(goal: "send mail", candidates: candidates) { $0 } == "send mail")
        #expect(JobStepMatching.match(goal: "budget table please", candidates: candidates) { $0 } == nil)  // two pending: words do not decide
        #expect(JobStepMatching.match(goal: "budget table please", candidates: ["open the numbers budget table"]) { $0 } != nil)
    }
}

@MainActor
@Suite("Consent surface state and drive overlay")
struct OverlayTests {
    private final class Glow: DriveGlowPresenting {
        var presented: [(DriveScreen, Bool)] = []
        var acting: [Bool] = []
        var hides: [Bool] = []
        func present(on screen: DriveScreen, accent: DriveColor, reduceMotion: Bool) { presented.append((screen, reduceMotion)) }
        func setActing(_ acting: Bool) { self.acting.append(acting) }
        func hide(animated: Bool) { hides.append(animated) }
    }

    private final class Yield: SystemPickerYielding {
        var isYielding = false
    }

    private let accent = DriveColor(red: 0, green: 0, blue: 1)
    private let screen = DriveScreen(frame: CGRect(x: 0, y: 0, width: 100, height: 100))

    @Test func glowYieldsButNotchAlwaysUpdates() {
        let notch = DriveNotchState(), glow = Glow(), yield = Yield()
        let overlay = TakeOverOverlay(notch: notch, glow: glow, yield: yield, reduceMotion: { true })
        yield.isYielding = true
        overlay.show(on: screen, accent: accent, status: "S")
        #expect(glow.presented.isEmpty)
        #expect(notch.drivingToken != nil)
        #expect(notch.status == "S")
        yield.isYielding = false
        overlay.show(on: screen, accent: accent, status: "S2")
        #expect(glow.presented.count == 1)
        #expect(glow.presented[0].1 == true)
    }

    @Test func updatesFollowTheTokenAndHideEndsIt() {
        let notch = DriveNotchState(), glow = Glow()
        let overlay = TakeOverOverlay(notch: notch, glow: glow, yield: nil, reduceMotion: { false })
        overlay.updateStatus("ignored")
        #expect(notch.status == "")
        overlay.show(on: screen, accent: accent, status: "S")
        overlay.updateStatus("T")
        overlay.setActing(true)
        overlay.setWaitingForUserMouse(true)
        #expect(notch.status == "T")
        #expect(notch.isActing)
        #expect(notch.isWaitingForUserMouse)
        #expect(notch.userMouseNudgeCount == 1)
        #expect(glow.acting == [true])
        overlay.hide(animated: true)
        #expect(notch.drivingToken == nil)
        #expect(!notch.isActing)
        #expect(glow.hides.last == true)
    }

    @Test func staleTokenCannotTouchANewerDrive() {
        let notch = DriveNotchState()
        let first = notch.beginDriving(status: "a", accent: accent)
        _ = notch.beginDriving(status: "b", accent: accent)
        notch.updateStatus("x", token: first)
        notch.endDriving(token: first)
        #expect(notch.status == "b")
        #expect(notch.drivingToken != nil)
    }

    @Test func consentHeightGrowsWithItsWords() {
        // A text is at least one line and at most two.
        var widths: [CGFloat] = []
        func height(_ consent: DriveNotchState.Consent?, measured: [String: CGFloat] = [:]) -> CGFloat {
            DriveNotchLayout.consentHeight(consent: consent, width: 500) { text in
                widths.append(text.width)
                return DriveNotchLayout.Measured(height: measured[text.text] ?? 0, lineHeight: 16)
            }
        }
        let emptyHeight = height(nil)
        #expect(emptyHeight == 110)
        #expect(widths == [362])

        widths = []
        let full = DriveNotchState.Consent(id: UUID(), goal: "open the page", line: "L", note: "N")
        let fullHeight = height(full, measured: ["L": 40, "Open the page.": 13.2, "N": 29])
        let expectedFull: CGFloat = 78 + 32 + 3 + 16 + 3 + 29
        #expect(fullHeight == expectedFull)
        #expect(widths == [362, 410, 410])

        // The goal is left out when it only repeats the line; an empty note is left out too.
        let upload = DriveNotchState.Consent(id: UUID(), goal: "Add a.pdf to x.com?", line: "Add a.pdf to x.com?", note: "")
        #expect(!upload.showsGoal)
        let uploadHeight = height(upload, measured: ["Add a.pdf to x.com?": 17])
        #expect(uploadHeight == 110)

        #expect(DriveNotchLayout.consentWidth(notchWidth: 180) == 500)
        #expect(DriveNotchLayout.consentWidth(notchWidth: 180, hasAlways: true) == 600)
        #expect(DriveNotchLayout.consentWidth(notchWidth: 260, hasAlways: true) == 660)
    }

    @Test func goalLineIsSentenceCasedAndCut() {
        #expect(ConsentGoalText.display("add a *bass* line") == "Add a bass line.")
        #expect(ConsentGoalText.display("done already!") == "Done already!")
        #expect(ConsentGoalText.display("") == "")
        let long = String(repeating: "word ", count: 40)
        let cut = ConsentGoalText.display(long)
        #expect(cut.count <= 111)
        #expect(cut.hasSuffix("word."))
        let sentence = "This is the first sentence and it goes on past forty. " + String(repeating: "more ", count: 30)
        #expect(ConsentGoalText.display(sentence) == "This is the first sentence and it goes on past forty.")
    }

    @Test func glowSpecNumbers() {
        let notched = DriveGlowSpec(viewSize: CGSize(width: 2000, height: 1000), screenWidth: 2000, safeAreaTopInset: 37)
        #expect(notched.cornerRadius == 37)
        #expect(notched.maskCornerRadius == 18.5)
        #expect(notched.bleed == 130)
        #expect(notched.maskPixelSize.width == 1000)
        #expect(abs(notched.maskShadowPasses[0].blur - 130 * 0.5 * 0.95) < 0.001)
        #expect(abs(notched.maskShadowPasses[1].blur - 130 * 0.5 * 0.32) < 0.001)
        #expect(notched.maskShadowPasses[1].alpha == 0.55)
        let plain = DriveGlowSpec(viewSize: CGSize(width: 800, height: 600), screenWidth: 800, safeAreaTopInset: 0)
        #expect(plain.cornerRadius == 12)
        #expect(abs(plain.bleed - 96) < 0.001)
        #expect(plain.gradientSide == 1000)
        let colors = DriveGlowSpec.gradientColors(accent: accent)
        #expect(colors.count == 7)
        #expect(colors[0] == accent && colors[3] == accent && colors[6] == accent)
    }

    @Test func glowLayerTreeHasContractAnimations() throws {
        let spec = DriveGlowSpec(viewSize: CGSize(width: 800, height: 600), screenWidth: 800, safeAreaTopInset: 0)
        let tree = DriveGlowLayers.makeTree(spec: spec, accent: accent, reduceMotion: false, contentsScale: 2)
        #expect(tree.holder.opacity == 0.82)
        let fade = try #require(tree.holder.animation(forKey: "fadeIn") as? CABasicAnimation)
        #expect(fade.duration == 0.7)
        let breathe = try #require(tree.mask.animation(forKey: "breathe") as? CABasicAnimation)
        #expect(breathe.duration == 2.6)
        #expect(breathe.autoreverses)
        #expect(tree.gradient.animation(forKey: "flow") != nil)
        #expect(tree.gradient.type == .conic)
        #expect(tree.gradient.colors?.count == 7)
        #expect(tree.mask.contents != nil)

        let calm = DriveGlowLayers.makeTree(spec: spec, accent: accent, reduceMotion: true, contentsScale: 2)
        #expect(calm.mask.animation(forKey: "breathe") == nil)
        #expect(calm.gradient.animation(forKey: "flow") == nil)
        #expect(calm.holder.animation(forKey: "fadeIn") != nil)
    }
}

@MainActor
@Suite("Handoff")
struct HandoffTests {
    private final class Element: HandoffUIElement {
        var role: String?
        var canReadFocusedAttribute = false
        var parentElement: (any HandoffUIElement)?
        var processIdentifier: Int32? = 42
        var axFrame: CGRect? = CGRect(x: 0, y: 0, width: 10, height: 10)
        var focusRequests = 0
        init(role: String?) { self.role = role }
        func requestFocus() { focusRequests += 1 }
    }

    private final class AX: HandoffAccessibilityProviding {
        var hit: (any HandoffUIElement)?
        func element(atAppKitPoint point: CGPoint) -> (any HandoffUIElement)? { hit }
        func application(processIdentifier: Int32) -> (name: String?, bundleIdentifier: String?) { (nil, "com.x") }
        func appKitFrame(fromAXFrame frame: CGRect) -> CGRect { frame }
    }

    private final class Indicator: HandoffIndicatorPresenting {
        var shows: [String] = [], hides = 0, pulses = 0
        func show(anchor: CGRect, appName: String, onDetach: @escaping @MainActor () -> Void) { shows.append(appName) }
        func hide() { hides += 1 }
        func pulse() { pulses += 1 }
    }

    private final class Region: HandoffRegionOverlayPresenting {
        var shows = 0, hides = 0
        var captured: (@MainActor (CGRect, Data, HandoffPostDragAction) -> Void)?
        func show(hideQueueOnly: Bool, onCaptured: @escaping @MainActor (CGRect, Data, HandoffPostDragAction) -> Void, onCancelled: @escaping @MainActor () -> Void) {
            shows += 1
            captured = onCaptured
        }
        func hide() { hides += 1 }
    }

    private final class System: HandoffSystem {
        final class Snap: HandoffPasteboardSnapshot {}
        var log: [String] = []
        var activates = true
        var writesFail = false
        var frontmostProcessIdentifier: Int32? = 9
        var pasteboardChangeCount = 1
        func writeImages(_ images: [HandoffPayloadImage]) throws -> [String] {
            if writesFail { throw HandoffDeliveryError.imageWriteFailed }
            log.append("write")
            return images.indices.map { "/tmp/h\($0).png" }
        }
        func activate(processIdentifier: Int32) -> Bool {
            log.append("activate \(processIdentifier)")
            return activates
        }
        func snapshotPasteboard() -> any HandoffPasteboardSnapshot {
            log.append("snapshot")
            return Snap()
        }
        func writePasteboard(text: String) -> Int {
            log.append("pasteboard \(text)")
            pasteboardChangeCount += 1
            return pasteboardChangeCount
        }
        func restorePasteboard(_ snapshot: any HandoffPasteboardSnapshot) { log.append("restore") }
        func postRefocusClick(atAppKitPoint point: CGPoint) { log.append("click") }
        func postPaste(toProcess processIdentifier: Int32) -> Bool {
            log.append("paste \(processIdentifier)")
            return true
        }
        func postTypedText(_ text: String) -> Bool {
            log.append("typed \(text)")
            return true
        }
        func postReturn(toProcess processIdentifier: Int32, atFrontmost: Bool) -> Bool {
            log.append("return \(atFrontmost)")
            return true
        }
    }

    @MainActor private struct Rig {
        let clock = VirtualClock()
        let ax = AX()
        let indicator = Indicator()
        let region = Region()
        let system = System()
        let element = Element(role: "AXTextArea")
        let manager: HandoffManager

        init() {
            manager = HandoffManager(
                accessibility: ax, indicator: indicator, regionOverlay: region,
                delivery: HandoffDelivery(system: system, clock: clock))
            ax.hit = element
        }
    }

    @Test func textInputAcceptanceAndSixElementWalk() {
        #expect(HandoffTextInput.accepts(Element(role: "AXSearchField")))
        #expect(!HandoffTextInput.accepts(Element(role: "AXGroup")))
        #expect(!HandoffTextInput.accepts(Element(role: nil)))
        let focusable = Element(role: "AXWebArea")
        focusable.canReadFocusedAttribute = true
        #expect(HandoffTextInput.accepts(focusable))

        var top: Element = Element(role: "AXTextField")
        let field = top
        for _ in 0..<5 {
            let child = Element(role: "AXGroup")
            child.parentElement = top
            top = child
        }
        #expect(HandoffTextInput.nearest(from: top) === field)
        let further = Element(role: "AXGroup")
        further.parentElement = top
        #expect(HandoffTextInput.nearest(from: further) == nil)
    }

    @Test func attachSetsStateAndNoElementDetaches() {
        let rig = Rig()
        rig.manager.attach(atAppKitPoint: CGPoint(x: 5, y: 5))
        #expect(rig.manager.isAttached)
        #expect(rig.manager.attachedAppDisplayName == "target app")
        #expect(rig.manager.attachedAppBundleIdentifier == "com.x")
        #expect(rig.manager.attachedProcessIdentifier == 42)
        #expect(rig.indicator.shows == ["target app"])
        rig.ax.hit = nil
        rig.manager.attach(atAppKitPoint: .zero)
        #expect(!rig.manager.isAttached)
        #expect(rig.indicator.hides == 1)
    }

    @Test func regionSelectRunsOnlyWhileAttachedAndQueues() {
        let rig = Rig()
        rig.manager.beginRegionSelect()
        #expect(rig.region.shows == 0)
        rig.manager.attach(atAppKitPoint: .zero)
        var actions: [HandoffPostDragAction] = []
        rig.manager.onPostDragActionRequested = { actions.append($0) }
        rig.manager.beginRegionSelect()
        rig.region.captured?(CGRect(x: 0, y: 0, width: 10, height: 10), Data([1]), .voice)
        #expect(rig.manager.queuedRegionScreenshots.count == 1)
        #expect(actions == [.voice])
        var detached = 0
        rig.manager.onDetached = { detached += 1 }
        rig.manager.detach()
        #expect(rig.manager.queuedRegionScreenshots.isEmpty)
        #expect(rig.region.hides == 1)
        #expect(detached == 1)
    }

    @Test func deliveryOrderForPaste() async {
        let rig = Rig()
        rig.manager.attach(atAppKitPoint: .zero)
        rig.manager.beginRegionSelect()
        rig.region.captured?(.zero, Data([1]), .text)
        var delivered: [String] = []
        rig.manager.onPayloadDelivered = { delivered.append($0) }
        var ok = false
        Task { @MainActor in ok = await rig.manager.deliver(commentText: " look ", source: .text) }
        await rig.clock.advance(by: 0.5)
        #expect(ok)
        #expect(rig.system.log == ["write", "snapshot", "pasteboard @/tmp/h0.png\n\nlook", "activate 42", "paste 42", "return false", "activate 9"])
        #expect(rig.element.focusRequests == 1)
        #expect(rig.manager.queuedRegionScreenshots.isEmpty)
        #expect(delivered == ["target app"])
        #expect(rig.indicator.pulses == 1)
        #expect(!rig.manager.isDeliveringPayload)
    }

    @Test func pasteboardRestoresAfter600MillisecondsOnlyIfUnchanged() async {
        let rig = Rig()
        rig.manager.attach(atAppKitPoint: .zero)
        Task { @MainActor in await rig.manager.deliver(commentText: "x", source: .text) }
        await rig.clock.advance(by: 0.5)
        #expect(!rig.system.log.contains("restore"))
        await rig.clock.advance(by: 0.3)
        #expect(rig.system.log.last == "restore")

        let changed = Rig()
        changed.manager.attach(atAppKitPoint: .zero)
        Task { @MainActor in await changed.manager.deliver(commentText: "x", source: .text) }
        await changed.clock.advance(by: 0.2)
        changed.system.pasteboardChangeCount += 1
        await changed.clock.advance(by: 1)
        #expect(!changed.system.log.contains("restore"))
    }

    @Test func obsidianTypesAndClicksAtTheFront() async {
        #expect(HandoffDeliveryStrategy.strategy(forBundleIdentifier: "md.obsidian") == .frontmostTypeTextAndReturn)
        #expect(HandoffDeliveryStrategy.strategy(forBundleIdentifier: nil) == .pidTargetedPasteAndReturn)
        let clock = VirtualClock(), system = System()
        let delivery = HandoffDelivery(system: system, clock: clock)
        Task { @MainActor in
            _ = try await delivery.deliver(
                payload: HandoffPayload(images: [HandoffPayloadImage(imageData: Data())], commentText: "a\nb"), element: Element(role: "AXTextArea"),
                processIdentifier: 3, targetAppDisplayName: "O", targetAppBundleIdentifier: "md.obsidian", attachPoint: .zero)
        }
        await clock.advance(by: 0.5)
        #expect(system.log.contains("click"))
        #expect(system.log.contains("typed @/tmp/h0.png a b"))
        #expect(system.log.contains("return true"))
    }

    @Test func activationFailureRestoresAndFails() async {
        let rig = Rig()
        rig.system.activates = false
        rig.manager.attach(atAppKitPoint: .zero)
        rig.manager.beginRegionSelect()
        rig.region.captured?(.zero, Data([1]), .text)
        let ok = await rig.manager.deliver(commentText: "x", source: .text)
        #expect(!ok)
        #expect(rig.system.log.last == "restore")
        #expect(rig.manager.queuedRegionScreenshots.count == 1)
        #expect(!rig.manager.isDeliveringPayload)
    }

    @Test func notAttachedDoesNotDeliver() async {
        let rig = Rig()
        #expect(await rig.manager.deliver(commentText: "x", source: .empty) == false)
        #expect(rig.system.log.isEmpty)
    }

    @Test func payloadText() {
        #expect(HandoffPayloadText.pasted(comment: " c ", paths: []) == "c")
        #expect(HandoffPayloadText.pasted(comment: "", paths: ["/a", "/b"]) == "@/a @/b")
        #expect(HandoffPayloadText.typed(comment: "x\n y", paths: ["/a"]) == "@/a x y")
    }

    @Test func regionDragRules() {
        var drag = HandoffRegionSelectModel()
        #expect(drag.mouseUp(at: .zero) == .cancelled)
        var small = HandoffRegionSelectModel()
        small.mouseDown(at: .zero)
        #expect(small.mouseUp(at: CGPoint(x: 5.9, y: 100)) == .tooSmall)
        var good = HandoffRegionSelectModel()
        #expect(good.usesCrosshairCursor)
        #expect(good.bannerText == HandoffCopy.bannerDragging)
        good.mouseDown(at: CGPoint(x: 100, y: 100))
        good.mouseDragged(to: CGPoint(x: 50, y: 40))
        #expect(good.mouseUp(at: CGPoint(x: 90, y: 90)) == .captured(CGRect(x: 90, y: 90, width: 10, height: 10)))
        #expect(!good.usesCrosshairCursor)
        #expect(good.bannerText == HandoffCopy.bannerFrozen)
        #expect(good.mouseUp(at: .zero) == .ignored)
    }

    @Test func actionBarPlacement() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 320, height: 52)
        #expect(HandoffLayout.actionBarOrigin(selection: CGRect(x: 400, y: 400, width: 100, height: 100), barSize: size, bounds: bounds) == CGPoint(x: 290, y: 336))
        #expect(HandoffLayout.actionBarOrigin(selection: CGRect(x: 0, y: 10, width: 100, height: 100), barSize: size, bounds: bounds) == CGPoint(x: 16, y: 122))
        #expect(HandoffLayout.actionBarOrigin(selection: CGRect(x: 900, y: 10, width: 100, height: 780), barSize: size, bounds: bounds).x == 664)
    }

    @Test func indicatorAndPillPlacement() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let fitting = CGSize(width: 100, height: 30)
        #expect(HandoffLayout.indicatorFrame(anchor: CGRect(x: 100, y: 100, width: 1, height: 1), fittingSize: fitting, screen: screen).origin == CGPoint(x: 109, y: 62))
        #expect(HandoffLayout.indicatorFrame(anchor: CGRect(x: 950, y: 100, width: 1, height: 1), fittingSize: fitting, screen: screen).origin.x == 842)
        #expect(HandoffLayout.indicatorFrame(anchor: CGRect(x: 100, y: 10, width: 1, height: 1), fittingSize: fitting, screen: screen).origin.y == 19)
        #expect(HandoffLayout.indicatorFrame(anchor: .zero, fittingSize: .zero, screen: nil).size == CGSize(width: 180, height: 36))
        #expect(HandoffLayout.voicePillFrame(anchor: CGPoint(x: 500, y: 500), fittingSize: .zero, screen: screen) == CGRect(x: 390, y: 444, width: 220, height: 40))
        #expect(HandoffLayout.voicePillFrame(anchor: CGPoint(x: 0, y: 0), fittingSize: .zero, screen: screen).origin == CGPoint(x: 12, y: 12))
    }

    @Test func copy() {
        #expect(HandoffCopy.indicator(appName: "X") == "Handoff → X")
        #expect(HandoffCopy.queuedTitle(count: 1) == "Region queued")
        #expect(HandoffCopy.queuedTitle(count: 3) == "3 regions queued")
        #expect(HandoffCopy.sentSubtitle(appName: "X") == "Pasted into X.")
    }
}
