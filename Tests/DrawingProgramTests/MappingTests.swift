import Drawing3DKernel
import DrawingMarks
import DrawingPacing
import Foundation
import Testing
@testable import DrawingProgram

@Suite struct Mapping {
    private func paced(_ code: String) -> PacedMark { run(code + "\n").paced.marks.last! }

    @Test func shapesCarryTheRawValuesNaturalReads() {
        #expect(paced("line([[1,2],[3,4]])").shape == .line(points: [CanvasPoint(1, 2), CanvasPoint(3, 4)]))
        #expect(paced("line([[1,2],[3,4]],{dash:true})").shape == .line(points: [CanvasPoint(1, 2), CanvasPoint(3, 4)], dash: true))
        #expect(paced("arrow([[1,2],[3,4]])").shape == .arrow(points: [CanvasPoint(1, 2), CanvasPoint(3, 4)]))
        #expect(paced("circle(1,2,3)").shape == .circle(radius: 3))
        #expect(paced("ellipse(1,2,3,4)").shape == .ellipse(radiusX: 3, radiusY: 4))
        #expect(paced("rect(1,2,3,4)").shape == .rect(width: 3, height: 4))
        #expect(paced("poly([[1,2],[3,4],[5,6]])").shape == .poly(points: [CanvasPoint(1, 2), CanvasPoint(3, 4), CanvasPoint(5, 6)]))
        #expect(paced("path('M0 0L1 1')").shape == .path(data: "M0 0L1 1"))
        #expect(paced("dot(1,2,3)").shape == .dot(radius: 3))
        #expect(paced("text(1,2,'hi')").shape == .text("hi"))
        #expect(paced("highlight(1,2,3,4)").shape == .highlight)
    }

    /// The pacer's `natural` must agree with the marks package's own estimate on every plain mark.
    @Test func naturalAgreesWithTheMarksPackageEstimate() {
        let r = run("""
        line([[0,0],[300,0]])
        line([[0,0],[300,0]],{dash:true})
        arrow([[0,0],[300,0]])
        circle(50,50,40)
        ellipse(50,50,40,20)
        rect(1,2,100,50)
        rect(1,2,100,50,{outline:false})
        poly([[0,0],[90,0],[90,90]])
        path('M0 0L100 0')
        path('m0 0l100 0')
        dot(1,2,3)
        highlight(1,2,30,10)
        text(1,2,'hello there')
        line([[0,0],[300,0]],{together:true})

        """)
        #expect(r.error == nil)
        for (mark, pacedMark) in zip(r.marks, r.paced.marks) {
            let theirs = MarkTiming.natural(mark)
            let ours = NaturalTiming.of(pacedMark)
            #expect(abs(theirs.dur - ours.dur) < 1e-9, "\(mark.kind.rawValue) dur \(theirs.dur) vs \(ours.dur)")
            #expect(abs(theirs.adv - ours.adv) < 1e-9, "\(mark.kind.rawValue) adv \(theirs.adv) vs \(ours.adv)")
        }
    }

    @Test func boxesComeFromTheMarkBoxRule() {
        let m = paced("line([[10,20],[30,40]],{size:4})")
        #expect(m.box == CanvasBox(minX: 8, minY: 18, maxX: 32, maxY: 42))
    }

    @Test func roleOutlineFillAndAtCross() {
        let m = paced("circle(1,2,3,{outline:false,fill:'red',fillAlpha:0.5,role:'paper',together:true})")
        #expect(m.role == DrawingPacing.MarkRole.paper)
        #expect(!m.outline)
        #expect(m.hasFill)
        #expect(m.fillAlpha == 0.5)
        #expect(m.together)
        #expect(m.at == CanvasPoint(1, 2))
        #expect(m.isCardMark)
    }

    @Test func hostActionsCrossForTheActionList() {
        let r = run("target(100,100,40,20,'Save')\nopenPage('https://example.com')\ntext(9,9,'see https://example.com/a')\nphoto(100,100,200,100,'old bridge')\n")
        let analysis = DrawingPacing.ProgramAnalysis(run: DrawingPacing.ProgramRun(output: r.paced), firstLine: 0, turnFirstMark: 0)
        let roles = analysis.actions.map(\.role)
        #expect(roles.contains("target"))
        #expect(roles.contains("open"))
        #expect(roles.contains("link"))
        #expect(roles.contains("photo"))
        #expect(analysis.actions.first { $0.role == "target" }?.box == [100, 100, 40, 20])
        #expect(analysis.actions.first { $0.role == "open" }?.text == "https://example.com")
        #expect(analysis.actions.first { $0.role == "photo" }?.text == "old bridge")
        #expect(analysis.picture)
    }

    @Test func hostSpotsAreRecognised() {
        #expect(paced("copyText('x')").isHostSpot)
        #expect(!paced("dot(1,1,3)").isHostSpot)
    }

    @Test func capsTextPaintsTwiceItsLengthLessOne() {
        #expect(paced("text(1,2,'abc',{style:'caps'})").painted == .text(characterCount: 5))
        #expect(paced("text(1,2,'abc')").painted == nil)
    }

    @Test func aFractionalStepStaysDistinctFromWholeSteps() {
        let r = run("step(1); dot(1,1,1); step(1.5); dot(1,1,1); step(2); dot(1,1,1)\n")
        let steps = r.paced.marks.map(\.step)
        #expect(steps[0] == 1 && steps[2] == 2)
        #expect(steps[1] != 1 && steps[1] != 2)
        #expect(PacedMarkMapping.stepNumber(1.5) == PacedMarkMapping.stepNumber(1.5))
    }

    @Test func threeDMarksMapToTheirShapes() {
        let r = run("""
        const f = figure(100,100,300,300)
        const b = f.box({size:[1,1,1], copies:{count:2, step:[1,0,0]}})
        const g = f.group({})
        f.label(b,'hi')
        f.tick(t => {})
        b.spin()
        f.view({tilt:10})

        """)
        #expect(r.error == nil)
        let shapes = r.paced.marks.map(\.shape)
        #expect(shapes[0] == .stage3d)
        #expect(shapes[1] == .part3d(isCopyOrGroup: false))
        #expect(shapes[2] == .part3d(isCopyOrGroup: true))
        #expect(shapes[3] == .part3d(isCopyOrGroup: true))
        #expect(shapes[4] == .label3d("hi"))
        #expect(shapes[5] == .tick3d)
        #expect(shapes[6] == .motion3d)
        #expect(shapes[7] == .camera3d)
        #expect(r.paced.marks[1].isCardMark)
        #expect(!r.paced.marks[0].isCardMark || r.paced.marks[0].hasStage == false)
    }
}

@Suite struct Figures {
    @Test func aFigureReturnsItsHandleAndStandsOnAStage() throws {
        let r = run("const f = figure(100,120,300,200,{tilt:200,spin:0})\nnoted(f.id + f.kind)\n")
        let stage = try #require(r.marks.first)
        #expect(stage.kind == .stage3d)
        #expect(stage.id == "st1")
        #expect(r.directives[0].value == "st1figure")
        #expect(stage.camera?.asObject?["tilt"] == 80)
        #expect(stage.camera?.asObject?["spin"] == 0.5)
        #expect(stage.look == "studio")
    }

    @Test func badRectanglesWarnAndGiveNothing() {
        let r = run("noted(String(figure(1,2,3,4)))\n")
        #expect(r.marks.isEmpty)
        #expect(r.directives[0].value == "null")
        #expect(r.paced.warnings == ["figure() requires x, y, width and height in pixels"])
    }

    @Test func anObjectFirstPlacesItOnTheRight() {
        let r = run("figure({tilt:5})\n")
        #expect(r.marks[0].at == CGPoint(x: 640, y: 112))
        #expect(r.marks[0].w == 563)  // round(min(620, W·0.44))
        #expect(r.marks[0].h == 480)  // round(min(480, H·0.66)) = min(480, 528)
        #expect(r.paced.warnings.count == 1)
    }

    @Test func partsAreDataWithRecipesAndAVariableNamesThem() throws {
        let r = run("const f = figure(10,10,200,200)\nconst piston = f.cylinder({r:0.5,h:2,color:'yellow',at:[1,2,3]})\n")
        let part = try #require(r.marks.last)
        #expect(part.kind == .part3d)
        #expect(part.id == "st1p1")
        #expect(part.stage == "st1")
        #expect(part.partKind == "cyl")
        #expect(part.name == "piston")
        #expect(part.pos == [1, 2, 3])
        #expect(part.material?.asObject?["color"] == "#D6A83C")
        let recipe = try #require(part.recipe?.asString)
        #expect(recipe.contains("\"h\":2") && recipe.contains("\"r\":0.5"))
        #expect(r.shapeRequests == [ShapeRequest(kind: "cyl", recipeJSON: recipe)])
    }

    @Test func arrowsAreNotAutoNamed() {
        let r = run("const f = figure(10,10,200,200)\nconst a = f.arrow([[0,0,0],[1,0,0]])\n")
        #expect(r.marks.last?.partKind == "arrow")
        #expect(r.marks.last?.name == nil)
    }

    @Test func aMirroredPartMakesCopiesAndReturnsTheFirstHandle() {
        let r = run("const f = figure(10,10,200,200)\nconst w = f.box({at:[1,0,0], mirror:'x'})\nnoted(w.id)\n")
        #expect(r.marks.filter { $0.kind == .part3d }.count == 2)
        #expect(r.marks.last?.copyOf == "st1p1")
        #expect(r.directives[0].value == "st1p1")
    }

    @Test func groupsParentWhatIsBuiltInsideAndRestoreAfter() {
        let r = run("""
        const f = figure(10,10,200,200)
        const g = f.group(s => { s.box({}); f.sphere({}) }, {name:'arm'})
        f.cone({})
        const b = f.box({})
        f.build(() => { f.torus({}) }, {parent: b})
        f.box({parent: g})

        """)
        #expect(r.error == nil)
        let parts = r.marks.filter { $0.kind == .part3d }
        #expect(parts.map(\.parent) == [nil, "st1p1", "st1p1", nil, nil, "st1p5", "st1p1"])
        #expect(parts[0].name == "arm")
        #expect(parts[5].id == "st1p6")
    }

    @Test func anErrorInsideAGroupStopsTheStatementAndLeavesTheParentRestored() {
        let r = run("const f = figure(10,10,200,200)\ntry { f.group(() => { f.box({}); throw new Error('inner') }) } catch (e) { noted(e.message) }\nf.box({})\n")
        #expect(r.directives[0].value == "inner")
        #expect(r.marks.last?.parent == nil)
    }

    @Test func surfacesSampleTheFunctionAndAFailureWarns() throws {
        let r = run("const f = figure(10,10,200,200)\nf.surface((u, v) => [u, v, 0], {segments:4, rows:2})\n")
        let recipe = try #require(r.marks.last?.recipe?.asString)
        #expect(recipe.contains("grid"))
        let failing = run("const f = figure(10,10,200,200)\nconst s = f.surface(() => { throw new Error('bad') })\nnoted(String(s))\ndot(1,1,1)\n")
        #expect(failing.directives[0].value == "null")
        #expect(failing.paced.warnings.contains { $0.hasPrefix("surface() function failed") })
        #expect(failing.error == nil)
        let building = run("const f = figure(10,10,200,200)\nf.surface(() => { f.box({}); return [0,0,0] })\ndot(1,1,1)\n")
        #expect(building.paced.warnings.contains { $0.hasPrefix("surface() function failed") })
        #expect(building.marks.filter { $0.kind == .part3d }.isEmpty)
    }

    @Test func poseWritesOutsideATickAreTimedMoves() throws {
        let r = run("const f = figure(10,10,200,200)\nconst b = f.box({})\nb.pos = [1,2,3]\nb.color = 'red'\nb.pos = 'bad'\nnoted(JSON.stringify(b.pos))\n")
        let moves = r.marks.filter { $0.kind == .motion3d }
        #expect(moves.count == 2)
        let tween = try #require(moves[0].motion?.asObject)
        #expect(tween["kind"] == "tween")
        #expect(tween["target"] == "st1p1")
        #expect(tween["period"] == 0.35)
        #expect(tween["to"] == [1, 2, 3])
        #expect(moves[1].motion?.asObject?["kind"] == "set")
        #expect(r.directives[0].value == "[1,2,3]")
    }

    @Test func motionsMoveAndCameraAreData() {
        let r = run("""
        const f = figure(10,10,200,200)
        const b = f.box({})
        b.spin({axis:'-z', period:2}).bob().orbit().pulse({amount:9}).path([[0,0,0],[1,1,1]],{once:true})
        const moved = f.move(b, {to:[1,1,1], secs:0.01})
        noted(moved === b)
        noted(f.move(b, {}))
        f.view({tilt:100, zoom:9, turn:999}).camera({spin:0})
        f.part('p1').spin()
        noted(String(f.part('nope')))
        f.readout({a: 1})

        """)
        #expect(r.error == nil)
        let ops = r.marks.filter { $0.kind == .motion3d }.compactMap { $0.motion?.asObject }
        #expect(ops.map { $0["kind"]?.asString } == ["spin", "bob", "orbit", "pulse", "path", "tween", "spin"])
        #expect(ops[0]["axis"] == [0, 0, -1])
        #expect(ops[3]["amount"] == 0.5)
        #expect(ops[4]["once"] == true && ops[4]["closed"] == false)
        #expect(ops[5]["period"] == 0.05)
        let cameras = r.marks.filter { $0.kind == .camera3d }.compactMap { $0.motion?.asObject }
        #expect(cameras[0]["tilt"] == 80 && cameras[0]["zoom"] == 3 && cameras[0]["turn"] == 180)
        #expect(r.directives.map(\.value) == [true, .null, "null"])
    }

    @Test func labelsAreData() throws {
        let r = run("const f = figure(10,10,200,200)\nconst b = f.box({})\nf.label(b, ' hi ', {side:'left', size:99})\nf.label([1,2,3], 'at')\nnoted(String(f.label(b, '  ')))\n")
        let labels = r.marks.filter { $0.kind == .label3d }
        #expect(labels.count == 2)
        #expect(labels[0].follow == "st1p1" && labels[0].text == "hi" && labels[0].size == 28 && labels[0].side == "left")
        #expect(labels[1].point == [1, 2, 3])
        #expect(r.directives[0].value == "null")
    }

    @Test func clearOfFiguresStepsAPaperAside() {
        let moved = value("figure(100,100,300,300)", "clearOfFigures(150,150,100,100)")
        #expect(moved != nil)
        #expect(moved != [150, 150])
    }
}

@Suite struct Ticks {
    private func scope(_ code: String, now: @escaping @Sendable () -> Int64 = { 0 }) -> JSProgramEvaluator {
        var e = JSProgramEvaluator(environment: JSProgramEvaluator.Environment(config: canvas, nowMilliseconds: now)).makeFresh() as! JSProgramEvaluator
        let fault = e.evaluate(code, statementStarts: [0])
        #expect(fault == nil)
        return e
    }

    @Test func aTickFunctionPosesPartsInTheFlatRecordFormat() throws {
        let e = scope("var f = figure(10,10,200,200);var b = f.box({});var seen = [];var t1 = f.tick((t, dt) => { b.pos = [t, dt, 3]; b.scale = 2; b.color = '#ff0000' })")
        let frame = try #require(e.tick3d(stage: "st1", ticks: [TickEntry(id: "st1t1", seconds: 0.5)], dt: 0.25))
        #expect(frame.count == 14)
        #expect(frame[0] == 1)
        #expect(Int(frame[1]) == 1 | 4 | 32)
        #expect(Array(frame[2...4]) == [0.5, 0.25, 3])
        #expect(frame[8] == 2)
        #expect(frame[9] == 1)
        #expect(Array(frame[11...13]) == [1, 0, 0])
    }

    @Test func aPoseWriteInATickPushesNoMark() {
        let e = scope("var f = figure(10,10,200,200);var b = f.box({});f.tick(() => { b.pos = [1,1,1] })")
        let before = e.marks.count
        _ = e.tick3d(stage: "st1", ticks: [TickEntry(id: "st1t1", seconds: 0)], dt: nil)
        #expect(e.marks.count == before)
    }

    @Test func noTicksGiveNil() {
        #expect(scope("dot(1,1,1)").tick3d(stage: "st1", ticks: [], dt: nil) == nil)
    }

    @Test func aThrowingTickStopsForGoodAndItsLastPoseStays() throws {
        let e = scope("var n = 0;var f = figure(10,10,200,200);var b = f.box({});f.tick(() => { n++; b.glow = 0.5; if (n == 2) throw new Error('nope'); })")
        let entry = [TickEntry(id: "st1t1", seconds: 0)]
        _ = e.tick3d(stage: "st1", ticks: entry, dt: nil)
        _ = e.tick3d(stage: "st1", ticks: entry, dt: nil)
        let frame = try #require(e.tick3d(stage: "st1", ticks: entry, dt: nil))
        #expect(e.tickLog == ["tick st1t1 stopped: nope"])
        #expect(frame.count == 14)
        #expect(frame[10] == 0.5)
    }

    @Test func theSixthSlowRunStopsATick() {
        final class Clock: @unchecked Sendable { var ms: Int64 = 0 }
        let clock = Clock()
        let e = scope("var runs = 0;var f = figure(10,10,200,200);f.tick(() => { runs++ })", now: { clock.ms += 5; return clock.ms })  // 5 ms each read, so 5 elapsed ≤ 8
        let entry = [TickEntry(id: "st1t1", seconds: 0)]
        for _ in 0..<10 { _ = e.tick3d(stage: "st1", ticks: entry, dt: nil) }
        #expect(e.tickLog.isEmpty)
        let slow = scope("var f = figure(10,10,200,200);f.tick(() => {})", now: { clock.ms += 9; return clock.ms })
        for _ in 0..<5 { _ = slow.tick3d(stage: "st1", ticks: entry, dt: nil) }
        #expect(slow.tickLog.isEmpty)
        _ = slow.tick3d(stage: "st1", ticks: entry, dt: nil)
        #expect(slow.tickLog == ["tick st1t1 stopped: too slow"])
    }

    @Test func theSessionKeepsTicksInTheLiveScope() throws {
        let clock = ManualDrawingClock(0)
        var s = DrawingProgramSession(clock: clock)
        s.beginStream(streamOptions())
        s.session.line(0)
        let code = "say('x')\nvar n = 0\nconst f = figure(10,10,200,200)\nconst b = f.box({})\nf.tick(() => { n++; b.glow = n / 10 })\n"
        _ = s.feed(code: code + "\n")
        let entry = [TickEntry(id: "st1t1", seconds: 0)]
        _ = s.tick3d(stage: "st1", ticks: entry, dt: nil)
        _ = s.feed(code: code + "\ndot(1,1,1)\n", done: true)  // an analysis run happens here and must not take over
        let frame = try #require(s.tick3d(stage: "st1", ticks: entry, dt: nil))
        #expect(frame[10] == 0.2)
    }
}

@Suite struct Scene3D {
    @Test func theOlderStageMakesDataPartsWithoutARecipe() throws {
        let r = run("""
        const s = scene3d(100, 100, 300, 300, st => {
          const ball = st.sphere({at:[0,1,0], color:'butter'})
          st.group(g => { g.box({}) })
          st.tube([[0,0,0],[1,1,1]])
          st.label(ball, 'ball')
          ball.spin()
          st.camera({tilt:10, zoom:2})
        })
        noted(s.kind)
        noted(s.part('p2').id)
        noted(String(s.part('x')))

        """)
        #expect(r.error == nil)
        #expect(r.directives.map(\.value) == ["stage", "st1p2", "null"])
        #expect(r.marks[0].kind == .stage3d)
        #expect(r.marks[0].look == nil)
        let parts = r.marks.filter { $0.kind == .part3d }
        #expect(parts.map(\.partKind) == ["sphere", "group", "box", "tube"])
        #expect(parts[0].recipe == nil)
        #expect(parts[0].material?.asObject?["color"] == "#FFD84D")
        #expect(parts[2].parent == "st1p2")
        #expect(parts[3].params?.asObject?["r"] == 0.08)
        let camera = try #require(r.marks.first { $0.kind == .camera3d }?.motion?.asObject)
        #expect(camera["tilt"] == 10)
        #expect(camera["zoom"] == nil)
    }

    @Test func aBadRectangleWarns() {
        let r = run("scene3d(1,2,3,4)\n")
        #expect(r.marks.isEmpty)
        #expect(r.paced.warnings == ["scene3d() requires x, y, width and height in pixels"])
    }

    @Test func figuresAndScenesShareNumbering() {
        let r = run("scene3d(10,10,100,100)\nconst f = figure(10,10,100,100)\nf.box({})\n")
        #expect(r.marks.compactMap(\.id) == ["st1", "st2", "st2p1"])
    }
}
