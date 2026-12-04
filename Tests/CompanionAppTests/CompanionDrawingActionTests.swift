import HelpiiModel
import CoreGraphics
import DictationKit
import DrawingHost
import DrawingPacing
import DrawingRender
import Foundation
import AppCore
import Testing

@testable import CompanionApp

/// Timed actions through the real runner over fake devices.
@MainActor @Suite(.serialized) struct CompanionDrawingActionTests {
    private func action(_ role: String, _ text: String?, x: Double = 0, y: Double = 0, box: [Double]? = nil, label: String? = nil, i: Int = 0) -> ProgramAction {
        ProgramAction(role: role, x: x, y: y, r: 0, box: box, label: label, text: text, line: 0, i: i)
    }

    private func program(_ code: String) -> String { "```js\n\(code)\n```" }

    private func answerApprovals(_ rig: CompanionRig, _ decision: ApprovalDecision) async {
        #expect(await waitUntil { rig.environment.approvals.pending.count == 1 })
        guard let first = rig.environment.approvals.pending.first else { return }  // The wait above already recorded the failure; don't crash the run.
        rig.environment.approvals.resolve(first.id, decision)
    }

    @Test func typeTextAsksThenTypesAtTheMarksPointOnTheDrawingsCapture() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Typing.'); typeText(300,200,'hello');"))])
        defer { rig.cleanUp() }
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        rig.holdAndRelease()
        await answerApprovals(rig, .allowOnce)
        await rig.finishTurn()
        #expect(rig.dictation.delivered == ["hello"])
        #expect(rig.dictation.lastTypedPoint == CGPoint(x: 300, y: 200))
        #expect(rig.dictation.lastTypedCapture?.frame == rig.capture.frame)
        #expect(rig.lines.said == ["Typing."])
    }

    @Test func aDeclinedTypeTextTouchesNothing() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Typing.'); typeText(300,200,'hello');"))])
        defer { rig.cleanUp() }
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        rig.holdAndRelease()
        await answerApprovals(rig, .decline)
        await rig.finishTurn()
        #expect(rig.dictation.delivered.isEmpty)
        #expect(rig.composition.pendingNotes.contains { $0.text.contains("not typed") })
    }

    @Test(arguments: [
        (DictationTypedDeliveryOutcome.copiedToClipboard, DrawingActionLine.leftOnClipboard),
        (.refusedSecureField, DrawingActionLine.unsafeField),
        (.refusedAddressBar, DrawingActionLine.unsafeField),
        (.failed(reason: "x"), DrawingActionLine.unsafeField),
    ])
    func typeOutcomesLeaveTheirLine(outcome: DictationTypedDeliveryOutcome, line: String) async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Typing.'); typeText(300,200,'hello');"))])
        defer { rig.cleanUp() }
        rig.dictation.typedOutcome = outcome
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        rig.holdAndRelease()
        await answerApprovals(rig, .allowOnce)
        await rig.finishTurn()
        #expect(await waitUntil { rig.lines.said.contains(line) })
        #expect(rig.composition.pendingNotes.contains { $0.text.contains("Once your answer had been spoken, this failed: \(line)") })
    }

    @Test func copyTextGoesToTheClipboardWithoutAsking() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Copied.'); copyText('the words');"))])
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.clipboard == ["the words"])
        #expect(rig.lines.said == ["Copied."])
    }

    @Test func aFailedCopySaysItsLine() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Copied.'); copyText('the words');"))]) { $0.copyText = { _ in false } }
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { rig.lines.said.contains(DrawingActionLine.copyFailed) })
    }

    @Test func openPageAsksThenOpens() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Opening.'); openPage('HTTPS://example.com/a');"))])
        defer { rig.cleanUp() }
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        rig.holdAndRelease()
        #expect(await waitUntil { rig.environment.approvals.pending.count == 1 })
        #expect(rig.opened.isEmpty)
        rig.environment.approvals.resolve(rig.environment.approvals.pending[0].id, .allowOnce)
        await rig.finishTurn()
        #expect(rig.opened.map(\.absoluteString) == ["HTTPS://example.com/a"])
    }

    @Test func openPageRefusesOtherSchemesAndHostlessAddresses() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        for bad in ["file:///etc/hosts", "javascript:alert(1)", "https://", "ftp://a.b"] {
            c.drawingActionLines = []
            _ = await c.runActions([action("open", bad)], round: 0)
            #expect(c.drawingActionLines == [DrawingActionLine.openRefused], "\(bad)")
        }
        #expect(rig.opened.isEmpty)
        #expect(rig.environment.approvals.pending.isEmpty)
    }

    @Test func toolStatusReachesTheNarratorsFlags() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        #expect(!c.driver.state.isSearchingTheWeb)
        c.noteToolForDrawing("web_search")
        #expect(c.driver.state.isSearchingTheWeb)
    }

    @Test func aTargetsBoxIsXYWidthHeight() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Click it.'); target(600,400,100,30,'Save');"))])
        defer { rig.cleanUp() }
        rig.lines.holdAudioUntil = { [weak rig] in guard let rig else { return true }; return rig.composition.driver.state.pointers.contains { $0.role == "target" } }
        rig.holdAndRelease()
        await rig.finishTurn()
        let target = try #require(rig.composition.guidance.target)
        let scale = rig.capture.frame.width / 1280
        #expect(abs(target.screenLocation.x - (rig.capture.frame.minX + 650 * scale)) < 1)
        #expect(abs(target.screenLocation.y - (rig.capture.frame.maxY - 415 * scale)) < 1)
    }

    /// A drawn target holds the annotation visuals on its display; clearing the visuals drops the display only, and the
    /// spatial reset drops both.
    @Test func aDrawnTargetHoldsTheCursorOnItsDisplay() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Click it.'); target(600,400,100,30,'Save');"))])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.lines.holdAudioUntil = { [weak rig] in guard let rig else { return true }; return rig.composition.driver.state.pointers.contains { $0.role == "target" } }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.composition.guidance.target != nil)
        #expect(surfaces.annotationHeld)
        #expect(surfaces.annotationDisplayFrame == rig.capture.frame)
        rig.composition.clearGuidanceVisuals()
        #expect(surfaces.annotationDisplayFrame == nil)
        #expect(surfaces.annotationHeld)
        rig.composition.clearGuidance(reason: "test")
        #expect(!surfaces.annotationHeld)
    }

    /// A spoken answer to a typed question, once it has ink, closes the open notch chat with `drawing_caption` and its
    /// words stop typing into the notch; with the chat closed, nothing is asked of it.
    @Test func aSpokenAnswerWithInkClosesTheNotchChat() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('First the line.'); line([[100,100],[400,400]]);\nsay('Then the second.'); circle(500,500,40);"))])
        defer { rig.cleanUp() }
        rig.defaults.set(true, forKey: SharedPreferenceKey.readAloud)
        let c = rig.composition!
        var chatOpen = true
        var closes = 0
        c.shellHooks.isNotchChatSessionOpen = { chatOpen }
        c.shellHooks.closeNotchChatForDrawingCaption = {
            closes += 1
            chatOpen = false
        }
        c.submitText("draw it", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(await waitUntil { closes == 1 })
        #expect(!c.state.textResponseStreamingText.contains("Then the second."))
    }

    @Test func pressingAnOpenButtonOrALinkTellsTheModel() async throws {
        let recorder = SurfaceRecorder()
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Here.'); button(100,100,'Read the docs', {open:'https://docs.example.com/a'});"))]) { $0.canvasSurfaceFactory = recorder.factory }
        defer { rig.cleanUp() }
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { recorder.buttons.count == 1 })
        let open = try #require(recorder.buttons.first)
        open.services.perform(open.button.action)
        await answerApprovals(rig, .allowOnce)
        #expect(await waitUntil { rig.composition.pendingNotes.contains { $0.text.contains("The user hit the \"Read the docs\" button on the drawing, and https://docs.example.com/a opened in their browser.") } })

        rig.composition.canvasSurfaces.perform(.link(URL(string: "https://shop.example/b")!))
        await answerApprovals(rig, .allowOnce)
        #expect(await waitUntil { rig.composition.pendingNotes.contains { $0.text.contains("The user followed the drawing's link, and https://shop.example/b opened in their browser.") } })

        let before = rig.composition.pendingNotes.count
        rig.composition.canvasSurfaces.perform(.link(URL(string: "https://no.example/c")!))
        await answerApprovals(rig, .decline)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(rig.composition.pendingNotes.count == before)
    }

    @Test func aTextLinkBecomesAHitAreaAndOpensOnlyOnClick() async throws {
        let recorder = SurfaceRecorder()
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Here.'); text(100,100,\"[shop](https://shop.example/a)\");"))]) { $0.canvasSurfaceFactory = recorder.factory }
        defer { rig.cleanUp() }
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        rig.holdAndRelease()
        await rig.finishTurn()
        // Not at once: it waits for its beat's ready time, 0.15 s after the paint.
        #expect(await waitUntil { !recorder.buttons.isEmpty })
        let link = try #require(recorder.buttons.first)
        #expect(link.button.action == .link(URL(string: "https://shop.example/a")!))
        #expect(link.button.title == "shop.example")
        #expect(link.shown == 1)
        #expect(link.box.width > 0)
        #expect(rig.environment.approvals.pending.isEmpty)
        #expect(rig.opened.isEmpty)
        #expect(rig.composition.engine?.mark(at: try #require(link.markIndex))?.text == "shop")

        link.services.perform(link.button.action)
        await answerApprovals(rig, .allowOnce)
        #expect(await waitUntil { rig.opened.count == 1 })
    }

    @Test func aUserActOnScreenLeavesTheNoteAndKeepsGuidanceArmed() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Click it.'); target(600,400,100,30,'Save');"))])
        defer { rig.cleanUp() }
        rig.lines.holdAudioUntil = { [weak rig] in guard let rig else { return true }; return rig.composition.driver.state.pointers.contains { $0.role == "target" } }
        rig.holdAndRelease()
        await rig.finishTurn()
        let c = rig.composition!
        #expect(c.guidance.target != nil)
        c.canvas.onUserActedOnScreen?(.scroll)
        #expect(c.guidance.target != nil)
        #expect(c.pendingNotes.last?.text == "[App] The user did something on their screen after your last step (they scrolled). If they completed the step, say so briefly and give the next one; if they didn't, help them with it.")
        c.canvas.onUserActedOnScreen?(.click)
        #expect(c.pendingNotes.filter { $0.text.hasPrefix("[App] The user did something") }.count == 1)
        #expect(c.pendingNotes.last?.text.contains("they clicked or dragged") == true)
        let before = c.pendingNotes.count
        c.canvas.onUserActedOnScreen?(.appSwitch)
        #expect(c.pendingNotes.count == before)
    }

    @Test func aTypedAnswerWithNoInkStaysInTheNotch() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('One.'); say('Two.');"))])
        defer { rig.cleanUp() }
        rig.composition.submitText("hi", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(rig.composition.state.textResponseStreamingText == "One. Two.")
    }

    @Test func aTypedAnswerWithInkMovesToTheCanvasCaption() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("circle(400,300,50); say('One.');"))])
        defer { rig.cleanUp() }
        rig.composition.submitText("hi", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(rig.composition.state.textResponseStreamingText.isEmpty)
    }

    @Test func theCanvasPictureIsInCanvasUnits() throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        _ = c.makeEngine()
        let mapping = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), canvasSize: CGSize(width: 2560, height: 1600))
        let image = try #require(c.renderCanvas(cropping: nil, mapping: mapping))
        #expect(image.width == 2560)
        #expect(image.height == 1600)
    }
}
