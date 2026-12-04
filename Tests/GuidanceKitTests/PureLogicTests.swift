import CoreGraphics
import Foundation
import Testing
@testable import GuidanceKit

private let display = CGRect(x: 100, y: 200, width: 1000, height: 500)
private let mapping = GuidedCoordinateMapping(imageSize: CGSize(width: 500, height: 250), displayFrame: display)
private let t0 = Date(timeIntervalSince1970: 1000)

private func request(
    point: CGPoint = CGPoint(x: 250, y: 125), radius: CGFloat = 40, box: CGRect? = nil, round: Int = 0
) -> GuidedTargetRequest {
    GuidedTargetRequest(
        modelPoint: point, modelRadius: radius, modelBox: box, label: "Save", isHover: false, followUpRound: round,
        mapping: mapping, source: .legacyTag)
}

private func target(
    at location: CGPoint = CGPoint(x: 500, y: 400), radius: CGFloat = 40, element: CGRect? = nil,
    label: String? = "Save", instruction: String? = nil
) -> GuidedClickTarget {
    GuidedClickTarget(
        id: UUID(), screenLocation: location, displayFrame: display, radius: radius, elementLabel: label,
        spokenInstruction: instruction, promptProfile: .followUp, followUpRound: 0, activatedAt: t0,
        isHoverTarget: false, elementFrame: element)
}

@Suite struct ConstantTests {
    @Test func contractNumbers() {
        #expect(GuidanceConstants.targetExpiry == 600)
        #expect(GuidanceConstants.minimumRadius == 28)
        #expect(GuidanceConstants.maximumRadius == 180)
        #expect(GuidanceConstants.legacyDefaultRadius == 74)
        #expect(GuidanceConstants.elementFrameHitOutset == 8)
        #expect(GuidanceConstants.hoverPollInterval == 0.12)
        #expect(GuidanceConstants.hoverRestDuration == 2.0)
        #expect(GuidanceConstants.postTargetGrace == 1.4)
        #expect(GuidanceConstants.settleFallbackDelay == 0.9)
        #expect(GuidanceConstants.settleCap == 4.0)
        #expect(GuidanceConstants.beatClickTargetWait == 8.0)
        #expect(GuidanceConstants.logEntryCap == 40)
        #expect(GuidanceConstants.logLineCharacterCap == 280)
        #expect(GuidanceConstants.defaultMaximumRounds == 5)
    }
}

@Suite struct MappingTests {
    @Test func pointScalesFlipsAndOffsets() {
        #expect(mapping.point(CGPoint(x: 0, y: 0)) == CGPoint(x: 100, y: 700))
        #expect(mapping.point(CGPoint(x: 500, y: 250)) == CGPoint(x: 1100, y: 200))
        #expect(mapping.point(CGPoint(x: 250, y: 125)) == CGPoint(x: 600, y: 450))
    }

    @Test func pointClampsToTheImage() {
        #expect(mapping.point(CGPoint(x: -50, y: 9000)) == CGPoint(x: 100, y: 200))
    }

    @Test func zeroImageSizeUsesOne() {
        let degenerate = GuidedCoordinateMapping(imageSize: .zero, displayFrame: display)
        #expect(degenerate.point(CGPoint(x: 1, y: 1)) == CGPoint(x: 1100, y: 200))
    }

    @Test func radiusScalesThenClamps() {
        #expect(mapping.radius(40) == 80)
        #expect(mapping.radius(5) == 28)
        #expect(mapping.radius(100) == 180)
    }

    @Test func radiusUsesTheLargerAxisScale() {
        let uneven = GuidedCoordinateMapping(
            imageSize: CGSize(width: 1000, height: 250), displayFrame: display)
        #expect(uneven.radius(30) == 60)
    }

    @Test func targetWithoutBox() {
        let armed = request().makeTarget(id: UUID(), now: t0)
        #expect(armed.screenLocation == CGPoint(x: 600, y: 450))
        #expect(armed.radius == 80)
        #expect(armed.elementFrame == nil)
        #expect(armed.missedClickCount == 0)
        #expect(armed.activatedAt == t0)
    }

    @Test func boxSetsCentreFrameAndHalfDiagonalRadius() {
        let armed = request(radius: 90, box: CGRect(x: 100, y: 50, width: 60, height: 40)).makeTarget(id: UUID(), now: t0)
        #expect(armed.elementFrame == CGRect(x: 300, y: 520, width: 120, height: 80))
        #expect(armed.screenLocation == CGPoint(x: 360, y: 560))
        #expect(abs(armed.radius - hypot(120, 80) / 2) < 0.0001)
    }

    /// 4 × 4 maps to 8 × 8 points here: big enough to keep as a box (6 pt), small enough for the 28 floor.
    @Test func tinyBoxRadiusFloorIs28() {
        let armed = request(box: CGRect(x: 10, y: 10, width: 4, height: 4)).makeTarget(id: UUID(), now: t0)
        #expect(armed.radius == 28)
        #expect(request(box: CGRect(x: 10, y: 10, width: 2, height: 2)).makeTarget(id: UUID(), now: t0).elementFrame == nil)
    }
}

@Suite struct HitTestTests {
    @Test func circleIncludesItsRadius() {
        let t = target()
        #expect(t.hitTest(CGPoint(x: 540, y: 400)))
        #expect(!t.hitTest(CGPoint(x: 540.5, y: 400)))
    }

    @Test func elementFrameUsesOutsetEightNotRadius() {
        let t = target(radius: 180, element: CGRect(x: 500, y: 400, width: 100, height: 50))
        #expect(t.hitTest(CGPoint(x: 492, y: 400)))
        #expect(!t.hitTest(CGPoint(x: 491.9, y: 400)))
        #expect(!t.hitTest(CGPoint(x: 500, y: 500)))
    }

    @Test func displayOutsetByRadius() {
        let t = target(radius: 40)
        #expect(t.isOnTargetDisplay(CGPoint(x: 61, y: 300)))
        #expect(!t.isOnTargetDisplay(CGPoint(x: 59, y: 300)))
    }

    @Test func labels() {
        #expect(target(label: nil).logLabel == "target")
        #expect(target(label: nil).promptLabel == "the target")
    }
}

@Suite struct LogTests {
    @Test func sanitizeFlattensTrimsAndCuts() {
        #expect(GuidedWalkthroughLog.sanitize("  a\nb \n") == "a b")
        let exact = String(repeating: "x", count: 280)
        #expect(GuidedWalkthroughLog.sanitize(exact) == exact)
        #expect(GuidedWalkthroughLog.sanitize(exact + "y") == exact + "…")
    }

    @Test func stepLineFormats() {
        var log = GuidedWalkthroughLog()
        log.recordStepLine("Click Save", task: nil, fallbackTask: nil, countsAsStep: true, now: t0)
        #expect(log.entries.last?.line == "Helpii said: Click Save")
        log.recordStepLine("Open File", task: "Export", fallbackTask: nil, countsAsStep: true, now: t0)
        #expect(log.entries.last?.line == "Helpii said (task: Export): Open File")
        #expect(log.latestTask == "Export")
        log.recordStepLine("Pick PDF", task: nil, fallbackTask: nil, countsAsStep: true, now: t0)
        #expect(log.entries.last?.line == "Helpii said (task: Export): Pick PDF")
        let allCount = log.entries.allSatisfy { $0.isWalkthroughActivity }
        #expect(allCount)
    }

    @Test func nonStepLineWithoutActivityIsDropped() {
        var log = GuidedWalkthroughLog()
        log.recordStepLine("x", task: "T", fallbackTask: "F", countsAsStep: false, now: t0)
        #expect(log.entries.isEmpty)
        #expect(log.latestTask == nil)
    }

    @Test func fallbackOnlyBeforeActivity() {
        var log = GuidedWalkthroughLog()
        log.recordStepLine("a", task: nil, fallbackTask: "first", countsAsStep: true, now: t0)
        #expect(log.latestTask == "first")
        log.recordStepLine("b", task: nil, fallbackTask: "second", countsAsStep: true, now: t0)
        #expect(log.latestTask == "first")
    }

    @Test func spokenAndUserLinesNeedActivityAndDoNotCount() {
        var log = GuidedWalkthroughLog()
        log.recordSpokenLine("hi", now: t0)
        log.recordUserSaid("hello", now: t0)
        #expect(log.entries.isEmpty)
        log.recordStepLine("step", task: nil, fallbackTask: nil, countsAsStep: true, now: t0)
        log.recordSpokenLine("hi", now: t0)
        log.recordUserSaid("continue", now: t0)
        #expect(log.entries[1] == .init(recordedAt: t0, line: "Helpii said: hi", isWalkthroughActivity: false))
        #expect(log.entries[2] == .init(recordedAt: t0, line: "User said: \"continue\"", isWalkthroughActivity: false))
    }

    @Test func completionTexts() {
        func text(_ label: String?, _ instruction: String?, _ hover: Bool) -> String {
            GuidedWalkthroughLog.completionText(label: label, instruction: instruction, hoverRest: hover)
        }
        #expect(text(nil, nil, false) == "Finished the last click target.")
        #expect(text("  ", "", true) == "Finished the last hover target.")
        #expect(text("Save", nil, false) == "Clicked Save")
        #expect(text(nil, "Press it", true) == "Hovered: Press it")
        #expect(text("Save", "Press it", false) == "Clicked Save: Press it")
    }

    @Test func completionCountsAsActivityWithoutPriorActivity() {
        var log = GuidedWalkthroughLog()
        let text = log.recordCompletion(of: target(), hoverRest: false, now: t0)
        #expect(text == "Clicked Save")
        #expect(log.hasActivity)
    }

    @Test func capDropsOldestAtForty() {
        var log = GuidedWalkthroughLog()
        for i in 0..<45 { log.recordStepLine("l\(i)", task: nil, fallbackTask: nil, countsAsStep: true, now: t0) }
        #expect(log.entries.count == 40)
        #expect(log.entries.first?.line == "Helpii said: l5")
        #expect(log.entries.last?.line == "Helpii said: l44")
    }

    @Test func repeatOfLastLineIsSkippedButNotOlder() {
        var log = GuidedWalkthroughLog()
        for line in ["a", "a", "b", "a"] {
            log.recordStepLine(line, task: nil, fallbackTask: nil, countsAsStep: true, now: t0)
        }
        let lines = log.entries.map { $0.line }
        #expect(lines == ["Helpii said: a", "Helpii said: b", "Helpii said: a"])
    }

    @Test func resetClearsBoth() {
        var log = GuidedWalkthroughLog()
        log.recordStepLine("a", task: "T", fallbackTask: nil, countsAsStep: true, now: t0)
        log.reset()
        #expect(log == GuidedWalkthroughLog())
    }
}

@Suite struct FollowUpStateTests {
    private func begun() -> GuidedFollowUpState {
        var state = GuidedFollowUpState()
        state.begin(requestID: UUID(), sourceApplication: "app", now: t0)
        return state
    }

    private let late = t0.addingTimeInterval(1.4)

    @Test func notInFlightIgnoresEverything() {
        var state = GuidedFollowUpState()
        do { let r = state.noteClickActivity(now: t0); #expect(r == .notInFlight) }
        do { let r = state.passiveExit(reason: "x", now: t0); #expect(r == .notInFlight) }
    }

    @Test func graceLastsOnePointFourSeconds() {
        var state = begun()
        if case let .ignoredDuringGrace(remaining) = state.noteClickActivity(now: t0.addingTimeInterval(1)) {
            #expect(abs(remaining - 0.4) < 0.0001)
        } else {
            Issue.record("expected grace")
        }
        do { let r = state.passiveExit(reason: "x", now: t0.addingTimeInterval(1.39)); #expect(r == .ignoredDuringGrace) }
        #expect(!state.shouldFinishQuietly)
        do { let r = state.noteClickActivity(now: late); #expect(r == .noted) }
        #expect(state.lastUserActivityAt == late)
    }

    @Test func tableOrder() {
        var state = begun()
        do { let r = state.noteClickActivity(now: late); #expect(r == .noted) }
        do { let r = state.noteClickActivity(now: late); #expect(r == .coalescedWhileWaiting) }
        do { let r = state.takeRefreshIfDue(); #expect(r) }
        do { let r = state.noteClickActivity(now: late); #expect(r == .coalescedAfterRefresh) }
        do { let r = state.passiveExit(reason: "app_switch", now: late); #expect(r == .finishingQuietly) }
        do { let r = state.noteClickActivity(now: late); #expect(r == .consumedAfterQuietExit) }
        #expect(state.quietExitReason == "app_switch")
    }

    @Test func refreshOnlyOnce() {
        var state = begun()
        do { let r = state.takeRefreshIfDue(); #expect(!r) }
        _ = state.noteClickActivity(now: late)
        do { let r = state.takeRefreshIfDue(); #expect(r) }
        do { let r = state.takeRefreshIfDue(); #expect(!r) }
        #expect(state.userActed)
    }

    @Test func beginResetsPriorFlags() {
        var state = begun()
        _ = state.passiveExit(reason: "x", now: late)
        state.begin(requestID: UUID(), sourceApplication: "other", now: late)
        #expect(!state.shouldFinishQuietly && state.quietExitReason == nil && state.isInFlight)
        #expect(state.sourceApplicationBundleIdentifier == "other")
    }
}

@Suite struct PromptTests {
    private func context(
        round: Int = 1, maximum: Int = 5, hover: Bool = false, acted: Bool = false, log: GuidedWalkthroughLog = .init(),
        instruction: String? = nil
    ) -> GuidedFollowUpContext {
        GuidedFollowUpContext(
            target: target(instruction: instruction), followUpRound: round, maximumRounds: maximum, hoverRest: hover,
            userActed: acted, log: log)
    }

    @Test func wireKeysAndDefaults() {
        let payload = context().wirePayload
        #expect(payload["follow_up_round"] == .int(1))
        #expect(payload["completed_by_hover_rest"] == .bool(false))
        #expect(payload["user_acted_while_waiting"] == .bool(false))
        #expect(payload["target_label"] == .string("Save"))
        #expect(payload["session_goal"] == .string("Carry on with the guided task already on screen."))
        #expect(payload["completed_steps"] == .string("No guided steps completed yet."))
        #expect(payload["prior_instruction"] == nil)
        #expect(context(instruction: "Do it").wirePayload["prior_instruction"] == .string("Do it"))
    }

    @Test func budgetIsMaxMinusRoundFlooredAtZero() {
        #expect(context(round: 1, maximum: 5).remainingTurns == 4)
        #expect(context(round: 5, maximum: 5).remainingTurns == 0)
        #expect(context(round: 7, maximum: 5).remainingTurns == 0)
        #expect(context(round: 1, maximum: 5).fallbackQuery.contains("you have 4 click-to-advance turns left"))
    }

    @Test func queryNamesActionTargetAndStep() {
        let click = context(round: 2).fallbackQuery
        #expect(click.contains("clicked within the current target labelled \"Save\""))
        #expect(click.contains("This is guided step 2."))
        #expect(!click.contains(GuidedFollowUpContext.historyHeading))
        #expect(!click.contains("While you were thinking"))
        #expect(context(hover: true).fallbackQuery.contains("rested the cursor on the current hover target"))
        #expect(context(acted: true).fallbackQuery.contains("While you were thinking"))
    }

    @Test func historyIsOldestFirst() {
        var log = GuidedWalkthroughLog()
        log.recordStepLine("one", task: "Export", fallbackTask: nil, countsAsStep: true, now: t0)
        log.recordUserSaid("two", now: t0)
        let c = context(log: log)
        #expect(c.sessionGoal == "Export")
        #expect(c.completedSteps == "Helpii said (task: Export): one\nUser said: \"two\"")
        #expect(c.fallbackQuery.contains(GuidedFollowUpContext.historyHeading + "\n" + c.completedSteps))
    }

    @Test func realtimeText() {
        #expect(
            GuidedFollowUpContext.realtimeMessage(label: "L", hoverRest: false)
                == "[App] The user clicked \"L\" as your drawing asked, and the screen changed.")
        #expect(
            GuidedFollowUpContext.realtimeMessage(label: "L", hoverRest: true)
                == "[App] The user rested the cursor on \"L\" as your drawing asked, and the screen changed.")
        #expect(GuidedFollowUpContext.realtimeMessageType == "clicked_target")
    }
}

@Suite struct BeatAndTagTests {
    @Test func lastBeatArms() {
        #expect(GuidedBeatTargetGate.decide(beatIndex: 2, beatCount: 3, screenIsStale: false) == .arm)
    }

    @Test func moreBeatsSkip() {
        #expect(
            GuidedBeatTargetGate.decide(beatIndex: 1, beatCount: 3, screenIsStale: false)
                == .skippedMoreBeatsFollow(logLine: "click target in beat 1 skipped: more beats follow"))
    }

    @Test func staleWinsOverMoreBeats() {
        #expect(
            GuidedBeatTargetGate.decide(beatIndex: 0, beatCount: 3, screenIsStale: true)
                == .skippedStale(logLine: "click target in beat 0 skipped: the screen moved on beneath the drawing"))
    }

    @Test func resolveWaitsEightSeconds() async {
        actor Box { var waited: TimeInterval?; func set(_ t: TimeInterval) { waited = t } }
        let box = Box()
        let decision = await GuidedBeatTargetGate.resolve(
            beatIndex: 0, beatCount: 1, waitForBeat: { await box.set($0) }, screenIsStale: { false })
        #expect(decision == .arm)
        let waited = await box.waited
        #expect(waited == 8.0)
    }

    @Test func snap() {
        let model = CGRect(x: 0, y: 0, width: 40, height: 20)
        let control = CGRect(x: 1, y: 1, width: 80, height: 24)
        let snapped = GuidedControlSnap.resolve(label: "L", modelBox: model, control: control, lookupMilliseconds: 3)
        #expect(snapped.box == control)
        #expect(snapped.logLine == "target \"L\": snapped to the control 80x24 from the model's 40x20")
        let kept = GuidedControlSnap.resolve(label: "L", modelBox: model, control: nil, lookupMilliseconds: 3)
        #expect(kept.box == model)
        #expect(kept.logLine == "target \"L\": kept the model's box 40x20, no control found (3 ms)")
    }

    @Test func tagsParse() {
        let tags = GuidedTagParser.targets(in: "[TARGET:120,210,40:add modifier] Click. [HOVER:1.5,2,9:a:b] [POINT:1,2:x]")
        #expect(tags.count == 2)
        #expect(tags[0] == .init(isHover: false, point: CGPoint(x: 120, y: 210), radius: 40, label: "add modifier"))
        #expect(tags[1] == .init(isHover: true, point: CGPoint(x: 1.5, y: 2), radius: 9, label: "a:b"))
    }

    @Test func missingRadiusDefaultsTo74() {
        #expect(GuidedTagParser.targets(in: "[TARGET:1,2:x]").first?.radius == 74)
    }

    @Test func malformedTagIgnored() {
        #expect(GuidedTagParser.targets(in: "[TARGET:x,2,3:a] [TARGET:1:a]").isEmpty)
    }

    @Test func stripAllFiveKinds() {
        let text = "[POINT:1,2:a]A[HIGHLIGHT:1]B[SHAPE:line:1,2]C[TARGET:1,2,3:d]D[HOVER:1,2,3:e]E[OTHER:1]"
        #expect(GuidedTagParser.strippingTags(text) == "ABCDE[OTHER:1]")
    }
}

// MARK: Settling

private final class FakeClock: GuidanceClock, @unchecked Sendable {
    var now = t0
    func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        now = now.addingTimeInterval(seconds)
    }
}

private final class FakeSampling: GuidedScreenSampling, @unchecked Sendable {
    let clock: FakeClock
    let value: (Int) -> Double
    var times: [TimeInterval] = []

    init(clock: FakeClock, value: @escaping (Int) -> Double) {
        self.clock = clock
        self.value = value
    }

    func sample(around point: CGPoint) async throws -> Double {
        defer { times.append(clock.now.timeIntervalSince(t0)) }
        return value(times.count)
    }

    func difference(_ a: Double, _ b: Double) -> Double { abs(a - b) }
}

@Suite struct SettlerTests {
    private func run(_ value: @escaping (Int) -> Double) async throws -> (GuidedSettleResult, [TimeInterval]) {
        let clock = FakeClock()
        let sampling = FakeSampling(clock: clock, value: value)
        let result = try await GuidedScreenSettler(sampling: sampling, clock: clock)
            .settle(around: .zero, fallbackDelay: 0.9)
        return (result, sampling.times)
    }

    @Test func firstSampleFollowsTheBaselineBy250Milliseconds() async throws {
        let (_, times) = try await run { _ in 0 }
        #expect(times[0] == 0)
        #expect(abs(times[1] - 0.25) < 0.0001)
        #expect(abs(times[2] - 0.40) < 0.0001)
    }

    @Test func unchangedScreenWaitsUntilOnePointFive() async throws {
        let (result, _) = try await run { _ in 0 }
        #expect(!result.changed && !result.hitCap)
        #expect(result.elapsed >= 1.5 && result.elapsed < 1.7)
    }

    @Test func changedScreenLeavesAfterTwoStableSamples() async throws {
        let (result, _) = try await run { $0 == 0 ? 0 : 1 }
        #expect(result.changed)
        #expect(result.samples == 3)
        #expect(abs(result.elapsed - 0.55) < 0.0001)  // Samples at 0.25, 0.40, 0.55: the second and third match the first.
    }

    @Test func differenceAtThresholdIsNotAChange() async throws {
        let (result, _) = try await run { $0 == 0 ? 0 : 0.005 }
        #expect(!result.changed)
    }

    @Test func alwaysChangingHitsCap() async throws {
        let (result, _) = try await run { Double($0) }
        #expect(result.hitCap)
        #expect(result.elapsed >= 4.0)
        #expect(result.logLine.contains("still changing at the 4.0s cap"))
    }

    @Test func settledLogLine() {
        let result = GuidedSettleResult(samples: 3, changed: true, elapsed: 1.2, hitCap: false)
        #expect(result.logLine == "🎯 Guided follow-up: screen settled after 1200ms (3 samples, changed=true)")
    }
}

/// Sampling that fails on a chosen call.
private final class FailingSampling: GuidedScreenSampling, @unchecked Sendable {
    let failAt: Int
    let beginFails: Bool
    var calls = 0
    init(failAt: Int, beginFails: Bool = false) {
        self.failAt = failAt
        self.beginFails = beginFails
    }
    func begin(around point: CGPoint) async throws { if beginFails { throw GuidedSampleUnavailable() } }
    func sample(around point: CGPoint) async throws -> Double {
        calls += 1
        if calls == failAt { throw GuidedSampleUnavailable() }
        return 0
    }
    func difference(_ a: Double, _ b: Double) -> Double { abs(a - b) }
}

@Suite struct SettlerFailureTests {
    @Test func noSamplerSleepsTheFallbackAndGoesOn() async throws {
        let clock = FakeClock()
        let result = try await GuidedScreenSettler(sampling: FailingSampling(failAt: 0, beginFails: true), clock: clock)
            .settle(around: .zero, fallbackDelay: 0.9)
        #expect(result.fellBack)
        #expect(abs(result.elapsed - 0.9) < 0.0001)
    }

    @Test func aFailedBaselineSleepsTheFallback() async throws {
        let clock = FakeClock()
        let result = try await GuidedScreenSettler(sampling: FailingSampling(failAt: 1), clock: clock)
            .settle(around: .zero, fallbackDelay: 0.9)
        #expect(result.fellBack)
        #expect(abs(result.elapsed - 0.9) < 0.0001)
    }

    @Test func aFailedLaterSampleSleepsOnlyWhatRemainsOfTheFallback() async throws {
        let clock = FakeClock()
        let result = try await GuidedScreenSettler(sampling: FailingSampling(failAt: 2), clock: clock)
            .settle(around: .zero, fallbackDelay: 0.9)
        #expect(result.fellBack)
        #expect(abs(result.elapsed - 0.9) < 0.0001)  // 0.25 gone, 0.65 slept.
    }
}
