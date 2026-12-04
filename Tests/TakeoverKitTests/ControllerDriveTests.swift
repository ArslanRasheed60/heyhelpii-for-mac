import CoreGraphics
import Foundation
import Testing
@testable import TakeoverKit

/// Everything runs on fakes: no real input, tap or window.
@MainActor
@Suite("Take-over drive")
struct ControllerDriveTests {
    /// Runs a batch while advancing virtual time.
    private func run(_ h: Harness, _ actions: [TakeoverJSONObject], baseline: Int = 0) async -> DriveScreenCapture? {
        h.poster.clear()
        var result: DriveScreenCapture?
        var done = false
        Task { @MainActor in
            result = await h.controller.runCalls(actions, audioBaseline: baseline)
            done = true
        }
        await h.clock.run(until: { done })
        return result
    }

    private func move(_ h: Harness, to point: CGPoint) {
        h.controller.handleUserInput(.mouseMoved, at: point)
    }

    // MARK: Start

    @Test func startSequenceFollowsTheContract() async {
        let h = Harness()
        h.host.holdsTurnOpen = true
        _ = h.controller.handleTool(name: TakeOverController.offerToolName, arguments: ["goal": "make a list"])
        h.chimes.clear()
        h.notch.answerConsent(accepted: true)
        #expect(h.controller.phase == .driving(goal: "make a list", step: 0))
        #expect(h.host.clearDrawingCount == 1)
        #expect(h.chimes.plays.map(\.chime) == [.agentLaunch])
        #expect(h.chimes.plays[0].volume == 0.5)
        #expect(h.monitor.startCount == 1)
        #expect(h.overlay.calls.contains(.show(h.screens.fallbackScreen, "Getting started")))
        await h.clock.advance(by: 0.29)
        #expect(h.host.instructions.isEmpty)
        await h.clock.advance(by: 0.02)
        #expect(h.host.instructions.count == 1)
        #expect(h.host.instructions[0].text.hasPrefix("[Take-over] They agreed: you now control their screen, working toward: make a list."))
        #expect(h.controller.stepCapture == Harness.capture)
    }

    @Test func overlayPrefersTheWorkScreen() async {
        let h = Harness()
        let work = DriveScreen(frame: CGRect(x: 2000, y: 0, width: 800, height: 600))
        h.screens.work = work
        await h.startDriving()
        #expect(h.overlay.calls.contains(.show(work, "Getting started")))
    }

    @Test func noCaptureEndsSpeakingAndWithTheDoneChime() async {
        let h = Harness(captures: [])
        await h.startDriving()
        #expect(h.controller.isIdle)
        #expect(h.host.spoken == ["Your screen isn't visible to me at the moment."])
        #expect(h.chimes.plays.last?.chime == .agentDone)
        #expect(h.chimes.plays.last?.volume == 0.55)
        #expect(h.analytics.last("ended")?.properties["outcome"] == "could_not_see")
    }

    @Test func turnReturnFinishesSilentlyWithDone() async {
        let h = Harness()
        await h.startDriving()
        h.host.finishTurn()
        await h.clock.drain()
        #expect(h.controller.isIdle)
        #expect(h.host.spoken.isEmpty)
        #expect(h.chimes.plays.last?.chime == .agentDone)
        #expect(h.analytics.last("ended")?.properties["outcome"] == "finished")
    }

    @Test func turnFailureFinishesWithLostConnection() async {
        let h = Harness()
        await h.startDriving()
        h.controller.noteBrainTurnFailed()
        h.host.finishTurn()
        await h.clock.drain()
        #expect(h.host.spoken == ["The connection dropped midway, so I stopped."])
        #expect(h.chimes.plays.last?.chime == .agentClose)
        #expect(h.chimes.plays.last?.volume == 0.55)
        #expect(h.analytics.last("ended")?.properties["outcome"] == "failed")
    }

    @Test func safetyStopSpeaksFirstMessageCut() async {
        let h = Harness()
        await h.startDriving()
        let long = String(repeating: "m", count: 200)
        _ = await h.controller.runCall(
            ComputerCall(callID: "c", actions: [], pendingSafetyChecks: [ComputerSafetyCheck(message: long), ComputerSafetyCheck(message: "b")]),
            audioBaseline: 0)
        #expect(h.host.spoken == ["I stopped there: \(String(repeating: "m", count: 140)). It's yours."])
        #expect(h.controller.isIdle)
        #expect(h.analytics.last("ended")?.properties["outcome"] == "safety_check")
    }

    @Test func safetyStopDefaultReason() async {
        let h = Harness()
        await h.startDriving()
        h.controller.stopForSafetyChecks([ComputerSafetyCheck(message: nil)])
        #expect(h.host.spoken == ["I stopped there: something on screen is your call. It's yours."])
    }

    @Test func outOfMessagesPathStaysParallel() async {
        let h = Harness()
        await h.startDriving()
        h.controller.outOfAgentMessages()
        #expect(h.host.spoken == ["No agent messages left for now, so I stopped."])
        #expect(h.analytics.last("ended")?.properties["outcome"] == "out_of_agent_messages")
    }

    @Test func narratedLineUpdatesStatusOnlyWhileDriving() async {
        let h = Harness()
        h.controller.noteNarratedLine("ignored")
        #expect(h.controller.overlayStatus == "Getting started")
        await h.startDriving()
        h.controller.noteNarratedLine("Opening the menu")
        #expect(h.controller.overlayStatus == "Opening the menu")
        #expect(h.overlay.calls.last == .status("Opening the menu"))
    }

    @Test func turnFailureHookOnlyMarksAFinishedEnding() async {
        let h = Harness()
        h.controller.noteBrainTurnFailed()
        #expect(h.controller.driveEnding == .finished)
        await h.startDriving()
        h.controller.noteBrainTurnFailed()
        #expect(h.controller.driveEnding == .failed)
        #expect(h.controller.isDriving)
    }

    // MARK: Teardown

    @Test func teardownReleasesHeldButtonAndResetsEverything() async {
        let h = Harness()
        await h.startDriving()
        _ = await run(h, [["type": "mouse_down"]])
        #expect(h.actuator.isMouseHeld)
        h.poster.clear()
        h.controller.takeBack(.key)
        #expect(!h.actuator.isMouseHeld)
        #expect(h.poster.events.count == 1)
        #expect(h.controller.isIdle)
        #expect(h.controller.stepCapture == nil)
        #expect(h.monitor.stopCount >= 1)
        #expect(h.overlay.calls.contains(.hide(true)))
        #expect(h.host.restoreCount == 1)
    }

    @Test func endedAnalyticsCarriesItsFields() async {
        let h = Harness()
        await h.startDriving()
        _ = await run(h, [["type": "wait"]])
        _ = await run(h, [["type": "mouse_down"], ["type": "mouse_up"]])
        _ = h.controller.handleTool(name: TakeOverController.endToolName, arguments: ["summary": "ok"])
        await h.clock.advance(by: 1.3)
        h.controller.takeBack(.escape)
        let ended = h.analytics.last("ended")?.properties
        #expect(ended?["origin"] == "offer_card")
        #expect(ended?["billing"] == "user")
        #expect(ended?["outcome"] == "user_took_over")
        #expect(ended?["taken_back_by"] == "escape")
        #expect(ended?["action_count"]?.doubleValue == 2)
        #expect(ended?["step_count"]?.doubleValue == 2)
        #expect(ended?["brain_called_end"] == true)
        #expect(ended?["is_job_step"] == false)
        #expect(ended?["early_refund_requested"] == false)
        #expect((ended?["duration_seconds"]?.doubleValue ?? 0) > 1)
    }

    @Test func thenTaskFollowsAFinishedDrive() async {
        let h = Harness()
        h.host.holdsTurnOpen = true
        _ = h.controller.handleTool(name: TakeOverController.offerToolName, arguments: ["goal": "g", "then": "email it"])
        h.notch.answerConsent(accepted: true)
        await h.clock.advance(by: 0.31)
        _ = h.controller.handleTool(name: TakeOverController.endToolName, arguments: ["summary": " Saved a.txt "])
        h.host.finishTurn()
        await h.clock.drain()
        #expect(h.host.appMessages.count == 1)
        #expect(h.host.appMessages[0].hasPrefix("[App] The step on the screen is finished. What you said at the end: \"Saved a.txt\". Still to do from their request: email it."))
    }

    @Test func thenTaskIsDroppedAfterATakeBack() async {
        let h = Harness()
        h.host.holdsTurnOpen = true
        _ = h.controller.handleTool(name: TakeOverController.offerToolName, arguments: ["goal": "g", "then": "email it"])
        h.notch.answerConsent(accepted: true)
        await h.clock.advance(by: 0.31)
        h.controller.takeBack(.key)
        await h.clock.drain()
        #expect(h.host.appMessages.isEmpty)
    }

    @Test func jobDriveReportsOutcomeWithSummaryAndActionLog() async {
        let h = Harness()
        h.host.holdsTurnOpen = true
        var outcome: AgentDriveOutcome?
        #expect(h.controller.startJobDrive(goal: "g", jobName: "Job", threadID: nil) { outcome = $0 })
        await h.clock.advance(by: 0.31)
        #expect(h.host.instructions[0].text.contains("A background job, \"Job\", requested just this one step"))
        _ = await run(h, [["type": "click", "x": 10, "y": 20]])
        _ = h.controller.handleTool(name: TakeOverController.endToolName, arguments: ["summary": "made it"])
        h.host.finishTurn()
        await h.clock.drain()
        #expect(outcome == AgentDriveOutcome(ending: .finished, summary: "made it", actions: ["click at 10,20"]))
    }

    @Test func jobAndSetupDrivesRefuseWhenBusy() async {
        let h = Harness()
        await h.startDriving()
        #expect(!h.controller.startJobDrive(goal: "g", jobName: nil, threadID: nil) { _ in })
        #expect(h.analytics.last("start_refused")?.properties["origin"] == "job_step_approved")
        #expect(!h.controller.startAppSetupDrive(goal: "g", targetBundleID: "x", threadID: nil))
        #expect(h.analytics.last("start_refused")?.properties["origin"] == "app_setup")
    }

    @Test func setupDriveTargetsTheBundleAndClearsIt() async {
        let h = Harness()
        h.host.holdsTurnOpen = true
        #expect(h.controller.startAppSetupDrive(goal: "add extension", targetBundleID: "com.google.Chrome", threadID: nil))
        #expect(h.screens.requestedTargets.first == "com.google.Chrome")
        #expect(h.analytics.last("started")?.properties["billing"] == "setup")
        h.controller.takeBack(.key)
        #expect(h.controller.targetBundleID == nil)
    }

    // MARK: Capture selection

    @Test func captureSelectionOrder() {
        let a = DriveScreenCapture(displayID: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), pixelSize: CGSize(width: 100, height: 100))
        let b = DriveScreenCapture(displayID: 2, frame: CGRect(x: 100, y: 0, width: 100, height: 100), pixelSize: CGSize(width: 100, height: 100), isPrimary: true)
        let c = DriveScreenCapture(displayID: 3, frame: CGRect(x: 200, y: 0, width: 100, height: 100), pixelSize: CGSize(width: 100, height: 100))
        let all = [a, b, c]
        let far = CGPoint(x: -500, y: -500)
        #expect(selectDriveCapture(from: all, workScreenFrame: c.frame, previous: a, mouseLocation: CGPoint(x: 150, y: 50)) == c)
        #expect(selectDriveCapture(from: all, workScreenFrame: nil, previous: a, mouseLocation: CGPoint(x: 150, y: 50)) == a)
        #expect(selectDriveCapture(from: all, workScreenFrame: nil, previous: nil, mouseLocation: CGPoint(x: 250, y: 50)) == c)
        #expect(selectDriveCapture(from: all, workScreenFrame: nil, previous: nil, mouseLocation: far) == b)
        #expect(selectDriveCapture(from: [a, c], workScreenFrame: nil, previous: nil, mouseLocation: far) == a)
        #expect(selectDriveCapture(from: [], workScreenFrame: nil, previous: nil, mouseLocation: far) == nil)
    }

    @Test func overlayMovesWhenTheWorkMovesScreens() async {
        let other = DriveScreenCapture(displayID: 2, frame: CGRect(x: 2000, y: 0, width: 800, height: 600), pixelSize: CGSize(width: 800, height: 600))
        let h = Harness(captures: [Harness.capture, other])
        await h.startDriving()
        h.screens.work = DriveScreen(frame: other.frame, safeAreaTopInset: 5)
        let fresh = await run(h, [["type": "screenshot"]])
        #expect(fresh == other)
        #expect(h.overlay.calls.contains(.show(DriveScreen(frame: other.frame, safeAreaTopInset: 5), "Getting started")))
    }

    // MARK: Batches

    @Test func readOnlyBatchHasNoGatesAndNoStep() async {
        let h = Harness()
        await h.startDriving()
        let before = h.clock.now
        let captures = h.screens.captureCount
        let fresh = await run(h, [["type": "SCREENSHOT"], ["type": "cursor_position"]])
        #expect(fresh == Harness.capture)
        #expect(h.controller.phase == .driving(goal: "make a list", step: 0))
        #expect(!h.controller.hasHelpiiActedThisDrive)
        #expect(h.screens.captureCount == captures + 1)
        #expect(!h.overlay.calls.contains(.acting(true)))
        #expect(abs(h.clock.now.timeIntervalSince(before) - 0.24) < 0.001)  // 120 ms after each action
    }

    @Test func batchReturnsNilWhenNotDriving() async {
        let h = Harness()
        #expect(await h.controller.runCalls([["type": "wait"]], audioBaseline: 0) == nil)
    }

    @Test func actingBatchWaitsForNarrationUpTo1600Milliseconds() async {
        let h = Harness()
        await h.startDriving()
        let before = h.clock.now
        _ = await run(h, [["type": "mouse_down"]])
        // 1.6 narration + 0.12 pause + 0.6 settle
        #expect(abs(h.clock.now.timeIntervalSince(before) - 2.32) < 0.06)
        #expect(h.controller.phase == .driving(goal: "make a list", step: 1))
        #expect(h.controller.hasHelpiiActedThisDrive)
    }

    @Test func narrationWaitEndsAsSoonAsAudioBegins() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 3
        let before = h.clock.now
        _ = await run(h, [["type": "mouse_down"]], baseline: 2)
        #expect(abs(h.clock.now.timeIntervalSince(before) - 0.72) < 0.001)
    }

    @Test func actuatingWindowIsThirtySecondsThenPointThree() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        var keyDuringBatch = true
        h.clock.schedule(after: 0.05) {
            h.controller.handleUserInput(.keyDown, at: .zero)
            keyDuringBatch = h.controller.isDriving
        }
        _ = await run(h, [["type": "wait"]])
        #expect(keyDuringBatch)
        #expect(h.controller.isDriving)
        await h.clock.advance(by: 0.29)
        h.controller.handleUserInput(.keyDown, at: .zero)
        #expect(h.controller.isDriving)
        await h.clock.advance(by: 0.02)
        h.controller.handleUserInput(.keyDown, at: .zero)
        #expect(!h.controller.isDriving)
        #expect(h.analytics.last("ended")?.properties["taken_back_by"] == "key")
    }

    @Test func overlayActingBracketsTheBatch() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "mouse_down"]])
        let acting = h.overlay.calls.filter { if case .acting = $0 { return true } else { return false } }
        #expect(acting == [.acting(true), .acting(false)])
    }

    @Test func handsOffWaitsForOneQuietSecond() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        await h.clock.advance(by: 1.1)  // past the 1 s grace
        move(h, to: CGPoint(x: 1, y: 1))
        let before = h.clock.now
        _ = await run(h, [["type": "mouse_down"]])
        #expect(h.controller.isDriving)
        let elapsed = h.clock.now.timeIntervalSince(before)
        #expect(elapsed >= 1.0 + 0.72)
        #expect(elapsed < 1.0 + 0.72 + 0.11)
    }

    @Test func handsOffGivesUpAfterEightSecondsWithAMouseTakeBack() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        await h.clock.advance(by: 1.1)
        var keepMoving: (@MainActor () -> Void)!
        var position = 0.0
        keepMoving = {
            guard h.controller.isDriving else { return }
            position += 1
            move(h, to: CGPoint(x: position, y: 0))
            h.clock.schedule(after: 0.5, keepMoving)
        }
        keepMoving()
        _ = await run(h, [["type": "click", "x": 1, "y": 1]])
        #expect(!h.controller.isDriving)
        #expect(h.analytics.last("ended")?.properties["taken_back_by"] == "mouse_move")
        #expect(h.host.spoken == ["Okay, it's all yours."])
        #expect(h.poster.events.isEmpty)
    }

    @Test func takeBackDuringABatchStopsTheRest() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        h.clock.schedule(after: 0.05) { h.controller.takeBack(.escape) }
        let fresh = await run(h, [["type": "wait"], ["type": "mouse_down"]])
        #expect(fresh == nil)
        #expect(!h.actuator.isMouseHeld)
        #expect(h.controller.actionLog.isEmpty)
        #expect(h.controller.isIdle)
    }

    // MARK: Dispatcher

    @Test func clickMapsPixelsMovesAndLogs() async {
        let h = Harness()  // 2000x1000 points from a 1000x500 image, primary height 1000
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "double_click", "x": 100, "y": 50, "button": "right", "keys": ["command"]]])
        let downs = h.poster.events.compactMap { event -> (CGPoint, Int64?, SyntheticModifierFlags?)? in
            if case .mouse(let type, let at, _, let state, let flags) = event, type == .rightDown { return (at, state, flags) }
            return nil
        }
        #expect(downs.count == 2)
        #expect(downs[0].0 == CGPoint(x: 200, y: 100))
        #expect(downs[1].1 == 2)
        #expect(downs[0].2?.contains(.command) == true)
        #expect(h.controller.actionLog == ["double click at 100,50"])
    }

    @Test func clickWithoutCoordinatesUsesThePointer() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "click"]])
        #expect(h.poster.events.count == 2)
        guard case .mouse(_, let at, _, _, _) = h.poster.events[0] else { Issue.record("no mouse"); return }
        #expect(at == CGPoint(x: 10, y: 10))
    }

    @Test func moveNeedsCoordinates() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "move"]])
        #expect(h.poster.events.isEmpty)
        _ = await run(h, [["type": "move", "x": 10, "y": 10]])
        #expect(h.poster.pointerLocation == CGPoint(x: 20, y: 20))  // image 10,10 at 2 pt per pixel; CG y runs down from the top
    }

    @Test func dragNeedsTwoPoints() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "drag", "path": [["x": 1, "y": 1]]]])
        #expect(h.poster.events.isEmpty)
        #expect(h.controller.actionLog.isEmpty)
        _ = await run(h, [["type": "drag", "path": [["x": 1, "y": 1], ["x": 50, "y": 1]]]])
        #expect(h.controller.actionLog == ["drag"])
    }

    @Test func scrollTicksFollowTheFormula() {
        #expect(ComputerBatch.scrollTicks(scrollY: 0) == 0)
        #expect(ComputerBatch.scrollTicks(scrollY: 10) == 1)
        #expect(ComputerBatch.scrollTicks(scrollY: -10) == -1)
        #expect(ComputerBatch.scrollTicks(scrollY: 149) == 2)
        #expect(ComputerBatch.scrollTicks(scrollY: -200) == -4)
    }

    @Test func scrollUsesShorterMoveAndLogs() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "scroll", "x": 10, "y": 10, "scroll_y": 100]])
        let moves = h.poster.events.filter { if case .mouse = $0 { return true } else { return false } }
        #expect(moves.count == ScreenActuator.moveSteps(duration: 0.3))
        let scrolls = h.poster.events.filter { if case .scrollLine = $0 { return true } else { return false } }
        #expect(scrolls.count == 2)
        #expect(h.controller.actionLog == ["scroll"])
    }

    @Test func typeLogsFirstFortyCharactersAndSkipsEmpty() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "type", "text": ""]])
        #expect(h.controller.actionLog.isEmpty)
        _ = await run(h, [["type": "type", "text": .string(String(repeating: "a", count: 50))]])
        #expect(h.controller.actionLog == ["typed \"\(String(repeating: "a", count: 40))\""])
    }

    @Test func keypressReportsUnknownKeysThroughTheCallIndex() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "keypress", "keys": ["control", "a"], "claude_call_index": 0], ["type": "keypress", "keys": ["nosuch"], "claude_call_index": 1]])
        #expect(h.controller.actionLog == ["pressed ctrl+a"])
        #expect(h.controller.lastCallResults == [ComputerCallResult(callIndex: 1, text: "Unknown key: nosuch. Nothing was pressed.", isError: true)])
        #expect(h.controller.lastCallResults[0].json["error"] == true)
        #expect(h.controller.lastCallResults[0].json["call_index"]?.intValue == 1)
    }

    @Test func holdKeyLogsAndReportsUnknown() async {
        let h = Harness()
        await h.startDriving()
        h.host.audioPlaybackBeganCount = 1
        _ = await run(h, [["type": "hold_key", "keys": ["shift"], "seconds": 0.2, "call_index": 0], ["type": "hold_key", "keys": ["nosuch"], "call_index": 1]])
        #expect(h.controller.actionLog == ["held shift"])
        #expect(h.controller.lastCallResults.first?.text == "Unknown key: nosuch. Nothing was held.")
    }

    @Test func cursorPositionIsInImagePixels() async {
        let h = Harness()
        await h.startDriving()
        h.poster.pointerLocation = CGPoint(x: 200, y: 100)
        _ = await run(h, [["type": "cursor_position", "claude_call_index": 0]])
        #expect(h.controller.lastCallResults.first?.text == "X=100, Y=50")
        h.poster.pointerLocation = CGPoint(x: 5000, y: 100)
        _ = await run(h, [["type": "cursor_position", "claude_call_index": 0]])
        #expect(h.controller.lastCallResults.first?.text == "X=2500, Y=50 (off this screen)")
    }

    @Test func zoomMapsTheRegionAndEncodes() async {
        let h = Harness()
        await h.startDriving()
        _ = await run(h, [["type": "zoom", "region": [10, 20, 30, 40], "claude_call_index": 0]])
        #expect(h.screens.zoomRequests == [CGRect(x: 20, y: 40, width: 40, height: 40)])  // Display-local from the top-left.
        #expect(h.controller.lastCallResults.first?.imageURL == "data:image/jpeg;base64,AQID")
    }

    @Test func zoomErrors() async {
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        let h = Harness()
        await h.startDriving()
        _ = await run(h, [["type": "zoom", "region": [1, 2], "claude_call_index": 0]])
        #expect(h.controller.lastCallResults.first?.text == "Zoom needs [x1, y1, x2, y2].")
        h.screens.zoomResult = .failure(Boom())
        _ = await run(h, [["type": "zoom", "region": [1, 2, 3, 4], "claude_call_index": 0]])
        #expect(h.controller.lastCallResults.first?.text == "Zoom failed: boom")
    }

    @Test func oneResultPerCallIndex() async {
        let h = Harness()
        await h.startDriving()
        _ = await run(h, [["type": "cursor_position", "claude_call_index": 0], ["type": "zoom", "claude_call_index": 0]])
        #expect(h.controller.lastCallResults.count == 1)
    }

    @Test func computerCallFromToolInputTagsIndexes() {
        let call = ComputerCall(callID: "c", toolInput: ["actions": [["type": "click"], ["type": "wait", "claude_call_index": 7]]])
        #expect(call.actions[0]["claude_call_index"]?.intValue == 0)
        #expect(call.actions[1]["claude_call_index"]?.intValue == 7)
        let single = ComputerCall(callID: "c", toolInput: ["type": "wait"])
        #expect(single.actions.count == 1)
    }

    @Test func coordinateMappingMatchesTheContractFormula() {
        let capture = DriveScreenCapture(displayID: 2, frame: CGRect(x: 100, y: 200, width: 800, height: 600), pixelSize: CGSize(width: 1600, height: 1200))
        let mapper = ScreenshotCoordinateMapper(capture: capture, primaryScreenHeight: 1000)
        #expect(mapper.appKitPoint(imageX: 200, imageY: 400) == CGPoint(x: 200, y: 600))
        #expect(mapper.coreGraphicsPoint(imageX: 200, imageY: 400) == CGPoint(x: 200, y: 400))
        #expect(mapper.imagePoint(coreGraphics: CGPoint(x: 200, y: 400)) == CGPoint(x: 200, y: 400))
        let fallback = ScreenshotCoordinateMapper(capture: capture, primaryScreenHeight: nil)
        #expect(fallback.primaryScreenHeight == 600)
    }

    // MARK: Take-back

    @Test func routeTable() {
        let now = Date(timeIntervalSinceReferenceDate: 100)
        let before = now.addingTimeInterval(-1)
        let after = now.addingTimeInterval(1)
        func route(_ kind: UserInputKind, driving: Bool = true, actuating: Date? = nil, ignored: Date? = nil) -> InputRouteDecision {
            routeUserInput(kind, isDriving: driving, now: now, actuatingUntil: actuating, movesIgnoredUntil: ignored)
        }
        #expect(route(.keyDown, driving: false) == .ignore)
        #expect(route(.keyDown, actuating: after) == .ignore)
        #expect(route(.leftMouseDown, actuating: after) == .ignore)
        #expect(route(.leftMouseDown, ignored: after) == .ignore)
        #expect(route(.rightMouseDown, ignored: before) == .takeBack(.click))
        #expect(route(.mouseMoved, ignored: after) == .ignore)
        #expect(route(.leftMouseDragged, ignored: before) == .feedTracker)
        #expect(route(.keyDown, ignored: after) == .takeBack(.key))
        #expect(route(.scrollWheel(isPassive: true)) == .ignore)
        #expect(route(.scrollWheel(isPassive: false)) == .takeBack(.scroll))
        #expect(route(.other) == .takeBack(.other))
    }

    @Test func trackerNudgesAt24AndTakesBackOnlyAfterActing() {
        var tracker = MovementTracker()
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        #expect(tracker.observeMove(to: .zero, at: t0, hasHelpiiActed: false) == .init())
        #expect(tracker.observeMove(to: CGPoint(x: 23, y: 0), at: t0.addingTimeInterval(0.1), hasHelpiiActed: false) == .init())
        #expect(tracker.observeMove(to: CGPoint(x: 24, y: 0), at: t0.addingTimeInterval(0.2), hasHelpiiActed: false) == .init(startNudge: true))
        #expect(tracker.observeMove(to: CGPoint(x: 50, y: 0), at: t0.addingTimeInterval(0.3), hasHelpiiActed: false) == .init())
        var time = 0.3
        var x = 50.0
        while time < 3.2 {
            time += 0.4
            x += 50
            let outcome = tracker.observeMove(to: CGPoint(x: x, y: 0), at: t0.addingTimeInterval(time), hasHelpiiActed: false)
            #expect(!outcome.takeBack)
        }
        #expect(tracker.observeMove(to: CGPoint(x: x + 1, y: 0), at: t0.addingTimeInterval(time + 0.1), hasHelpiiActed: true).takeBack)
    }

    @Test func trackerNeedsBothDistanceAndAge() {
        var tracker = MovementTracker()
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        _ = tracker.observeMove(to: .zero, at: t0, hasHelpiiActed: true)
        #expect(!tracker.observeMove(to: CGPoint(x: 500, y: 0), at: t0.addingTimeInterval(0.4), hasHelpiiActed: true).takeBack)
        var slow = MovementTracker()
        var time = 0.0
        while time < 4 {
            #expect(!slow.observeMove(to: CGPoint(x: time * 10, y: 0), at: t0.addingTimeInterval(time), hasHelpiiActed: true).takeBack)
            time += 0.4
        }
    }

    @Test func trackerRunRestartsAfterAHalfSecondGap() {
        var tracker = MovementTracker()
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        _ = tracker.observeMove(to: .zero, at: t0, hasHelpiiActed: false)
        _ = tracker.observeMove(to: CGPoint(x: 10, y: 0), at: t0.addingTimeInterval(0.5), hasHelpiiActed: false)
        #expect(tracker.userMoveRunDistance == 10)
        _ = tracker.observeMove(to: CGPoint(x: 20, y: 0), at: t0.addingTimeInterval(1.01), hasHelpiiActed: false)
        #expect(tracker.userMoveRunDistance == 0)
        #expect(tracker.userMoveRunStartedAt == t0.addingTimeInterval(1.01))
    }

    @Test func movementBeforeActingNeverTakesBack() async {
        let h = Harness()
        await h.startDriving()
        await h.clock.advance(by: 1.1)
        var x = 0.0
        for _ in 0..<20 {
            x += 100
            move(h, to: CGPoint(x: x, y: 0))
            await h.clock.advance(by: 0.3)
        }
        #expect(h.controller.isDriving)
    }

    @Test func hintShowsOncePerDisplayAndClearsAfter1200Milliseconds() async {
        let h = Harness()
        await h.startDriving()
        await h.clock.advance(by: 1.1)
        move(h, to: .zero)
        move(h, to: CGPoint(x: 30, y: 0))
        #expect(h.controller.isShowingUserMouseHint)
        #expect(h.controller.userMousePauseCount == 1)
        #expect(h.overlay.calls.last == .waiting(true))
        await h.clock.advance(by: 1.0)
        move(h, to: CGPoint(x: 31, y: 0))  // restarts the timer, and a new run since the gap passed 0.5
        await h.clock.advance(by: 1.1)
        #expect(h.controller.isShowingUserMouseHint)
        await h.clock.advance(by: 0.2)
        #expect(!h.controller.isShowingUserMouseHint)
        #expect(h.overlay.calls.last == .waiting(false))
    }

    @Test func movesIgnoredForOneSecondAfterStart() async {
        let h = Harness()
        await h.startDriving()  // advances 0.31
        h.monitor.handler?(.leftMouseDown, .zero)
        #expect(h.controller.isDriving)
        await h.clock.advance(by: 0.7)
        h.monitor.handler?(.leftMouseDown, .zero)
        #expect(!h.controller.isDriving)
        #expect(h.analytics.last("ended")?.properties["taken_back_by"] == "click")
    }

    @Test func aFinishLineCutsReplyAudioFirst() async {
        let h = Harness()
        await h.startDriving()
        h.host.order = []
        h.controller.stopForSafetyChecks([ComputerSafetyCheck(message: "risky")])
        #expect(Array(h.host.order.suffix(2)) == ["stopVoice", "speak"])
    }

    @Test func aZoomRegionIsLocalToItsDisplayWherever() {
        let capture = DriveScreenCapture(displayID: 2, frame: CGRect(x: 1440, y: -200, width: 1000, height: 500), pixelSize: CGSize(width: 2000, height: 1000))
        let mapper = ScreenshotCoordinateMapper(capture: capture, primaryScreenHeight: 900)
        #expect(mapper.displayRect(region: [300, 200, 100, 100]) == CGRect(x: 50, y: 50, width: 100, height: 50))
        #expect(mapper.displayRect(region: [1, 2]) == nil)
    }

    @Test func takeBackOrderAndLine() async {
        let h = Harness()
        await h.startDriving()
        h.chimes.clear()
        h.host.order = []
        h.controller.takeBack(.scroll)
        #expect(h.host.order == ["stopVoice", "cancelDrawing", "stopSpeech", "restore", "speak"])
        #expect(h.chimes.plays.map(\.chime) == [.agentClose])
        #expect(h.chimes.plays[0].volume == 0.5)
        #expect(h.host.spoken == ["Okay, it's all yours."])
        #expect(h.controller.driveEnding == .userTookOver)
    }

    @Test func voiceHandsBackWithNoLineAndNoChime() async {
        let h = Harness()
        await h.startDriving()
        h.chimes.clear()
        h.controller.userStartedSpeaking()
        #expect(h.controller.isIdle)
        #expect(h.host.spoken.isEmpty)
        #expect(h.chimes.plays.isEmpty)
        #expect(h.host.stopVoiceCount == 1)
        #expect(h.analytics.last("ended")?.properties["taken_back_by"] == "voice")
    }

    @Test func escapeTakesBackWhileDriving() async {
        let h = Harness()
        await h.startDriving()
        #expect(h.controller.handleEscape())
        #expect(h.analytics.last("ended")?.properties["taken_back_by"] == "escape")
        #expect(h.controller.handleEscape() == false)
    }

    // MARK: Settling

    @Test func settleDiffCountsBytesAtLeastThirteenApart() {
        #expect(ScreenSettleWaiter.changedFraction([0, 0, 0, 0], [12, 13, 0, 200]) == 0.5)
        #expect(ScreenSettleWaiter.changedFraction([1], [1, 2]) == 1)
        #expect(ScreenSettleWaiter.changedFraction([], []) == 1)
    }

    private final class Sampling: ScreenSettleSampling, ScreenSettleSampler {
        var samples: [[UInt8]]
        var last: [UInt8]?
        init(_ samples: [[UInt8]]) { self.samples = samples }
        func openSampler(around point: CGPoint) async throws -> (any ScreenSettleSampler)? { self }
        func nextSample() async -> [UInt8]? {
            if !samples.isEmpty { last = samples.removeFirst() }
            return last
        }
    }

    private func settleTime(samples: [[UInt8]]) async -> TimeInterval {
        let clock = VirtualClock()
        let waiter = ScreenSettleWaiter(sampling: Sampling(samples), clock: clock)
        let start = clock.now
        var done = false
        Task { @MainActor in
            await waiter.waitForScreenToSettle(around: .zero, minimumDelay: 0.6)
            done = true
        }
        await clock.run(until: { done })
        return clock.now.timeIntervalSince(start)
    }

    @Test func settleWithNoChangeGivesUpAtOnePointFive() async {
        let elapsed = await settleTime(samples: [[0, 0]])
        #expect(elapsed >= 1.5)
        #expect(elapsed < 1.7)
    }

    @Test func settleEndsAfterTwoQuietSamplesOnceChanged() async {
        let elapsed = await settleTime(samples: [[0, 0], [200, 200]])
        // first pause 0.25, changed, then 0.15 to each of two quiet samples
        #expect(abs(elapsed - 0.55) < 0.001)
    }

    @Test func settleCapsAtFourSeconds() async {
        var flipping: [[UInt8]] = []
        for index in 0..<60 { flipping.append(index % 2 == 0 ? [0] : [255]) }
        let elapsed = await settleTime(samples: flipping)
        #expect(elapsed >= 4.0)
        #expect(elapsed < 4.2)
    }

    @Test func settleWithoutSamplerWaitsTheMinimum() async {
        let clock = VirtualClock()
        let waiter = ScreenSettleWaiter(sampling: nil, clock: clock)
        let start = clock.now
        var done = false
        Task { @MainActor in
            await waiter.waitForScreenToSettle(around: .zero, minimumDelay: 0.6)
            done = true
        }
        await clock.run(until: { done })
        #expect(abs(clock.now.timeIntervalSince(start) - 0.6) < 0.001)
    }
}
