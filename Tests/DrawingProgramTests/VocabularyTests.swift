import DrawingMarks
import DrawingPacing
import Foundation
import Testing
@testable import DrawingProgram

@Suite struct Structure {
    /// The pieces globals are in scope, and readout returns the figure.
    @Test func piecesGlobalsAndReadoutChain() {
        let ink = value("", "INK")
        #expect(ink?.asString?.hasPrefix("#") == true)
        #expect(value("", "__pt(10)") == .number(10))
        let r = run("const f = figure(100,100,300,300); f.readout({a:1}).view({turn:10}); dot(1,1,2)\n")
        #expect(r.error == nil)
    }

    @Test func widthAndHeightComeFromTheCanvas() {
        #expect(value("", "[W, H, PI]") == [1280, 800, .number(Double.pi)])
    }

    @Test func sayRecordsLinesAtTheNextMarkIndexWithTheirStep() {
        let r = run("step(1); say('a'); line([[0,0],[10,0]]); step(2); say('b'); dot(1,1,2)\n")
        #expect(r.paced.says.map(\.text) == ["a", "b"])
        #expect(r.paced.says.map(\.at) == [0, 1])
        #expect(r.paced.says.map(\.step) == [1, 2])
        #expect(r.marks.map(\.step) == [1, 2])
        #expect(r.marks[0].say == "a")  // The pending say goes on the first non-edit mark after it
    }

    @Test func noMarkCallsAreDirectivesForTheHost() {
        let r = run("plan('p'); seen('s'); noted('n'); lessonTitle('l'); task('t'); line([[0,0],[9,9]]); waitForUser(); onScreen(2)\n")
        #expect(r.marks.count == 1)
        #expect(r.paced.says.isEmpty)
        #expect(r.directives.map(\.name) == ["plan", "seen", "noted", "lessonTitle", "task", "waitForUser", "onScreen"])
        #expect(r.directives.last == ProgramDirective(name: "onScreen", value: 2, at: 1))
        #expect(r.directives[4].value == "t")
    }

    @Test func toneNamesAreBareWords() {
        let r = run("line([[0,0],[9,9]], {tone: leaf})\n")
        #expect(r.marks[0].tone == "leaf")
    }

    @Test func randomIsSeededAndSharedWithMathRandom() {
        // cards: seed 20260925, next = (seed·1664525 + 1013904223) mod 2³²
        var seed: UInt64 = 20_260_925
        func next() -> Double {
            seed = (seed &* 1_664_525 &+ 1_013_904_223) & 0xFFFF_FFFF
            return Double(seed) / 4_294_967_296
        }
        let first = next(), second = next()
        #expect(value("", "[Math.random(), random()]") == [.number(first), .number(second)])
    }

    @Test func helpersDoTheirArithmetic() {
        #expect(value("", "range(3)") == [0, 1, 2])
        #expect(value("", "lerp(2, 4, 0.5)") == 3)
        #expect(value("", "add([1,2],[3,4])") == [4, 6])
        #expect(value("", "sub([3,4],[1,1])") == [2, 3])
        #expect(value("", "mul([1,2],3)") == [3, 6])
        #expect(value("", "mid([0,0],[2,4])") == [1, 2])
        #expect(value("", "along([0,0],[10,0],0.1)") == [1, 0])
        #expect(value("", "dist([0,0],[3,4])") == 5)
        #expect(value("", "perp([0,0],[2,0])") == [0, 1])
        #expect(value("", "floor(1.5) + ceil(1.5) + cbrt(8)") == 5)
    }

    @Test func aNaNCoordinateStaysNaN() {
        let m = run("circle(NaN, 5, 3)\n").marks[0]
        #expect(m.at?.x.isNaN == true)
        #expect(m.at?.y == 5)
    }

    @Test func optionKeysAndFunctionsCrossCleanly() {
        let m = run("rect(1, 2, 3, 4, {tone:'red', zed: 1, fn() {}, gone: undefined, nested: {b: [1, null]}})\n").marks[0]
        #expect(m.tone == "red")
        #expect(m.extra?.fields.map(\.key) == ["zed", "nested"])
    }

    @Test func textKeepsQuotesNewlinesAndAstralCharacters() {
        let text = "he said \"hi\"\n\\ \u{1F600} é"
        let r = run("text(1, 2, \(String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)))\n")
        #expect(r.marks[0].text == text)
    }
}

@Suite struct ReturnValues {
    @Test func primitivesReturnTheirMark() {
        #expect(value("const m = line([[1,2],[3,4]], {tone:'red'})", "[m.do, m.tone, m.pts]") == ["line", "red", [[1, 2], [3, 4]]])
    }

    @Test func paperReturnsItsArea() {
        #expect(value("const a = paper(100, 100, 400, 300, {title:'T'})", "[a.x, a.y, a.w, a.h]") == [100, 100, 400, 300])
        // Top = y + 20 + 26·0.3, then + 32
        let area = value("const a = paper(100, 100, 400, 300, {heading:'H'})", "[a.x, a.y, a.w, a.h]")?.asArray
        #expect(abs((area?[1].asNumber ?? 0) - 159.8) < 1e-9)
        #expect(abs((area?[3].asNumber ?? 0) - 240.2) < 1e-9)
    }

    @Test func photoReturnsABoxAndTiesToIt() {
        let box = value("const p = photo(100, 100, 200, 150, 'golden gate bridge', 'A bridge')", "p.box")
        #expect(box?.asArray?.count == 4)
        let tied = run("const p = photo(100, 100, 200, 150, 'golden gate bridge')\ntie([500, 500], p)\n")
        #expect(tied.error == nil)
        #expect(tied.marks.last?.role == DrawingMarks.MarkRole.tie)
        #expect(tied.marks.first { $0.kind == .image }?.query == "golden gate bridge")
    }

    @Test func labelsAndButtonsReturnBoxes() {
        #expect(value("const b = label(100, 100, 'Name')", "b")?.asArray?.count == 4)
        #expect(value("const b = button(100, 100, 'Open', {open:'https://example.com'})", "b")?.asArray?.count == 4)
        #expect(value("const b = button([100,100,50,20], 'Open', {open:'https://example.com'})", "b")?.asArray?.count == 4)
    }

    @Test func jobTicketReturnsItsBox() {
        let ticket = value("const t = jobTicket(100, 100, {title:'Do', steps:['a','b'], button:'Go', handOff:{task:'x', label:'y'}})", "t")?.asObject
        #expect(ticket?["box"]?.asArray?.count == 4)
    }

    @Test func graphHandleAnswersInDataUnits() {
        let code = "const g = graph(100, 100, 200, 100, {x:[0,10], y:[0,10]})"
        #expect(value(code, "g.box") == [100, 100, 200, 100])
        #expect(value(code, "[g.x(5), g.y(5)]") == [200, 150])
        #expect(value(code, "g.at(0, 10)") == [100, 100])
    }

    @Test func aPlottedFunctionRunsInJavaScriptAndAnchorsComeBack() {
        let code = """
        const g = graph(100, 100, 200, 100, {x:[0,10], y:[0,10]})
        const a = g.plot(u => u, {tone:'blue', samples: 10})
        const b = g.line([0,10],[10,0],{tone:'red'})
        const c = g.cross(a, b)
        const p = g.point(c, {label:'here'})
        const moved = g.shift(a, 1, 0)
        """
        #expect(value(code, "c") == [5, 5])
        #expect(value(code, "p") == [200, 150])
        #expect(value(code, "p.data") == [5, 5])
        #expect(value(code, "a.y(5)") == 5)
        #expect(value(code, "a.at(5)") == [200, 150])
        #expect(value(code, "[a.tone, b.tone, moved.data[0]]") == ["blue", "red", [1, 0]])
    }

    @Test func aPlotFunctionThatThrowsStopsTheStatement() {
        let r = run("const g = graph(100, 100, 200, 100)\ng.plot(() => { throw new Error('boom') })\ndot(1,1,1)\n")
        #expect(r.error?.contains("boom") == true)
        #expect(!r.marks.contains { $0.kind == .dot })
    }

    @Test func badGraphInputWarnsAndReturnsNull() {
        let r = run("const g = graph(100, 100, 200, 100)\nnoted(String(g.plot(3))); g.shift(null); g.cross(null, 1); g.point(null, 1)\n")
        #expect(r.directives[0].value == "null")
        #expect(r.paced.warnings.contains("graph: plot() takes a function or a list of [x, y] points"))
        #expect(r.paced.warnings.contains("graph: shift() works only on a line from plot() or line()"))
        #expect(r.paced.warnings.contains("graph: cross() takes two lines"))
        #expect(r.paced.warnings.contains("graph: point() received no point (did cross() return one?)"))
    }

    @Test func timelineHandleGivesPlacesAndSlots() {
        let code = "const t = timeline(100, 300, 600, [[2000,'a'],[2010,'b',true],[2020,'c']])"
        #expect(value(code, "t.events.length") == 3)
        #expect(value(code, "t.start") == [100, 300])
        #expect(value(code, "t.end") == [700, 300])
        #expect(value(code, "t.at(2010)[1]") == 300)
        #expect(value(code, "t.slot(9)") == .null)
        #expect(value(code, "typeof t.slot(0).cx") == "number")
    }

    @Test func everyListedVocabularyNameIsBound() {
        // Minus `step`, `say` and friends covered above.
        let names = [
            "label", "tag", "point", "target", "hover", "frame", "ring", "ink", "inkCircle", "write", "num", "underline", "connect", "trace", "check", "cross",
            "strike", "scroll", "cheer", "highlight", "photo", "tie", "source", "sources", "typeText", "copyText", "openPage", "button", "handOff", "sfx", "paper",
            "sticky", "receipt", "clipping", "legend", "tourJob", "tuckJobs", "showNotch", "fadeAway", "nextQuestions", "spotlight", "jobTicket", "dreamMedal",
            "line", "curve", "circle", "ellipse", "rect", "poly", "path", "text", "arrow", "dot", "image", "molecule", "graph", "timeline", "figure", "scene3d",
            "erase", "recolor", "restyle", "move", "moveTo", "scale", "startOver", "__turn", "__inkBoxes", "clearOfFigures",
        ]
        let list = names.map { "'\($0)'" }.joined(separator: ",")
        #expect(value("", "[\(list)].filter(n => typeof globalThis[n] !== 'function')") == [])
    }

    @Test func piecesPushMarksWithTheirRoles() {
        let r = run("""
        point(10,10,'here')
        target(50,50,20,20,'click')
        hover(60,60,10,'rest')
        frame(70,70,100,100,'area')
        ring(70,70,100,20,'loop')
        write(5,5,'words')
        num(9,9,1)
        underline(1,1,20)
        connect([0,0],[9,9],{label:'c'})
        trace([[0,0],[9,9]],{label:'t'})
        check(1,1)
        cross(2,2)
        strike(1,1,9)
        scroll(1,1,'down','more')
        typeText(1,1,'hello')
        copyText('x')
        openPage('https://example.com')
        handOff({task:'t', label:'l', helpii:'c'})
        sfx('ding')
        cheer(1,1)

        """)
        #expect(r.error == nil)
        let roles = Set(r.marks.compactMap(\.role?.rawValue))
        for role in ["point", "target", "hover", "frame", "ring", "num", "underline", "connect", "trace", "check", "cross", "strike", "scroll", "type", "copy", "open", "handoff", "sfx", "cheer"] {
            #expect(roles.contains(role), "missing \(role)")
        }
    }

    @Test func editsMakeEditMarksWithResolvedIds() {
        let r = run("erase('p3'); recolor(4, 'red'); restyle(['p1','p2'], {size:3}); move('m1', 2, 'x'); moveTo('m2', 1, 2); scale('m3', 2); highlight('p1', {color:'sun'}); highlight(1,2,3,4); startOver()\n")
        let ops = r.marks.compactMap(\.op)
        #expect(ops.map(\.kind) == [.erase, .recolor, .restyle, .move, .moveTo, .scale, .highlight, .startOver])
        #expect(ops[1].target == .single("p4"))
        #expect(ops[2].target == .list(["p1", "p2"]))
        #expect(ops[3].dx == 2 && ops[3].dy == 0)  // Non-numeric → 0
        #expect(r.marks.contains { $0.kind == .highlight })
        #expect(r.marks.filter { $0.kind == .edit }.count == 8)
    }
}
