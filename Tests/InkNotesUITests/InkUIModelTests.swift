import Foundation
import InkNotesKit
@testable import InkNotesUI
import Testing

@Suite struct InkFileKindTests {
    @Test(arguments: [("a.key", "Keynote"), ("a.pptx", "Keynote"), ("a.PDF", "PDF"), ("a.csv", "Sheet"), ("a.numbers", "Sheet"), ("a.md", "Doc"), ("a.pages", "Doc"), ("a.html", "Page"), ("folder", "Folder")])
    func extensionMap(name: String, label: String) {
        #expect(InkFileKind(fileName: name).label == label)
    }

    @Test func colorsFollowContractOrder() {
        #expect(InkFileKind(fileName: "a.pptx").topHex == 0x5AA2FA)
        #expect(InkFileKind(fileName: "a.pptx").bottomHex == 0x2368DA)
        #expect(InkFileKind(fileName: "a.pdf").topHex == 0xFF6B5E)
        #expect(InkFileKind(fileName: "a.xls").bottomHex == 0x23994A)
        #expect(InkFileKind(fileName: "a.html").bottomHex == 0xD9850B)
        #expect(InkFileKind(fileName: "a.zzz").topHex == 0xB6BBC6)
    }

    @Test func stockPaletteKeepsOrderAndCreamValues() {
        #expect(PaperStock.allCases.map(\.rawValue) == ["sky", "butter", "mint", "periwinkle", "peach", "blush", "kraft", "cream"])
        #expect(PaperStock.cream.fillHex == 0xF3E9CC)
        #expect(PaperStock.cream.darkInkHex == 0x2B2620)
    }

    @Test func glyphCasesInOrder() {
        #expect(InkPaperGlyph.allCases.first == .plane)
        #expect(InkPaperGlyph.allCases.last == .chart)
        #expect(InkPaperGlyph.allCases.count == 16)
    }
}

@Suite struct InkFontRuleTests {
    @Test func handScaleAndWeight() {
        #expect(InkFont.handPointSize(20) == 17)
        #expect(InkFont.handPointSize(31) == 27)
        #expect(InkFont.handWeight(21.9) == .regular)
        #expect(InkFont.handWeight(22) == .semibold)
    }

    @Test func eases() {
        #expect(abs(InkEase.back(1) - 1) < 1e-9)
        #expect(InkEase.smootherstep(0) == 0)
        #expect(InkEase.smootherstep(1) == 1)
        #expect(abs(InkEase.smootherstep(0.5) - 0.5) < 1e-9)
    }
}

@Suite struct InkDashboardLogicTests {
    @Test func deltaReading() {
        #expect(InkDeltaReading(delta: "no change", good: nil) == .neutral)
        #expect(InkDeltaReading(delta: "flat", good: "down") == .neutral)
        #expect(InkDeltaReading(delta: "+4", good: nil) == .good)
        #expect(InkDeltaReading(delta: "-4", good: nil) == .bad)
        #expect(InkDeltaReading(delta: "-4", good: "down") == .good)
        #expect(InkDeltaReading(delta: "+4", good: "down") == .bad)
    }

    @Test func tickingNumberMovesThenLands() {
        #expect(InkTickingNumber.shown(value: "200", previous: "100", changedAt: 10, clock: 5) == "100")
        #expect(InkTickingNumber.shown(value: "200", previous: "100", changedAt: 10, clock: 11) == "200")
        // Easing 1-(1-t)^3 at t=0.5 of the window is 0.875 of the way.
        let mid = InkTickingNumber.shown(value: "200", previous: "100", changedAt: 10, clock: 10 + InkDashboardProvisional.tickDuration / 2)
        #expect(mid == "188")
        #expect(InkTickingNumber.shown(value: "soon", previous: "100", changedAt: 10, clock: 10) == "soon")
    }

    @Test func tallyBundlesOfFive() {
        #expect(InkTallyView.bundles(0) == [])
        #expect(InkTallyView.bundles(4) == [4])
        #expect(InkTallyView.bundles(5) == [5])
        #expect(InkTallyView.bundles(12) == [5, 5, 2])
    }

    @Test func streakCopy() {
        #expect(InkStreakView.caption(count: 1, unit: nil) == "1 day in a row")
        #expect(InkStreakView.caption(count: 3, unit: nil) == "3 days in a row")
        #expect(InkStreakView.caption(count: 2, unit: "weeks") == "2 weeks in a row")
        #expect(InkStreakView.trailingDone(InkStreakDay.parse("xx.xx?")) == 2)
    }

    @Test func routineCopyAndStates() {
        #expect(InkRoutineEditor.intervalWords(10080) == "Every week")
        #expect(InkRoutineEditor.ranWords(1) == "ran 1 time")
        #expect(InkRoutineEditor.ranWords(4) == "ran 4 times")
        #expect(InkRoutineEditor.stopIndex(for: 10080) == InkDashboardProvisional.intervalStops.count - 1)
        #expect(InkRunView.state(nil) == nil)
        #expect(InkRunView.state(InkRoutineControl(id: "a", title: "t", intervalMinutes: 60, isPaused: true, isPausedAfterFailures: true)) == "paused after 3 failed runs")
        #expect(InkRunView.state(InkRoutineControl(id: "a", title: "t", intervalMinutes: 60, isPaused: true)) == "paused")
        #expect(InkRunView.state(InkRoutineControl(id: "a", title: "t", intervalMinutes: 60, isRunning: true)) == "running now")
    }

    @Test func quietDetailCopy() {
        let block = InkDocument.Block(kind: .quiet, attributes: ["since": "Mon", "checked": "9am", "sources": "4", "runs": "3"])
        let detail = InkQuietView.detail(block)
        #expect(detail.contains("nothing new since Mon"))
        #expect(detail.contains("checked 9am"))
        #expect(detail.contains("4 sources"))
        #expect(detail.contains("3 quiet runs in a row"))
    }

    @Test func statusColors() {
        #expect(InkStatusState.ok.lampHex == 0x35A85E)
        #expect(InkStatusState.watch.lampHex == 0xF2A532)
        #expect(InkStatusState.bad.lampHex == 0xE5484D)
        #expect(InkStatusState.off.lampHex == 0xA9AEBA)
    }

    @Test func sparkPointsSpanTheBox() {
        let points = InkSparkLine.points(values: [0, 5, 10], goal: nil, in: CGSize(width: 100, height: 20))
        #expect(points == [CGPoint(x: 0, y: 20), CGPoint(x: 50, y: 10), CGPoint(x: 100, y: 0)])
        // Flat series hits the 0.0001 guard rather than dividing by zero.
        #expect(InkSparkLine.points(values: [3, 3], goal: nil, in: CGSize(width: 10, height: 10)).allSatisfy { $0.y.isFinite })
    }
}

@Suite struct InkSheetLogicTests {
    @Test func cameraGateFollowsContractShape() {
        func gate(_ x: Double) -> Double { InkSheetCamera.followGate(penY: x * 100, placeTop: 0, placeBottom: 50, viewport: 100) }
        #expect(gate(0.5) == 0)
        #expect(abs(gate(0.95) - 1) < 1e-9)
        #expect(abs(gate(0.875) - 0.5) < 1e-9)
        #expect(gate(1.1) == 1)
        #expect(gate(1.5) == 0)
        #expect(InkSheetCamera.followGate(penY: 90, placeTop: 0, placeBottom: 0.4, viewport: 100) == 0)
    }

    @Test func followSpeedClamps() {
        #expect(InkSheetCamera.followSpeed(placeHeight: 0) == 0.8)
        #expect(abs(InkSheetCamera.followSpeed(placeHeight: 600) - 1.3) < 1e-9)
        #expect(InkSheetCamera.followSpeed(placeHeight: 10_000) == 1.6)
    }

    @Test func cameraTargetStaysInContent() {
        #expect(InkSheetCamera.target(penY: 10, contentHeight: 1000, viewport: 100) == 0)
        #expect(InkSheetCamera.target(penY: 500, contentHeight: 1000, viewport: 100) == 468)
        #expect(InkSheetCamera.target(penY: 990, contentHeight: 1000, viewport: 100) == 900)
    }

    @Test func edgeCardLayout() {
        #expect(InkEdgeCardLayout.outerWidth(378) == 390)
        #expect(InkEdgeCardLayout.outerHeight(200, titleBar: 34) == 280)
    }

    @Test func sketchPaintValues() {
        #expect(InkSketchPaint.strokeWidth(.small) == 1.8)
        #expect(InkSketchPaint.strokeWidth(.big) == 2.6)
        #expect(InkSketchPaint.textSize(.normal, compact: false) == 16)
        #expect(InkSketchPaint.textSize(.big, compact: true) == 19)
    }

    @Test func sketchWobbleIsSeeded() {
        var a = InkSketchRandom(seed: 7)
        var b = InkSketchRandom(seed: 7)
        var shape = InkSketchModel.parse(line: "box 0 0 50 50")
        #expect(shape != nil)
        shape?.isDashed = false
        let first = InkSketchPaint.outline(shape!, random: &a)
        let second = InkSketchPaint.outline(shape!, random: &b)
        #expect(first.description == second.description)
    }

    @Test func freezeFlagDefaultsOn() throws {
        let defaults = try #require(UserDefaults(suiteName: "ink-ui-tests-\(UUID().uuidString)"))
        #expect(InkSheetView.freezesRowsAtRest(defaults: defaults))
        defaults.set(false, forKey: InkSheetView.freezeDefaultsKey)
        #expect(!InkSheetView.freezesRowsAtRest(defaults: defaults))
    }

    @Test func interactiveKindsAreWrapped() {
        for kind in [InkDocument.Kind.question, .form, .review, .quiz] { #expect(InkGroupView.interactiveKinds.contains(kind)) }
        #expect(!InkGroupView.interactiveKinds.contains(.paragraph))
    }

    @Test func rowsCarryTitleNamesAndGroups() {
        let words = InkLiveNote.Words.plain("x")
        func block(_ id: String, _ kind: InkDocument.Kind, landsAt: Double) -> InkLiveNote.Block {
            InkLiveNote.Block(id: id, stamps: [.init(at: 0, value: InkDocument.Block(kind: kind), edit: nil)], words: words, items: [], landsAt: landsAt)
        }
        var note = InkLiveNote()
        note.title = words
        note.pages = [InkLiveNote.Page(id: "p", name: words, isBoard: false, blocks: [block("a", .figure, landsAt: 0), block("b", .figure, landsAt: 0), block("c", .paragraph, landsAt: 5)], landsAt: 0)]
        let early = InkSheetRow.rows(note: note, clock: 1)
        #expect(early.map(\.id) == ["title", "name-p", "a"])
        let late = InkSheetRow.rows(note: note, clock: 6)
        #expect(late.map(\.id) == ["title", "name-p", "a", "c"])
    }
}
