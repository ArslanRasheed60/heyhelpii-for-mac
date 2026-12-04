import AppKit
import HelpiiSound
import Drawing3DStage
import DrawingMarks
import DrawingPen
import DrawingRender
import ImageIO
import Testing
@testable import DrawingHost

@MainActor final class EngineRig {
    let wake = ManualWake()
    let time = TimeBox()
    lazy var clock = HostClock(time: { [time] in time.value }, scheduler: wake)
    lazy var painter = CanvasPainter(textShaper: CoreTextShaper(), scheduler: ManualScheduler(), now: { 0 }, reduceMotion: { false })
    lazy var engine = ProgramCanvasEngine(environment: .init(clock: clock, painter: painter, textMeasure: EstimatedTextMeasure()))

    func advance(to t: Double) {
        time.value = t
        wake.fire()
    }
}

@MainActor final class EngineRig2 {
    let wake = ManualWake()
    let time = TimeBox()
    lazy var clock = HostClock(time: { [time] in time.value }, scheduler: wake)
    lazy var painter = CanvasPainter(textShaper: CoreTextShaper(), scheduler: ManualScheduler(), now: { 0 }, reduceMotion: { false })
    lazy var stage = Stage3DAdapter(now: { [time] in time.value })
    lazy var engine = ProgramCanvasEngine(environment: .init(clock: clock, painter: painter, stage3D: stage, textMeasure: EstimatedTextMeasure()))
    func advance(to t: Double) {
        time.value = t
        wake.fire()
    }
}

@MainActor @Suite(.serialized) struct RealEngineTests {
    @Test func eachStreamWarmsTheThreeDRendererFirst() {
        let r = EngineRig2()
        var warmed = 0
        r.stage.warmUp = { warmed += 1 }
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        #expect(warmed == 2)
    }

    /// A program that sets `globalThis.__helpiiCardType = true` is a Library card; its board sets words in Barlow.
    @Test func aCardProgramSetsItsWordsInBarlow() throws {
        let r = EngineRig()
        #expect(r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false))
        _ = try #require(r.engine.feed(code: "globalThis.__helpiiCardType = true;\nsay('Chapter one'); write(100, 100, 'Chapter one');\n", done: true))
        r.engine.line(0)
        r.engine.lineLength(0, seconds: 1)
        r.advance(to: 1)
        #expect(r.engine.board?.usesCardType == true)

        let plain = EngineRig()
        #expect(plain.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false))
        _ = try #require(plain.engine.feed(code: "say('Hi'); write(100, 100, 'Hi');\n", done: true))
        plain.engine.line(0)
        plain.engine.lineLength(0, seconds: 1)
        plain.advance(to: 1)
        #expect(plain.engine.board?.usesCardType == false)
    }

    @Test func programStreamsToPainterAsLinesAreHeard() throws {
        let r = EngineRig()
        var buttons: [Int] = []
        r.engine.onButtonReady = { _, i in buttons.append(i) }
        #expect(r.engine.beginStream(width: 1440, scale: 2, w: 1280, h: 800, imageData: nil, hidesLoneSources: false))
        #expect(r.painter.metrics.pointsPerUnit == 1440.0 / 1280.0)
        let code = "say('first line'); line([[10,10],[300,300]]);\nsay('second'); circle(400,400,50);\n"
        let a = try #require(r.engine.feed(code: code, done: true))
        #expect(a.lines == ["first line", "second"])
        #expect(a.marks >= 2)
        #expect(r.painter.unitCount == 0)  // nothing is painted before a line is heard
        r.engine.line(0)
        r.advance(to: 0.05)
        r.engine.lineLength(0, seconds: 1)
        r.advance(to: 1)
        #expect(r.painter.unitCount >= 1)
        let afterFirst = r.painter.unitCount
        r.engine.line(1)
        r.engine.lineLength(1, seconds: 1)
        r.engine.finish()
        for step in 2...12 { r.advance(to: Double(step)) }
        #expect(r.painter.unitCount > afterFirst)
        #expect(r.engine.session?.isFinished == true)
        #expect(r.engine.releasedIndices.count == a.marks)
        #expect(r.engine.stateText() != nil)
    }

    /// A live report: the card from the first turn was gone when the next turn wrote on it.
    @Test func aNoteCardSurvivesTheNextTurn() throws {
        let r = EngineRig()
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        let first = try #require(r.engine.feed(code: "step(1)\nsay(\"Here's your note card.\")\nconst card = paper(340, 200, 460, 320, {title: \"Note card\", heading: \"Hello world\"})\ncircle(470, 370, 80)\nwrite(590, 380, \"hello world\")\n", done: true))
        #expect(first.error == nil)
        #expect(first.picture)
        r.engine.line(0)
        r.engine.lineLength(0, seconds: 0.2)
        r.engine.finish()
        for step in 1...8 { r.advance(to: Double(step)) }
        let before = r.painter.unitCount
        #expect(before >= 1)
        let result = try #require(r.engine.continueStream())
        #expect(r.painter.unitCount == before)
        let next = try #require(r.engine.feed(code: "step(1)\nsay(\"More.\")\nwrite(370, 470, \"Scalability\", {size: 14})\n", done: true))
        #expect(next.error == nil)
        #expect(next.firstLine == 1)
        r.engine.line(1)
        r.engine.lineLength(1, seconds: 0.2)
        r.engine.finish()
        for step in 9...16 { r.advance(to: Double(step)) }
        #expect(r.painter.unitCount > before)
        _ = result
    }

    @Test func continuationBuildsOnSameBoardAndStartOverClears() throws {
        let r = EngineRig()
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        _ = r.engine.feed(code: "say('a'); line([[10,10],[100,100]]);\n", done: true)
        r.engine.line(0)
        r.engine.lineLength(0, seconds: 0.2)
        r.engine.finish()
        for step in 1...8 { r.advance(to: Double(step)) }
        let before = r.painter.unitCount
        #expect(before >= 1)
        let result = try #require(r.engine.continueStream())
        #expect(result.firstLine == 1)
        #expect(result.code.contains("__turn(2,"))
        let next = try #require(r.engine.feed(code: "say('b'); circle(500,500,40);\n", done: true))
        #expect(next.firstLine == 1)
        #expect(r.engine.marksOnBoard >= result.start + 2)
        r.engine.line(1)
        r.engine.lineLength(1, seconds: 0.2)
        r.engine.finish()
        for step in 9...16 { r.advance(to: Double(step)) }
        #expect(r.painter.unitCount > before)
        r.engine.clear()
        #expect(r.painter.unitCount == 0)
        #expect(r.engine.session == nil)
        #expect(r.clock.pendingEventCount == 0)
    }

    @Test func dropPointingEndsAtEngine() throws {
        let r = EngineRig()
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        _ = r.engine.feed(code: "say('a'); line([[10,10],[100,100]]);\n", done: true)
        #expect(r.engine.dropPointing() != nil)
    }

    @Test func editEraseRunsThroughBoardAndPainter() throws {
        let r = EngineRig()
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        _ = r.engine.feed(code: "say('a'); line([[10,10],[100,100]]);\nsay('b'); erase('m0');\n", done: true)
        r.engine.line(0)
        r.engine.lineLength(0, seconds: 0.2)
        r.engine.line(1)
        r.engine.lineLength(1, seconds: 0.2)
        r.engine.finish()
        for step in 1...8 { r.advance(to: Double(step)) }
        #expect(r.engine.session?.releases.count == 2)
        let edit = try #require(r.engine.session?.releases.last?.edit)
        #expect(edit.took > 0)
        #expect(r.engine.currentBoard?.mark(0)?.isErased == true)
    }

    /// Runs a program on a clock that has long been running, as `CACurrentMediaTime` has.
    private func played(_ code: String, lines: Int = 1, from origin: Double = 1000, steps: [Double] = (1...12).map(Double.init)) throws -> EngineRig {
        let r = EngineRig()
        r.time.value = origin
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        _ = try #require(r.engine.feed(code: code, done: true))
        for k in 0..<lines {
            r.engine.line(k)
            r.engine.lineLength(k, seconds: 0.2)
        }
        r.engine.finish()
        for step in steps { r.advance(to: origin + step) }
        return r
    }

    @Test func anEditWaitsForThePenOnTheSessionsClock() throws {
        // Far apart, so the pen is still flying when the erase releases.
        let r = try played("say('a'); line([[10,10],[20,20]]); line([[1200,700],[1210,710]]); erase('m0');\n", steps: stride(from: 0.02, to: 6, by: 0.02).map { $0 })
        let board = try #require(r.engine.currentBoard)
        let edit = try #require(board.placed[2])
        let release = try #require(r.engine.session?.releases.first { $0.index == 2 })
        #expect(edit.start < 100, "board time for an edit is session time, not the clock's \(edit.start)")
        #expect(abs(edit.start - (release.releaseTime + (release.edit?.delay ?? 0))) < 0.05)
        #expect((release.edit?.delay ?? 0) > 0.1, "the flight to the second line is still pending")
    }

    @Test func anEditsEstimateFollowsWhatItTouches() throws {
        let one = try played("say('a'); line([[10,10],[20,20]]); erase('m0');\n")
        #expect(one.engine.session?.releases.last?.mark.editEstimate == 0.4)
        let five = try played("say('a'); for (let i=0;i<5;i++) line([[10,10+i*20],[20,20+i*20]]); erase('m0-m4');\n")
        #expect(abs((five.engine.session?.releases.last?.mark.editEstimate ?? 0) - 0.6) < 1e-9)
        let none = try played("say('a'); line([[10,10],[20,20]]); erase('m9');\n")
        #expect(none.engine.session?.releases.last?.mark.editEstimate == 0.05)
    }

    @Test func theSessionReadsTheRealPaint() throws {
        let r = try played("say('a'); path('m 10 10 l 300 300 l 40 -200', {});\n")
        let board = try #require(r.engine.currentBoard)
        let placed = try #require(board.placed[0])
        let release = try #require(r.engine.session?.releases.first)
        #expect(abs(release.soundDuration - (placed.end - placed.start)) < 1e-9)
        #expect(abs(release.soundDelay - max(0, placed.start - release.releaseTime)) < 1e-9)
    }

    @Test func aClosedCardLeavesTheSessionsLedger() throws {
        let r = try played("say('a'); line([[10,10],[100,100]]);\n")
        #expect(r.engine.stateText() != nil)
        let closed = try #require(r.engine.closeCard(marks: [0]))
        #expect(closed.left == 0)
        #expect(r.engine.dropPointing()?.left == 0)
        #expect(r.engine.stateText() == nil)
    }

    @Test func aMovedCardMovesItsLedgerBox() throws {
        let r = try played("say('a'); line([[10,10],[100,100]]);\n")
        #expect(r.engine.moveCard(marks: [0], dx: 500, dy: 300) == 1)
        let drawn = try #require(r.engine.currentBoard?.drawnBox(0))
        #expect(drawn.x0 > 400)
    }

    @Test func figureMarksReachTheStageBoard() throws {
        let r = EngineRig2()
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        _ = r.engine.feed(code: "say('a');\nconst f = figure(100,100,300,300);\nconst b = f.box({size:[1,1,1]});\nf.label(b, 'hi');\n", done: true)
        r.engine.line(0)
        r.engine.lineLength(0, seconds: 0.5)
        r.engine.finish()
        for step in 1...8 { r.advance(to: Double(step)) }
        let board = try #require(r.stage.board)
        #expect(board.stages.count == 1)
        r.engine.clear()
        #expect(r.stage.board == nil)
    }

    /// The pen visits each 3D part as it is built and, for a label, its dot and then where its words start.
    @Test func thePenVisitsEachPartAndLabel() throws {
        let r = EngineRig2()
        _ = r.engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        var strokes: [PenStrokeInput] = []
        r.painter.onPenStrokes = { strokes += $0 }
        _ = r.engine.feed(code: "say('a');\nconst f = figure(100,100,300,300);\nconst b = f.box({size:[1,1,1]});\nf.label(b, 'hi');\n", done: true)
        r.engine.line(0)
        r.engine.lineLength(0, seconds: 0.5)
        r.engine.finish()
        for step in 1...8 { r.advance(to: Double(step)) }
        let model = try #require(r.stage.board?.stages.values.first)
        let part = try #require(model.scene.nodes.keys.first)
        let spot = try #require(model.penWaypoints(forPart: part).first)
        #expect(strokes.contains { $0.points == [spot] })
        let label = try #require(model.labels.first?.spec.id)
        // The dot, then where the words start once the figure's extent has settled (before that, the dot only).
        let labelPoints = model.penWaypoints(forLabel: label)
        #expect(!labelPoints.isEmpty)
        #expect(strokes.contains { $0.points == labelPoints })
        #expect(spot.x > 100 && spot.x < 400 && spot.y > 100 && spot.y < 400)
    }

    @Test func screenshotReachesProgramSampling() throws {
        let r = EngineRig()
        _ = r.engine.beginStream(width: 100, scale: 1, w: 100, h: 80, imageData: jpeg(width: 100, height: 80, gray: 1), hidesLoneSources: false)
        let host = try #require(r.engine.currentBoard).host
        #expect(host.lumFor(0, 0, 50, 50) > 0.9)
        #expect(host.inkFor(0, 0, 50, 50) == "#15171C")
    }

    @Test func worksThroughCanvasLifecycle() throws {
        let r = EngineRig()
        let panel = FakePanel()
        let scheduler = ManualScheduler()
        let canvas = DrawingCanvas(services: .init(makeEngine: { r.engine }, panel: panel, scheduler: scheduler, makeStaleWatch: { _, _ in nil }, backingScale: { _ in 2 }))
        let capture = DrawingCapture(displayFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), screenshotWidthInPixels: 1280, screenshotHeightInPixels: 800)
        canvas.beginStream(capture)
        let a = try #require(canvas.feed(code: "Here you go\nsay('x'); line([[1,1],[50,50]]);", done: true))
        #expect(a.lines == ["x"])
        canvas.line(0)
        canvas.lineLength(0, seconds: 0.3)
        r.advance(to: 1)
        #expect(r.painter.unitCount >= 1)
        canvas.clear(fade: false)
        scheduler.runAll()
        #expect(r.painter.unitCount == 0)
    }
}

@Suite struct RecipeBridgeTests {
    @Test func convertsEveryCase() {
        var options = MarkOptions()
        options["a"] = .number(1)
        options["b"] = .array([.bool(true), .null, .string("s")])
        #expect(RecipeBridge.recipe(.object(options)) == .object(["a": .number(1), "b": .array([.bool(true), .null, .string("s")])]))
    }
}

@MainActor final class FakePointer: AnnotationPointerSource {
    var rate = 0.0
    var sample: ((CGPoint) -> Void)?
    var alive: NSObject?
    func subscribe(samplesPerSecond: Double, _ sample: @escaping @MainActor (CGPoint) -> Void) -> AnyObject {
        rate = samplesPerSecond
        self.sample = { p in MainActor.assumeIsolated { sample(p) } }
        let token = NSObject()
        return token
    }
}

@MainActor final class FakeOverlay: AnnotationOverlay {
    var front = false
    var updates = 0
    var last: (width: CGFloat, fade: Double)?
    func orderFront() { front = true }
    func orderOut() { front = false }
    func update(strokes: [(points: [CGPoint], times: [Double])], color: NSColor, width: CGFloat, fade: Double) {
        updates += 1
        last = (width, fade)
    }
}

final class FakeFadeTimer: StaleTimerDeferring {
    var invalidated = false
    var deferrals: [Double] = []
    func invalidate() { invalidated = true }
    func deferFire(by seconds: Double) { deferrals.append(seconds) }
}

@MainActor final class AnnotationRig {
    let pointer = FakePointer()
    var overlays: [UInt32: FakeOverlay] = [:]
    var time = 10.0
    var timers: [(first: Double, interval: Double, timer: FakeFadeTimer, tick: () -> Void)] = []
    lazy var controller = ScreenAnnotationController(services: .init(
        mouseLocation: { .zero }, uptime: { [unowned self] in self.time },
        displays: { [AnnotationDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 1000)), AnnotationDisplay(id: 2, frame: CGRect(x: 1000, y: 0, width: 500, height: 500))] },
        pointer: pointer,
        makeOverlay: { [unowned self] display in
            let overlay = FakeOverlay()
            self.overlays[display.id] = overlay
            return overlay
        },
        scheduleRepeating: { [unowned self] first, interval, tick in
            let timer = FakeFadeTimer()
            self.timers.append((first, interval, timer, { MainActor.assumeIsolated { tick() } }))
            return timer
        }))
}

@MainActor @Suite struct AnnotationControllerTests {
    @Test func noPanelUntilEightPointsThenOnePerDisplay() {
        let a = AnnotationRig()
        a.controller.start(color: .red)
        #expect(a.pointer.rate == 60)
        a.controller.sample(CGPoint(x: 5, y: 0))
        #expect(a.overlays.isEmpty)
        a.controller.sample(CGPoint(x: 8, y: 0))
        #expect(a.overlays.count == 2)
        #expect(a.overlays[1]?.front == true)
        #expect(a.overlays[1]?.last?.width == 8)
        #expect(a.overlays[1]?.last?.fade == 1)
    }
    @Test func timerFirstFiresAfterOneAndAHalfPollsAndDefers() throws {
        let a = AnnotationRig()
        a.controller.start(color: .red)
        a.controller.sample(CGPoint(x: 8, y: 0))
        let timer = try #require(a.timers.first)
        #expect(abs(timer.first - 0.025) < 1e-9)
        #expect(abs(timer.interval - 1.0 / 60) < 1e-9)
        a.controller.sample(CGPoint(x: 20, y: 0))
        #expect(abs((timer.timer.deferrals.last ?? 0) - 0.025) < 1e-9)
        #expect(a.timers.count == 1)
        a.time = 12  // all ink past its 1 s fade
        timer.tick()
        #expect(timer.timer.invalidated)
    }
    @Test func releaseRules() {
        let a = AnnotationRig()
        a.controller.start(color: .red)
        a.controller.sample(CGPoint(x: 8, y: 0))
        a.controller.release(heldFor: 0.5, consumedByTutorial: false)
        #expect(a.controller.strokes.count == 1)
        #expect(a.overlays[1]?.front == false)
        #expect(a.controller.overlays.count == 2)
        #expect(a.controller.gestureSentence() != nil)
        #expect(a.controller.harvestTarget() != nil)

        a.controller.start(color: .red)
        #expect(a.controller.strokes.isEmpty)
        #expect(a.controller.overlays.isEmpty)
        a.controller.sample(CGPoint(x: 8, y: 0))
        a.controller.release(heldFor: 0.49, consumedByTutorial: false)
        #expect(a.controller.strokes.isEmpty)
        a.controller.start(color: .red)
        a.controller.sample(CGPoint(x: 8, y: 0))
        a.controller.release(heldFor: 2, consumedByTutorial: true)
        #expect(a.controller.strokes.isEmpty)
    }
    @Test func pressWithoutMovementSendsNothing() {
        let a = AnnotationRig()
        a.controller.start(color: .red)
        a.controller.release(heldFor: 2, consumedByTutorial: false)
        #expect(a.controller.gestureSentence() == nil)
        #expect(a.overlays.isEmpty)
    }
    @Test func maskFadesAlongTheStroke() throws {
        let stroke = (0...10).map { SmoothedPoint(point: CGPoint(x: Double($0) * 10, y: 10), time: Double($0) * 0.1) }
        let image = try #require(AnnotationInkMask.render(strokes: [stroke], in: CGRect(x: 0, y: 0, width: 100, height: 20), scale: 1, width: 8, now: 1.0, fade: 1.0))
        let data = try #require(image.dataProvider?.data as Data?)
        let row = 10 * image.bytesPerRow
        // Old end nearly gone, new end bright, and outside the width stays 0.
        #expect(data[row + 5] < 40)
        #expect(data[row + 95] > 200)
        #expect(data[0] == 0)
    }
    @Test func compositeOnlyTouchedDisplaysAndKeepsFourTwins() throws {
        let composite = AnnotationComposite()
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let other = CGRect(x: 100.0 + 50, y: 0, width: 100, height: 100)
        let stroke = AnnotationStroke(points: [CGPoint(x: 10, y: 50), CGPoint(x: 90, y: 50)], pointTimes: [0, 0], startTime: 0, endTime: 0)
        let datas = (0..<5).map { jpeg(width: 200, height: 200, gray: 0.1 + CGFloat($0) * 0.1) }
        var out: [AnnotationComposite.Capture] = []
        for data in datas {
            out = composite.annotate([.init(displayFrame: frame, imageData: data), .init(displayFrame: other, imageData: data)], strokes: [stroke], color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        }
        #expect(out[0].imageData != datas[4])
        #expect(out[1].imageData == datas[4])
        #expect(composite.twins.count == 4)
        #expect(composite.twin(ofOriginal: datas[4]) == out[0].imageData)
        #expect(composite.twin(ofOriginal: datas[0]) == nil)
        // The stroke at y = 50 of 100 is red in the middle of the image.
        let pixels = try #require(ScreenshotDecoder.decode(out[0].imageData, width: 200, height: 200))
        let i = (100 * 200 + 100) * 4
        #expect(pixels.rgba[i] > pixels.rgba[i + 2] + 40)
        let corner = 4 * 5
        #expect(abs(Int(pixels.rgba[corner]) - Int(pixels.rgba[corner + 2])) < 10)
        #expect(composite.annotate([.init(displayFrame: frame, imageData: datas[0])], strokes: [], color: .black)[0].imageData == datas[0])
    }
    @Test func constants() {
        #expect(AnnotationConstants.panelLevel == 1000)
        #expect(AnnotationConstants.collectionBehaviorRawValue == 0x111)
        #expect(AnnotationConstants.colorChoices.count == 4)
    }
}

/// Card handles move, zoom and close through the engine, so the board and the painter stay together.
@MainActor @Suite struct EngineCardOperationTests {
    func drawn() -> EngineRig {
        let rig = EngineRig()
        _ = rig.engine.beginStream(width: 1000, scale: 1, w: 1000, h: 800, imageData: nil, hidesLoneSources: false)
        _ = rig.engine.feed(code: "say('a'); rect(100,100,200,100);\n", done: true)
        rig.engine.line(0)
        rig.engine.lineLength(0, seconds: 0.01)
        rig.engine.finish()
        rig.advance(to: 5)
        return rig
    }

    @Test func cardsComeFromTheBoard() {
        let rig = drawn()
        #expect(rig.engine.mark(at: 0) != nil)
        #expect(rig.engine.mark(at: 99) == nil)
        #expect(rig.engine.moveCard(marks: [0], dx: 10, dy: 20) == 1)
        #expect(rig.engine.mark(at: 0)?.xf?.tx == 10)
    }

    @Test func zoomAndBackRestoreTheTransform() {
        let rig = drawn()
        #expect(rig.engine.zoomCard(marks: [0], to: MarkTransform(k: 2, tx: 5, ty: 5)) == 1)
        #expect(rig.engine.mark(at: 0)?.xf?.k == 2)
        #expect(rig.engine.zoomCard(marks: [0], to: nil) == 1)
        #expect((rig.engine.mark(at: 0)?.xf?.k ?? 1) == 1)
    }

    @Test func closingTakesTheMarkOffTheBoard() {
        let rig = drawn()
        rig.engine.closeCard(marks: [0])
        #expect(rig.engine.mark(at: 0)?.isErased == true)
        #expect(rig.engine.moveCard(marks: [0], dx: 1, dy: 1) == 0)
    }

    @Test func noBoardMeansNothingMoves() {
        let rig = EngineRig()
        #expect(rig.engine.cards.isEmpty)
        #expect(rig.engine.moveCard(marks: [0], dx: 1, dy: 1) == 0)
        #expect(rig.engine.zoomCard(marks: [0], to: nil) == 0)
    }
}
