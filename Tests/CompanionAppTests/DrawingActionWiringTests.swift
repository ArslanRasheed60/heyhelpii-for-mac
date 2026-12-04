import HelpiiModel
import CoreGraphics
import DrawingMarks
import DrawingPacing
import DrawingRender
import Foundation
import Testing

@testable import CompanionApp

/// Timed actions, hand-offs and button placement through the real surfaces over fakes.
@MainActor @Suite(.serialized) struct DrawingActionWiringTests {
    private func action(_ role: String, _ text: String?, line: Int = 0, i: Int = 0) -> ProgramAction {
        ProgramAction(role: role, x: 0, y: 0, r: 0, box: nil, label: nil, text: text, line: line, i: i)
    }

    private func program(_ code: String) -> String { "```js\n\(code)\n```" }

    // MARK: Hand-off keys

    @Test func aHandOffNamesItsHelpiiInSpawnsKeys() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        rig.environment.features.work = work
        _ = await rig.composition.runActions([action("handoff", #"{"task":"  fix it ","label":" Fix ","helpii":" ada "}"#)], round: 0)
        let input = try #require(work.executedCalls.first?.input)
        #expect(input["task"]?.stringValue == "fix it")
        #expect(input["label"]?.stringValue == "Fix")
        #expect(input["helpii_slug"]?.stringValue == "ada")
        #expect(input["include_screenshot"] == .bool(true))
        #expect(input["helpii"] == nil)
    }

    @Test func aHandOffFoundsANewHelpiiOnlyWithAName() throws {
        let founded = try #require(DrawingHandOffInput.spawnInput(from: .object([
            "task": .string("t"), "newHelpii": .object(["name": .string(" Ada "), "role": .string("r"), "description": .string("d")]),
        ])))
        #expect(founded["new_helpii"]?["name"]?.stringValue == "Ada")
        #expect(founded["new_helpii"]?["role"]?.stringValue == "r")
        #expect(founded["new_helpii"]?["description"]?.stringValue == "d")
        let nameless = try #require(DrawingHandOffInput.spawnInput(from: .object(["task": .string("t"), "newHelpii": .object(["name": .string("  ")])])))
        #expect(nameless["new_helpii"] == nil)
        #expect(DrawingHandOffInput.spawnInput(from: .object(["task": .string("   ")])) == nil)
    }

    @Test func aHandOffThatNeverReachedADispatcherLeavesItsLine() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.environment.features.work = nil
        _ = await c.runActions([action("handoff", #"{"task":"x"}"#, line: 2)], round: 0)
        #expect(c.drawingActionLines == [DrawingActionLine.handOffNotStarted])
        #expect(c.canvasSurfaces.lastLog == "handOff in beat 3 not started: no dispatcher")

        let work = FakeWork()
        c.environment.features.work = work
        c.drawingActionLines = []
        _ = await c.runActions([action("handoff", "not json")], round: 0)
        #expect(c.drawingActionLines == [DrawingActionLine.handOffNotStarted])
        #expect(c.canvasSurfaces.lastLog == "handOff in beat 1 not started: unreadable payload")
    }

    @Test func aHandOffTheToolRefusedSaysOnlyItsOwnLine() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        work.spawnResult = ToolRunResult(content: ToolResults.status("error", message: "no"), isError: true)
        rig.environment.features.work = work
        _ = await rig.composition.runActions([action("handoff", #"{"task":"x"}"#)], round: 0)
        #expect(rig.composition.drawingActionLines.isEmpty)
    }

    // MARK: Chat record

    @Test func copiedAndTypedTextLeaveAChatRecord() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Done.'); copyText('the words');"))])
        defer { rig.cleanUp() }
        var records: [(String, String?, Bool)] = []
        rig.composition.shellHooks.drawingTextDelivered = { records.append(($0, $1, $2)) }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(records.count == 1)
        #expect(records.first?.0 == "the words")
        #expect(records.first?.1 == nil)
        #expect(records.first?.2 == true)

        records = []
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        let running = Task { await rig.composition.runActions([action("type", "hello")], round: 0) }
        #expect(await waitUntil { rig.environment.approvals.pending.count == 1 })
        if let first = rig.environment.approvals.pending.first { rig.environment.approvals.resolve(first.id, .allowOnce) }
        _ = await running.value
        #expect(records.count == 1)
        #expect(records.first?.0 == "hello")
        #expect(records.first?.1 == "Notes")
        #expect(records.first?.2 == false)
    }

    // MARK: Buttons

    @Test func aButtonWaitsForItsBeatToBeHeardAndClearsTheWords() async throws {
        let recorder = SurfaceRecorder()
        let code = "say('Pick.'); text(100,100,'A long line of words here'); button(100,90,'Go', {copy:'x'});"
        let rig = CompanionRig(replies: [FakeTransport.text(program(code))]) { $0.canvasSurfaceFactory = recorder.factory }
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { recorder.buttons.count == 1 })
        let button = try #require(recorder.buttons.first)
        let index = try #require(button.markIndex)
        let c = rig.composition!
        let words = try #require(c.engine?.drawnBox(at: 0))
        #expect(c.engine?.mark(at: index)?.box != nil)
        #expect(!button.box.insetBy(dx: -1, dy: -1).intersects(words), "\(button.box) on \(words)")
    }

    @Test func aHiddenCanvasRefusesTheButtonWithItsLog() async throws {
        let recorder = SurfaceRecorder()
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Pick.'); button(100,100,'Go', {copy:'x'});"))]) { $0.canvasSurfaceFactory = recorder.factory }
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { recorder.buttons.count == 1 })
        let c = rig.composition!
        let index = try #require(recorder.buttons.first?.markIndex)
        c.panel.orderOut()
        c.canvasSurfaces.buttonHeard(mark: index, beat: 0, payload: #"{"title":"Again","copy":"y"}"#)
        c.canvasSurfaces.buttonHeard(mark: index, beat: 4, payload: "not json")
        #expect(c.canvasSurfaces.lastLog?.hasPrefix("button in beat 5 skipped: unreadable") == true)
    }

    @Test func aLinkWaitsForItsBeatInsteadOfReadingAnEstimate() {
        let recorder = SurfaceRecorder()
        let rig = CompanionRig(replies: []) { $0.canvasSurfaceFactory = recorder.factory }
        defer { rig.cleanUp() }
        rig.composition.canvasSurfaces.linkHeard(mark: 0, url: URL(string: "https://a.example")!)
        #expect(recorder.buttons.isEmpty)
    }

    @Test func placementSizesFromTheRealPanel() {
        let box = ButtonPlacement.centred(size: CGSize(width: 200, height: 40), on: Box(100, 100, 100, 28), pointsPerUnit: 2)
        #expect(box == Box(100, 104, 100, 20))
    }

    @Test func aPanelFrameReadsBackOnTheCanvas() {
        let box = ButtonPlacement.canvasBox(CGRect(x: 120, y: 700, width: 100, height: 40), display: CGRect(x: 100, y: 0, width: 1000, height: 800), pointsPerUnit: 2)
        #expect(box == Box(10, 30, 50, 20))
    }

    @Test func anAskGoesBesideTheRightmostAskOnItsRow() {
        let box = Box(110, 100, 50, 20)
        let left = Box(0, 102, 40, 16), right = Box(60, 98, 50, 24)
        // Ends at or left of the box (+1), within 0.75 of its height from its centre.
        let moved = ButtonPlacement.besideRow(box, asks: [left, right], displayWidth: 2000, pointsPerUnit: 1)
        #expect(moved == Box(117, 100, 50, 20))
        let otherRow = Box(0, 200, 40, 20), past = Box(115, 100, 40, 20)
        #expect(ButtonPlacement.besideRow(box, asks: [otherRow, past], displayWidth: 2000, pointsPerUnit: 1) == box)
        // Past the display's edge, less 4 units: it stays.
        #expect(ButtonPlacement.besideRow(box, asks: [right], displayWidth: 170, pointsPerUnit: 1) == box)
    }
}
