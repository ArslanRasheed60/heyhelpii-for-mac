import CoreGraphics
import Foundation
import Testing
@testable import DrawingMarks

@Suite("Edits")
struct EditTests {
    private func program(_ build: (inout ScriptedProgram) throws -> Void) rethrows -> ScriptedProgram {
        var script = ScriptedProgram(canvas: makeCanvas())
        try build(&script)
        return script
    }

    private func sample() throws -> ScriptedProgram {
        try program { p in
            p.run("step(1); say('Draw things.');") {
                $0.step(1)
                $0.say("Draw things.")
            }
            try p.run("circle(300, 300, 40, {fill: 'sky', tone: 'blue'});") { try $0.circle(300, 300, 40, ["fill": "sky", "tone": "blue"]) }
            try p.run("text(340, 400, 'Label one');") { try $0.text(340, 400, "Label one") }
            try p.run("rect(600, 250, 120, 80, {tone: 'ink'}); // the box") { try $0.rect(600, 250, 120, 80, ["tone": "ink"]) }
            try p.run("text(900, 500, 'Label two');") { try $0.text(900, 500, "Label two") }
            p.run("step(2); say('Change them.');") {
                $0.step(2)
                $0.say("Change them.")
            }
        }
    }

    @Test func recolorSetsTheFillAndADarkerLine() throws {
        var script = try sample()
        try script.run("recolor('p1', 'coral');") { try $0.recolor("p1", "coral") }
        let board = script.drawnWhole()
        #expect(DrawingStateText.label(of: board.mark(0)!) == "circle fill coral line red")
    }

    @Test func scaleGrowsAboutItsCentre() throws {
        var script = try sample()
        let before = script.drawnWhole().box(2)!
        // The golden case: a rect box [599,248,123,85] at 1.5.
        #expect(near(before.x0, 599, 1))
        #expect(near(before.y0, 248, 1))
        #expect(near(before.width, 123, 1))
        #expect(near(before.height, 85, 1))
        try script.run("scale('p3', 1.5);") { try $0.scale("p3", 1.5) }
        let box = script.drawnWhole().box(2)!
        #expect(near(box.x0, 568, 1))
        #expect(near(box.y0, 227, 1))
        #expect(near(box.width, 184, 1))
        #expect(near(box.height, 128, 1))
    }

    @Test func moveToCentresOnThePoint() throws {
        var script = try sample()
        try script.run("moveTo('p4', 900, 500);") { try $0.moveTo("p4", 900, 500) }
        let box = script.drawnWhole().box(3)!
        #expect(near(Double(box.centre.x), 900, 1e-9))
        #expect(near(Double(box.centre.y), 500, 1e-9))
    }

    @Test func moveKeepsOnTheCard() throws {
        var script = try sample()
        try script.run("move('p4', 5000, 0);") { try $0.move("p4", 5000, 0) }
        let box = script.drawnWhole().box(3)!
        #expect(near(box.x1, 1276, 1e-9))
    }

    @Test func highlightOnTextMakesABandInANewPart() throws {
        var script = try sample()
        try script.run("highlight('p2', 'mint');") { try $0.highlight("p2", "mint") }
        let board = script.drawnWhole()
        let parts = board.parts()
        let added = try #require(parts.parts.last)
        #expect(added.id == "x1")
        #expect(added.marks == [2000])
        #expect(added.desc == "coral mark on p2")
        let band = try #require(board.mark(2000))
        #expect(band.kind == .highlight)
        #expect(band.tone == "mint")
        let textBox = board.box(1)!
        #expect(nearPoint(band.at, textBox.x0 - 6, textBox.y0 - 2, 1e-9))
        #expect(near(band.w!, textBox.width + 12, 1e-9))
        #expect(near(band.h!, textBox.height + 4, 1e-9))
        #expect(board.lastChangeDescription == "p2 (highlight)")
    }

    @Test func highlightOnAThinLineTracesIt() throws {
        var script = try program { p in
            try p.run("line([[100, 100], [400, 100]]);") { try $0.line(pts([[100, 100], [400, 100]])) }
            try p.run("highlight('p1');") { try $0.highlight("p1") }
        }
        script.canvas.step(1)
        let board = script.drawnWhole()
        let stroke = try #require(board.mark(2000))
        #expect(stroke.kind == .line)
        #expect(stroke.brush == .marker)
        #expect(stroke.size == 13)
        #expect(stroke.alpha == 0.5)
        #expect(stroke.taper == 0.4)
        #expect(stroke.tone == "coral")
        #expect(stroke.pts == pts([[100, 100], [400, 100]]))
    }

    @Test func highlightOnAShapeLoopsIt() throws {
        let script = try program { p in
            try p.run("rect(100, 100, 200, 100);") { try $0.rect(100, 100, 200, 100) }
            try p.run("highlight('p1', 'gold');") { try $0.highlight("p1", "gold") }
        }
        let board = script.drawnWhole()
        let loop = try #require(board.mark(2000))
        #expect(loop.kind == .ellipse)
        #expect(loop.size == 4.5)
        #expect(loop.wobble == 1.6)
        #expect(loop.tone == "sun")
        let b = board.box(0)!
        #expect(near(loop.rx!, b.width / 2 * 1.12 + 12, 1e-9))
        #expect(near(loop.ry!, b.height / 2 * 1.12 + 12, 1e-9))
    }

    @Test func eraseRunsBackwardsLastDrawnFirst() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [100, 0]]))
        try canvas.line(pts([[0, 50], [100, 50]]))
        try canvas.text(100, 100, "words")
        try canvas.erase("m0-m2")
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        _ = board.draw(1, now: 1, pace: 1)
        _ = board.draw(2, now: 2, pace: 1)
        let result = board.draw(3, now: 3, pace: 1)
        let edit = try #require(result.edit)
        #expect(edit.ok)
        #expect(edit.touched == ["m0", "m1", "m2"])
        #expect(edit.motions.count == 3)
        // Stagger 0.05 for three marks, 0.4 each at pace 1; text fades, strokes run their mask backwards.
        guard case .unpaint(let masks0, let fades0, _, let at0, let dur0, let curve) = edit.motions[0] else {
            Issue.record("unpaint")
            return
        }
        #expect(masks0.isEmpty)
        #expect(fades0.count == 1)
        #expect(dur0 == 0.4)
        #expect(curve == .editMotion)
        guard case .unpaint(let masks1, let fades1, _, let at1, _, _) = edit.motions[1] else {
            Issue.record("unpaint")
            return
        }
        #expect(masks1.count == 1)
        #expect(fades1.isEmpty)
        #expect(near(at1 - at0, 0.05))
        #expect(near(edit.duration, 0.4 + 0.1))
        #expect(board.mark(0)?.isErased == true)
        #expect(board.visibleCount == 0)
    }

    @Test func anEditReachesOnlyWhatCameBeforeIt() throws {
        let script = try program { p in
            try p.run("line([[0, 0], [10, 0]]);") { try $0.line(pts([[0, 0], [10, 0]])) }
            try p.run("erase('m0-m2');") { try $0.erase("m0-m2") }
            try p.run("line([[0, 50], [10, 50]]);") { try $0.line(pts([[0, 50], [10, 50]])) }
        }
        let board = script.drawnWhole()
        #expect(board.mark(0)?.isErased == true)
        #expect(board.mark(2)?.isErased == false)
        #expect(board.isDrawn(2))
    }

    @Test func aNewCardAtTheSameSpotSurvivesAnEraseByPart() throws {
        let script = try program { p in
            try p.run("rect(100, 100, 50, 50);") { try $0.rect(100, 100, 50, 50) }
            try p.run("erase('p1');") { try $0.erase("p1") }
            try p.run("rect(100, 100, 50, 50);") { try $0.rect(100, 100, 50, 50) }
        }
        let board = script.drawnWhole()
        #expect(board.isDrawn(2))
    }

    @Test func aBadIdChangesNothingAndWarns() throws {
        let script = try program { p in
            try p.run("line([[0, 0], [10, 0]]);") { try $0.line(pts([[0, 0], [10, 0]])) }
            try p.run("erase('zz');") { try $0.erase("zz") }
        }
        let board = script.drawnWhole()
        #expect(board.report.warnings.contains("erase(\"zz\") changed nothing: unknown id zz"))
        #expect(board.mark(1)?.result?.ok == false)
        #expect(board.mark(1)?.result?.error == "unknown id zz")
        #expect(board.isDrawn(0))
    }

    @Test func aPartlyBadIdStillActs() throws {
        let script = try program { p in
            try p.run("line([[0, 0], [10, 0]]);") { try $0.line(pts([[0, 0], [10, 0]])) }
            try p.run("erase('m0, zz');") { try $0.erase("m0, zz") }
        }
        let board = script.drawnWhole()
        #expect(board.report.warnings.contains("erase(\"m0, zz\"): unknown id zz"))
        #expect(!board.isDrawn(0))
    }

    @Test func nothingLeftReportsItself() throws {
        let script = try program { p in
            try p.run("erase('m9');") { try $0.erase("m9") }
        }
        let board = script.drawnWhole()
        #expect(board.report.warnings.contains("erase(\"m9\") changed nothing: nothing left to change in \"m9\""))
    }

    @Test func aMissingIdWarnsAtProgramTime() throws {
        var canvas = makeCanvas()
        try canvas.call("erase", [])
        #expect(canvas.warnings == ["erase() needs a part id like \"p3\""])
    }

    @Test func listTargetsWork() throws {
        let script = try program { p in
            try p.run("line([[0, 0], [10, 0]]);\n") { try $0.line(pts([[0, 0], [10, 0]])) }
            try p.run("text(5, 5, 'x');") { try $0.text(5, 5, "x") }
            try p.run("erase(['p1', 'p2']);") { try $0.erase(["p1", "p2"]) }
        }
        let board = script.drawnWhole()
        #expect(board.mark(2)?.result?.touched == ["p1", "p2"])
    }

    @Test func recolorRules() {
        var filled = Mark(kind: .rect)
        filled.fill = "sky"
        filled.tone = "blue"
        DrawingBoard.recolor(&filled, ["color": "butter"])
        #expect(filled.fill == "butter")
        #expect(filled.tone == "orange")

        var noOutline = Mark(kind: .rect)
        noOutline.fill = "sky"
        noOutline.tone = "blue"
        noOutline.outline = false
        DrawingBoard.recolor(&noOutline, ["color": "butter"])
        #expect(noOutline.tone == "blue")

        var line = Mark(kind: .line)
        DrawingBoard.recolor(&line, ["color": "Navy"])
        #expect(line.tone == "blue")

        var withFill = Mark(kind: .line)
        DrawingBoard.recolor(&withFill, ["fill": "mint"])
        #expect(withFill.fill == nil)

        var both = Mark(kind: .circle)
        both.fill = "sky"
        DrawingBoard.recolor(&both, ["fill": "mint", "line": "red", "color": "teal"])
        #expect(both.fill == "mint")
        #expect(both.tone == "red")

        var windowMark = Mark(kind: .window)
        DrawingBoard.recolor(&windowMark, ["color": "coral"])
        #expect(windowMark.tone == "coral")
        #expect(windowMark.fill == nil)

        var part = Mark(kind: .part3d)
        DrawingBoard.recolor(&part, ["color": "coral"])
        #expect(part.material?.asObject?["color"] == "#F2706B")
        part.three = true
        DrawingBoard.recolor(&part, ["color": "coral"])
        #expect(part.material?.asObject?["color"] == "#C1604F")
    }

    @Test func restyleRules() {
        var text = Mark(kind: .text)
        DrawingBoard.restyle(&text, ["font": "typewriter", "size": 100, "weight": "bold"])
        #expect(text.style == "mono")
        #expect(text.size == 72)
        #expect(text.weight?.value == 700)
        DrawingBoard.restyle(&text, ["style": "rounded", "size": 2, "weight": "normal"])
        #expect(text.style == "title")
        #expect(text.size == 13)
        #expect(text.weight?.value == 400)

        var line = Mark(kind: .line)
        DrawingBoard.restyle(&line, ["width": 50, "dash": true, "brush": "pencil"])
        #expect(line.size == 14)
        #expect(line.dash == .automatic)
        #expect(line.brush == .pencil)
        DrawingBoard.restyle(&line, ["size": 0.1, "dash": false, "brush": "crayon"])
        #expect(line.size == 1)
        #expect(line.dash == nil)
        #expect(line.brush == .pencil)

        var circle = Mark(kind: .circle)
        DrawingBoard.restyle(&circle, ["dash": 6])
        #expect(circle.dash == nil)
        #expect(circle.dashOverride == .length(6))
        DrawingBoard.restyle(&circle, ["dash": "none"])
        #expect(circle.dashOverride == nil)

        var label = Mark(kind: .label3d)
        DrawingBoard.restyle(&label, ["size": 100])
        #expect(label.size == 28)

        var colored = Mark(kind: .line)
        DrawingBoard.restyle(&colored, ["color": "mint"])
        #expect(colored.tone == "mint")
    }

    @Test func aRestyledClosedShapeIsDashedAndNamedSo() throws {
        let script = try program { p in
            try p.run("circle(300, 300, 40);") { try $0.circle(300, 300, 40) }
            try p.run("restyle('p1', {dash: true});") { try $0.restyle("p1", ["dash": true]) }
        }
        let board = script.drawnWhole()
        #expect(board.masks(of: 0).count > 1)
        #expect(DrawingStateText.label(of: board.mark(0)!) == "circle ink dashed")
    }

    @Test func aRepaintKeepsItsSeedAndLiftsTheOld() throws {
        var canvas = makeCanvas()
        try canvas.circle(300, 300, 40, ["tone": "blue"])
        try canvas.recolor("m0", "mint")
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        let first = try #require(board.draw(0, now: 0, pace: 1).painted)
        let result = board.draw(1, now: 5, pace: 1)
        let edit = try #require(result.edit)
        let repaint = try #require(edit.painted.first)
        #expect(repaint.masks[0].centreline == first.masks[0].centreline)
        // Repaint at 0.55: the stroke lifts 0.08 after the new stroke ends.
        guard case .unpaint(_, _, let nodes, let at, let duration, _) = edit.motions[0] else {
            Issue.record("unpaint")
            return
        }
        #expect(nodes == first.nodes.map(\.id))
        #expect(duration == 0.08)
        // A paced edit starts at now + 0.02.
        let scaled = first.masks[0].penDuration * 0.55
        #expect(near(at, 0.02 + scaled, 1e-9))
        #expect(near(edit.duration, scaled + 0.08, 1e-9))
    }

    @Test func aRepaintedTextKeepsItsNudgeAndCrossFades() throws {
        var canvas = makeCanvas()
        try canvas.text(100, 100, "first words")
        try canvas.text(100, 100, "second words")
        try canvas.recolor("m1", "mint")
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        let second = try #require(board.draw(1, now: 1, pace: 1).painted)
        let nudge = try #require(second.nodes[0].textNode?.nudge)
        let result = board.draw(2, now: 3, pace: 1)
        #expect(textNode(board.nodes(of: 1))?.nudge == nudge)
        guard case .unpaint(_, _, _, let at, let duration, _)? = result.edit?.motions.first else {
            Issue.record("unpaint")
            return
        }
        #expect(at < 0.1)
        #expect(duration >= 0.2)
    }

    @Test func glidesUseTheMotionCurve() throws {
        var canvas = makeCanvas()
        try canvas.rect(100, 100, 50, 50)
        try canvas.move("m0", 10, 20)
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        let result = board.draw(1, now: 2, pace: 0.8)
        guard case .glide(let items, _, let duration, let curve)? = result.edit?.motions.first else {
            Issue.record("glide")
            return
        }
        #expect(near(duration, 0.4))
        #expect(curve == CubicBezier(0.455, 0.03, 0.515, 0.955))
        #expect(items[0].from == .identity)
        #expect(items[0].to == MarkTransform(k: 1, tx: 10, ty: 20))
        #expect(board.mark(0)?.xf == MarkTransform(k: 1, tx: 10, ty: 20))
    }

    @Test func aMarkMovedBeforeItIsDrawnPaintsThere() throws {
        var canvas = makeCanvas()
        try canvas.move("m1", 10, 20)
        try canvas.rect(100, 100, 50, 50)
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        let painted = try #require(board.draw(1, now: 1, pace: 1).painted)
        #expect(painted.nodes.allSatisfy { $0.transform == nil })
        #expect(board.mark(0)?.result?.ok == false)
    }

    @Test func scaleClampsAndClusters() throws {
        let script = try program { p in
            try p.run("rect(100, 100, 50, 50);") { try $0.rect(100, 100, 50, 50) }
            try p.run("rect(800, 500, 50, 50);") { try $0.rect(800, 500, 50, 50) }
            try p.run("scale('m0, m1', 99);") { try $0.scale("m0, m1", 99) }
        }
        let board = script.drawnWhole()
        // Far apart: each grows about its own centre, clamped to 4.
        #expect(board.mark(0)?.xf?.k == 4)
        #expect(board.mark(1)?.xf?.k == 4)
        let a = board.box(0)!, b = board.box(1)!
        #expect(Double(a.centre.x) < Double(b.centre.x))
        #expect(near(a.width, 204 * 1, 8))
    }

    @Test func growingStopsAtWhatFits() throws {
        let script = try program { p in
            try p.run("rect(10, 10, 1000, 400);") { try $0.rect(10, 10, 1000, 400) }
            try p.run("scale('p1', 4);") { try $0.scale("p1", 4) }
        }
        let board = script.drawnWhole()
        let k = try #require(board.mark(0)?.xf?.k)
        #expect(k > 1 && k < 2)
    }

    @Test func startOverUndrawsEverythingBeforeIt() throws {
        let script = try program { p in
            p.run("say('One.');") { $0.say("One.") }
            try p.run("line([[10, 10], [100, 100]]);") { try $0.line(pts([[10, 10], [100, 100]])) }
            try p.run("text(100, 100, 'x');") { try $0.text(100, 100, "x") }
            try p.run("startOver();") { try $0.startOver() }
            try p.run("circle(500, 300, 30);") { try $0.circle(500, 300, 30) }
        }
        let board = script.drawnWhole()
        #expect(!board.isDrawn(0))
        #expect(!board.isDrawn(1))
        #expect(board.isDrawn(3))
        #expect(board.lastChangeDescription == "everything (startOver)")
        #expect(board.mark(2)?.result?.touched == ["m0", "m1"])
    }

    @Test func startOverOnAnEmptyCardDoesNothing() throws {
        var canvas = makeCanvas()
        try canvas.startOver()
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        board.arrive(canvas.marks[0])
        #expect(board.marks[0].estimate == 0.02)
        let result = board.draw(0, now: 0, pace: 1)
        #expect(result.edit?.ok == true)
        #expect(result.edit?.touched == [])
        #expect(result.edit?.duration == 0)
    }

    @Test func editsPlanTheLayout() throws {
        let script = try program { p in
            try p.run("rect(100, 100, 200, 100);") { try $0.rect(100, 100, 200, 100) }
            try p.run("text(200, 150, 'first');") { try $0.text(200, 150, "first") }
            try p.run("erase('p1, p2');") { try $0.erase("p1, p2") }
            p.run("step(2);") { $0.step(2) }
            try p.run("rect(150, 120, 200, 100);") { try $0.rect(150, 120, 200, 100) }
        }
        var board = DrawingBoard(config: script.canvas.config, host: script.canvas.host)
        board.program = ProgramText(code: script.code, statements: script.statements)
        for m in script.canvas.marks { board.arrive(m) }
        #expect(board.marks[3].at == CGPoint(x: 150, y: 120))
        #expect(near(board.marks[2].estimate!, 0.45))
    }

    @Test func dropUnreleasedTakesEarlierTurnsMarksForGood() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [10, 0]]))
        try canvas.line(pts([[0, 10], [10, 10]]))
        try canvas.line(pts([[0, 20], [10, 20]]))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        let gone = board.dropUnreleased(keep: 1, upTo: 3) { $0 == 1 }
        #expect(gone == [2])
        #expect(board.marks[2].isDropped && board.marks[2].isSkipped && board.marks[2].isErased)
        #expect(!board.marks[1].isDropped)
    }

    @Test func aWholeReplayOfATurnDropsWhatWasNeverDrawn() throws {
        let script = try program { p in
            try p.run("circle(100, 100, 20);") { try $0.circle(100, 100, 20) }
            try p.run("__turn(2, 1);") { try $0.beginTurn(2, keep: 1) }
            try p.run("erase('p1');") { try $0.erase("p1") }
            try p.run("text(300, 300, 'new text');") { try $0.text(300, 300, "new text") }
        }
        let board = script.drawnWhole()
        #expect(board.marks.count == 4)
        let state = try #require(board.stateText(status: .finished))
        #expect(state.contains("Turn 2, step 1"))
        #expect(state.contains("\"new text\""))
        #expect(!state.contains("circle"))
        #expect(state.hasSuffix("last changed: p1 (erase)"))
    }
}

@Suite("Cards")
struct CardTests {
    private func cardBoard() throws -> DrawingBoard {
        var canvas = makeCanvas()
        try canvas.paper(200, 160, 420, 260, ["title": "Mash bills", "heading": "Corn vs rye", "subtitle": "what changes"])
        try canvas.sources(200, 430, [(domain: "a.com", name: "Aye")])
        return drawn(canvas)
    }

    @Test func cardOpsGolden() throws {
        var board = try cardBoard()
        let card = try #require(board.cards.first)
        #expect(nearBox(card.box, 176, 107.2, 468, 376.4, 1e-9))
        let window = try #require(card.window)
        #expect(window.title == "Mash bills")
        #expect(window.header == 28)
        #expect(window.scale == 1)
        #expect(!window.isZoomed)
        #expect(!window.has3D)

        #expect(board.moveCard(marks: card.marks, dx: 30, dy: 40).moved == card.marks.count)
        let moved = try #require(board.cards.first)
        #expect(nearBox(moved.box, 206, 147.2, 468, 376.4, 1e-9))

        #expect(board.zoomCard(marks: card.marks, to: MarkTransform(k: 1.5, tx: -100, ty: -50)).moved == card.marks.count)
        let zoomed = try #require(board.cards.first)
        #expect(nearBox(zoomed.box, 209, 170.8, 702, 564.6, 1e-9))
        #expect(zoomed.window?.isZoomed == true)
        #expect(zoomed.window?.scale == 1.5)
        #expect(zoomed.window?.header == 42)

        #expect(board.zoomCard(marks: card.marks, to: nil).moved == card.marks.count)
        let back = try #require(board.cards.first)
        #expect(nearBox(back.box, 206, 147.2, 468, 376.4, 1e-9))
        #expect(back.window?.isZoomed == false)
        #expect(back.window?.scale == 1)
    }

    @Test func aZeroMoveDoesNothing() throws {
        var board = try cardBoard()
        #expect(board.moveCard(marks: [0], dx: 0, dy: 0).moved == 0)
    }

    @Test func zoomingBackWithNoSavedTransformSkips() throws {
        var board = try cardBoard()
        #expect(board.zoomCard(marks: [0], to: nil).moved == 0)
    }

    @Test func aMoveGlidesInstantly() throws {
        var board = try cardBoard()
        let result = board.moveCard(marks: [0], dx: 1, dy: 1)
        guard case .glide(_, _, let duration, _)? = result.motions.first else {
            Issue.record("glide")
            return
        }
        #expect(duration == 0.001)
        let zoom = board.zoomCard(marks: [0], to: MarkTransform(k: 2, tx: 0, ty: 0))
        guard case .glide(_, _, let zoomTime, _)? = zoom.motions.first else {
            Issue.record("glide")
            return
        }
        #expect(near(zoomTime, 0.4))
    }

    @Test func touchingCardsMergeAndARideStaysOnTheSmallest() throws {
        var canvas = makeCanvas()
        try canvas.sticky(100, 100, "note")
        try canvas.photo(250, 120, 100, 100, "q", "c")
        try canvas.ring(700, 700, 30, 30)
        let board = drawn(canvas)
        let cards = board.cards
        #expect(cards.count == 1)
        // Pointing marks beside a card stay with the screen.
        #expect(!cards[0].marks.contains(canvas.marks.firstIndex { $0.role == .ring }!))
    }

    @Test func aMovedCardKeepsWhatItCarriedAndNeverMerges() throws {
        var canvas = makeCanvas()
        try canvas.sticky(100, 100, "a")
        try canvas.sticky(500, 500, "b")
        var board = drawn(canvas)
        let before = board.cards
        #expect(before.count == 2)
        _ = board.moveCard(marks: before[0].marks, dx: 400, dy: 400)
        let after = board.cards
        #expect(after.count == 2)
        #expect(Set(after[0].marks + after[1].marks) == Set(before[0].marks + before[1].marks))
    }

    @Test func wordsHangingOverACardRideWithIt() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 200, 200)
        try canvas.text(120, 200, "words on the card")
        try canvas.button(120, 250, "Go", ["ask": "x"])
        let board = drawn(canvas)
        let card = try #require(board.cards.first)
        #expect(card.marks.contains(1))
        #expect(card.marks.contains(2))
    }

    @Test func aTieNeverRides() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 200, 200)
        #expect(try canvas.tie(CGPoint(x: 150, y: 150), to: Box(600, 150, 100, 100)) != nil)
        let board = drawn(canvas)
        #expect(board.cards.first?.marks.contains(1) == false)
    }

    @Test func aFloatingFigureGivesNoCards() throws {
        var canvas = makeCanvas()
        try canvas.standStage(100, 100, 200, 200, ["card": false])
        var board = drawn(canvas)
        #expect(board.cards.isEmpty)
        // keepNotesOnly finds no card with a box: the host clears everything.
        let keep = board.keepNotesOnly(now: 1)
        #expect(keep.kept == 0)
        #expect(keep.dropped == 0)
    }

    @Test func aMedalIsOneCardViaItsHalo() throws {
        var canvas = makeCanvas()
        try canvas.dreamMedal(400, 300, "$1")
        let board = drawn(canvas)
        #expect(board.cards.count == 1)
    }

    @Test func aStageRidesOnlyOnAWindowAndMarksIt3D() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 400, 300)
        try canvas.standStage(120, 150, 200, 200)
        let board = drawn(canvas)
        let card = try #require(board.cards.first)
        #expect(card.marks.contains(1))
        #expect(card.window?.has3D == true)
    }

    @Test func closingACardLeavesItsCountOfInk() throws {
        var canvas = makeCanvas()
        try canvas.sticky(100, 100, "a")
        try canvas.copyText("spot")
        try canvas.tie(CGPoint(x: 800, y: 500), to: Box(100, 100, 170, 170))
        var board = drawn(canvas)
        let card = try #require(board.cards.first)
        let closed = board.closeCard(marks: card.marks, now: 1)
        #expect(closed.closed == card.marks.count)
        // A remaining tie counts as ink; the host spot does not.
        #expect(closed.left == 1)
        #expect(board.visibleCount == 2)
        #expect(board.mark(0)?.isDropped == true)
    }

    @Test func closingAFigureTakesItsParts() throws {
        var part = Mark(kind: .part3d)
        part.stage = "st1"
        part.id = "st1p1"
        var canvas = makeCanvas()
        try canvas.standStage(100, 100, 200, 200, ["card": false])
        try canvas.add(part)
        var board = drawn(canvas)
        #expect(board.closeCard(marks: [0], now: 1).closed == 2)
    }

    @Test func keepNotesKeepsCardsAndWhatIsOnThem() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 300, 300)
        try canvas.text(150, 200, "on card")
        try canvas.ring(700, 300, 50, 50)
        try canvas.text(900, 700, "free words")
        try canvas.tie(CGPoint(x: 900, y: 100), to: Box(100, 100, 300, 300))
        var board = drawn(canvas)
        let visible = board.visibleCount
        let keep = board.keepNotesOnly(now: 1)
        #expect(keep.kept + keep.dropped == visible)
        #expect(board.isDrawn(0))
        #expect(board.isDrawn(1))
        #expect(!board.isDrawn(2))
        #expect(board.marks.last?.role == .tie)
        #expect(board.isDrawn(board.marks.count - 1))
        #expect(!keep.motions.isEmpty)
    }

    @Test func dropPointingLeavesCardsAndFreeSketches() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 300, 300)
        try canvas.ring(150, 150, 50, 50)
        try canvas.ring(700, 300, 50, 50)
        try canvas.line(pts([[800, 500], [900, 500]]))
        try canvas.text(900, 700, "free words")
        var board = drawn(canvas)
        let visible = board.visibleCount
        let result = board.dropPointing(now: 1)
        #expect(result.dropped + result.left == visible)
        // On the card: the ring stays. Off it: the ring and its name go.
        #expect(board.isDrawn(1))
        let outerRing = canvas.marks.lastIndex { $0.role == .ring }!
        #expect(!board.isDrawn(outerRing))
        #expect(board.isDrawn(canvas.marks.lastIndex { $0.kind == .line }!))
        #expect(board.isDrawn(canvas.marks.count - 1))
    }

    @Test func dropPointingWithNoCardsTakesAllPointing() throws {
        var canvas = makeCanvas()
        try canvas.highlight(10, 10, 100, 20)
        var board = drawn(canvas)
        #expect(board.dropPointing(now: 1).dropped == 1)
    }

    @Test func buttonSpotCountsOnlyWords() throws {
        var canvas = makeCanvas()
        try canvas.text(200, 267.4, "Corn is sweeter")
        try canvas.rect(600, 300, 100, 100)
        try canvas.photo(900, 300, 100, 100, "q", "caption words")
        let board = drawn(canvas)
        #expect(board.buttonSpot(box: Box(200, 255, 120, 28), gap: 6) == Box(200, 290, 120, 28))
        #expect(board.buttonSpot(box: Box(600, 300, 100, 28), gap: 0) == Box(600, 300, 100, 28))
        let caption = try #require(canvas.marks.first { $0.text == "caption words" })
        let at = caption.at!
        #expect(board.buttonSpot(box: Box(Double(at.x), Double(at.y), 50, 20), gap: 0) == Box(Double(at.x), Double(at.y), 50, 20))
    }

    @Test func drawnBoxesApplyNudgeAndTransform() throws {
        var canvas = makeCanvas()
        try canvas.text(100, 100, "words")
        try canvas.text(100, 100, "words")
        let board = drawn(canvas)
        let first = board.drawnBox(0)!, second = board.drawnBox(1)!
        #expect(first != second)
        #expect(board.drawnBox(99) == nil)
        #expect(board.box(99) == nil)
    }

    @Test func pendingAndDrawn() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [10, 0]]))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        board.arrive(canvas.marks[0])
        #expect(board.isPending(0))
        #expect(!board.isDrawn(0))
        #expect(board.box(0) != nil)
        _ = board.draw(0, now: 0, pace: 1)
        #expect(!board.isPending(0))
        #expect(board.isDrawn(0))
    }

    @Test func hostSpotsCountAsDrawnButShowNoInk() throws {
        var canvas = makeCanvas()
        try canvas.copyText("x")
        let board = drawn(canvas)
        #expect(board.visibleCount == 1)
        #expect(board.inkCount == 0)
    }
}

@Suite("Parts and state")
struct PartsTests {
    /// The worked sample in. This one reproduces its output.
    private func sample() throws -> ScriptedProgram {
        var p = ScriptedProgram(canvas: makeCanvas())
        p.run("step(1); say(\"First line about the card.\");") {
            $0.step(1)
            $0.say("First line about the card.")
        }
        try p.run("// The mash bill card\nconst a = paper(200, 160, 420, 260, {title: 'Mash bills', heading: 'Corn vs rye', subtitle: 'what changes'});") {
            _ = try $0.paper(200, 160, 420, 260, ["title": "Mash bills", "heading": "Corn vs rye", "subtitle": "what changes"])
        }
        try p.run("text(a.x, a.y + 20, 'Corn is sweeter');") { try $0.text(200, 267.4, "Corn is sweeter") }
        try p.run("button(a.x, a.y + 60, 'Open article', {open: 'https://x.y'});") { try $0.button(200, 307.4, "Open article", ["open": "https://x.y"]) }
        p.run("step(2); say(\"Second line, a sticky and a photo.\");") {
            $0.step(2)
            $0.say("Second line, a sticky and a photo.")
        }
        try p.run("sticky(700, 160, 'note to self', 'mint');") { try $0.sticky(700, 160, "note to self", "mint") }
        var printBox = Box(0, 0, 0, 0)
        try p.run("const p = photo(720, 420, 180, 140, 'eiffel tower', 'Eiffel Tower', {subtitle: 'Paris'});") {
            printBox = try $0.photo(720, 420, 180, 140, "eiffel tower", "Eiffel Tower", ["subtitle": "Paris"]).box
        }
        try p.run("tie([a.x + 200, a.y + 100], p);") { try $0.tie(CGPoint(x: 400, y: 347.4), to: printBox) }
        try p.run("legend(a.x, a.y + 150, [['blue', 'corn'], ['coral', 'rye']]);") { try $0.legend(200, 397.4, [("blue", "corn"), ("coral", "rye")]) }
        try p.run("sources(200, 430, [['techcrunch.com', 'TechCrunch'], ['techcrunch.com', 'x'], ['bbc.co.uk', 'BBC']]);") {
            try $0.sources(200, 430, [(domain: "techcrunch.com", name: "TechCrunch"), (domain: "techcrunch.com", name: "x"), (domain: "bbc.co.uk", name: "BBC")])
        }
        p.run("step(3); say(\"Third line that points.\");") {
            $0.step(3)
            $0.say("Third line that points.")
        }
        try p.run("// the save button\nring(20, 46, 100, 31, 'Save');") { try $0.ring(20, 46, 100, 31, "Save") }
        try p.run("point(60, 500, 'Dot');") { try $0.point(60, 500, "Dot") }
        try p.run("target(300, 600, 100, 30, 'Click me');") { try $0.target(300, 600, 100, 30, "Click me") }
        try p.run("frame(650, 600, 200, 90, 'Area');") { try $0.frame(650, 600, 200, 90, "Area") }
        try p.run("write(100, 680, 'free words');") { try $0.write(100, 680, "free words") }
        try p.run("const flower = (x,y,c) => { circle(x, y, 10, {fill: c, tone: 'ink', size: 2}); circle(x, y, 3, {fill: 'sun', tone: 'ink'}); line([[x, y], [x, y + 30]], {tone: 'leaf'}); };")
        for (x, colour) in [(1000.0, "pink"), (1050.0, "coral")] {
            try p.run("flower(\(Int(x)), 300, '\(colour)');") {
                try $0.circle(x, 300, 10, ["fill": .string(colour), "tone": "ink", "size": 2])
                try $0.circle(x, 300, 3, ["fill": "sun", "tone": "ink"])
                try $0.line(pts([[x, 300], [x, 330]]), ["tone": "leaf"])
            }
        }
        return p
    }

    @Test func theWorkedSample() throws {
        let board = try sample().drawnWhole()
        let state = try #require(board.stateText(status: .finished))
        let lines = state.components(separatedBy: "\n")
        let expected = [
            "Card 1280 x 800 (x right, y down). The drawing is finished.",
            "Helper functions defined by the program (you can call them): flower(x,y,c)",
            "Step 1 · Helpii said: \"First line about the card.\"",
            "  p1 The mash bill card [176,107,468,376]: window \"Mash bills\" grid board (m0) + text title 26 ink \"Corn vs rye\" (m1) + text hand 18 grey \"what changes\" (m2)",
            "  p2 \"Corn is sweeter\" [200,251,141,26]: text hand 20 ink (m3)",
            "  p3 button \"Open article\", left [200,307,0,0]: dot #FFFFFF (m4)",
            "Step 2 · Helpii said: \"Second line, a sticky and a photo.\"",
            "  p4 sticky \"note to self\", top [697,150,175,186]: 6 marks (m5–m10)",
            "  p5 poly + image + text with \"Eiffel Tower\", centre [707,400,209,225]: poly fill #1C1E24 (m11) + poly fill #E9EEF4 (m12) + image ink (m13) + poly fill #A2C7FF (m14) + text hand 18 ink \"Eiffel Tower\" (m15) + text hand 16 grey \"Paris\" (m16)",
            "  p6 tie, centre [400,347,305,126]: arrow #3380FF (m17)",
            "  p7 legend \"blue\", left [200,385,100,20]: 4 marks (m18–m21), also says \"corn\", \"rye\"",
            "  p8 sources \"techcrunch.com\", left [200,442,177,17]: 5 marks (m22–m26), also says \"Sources\", \"TechCrunch\", \"BBC\"",
            "Step 3 · Helpii said: \"Third line that points.\"",
            "  p9 the save button [14,13,111,70]: 8 marks (m27–m34)",
            "  p10 point \"Dot\", left [46,459,47,55]: 9 marks (m35–m43)",
            "  p11 target \"Click me\", bottom-left [350,615,0,0]: dot #FFFFFF (m44)",
            "  p12 frame \"Area\", bottom [646,568,207,125]: 9 marks (m45–m53)",
            "  p13 \"free words\" [100,661,113,31]: text hand 24 #FFFFFF (m54)",
            "  p14 flower \"pink\", right [989,289,22,41]: circle fill pink line ink (m55) + circle fill sun line ink (m56) + line leaf (m57)",
            "  p15 flower \"coral\", right [1039,289,22,41]: circle fill coral line ink (m58) + circle fill sun line ink (m59) + line leaf (m60)",
            "newest part: p15",
        ]
        #expect(lines == expected)
    }

    @Test func theSampleAfterEditsOnASecondTurn() throws {
        var p = ScriptedProgram(canvas: makeCanvas())
        p.run("step(1); say(\"Draw two things.\");") {
            $0.step(1)
            $0.say("Draw two things.")
        }
        try p.run("circle(300, 300, 40, {fill: 'sky', tone: 'blue'});") { try $0.circle(300, 300, 40, ["fill": "sky", "tone": "blue"]) }
        try p.run("text(298, 390, 'Label one');") { try $0.text(298, 390, "Label one") }
        try p.run("rect(600, 300, 100, 60, {tone: 'ink'}); // a box") { try $0.rect(600, 300, 100, 60, ["tone": "ink"]) }
        try p.run("text(858, 503, 'Label two');") { try $0.text(858, 503, "Label two") }
        try p.run("__turn(2, 4);") { try $0.beginTurn(2, keep: 4) }
        p.run("say('Change them.');") { $0.say("Change them.") }
        try p.run("recolor('p1', 'coral');") { try $0.recolor("p1", "coral") }
        try p.run("restyle('p1', {dash: true, width: 6});") { try $0.restyle("p1", ["dash": true, "width": 6]) }
        try p.run("highlight('p2', 'mint');") { try $0.highlight("p2", "mint") }
        try p.run("erase('p3');") { try $0.erase("p3") }
        let board = p.drawnWhole()
        let state = try #require(board.stateText(status: .continued))
        let lines = state.components(separatedBy: "\n")
        #expect(lines[0] == "Card 1280 x 800 (x right, y down). The drawing is complete and fully on screen.")
        #expect(lines[1] == "Turn 1, step 1 · Helpii said: \"Draw two things.\"")
        #expect(lines[2] == "  p1 circle, left [258,258,85,87]: circle fill coral line red dashed (m0)")
        #expect(lines[3] == "  p2 \"Label one\" [298,374,85,26]: text hand 20 ink (m1)")
        #expect(lines[4] == "  p4 \"Label two\" [858,487,85,26]: text hand 20 ink (m3)")
        #expect(lines[5] == "Added by edits:")
        // The path box is Core Graphics' tight one, which puts the band's curve extremes at 372.2 and 402.8.
        #expect(lines[6] == "  x1 coral mark on p2 [292,372,97,31]: highlight mint (m2000)")
        #expect(lines[7] == "newest part: x1 · last changed: p3 (erase)")
    }

    @Test func noMarksMeansNoState() throws {
        let board = DrawingBoard(config: CanvasConfig(width: 100, height: 100))
        #expect(board.stateText(status: .finished) == nil)
    }

    @Test func statusLines() {
        #expect(DrawingStatus.computed(isFinished: true, isDone: false, isPaused: true) == .finished)
        #expect(DrawingStatus.computed(isFinished: false, isDone: true, isPaused: false) == .finished)
        #expect(DrawingStatus.computed(isFinished: false, isDone: true, isPaused: true) == .paused)
        #expect(DrawingStatus.computed(isFinished: false, isDone: false, isPaused: false) == .drawing)
        #expect(DrawingStatus.paused.text == "The drawing is paused partway (more may follow).")
        #expect(DrawingStatus.drawing.text == "The drawing is still in progress.")
    }

    private func describe(_ build: (inout ScriptedProgram) throws -> Void) rethrows -> [DrawingPart] {
        var p = ScriptedProgram(canvas: makeCanvas())
        try build(&p)
        return p.drawnWhole().parts().parts
    }

    @Test func commentsNameParts() throws {
        let parts = try describe { p in
            try p.run("// plan the picture\n// Big tail\ncircle(300, 300, 40); // the end") { try $0.circle(300, 300, 40) }
            try p.run("// Ear\n/* left */\ncircle(400, 300, 10);") { try $0.circle(400, 300, 10) }
        }
        #expect(parts[0].desc == "Big tail: the end")
        #expect(parts[1].desc == "Ear / left")
    }

    @Test func aRunOfStatementsIsOnePart() throws {
        let parts = try describe { p in
            try p.run("rect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
            try p.run("line([[0, 0], [10, 10]]);") { try $0.line(pts([[0, 0], [10, 10]])) }
        }
        #expect(parts.count == 1)
        #expect(parts[0].marks == [0, 1])
        #expect(parts[0].statements.count == 2)
    }

    @Test func aBlankLineStartsANewPart() throws {
        let parts = try describe { p in
            try p.run("rect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
            try p.run("\n\nline([[0, 0], [10, 10]]);") { try $0.line(pts([[0, 0], [10, 10]])) }
        }
        #expect(parts.map(\.marks) == [[0], [1]])
    }

    @Test func eachTextIsItsOwnPart() throws {
        let parts = try describe { p in
            try p.run("for (const w of words) text(0, 0, w);") {
                try $0.text(10, 10, "a")
                try $0.text(10, 40, "b")
            }
        }
        #expect(parts.map(\.marks) == [[0], [1]])
        #expect(parts.map(\.kind) == ["text", "text"])
        #expect(parts[0].desc == "\"a\"")
    }

    @Test func anAssignmentIsNotAPiece() throws {
        let parts = try describe { p in
            try p.run("const p = photo(100, 100, 100, 100, 'q', 'cap');") { _ = try $0.photo(100, 100, 100, 100, "q", "cap") }
        }
        #expect(parts[0].piece == nil)
        #expect(parts[0].desc?.hasPrefix("poly + image + text") == true)
    }

    @Test func aPieceCallIsAPartOfItsOwnWithItsFirstString() throws {
        let parts = try describe { p in
            try p.run("label(10, 10, {a: 'in options'}, \"First words\");") { try $0.label(10, 10, "First words") }
            try p.run("graph(100, 100, 100, 100);") { _ = try $0.graph(100, 100, 100, 100) }
        }
        #expect(parts[0].piece == "label")
        #expect(parts[0].pieceText == "First words")
        #expect(parts[1].piece == "graph")
        #expect(parts[1].desc == "graph, top-left")
    }

    @Test func controlFlowIsNotACall() throws {
        let parts = try describe { p in
            try p.run("for (let i = 0; i < 2; i++) dot(i, i, 3);") {
                try $0.dot(5, 5, 3)
                try $0.dot(6, 6, 3)
            }
        }
        #expect(parts[0].piece == nil)
        #expect(parts[0].statements[0].call == nil)
    }

    @Test func aHighlightIsNamedByTheWordsItSitsBehind() throws {
        let parts = try describe { p in
            try p.run("text(100, 100, 'behind me');") { try $0.text(100, 100, "behind me") }
            try p.run("highlight(90, 80, 120, 30);") { try $0.highlight(90, 80, 120, 30) }
        }
        #expect(parts[1].desc == "highlight behind \"behind me\"")
    }

    @Test func aHeadingOnANoMarkStatementCarriesToTheNextPart() throws {
        let parts = try describe { p in
            try p.run("// The carried name\nconst k = 3;")
            try p.run("rect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
            try p.run("\n\n// Dropped by the blank\nconst j = 3;")
            try p.run("\n\nrect(100, 100, 50, 50);") { try $0.rect(100, 100, 50, 50) }
        }
        #expect(parts[0].desc == "The carried name")
        #expect(parts[1].desc?.hasPrefix("rect") == true)
    }

    @Test func aTailUnderASectionTakesItsName() throws {
        let parts = try describe { p in
            try p.run("// Head\nrect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
            try p.run("rect(100, 100, 50, 50); // left ear") { try $0.rect(100, 100, 50, 50) }
        }
        #expect(parts[1].desc == "Head: left ear")
    }

    @Test func anEditStartsANewPartAndIsNeverInOne() throws {
        let parts = try describe { p in
            try p.run("rect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
            try p.run("erase('zz');") { try $0.erase("zz") }
            try p.run("rect(100, 100, 50, 50);") { try $0.rect(100, 100, 50, 50) }
        }
        #expect(parts.map(\.marks) == [[0], [2]])
    }

    @Test func stepsSplitParts() throws {
        let parts = try describe { p in
            try p.run("rect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
            try p.run("step(2); rect(100, 100, 50, 50);") {
                $0.step(2)
                try $0.rect(100, 100, 50, 50)
            }
        }
        #expect(parts.count == 2)
        #expect(parts[1].step == 2)
    }

    @Test func helpersAreListedFromTheirOffset() throws {
        var p = ScriptedProgram(canvas: makeCanvas())
        try p.run("function a(x) { }")
        try p.run("const b = (y) => y;")
        try p.run("const c = z => z;")
        try p.run("rect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
        var board = DrawingBoard(config: p.canvas.config, host: p.canvas.host)
        board.program = ProgramText(code: p.code, statements: p.statements)
        board.loadWhole(p.canvas.marks)
        #expect(board.parts().helpers == ["a(x)", "b(y)", "c(z)"])
        board.program.helpersFrom = 10_000
        #expect(board.parts().helpers.isEmpty)
    }

    @Test func zones() {
        let z = { (x: Double, y: Double) in PartDescriber.zone(Edges(x, y, x, y), width: 100, height: 100) }
        #expect(z(10, 10) == "top-left")
        #expect(z(50, 10) == "top")
        #expect(z(90, 90) == "bottom-right")
        #expect(z(50, 50) == "centre")
        #expect(z(90, 50) == "right")
    }

    @Test func markLabels() {
        var text = Mark(kind: .text)
        text.style = "title"
        text.size = 26.4
        text.tone = "grey"
        text.weight = 700
        #expect(DrawingStateText.label(of: text) == "text title 26 grey weight 700")
        #expect(DrawingStateText.label(of: Mark(kind: .text)) == "text hand 20 ink")
        var band = Mark(kind: .highlight)
        #expect(DrawingStateText.label(of: band) == "highlight butter")
        band.tone = "mint"
        #expect(DrawingStateText.label(of: band) == "highlight mint")
        var window = Mark(kind: .window)
        #expect(DrawingStateText.label(of: window) == "window plain board")
        window.title = "T"
        window.board = "grid"
        #expect(DrawingStateText.label(of: window) == "window \"T\" grid board")
        #expect(DrawingStateText.label(of: Mark(kind: .dot)) == "dot ink")
        var curve = Mark(kind: .line)
        curve.smooth = true
        #expect(DrawingStateText.label(of: curve) == "curve ink")
        var filled = Mark(kind: .rect)
        filled.fill = "sky"
        #expect(DrawingStateText.label(of: filled) == "rect fill sky line ink")
        filled.outline = false
        #expect(DrawingStateText.label(of: filled) == "rect fill sky")
        var dashed = Mark(kind: .arrow)
        dashed.tone = "blue"
        dashed.dash = .automatic
        #expect(DrawingStateText.label(of: dashed) == "arrow blue dashed")
        var stage = Mark(kind: .stage3d)
        stage.id = "st1"
        #expect(DrawingStateText.label(of: stage) == "3D figure st1")
        var label3 = Mark(kind: .label3d)
        label3.text = "word"
        #expect(DrawingStateText.label(of: label3) == "3D label \"word\"")
        var motion = Mark(kind: .motion3d)
        motion.motion = ["kind": "spin", "target": "st1p2"]
        #expect(DrawingStateText.label(of: motion) == "3D motion spin on st1p2")
        #expect(DrawingStateText.label(of: Mark(kind: .camera3d)) == "3D camera")
        #expect(DrawingStateText.label(of: Mark(kind: .tick3d)) == "3D tick (moves the mechanism each frame)")
    }

    @Test func threeDPartDescriptions() {
        var part = Mark(kind: .part3d)
        part.id = "st1p1"
        part.partKind = "cyl"
        part.params = ["r": 1.234, "h": 2, "from": [0, 0, 0], "to": [0, 1, 0]]
        part.material = ["color": "#FF0000"]
        part.parent = "st1p0"
        #expect(DrawingStateText.label(of: part) == "st1p1 cyl r=1.23 from [0,0,0] to [0,1,0] #FF0000 in st1p0")
        #expect(DrawingStateText.describe3DPart(part, withoutPlace: true) == "cyl r=1.23 #FF0000 in st1p0")
        var named = Mark(kind: .part3d)
        named.partKind = "box"
        named.pos = [1, 2, 3]
        named.rotate3 = [0, 45, 0]
        named.three = true
        named.name = "piston"
        named.material = ["mat": "paint", "tint": "#F2706B"]
        #expect(DrawingStateText.describe3DPart(named, withoutPlace: false) == "piston: box at [1,2,3] rotate [0,45,0] paint coral")
    }

    @Test func runsOfIdenticalLabelsCondense() throws {
        var p = ScriptedProgram(canvas: makeCanvas())
        try p.run("for (const x of xs) dot(x, 100, 4);") {
            for k in 0..<3 { try $0.dot(Double(k * 20), 100, 4) }
        }
        let state = try #require(p.drawnWhole().stateText(status: .finished))
        #expect(state.contains("3× dot ink (m0–m2)"))
    }

    @Test func severalHelperCallsListTheirCalls() throws {
        var p = ScriptedProgram(canvas: makeCanvas())
        try p.run("draw(1);") {
            for k in 0..<3 { try $0.dot(Double(k * 20), 100, 4) }
        }
        try p.run("draw(2);") {
            for k in 0..<3 { try $0.dot(Double(k * 20), 200, 4) }
        }
        let state = try #require(p.drawnWhole().stateText(status: .finished))
        #expect(state.contains("draw(1) (m0–m2) + draw(2) (m3–m5)"))
    }

    @Test func pendingMarksAreHiddenFromTheDrawnList() throws {
        var p = ScriptedProgram(canvas: makeCanvas())
        try p.run("rect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
        try p.run("\n\nrect(100, 100, 50, 50);") { try $0.rect(100, 100, 50, 50) }
        var board = DrawingBoard(config: p.canvas.config, host: p.canvas.host)
        board.program = ProgramText(code: p.code, statements: p.statements)
        for m in p.canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        let state = try #require(board.stateText(status: .drawing))
        #expect(state.contains("p1 "))
        #expect(!state.contains("p2 "))
        let all = board.parts(drawnOnly: false)
        #expect(all.parts[1].pending == 1)
        #expect(all.parts[1].visible == [1])
    }

    /// Past the limit, brief lines; then the oldest parts summed up.
    @Test func longStatesShorten() throws {
        var p = ScriptedProgram(canvas: makeCanvas())
        for k in 0..<300 {
            try p.run("\n\nrect(\(k), 10, 50, 50);") { try $0.rect(Double(k), 10, 50, 50, ["tone": .string("#112233")]) }
        }
        let board = p.drawnWhole()
        let full = try #require(board.stateText(status: .finished, maxChars: nil))
        #expect(full.utf16.count > 12000)
        let short = try #require(board.stateText(status: .finished))
        #expect(short.utf16.count <= 12000)
        #expect(short.contains(" older parts not listed: p1–p"))
        #expect(short.contains("1 mark (m299)"))
    }

    @Test func requestAndPointingAppearWhenGiven() throws {
        var p = ScriptedProgram(canvas: makeCanvas())
        try p.run("rect(10, 10, 50, 50);") { try $0.rect(10, 10, 50, 50) }
        let state = try #require(p.drawnWhole().stateText(status: .none, request: "a  picture", pointed: "p1"))
        #expect(state.hasPrefix("Card 1280 x 800 (x right, y down). Asked for: \"a picture\"."))
        #expect(state.hasSuffix("newest part: p1 · the user is pointing at: p1"))
    }

    @Test func figuresAreListed() throws {
        var p = ScriptedProgram(canvas: makeCanvas())
        try p.run("const fox = scene3d(100, 100, 200, 200, build);") { try $0.standStage(100, 100, 200, 200, ["card": false]) }
        let list = p.drawnWhole().parts()
        #expect(list.figures.map(\.name) == ["fox"])
        #expect(list.figures.map(\.stage) == ["st1"])
        let state = try #require(p.drawnWhole().stateText(status: .finished))
        #expect(state.contains("3D figures (constants in the card's code; extend them and never draw a duplicate): fox is st1 (its parts: st1p1, st1p2, … listed below)"))
    }
}

@Suite("Program analysis")
struct AnalysisTests {
    @Test func actionsInOrder() throws {
        var canvas = makeCanvas()
        canvas.say("One.")
        try canvas.image(1, 2, 3, 4, ["query": "cat"])
        try canvas.text(5, 6, "[a](https://b.c)")
        canvas.say("Two.")
        try canvas.point(100, 100, "Spot")
        try canvas.target(200, 200, 50, 50, "Save")
        try canvas.typeText(1, 1, "typed")
        try canvas.button(300, 300, "Go", ["ask": "x"])
        try canvas.tuckJobs()
        let analysis = ProgramAnalysis(marks: canvas.marks, says: canvas.says)
        #expect(analysis.lines == ["One.", "Two."])
        let rows = analysis.actions
        #expect(rows[0].role == "photo" && rows[0].text == "cat" && rows[0].box == Box(1, 2, 3, 4) && rows[0].line == 0)
        #expect(rows[1].role == "link" && rows[1].text == "https://b.c" && rows[1].line == 0)
        // A point makes two rows, ring and dot.
        #expect(rows[2].role == "point" && rows[2].line == 1 && rows[2].label == "Spot")
        #expect(rows[3].role == "point")
        #expect(rows[4].role == "target" && rows[4].r == 31 && rows[4].box == Box(200, 200, 50, 50))
        #expect(rows[5].role == "type" && rows[5].text == "typed")
        #expect(rows[6].role == "button")
        #expect(rows[7].role == "tourtuck")
        #expect(rows.count == 8)
    }

    @Test func aContinuedTurnSeesOnlyItsMarks() throws {
        var canvas = makeCanvas()
        try canvas.typeText(1, 1, "old")
        canvas.say("New.")
        try canvas.typeText(2, 2, "new")
        let analysis = ProgramAnalysis(marks: canvas.marks, says: canvas.says, turnFirstMark: 1, firstLine: 3)
        #expect(analysis.actions.map(\.text) == ["new"])
        #expect(analysis.firstLine == 3)
    }

    @Test func pointingAndCardLines() throws {
        var canvas = makeCanvas()
        canvas.say("Zero.")
        try canvas.ring(900, 700, 50, 50)
        canvas.say("One.")
        try canvas.paper(100, 100, 300, 300)
        canvas.say("Two.")
        try canvas.ring(150, 150, 50, 50)
        let analysis = ProgramAnalysis(marks: canvas.marks, says: canvas.says)
        #expect(analysis.pointingLines == [0])
        #expect(analysis.cardLines == [1, 2])
    }

    @Test func inkedCountsWhatShows() throws {
        var canvas = makeCanvas()
        try canvas.copyText("x")
        try canvas.line(pts([[0, 0], [1, 1]]))
        let analysis = ProgramAnalysis(marks: canvas.marks, says: [])
        #expect(analysis.marks == 2)
        #expect(analysis.inked == 1)
    }

    @Test func aPictureIsACardOrThreeSketchStrokes() throws {
        var two = makeCanvas()
        try two.line(pts([[0, 0], [1, 1]]))
        try two.line(pts([[0, 0], [1, 1]]))
        #expect(!ProgramAnalysis(marks: two.marks, says: []).picture)
        try two.circle(1, 1, 1)
        #expect(ProgramAnalysis(marks: two.marks, says: []).picture)
        var pointing = makeCanvas()
        for _ in 0..<5 { try pointing.ring(10, 10, 10, 10) }
        try pointing.text(1, 1, "words")
        #expect(!ProgramAnalysis(marks: pointing.marks, says: []).picture)
        var card = makeCanvas()
        try card.paper(0, 0, 10, 10)
        #expect(ProgramAnalysis(marks: card.marks, says: []).picture)
    }

    @Test func warningsAreTheFirstFive() {
        let analysis = ProgramAnalysis(marks: [], says: [], warnings: ["1", "2", "3", "4", "5", "6"])
        #expect(analysis.warnings == ["1", "2", "3", "4", "5"])
    }
}

@Suite("Mark sounds")
struct SoundTests {
    private func sound(_ build: (inout Mark) -> Void, kind: MarkKind = .line, cards: [Edges] = []) -> MarkSound {
        var m = Mark(kind: kind)
        build(&m)
        return MarkSound.of(m, drawnCardBoxes: cards)
    }

    @Test func accents() {
        #expect(sound({ $0.role = .sfx; $0.payload = "ding" }, kind: .dot).events == [MarkSound.Event(id: "ding")])
        #expect(sound({ $0.role = .sfx; $0.payload = "zzz" }, kind: .dot).isEmpty)
    }

    @Test func aNamedSoundPlaysAtZeroAndTapeLate() {
        #expect(sound({ $0.snd = "gel-pop"; $0.outline = false }, kind: .poly).events == [MarkSound.Event(id: "gel-pop", at: 0)])
        #expect(sound({ $0.snd = "tape"; $0.outline = false }, kind: .poly).events == [MarkSound.Event(id: "tape", at: 0.12)])
    }

    @Test func edits() {
        let edit = { (kind: EditKind) -> MarkSound in
            var m = Mark(kind: .edit)
            m.op = EditOp(kind: kind)
            return MarkSound.of(m, drawnCardBoxes: [])
        }
        #expect(edit(.erase).texture == "eraser")
        #expect(edit(.move).events.map(\.id) == ["slide"])
        #expect(edit(.scale).events.map(\.id) == ["slide"])
        #expect(edit(.startOver).events.map(\.id) == ["page-clear"])
        #expect(edit(.highlight).events.map(\.id) == ["highlighter"])
        #expect(edit(.recolor).isEmpty)
    }

    @Test func rolesAndKinds() {
        #expect(sound({ $0.role = .type }, kind: .dot).events.map(\.id) == ["type-keys"])
        #expect(sound({ $0.role = .copy }, kind: .dot).events.map(\.id) == ["copy-tick"])
        #expect(sound({ $0.role = .target }, kind: .dot).events.map(\.id) == ["target-ping"])
        #expect(sound({ $0.role = .button }, kind: .dot).isEmpty)
        #expect(sound({ _ in }, kind: .part3d).events.map(\.id) == ["build-3d"])
        #expect(sound({ _ in }, kind: .highlight).events.map(\.id) == ["highlighter"])
    }

    @Test func textWritesUnlessAPillOrBlank() {
        #expect(sound({ $0.text = "a" }, kind: .text).texture == "writing")
        #expect(sound({ $0.text = "   " }, kind: .text).texture == nil)
        #expect(sound({ $0.text = "a"; $0.role = .label }, kind: .text).texture == nil)
    }

    @Test func strokesAreFeltOrPencilOnACard() {
        let onScreen = sound({ $0.pts = pts([[0, 0], [10, 0]]) })
        #expect(onScreen.texture == "felt")
        let onCard = sound({ $0.pts = pts([[0, 0], [10, 0]]) }, cards: [Edges(-50, -50, 50, 50)])
        #expect(onCard.texture == "pencil")
        let arrow = sound({ $0.pts = pts([[0, 0], [10, 0]]) }, kind: .arrow)
        #expect(arrow.events == [MarkSound.Event(id: "pen-flick", at: -0.04, fromEnd: true)])
        #expect(sound({ $0.outline = false }, kind: .rect).texture == nil)
    }

    @Test func aDrawnMarkCarriesItsSoundAndTiming() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 300, 300)
        try canvas.line(pts([[150, 150], [200, 150]]))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        let paper = board.draw(0, now: 0, pace: 1)
        #expect(paper.sound.events == [MarkSound.Event(id: "paper-place", at: 0)])
        #expect(near(paper.sound.delay, 0.47, 2e-3))
        let line = board.draw(1, now: 2, pace: 1)
        #expect(line.sound.texture == "pencil")
    }

    @Test func startOverEmptiesTheCardBoxes() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 300, 300)
        try canvas.startOver()
        try canvas.line(pts([[150, 150], [200, 150]]))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        _ = board.draw(1, now: 1, pace: 1)
        #expect(board.draw(2, now: 2, pace: 1).sound.texture == "felt")
    }
}
