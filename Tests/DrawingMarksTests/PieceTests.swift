import CoreGraphics
import Foundation
import Testing
@testable import DrawingMarks

@Suite("Card pieces")
struct CardPieceTests {
    @Test func paperGolden() throws {
        var canvas = makeCanvas(unit: 1.125)
        let area = try canvas.paper(200, 160, 420, 260, ["title": "Mash bills", "heading": "Corn vs rye", "subtitle": "what changes"])
        let window = canvas.marks[0]
        #expect(window.kind == .window)
        #expect(nearPoint(window.at, 178.667, 113.778, 5e-4))
        #expect(near(window.w!, 462.667, 5e-4))
        #expect(near(window.h!, 327.556, 5e-4))
        #expect(near(window.header!, 24.889, 5e-4))
        #expect(near(window.pad!, 21.333, 5e-4))
        #expect(window.inner == Box(200, 160, 420, 260))
        #expect(window.board == "grid")
        #expect(window.bg == "#EFF2F6")
        #expect(window.tint == "#0F7FFF")
        #expect(window.tintAlpha == 0.08)
        #expect(window.title == "Mash bills")
        #expect(window.role == .paper)
        #expect(window.snd == "paper-place")
        #expect(canvas.marks[1].at == CGPoint(x: 200, y: 180))
        #expect(canvas.marks[1].style == "title")
        #expect(canvas.marks[1].size == 26)
        #expect(canvas.marks[2].at == CGPoint(x: 200, y: 210))
        #expect(canvas.marks[2].size == 18)
        #expect(canvas.marks[2].tone == "grey")
        #expect(near(area.y, 247.4, 1e-9))
        #expect(near(area.h, 172.6, 1e-9))
        #expect(area.x == 200)
        #expect(area.w == 420)
    }

    @Test func paperTitleFallsBackToAShortHeading() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 300, 200, ["heading": "Five words is still fine"])
        #expect(canvas.marks[0].title == "Five words is still fine")
        var long = makeCanvas()
        try long.paper(100, 100, 300, 200, ["heading": "Six words here is too long"])
        #expect(long.marks[0].title == "")
    }

    @Test func paperBoardChoices() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 300, 200, ["board": "dots"])
        try canvas.paper(100, 100, 300, 200, ["grid": false])
        try canvas.paper(100, 100, 300, 200, ["board": "nope"])
        #expect(canvas.marks.map(\.board) == ["dots", "plain", "grid"])
        #expect(canvas.boards.count == 3)
    }

    @Test func paperAreaFloorsAtForty() throws {
        var canvas = makeCanvas()
        let area = try canvas.paper(100, 100, 300, 50, ["heading": "h"])
        #expect(area.h == 40)
        var bare = makeCanvas()
        let open = try bare.paper(100, 100, 300, 50)
        #expect(open.y == 100)
        #expect(open.h == 50)
    }

    @Test func aWindowKeepsOnScreenByLosingMargin() throws {
        var canvas = makeCanvas()
        try canvas.paper(5, 5, 100, 100)
        #expect(canvas.marks[0].at == CGPoint(x: 2, y: 2))
        #expect(canvas.marks[0].w == 127)
        #expect(canvas.marks[0].h == 5 + 100 + 24 - 2.0)
    }

    @Test func aWindowTitleIsCleanedAndCut() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 100, 100, ["title": .string("  a   b  " + String(repeating: "c", count: 80))])
        #expect(canvas.marks[0].title?.hasPrefix("a b c") == true)
        #expect(JS.length(canvas.marks[0].title!) == 60)
    }

    @Test func stickyGolden() throws {
        var canvas = makeCanvas(unit: 1.125)
        try canvas.sticky(700, 160, "note to self", "mint")
        #expect(canvas.marks.count == 6)
        let sheet = canvas.marks[2]
        #expect(nearPoint(sheet.pts?[0], 697.085, 163.018, 5e-4))
        #expect(sheet.fill == "#BFEFCF")
        #expect(sheet.snd == "sticky-press")
        let words = canvas.marks[5]
        #expect(words.at == CGPoint(x: 716, y: 200))
        #expect(words.fit == TextFit(138, 120))
        #expect(words.baseline == "alphabetic")
        #expect(words.rot == -2)
    }

    @Test func stickyLayers() throws {
        var canvas = makeCanvas()
        try canvas.sticky(100, 100, "x", "#ABCDEF", ["size": 100, "tilt": 0, "textSize": 16])
        let m = canvas.marks
        #expect(m[0].fill == "ink" && m[0].fillAlpha == 0.07 && m[0].together == true && m[0].role == .paper && m[0].wash == false)
        #expect(nearPoint(m[0].pts?[0], 100, 103))
        #expect(m[1].fillAlpha == 0.08)
        #expect(nearPoint(m[1].pts?[0], 100, 101))
        #expect(m[2].fill == "#ABCDEF" && m[2].fillAlpha == 1)
        #expect(nearList(m[2].pts, [[100, 100], [200, 100], [200, 176], [176, 200], [100, 200]]))
        // The fold keeps the wash and has no role.
        #expect(m[3].fill == "ink" && m[3].fillAlpha == 0.12 && m[3].role == nil && m[3].wash == nil)
        #expect(nearList(m[3].pts, [[176, 200], [200, 176], [180, 180]]))
        #expect(m[4].snd == "tape" && m[4].fill == "#A2C7FF" && m[4].fillAlpha == 0.8)
        #expect(m[5].size == 16)
    }

    @Test func tapeHasTornEnds() throws {
        var canvas = makeCanvas()
        try canvas.tape(100, 100, 40, 20, degrees: 0)
        #expect(nearList(canvas.marks[0].pts, [[80, 110], [82.5, 105], [80, 100], [82.5, 95], [80, 90], [117.5, 90], [120, 95], [117.5, 100], [120, 105], [117.5, 110]]))
    }

    @Test func photoGolden() throws {
        var canvas = makeCanvas(unit: 1.125)
        let result = try canvas.photo(720, 420, 180, 140, "eiffel tower", "Eiffel Tower", ["subtitle": "Paris"])
        #expect(canvas.marks.count == 6)
        let image = canvas.marks[2]
        #expect(image.kind == .image)
        #expect(nearPoint(image.at, 719.170, 420.014, 5e-4))
        #expect(near(image.r!, 0.889, 5e-4))
        #expect(image.rot == -2)
        #expect(image.role == .photo)
        #expect(image.query == "eiffel tower")
        let caption = canvas.marks[4]
        #expect(nearPoint(caption.at, 812.366, 581.559, 5e-4))
        #expect(near(caption.size!, 18.144, 5e-4))
        #expect(near(caption.fit!.width, 180, 1e-9))
        #expect(near(caption.fit!.height, 34.56, 1e-9))
        let subtitle = canvas.marks[5]
        #expect(nearPoint(subtitle.at, 813.150, 603.988, 5e-4))
        #expect(subtitle.size == 16)
        #expect(near(subtitle.fit!.width, 169.2, 1e-9))
        #expect(subtitle.fit!.height == 32)
        #expect(canvas.marks[0].fill == "#1C1E24")
        #expect(canvas.marks[0].fillAlpha == 0.2)
        #expect(canvas.marks[1].fill == "#E9EEF4")
        #expect(canvas.marks[1].snd == "photo-drop")
        #expect(canvas.marks[3].snd == "tape")
        #expect(result.box.x < 720 && result.box.y < 420)
    }

    @Test func photoQueryGrammar() throws {
        var canvas = makeCanvas()
        let query = { (c: inout MarkCanvas, o: MarkOptions, name: String?, caption: String?) throws -> String? in
            try c.photo(100, 100, 100, 100, name, caption, o)
            return c.marks.last { $0.kind == .image }?.query
        }
        #expect(try query(&canvas, [:], "cat", nil) == "cat")
        #expect(try query(&canvas, ["web": true], "cat", nil) == "web: cat")
        #expect(try query(&canvas, ["noPeople": true], "cat", nil) == "nopeople: cat")
        #expect(try query(&canvas, ["from": "https://a.b/c"], "cat", nil) == "page: https://a.b/c :: cat")
        // One page per program: a URL already used falls back to the name.
        #expect(try query(&canvas, ["from": "https://a.b/c", "web": true], "cat", nil) == "web: cat")
        #expect(try query(&canvas, ["from": "ftp://a"], "cat", nil) == "cat")
        #expect(try query(&canvas, ["from": "HTTP://x", "noPeople": true], nil, "cap") == "nopeople: page: HTTP://x :: cap")
    }

    @Test func aPhotoWithoutACaptionPutsItsSubtitleInTheStrip() throws {
        var canvas = makeCanvas()
        try canvas.photo(100, 100, 200, 100, "q", nil, ["subtitle": "s", "tilt": 0])
        let subtitle = try #require(canvas.marks.last)
        let strip = 200 * 0.24
        #expect(nearPoint(subtitle.at, 200, 100 + 100 + strip * 0.62, 1e-9))
    }

    @Test func receiptLayout() throws {
        var canvas = makeCanvas()
        try canvas.receipt(100, 100, "Things", ["a", "b"])
        let window = canvas.marks[0]
        #expect(window.inner == Box(100, 100, 240, 108))
        #expect(window.board == "plain")
        #expect(canvas.boards.isEmpty)
        #expect(canvas.marks[1].at == CGPoint(x: 100, y: 124))
        #expect(canvas.marks[1].fit == TextFit(240, 28))
        #expect(canvas.marks[2].text == "1. a")
        #expect(canvas.marks[2].at == CGPoint(x: 100, y: 154))
        #expect(canvas.marks[3].text == "2. b")
        #expect(canvas.marks[3].at == CGPoint(x: 100, y: 184))
        #expect(canvas.marks[3].size == 19)
        #expect(canvas.marks[3].place == nil)
    }

    @Test func clippingLayout() throws {
        var canvas = makeCanvas()
        try canvas.clipping(100, 100, 200, "Fact", "Body", "nyt.com")
        #expect(canvas.marks[0].title == "nyt.com")
        #expect(canvas.marks[0].inner == Box(100, 100, 200, 130))
        #expect(canvas.marks[1].at == CGPoint(x: 100, y: 124))
        #expect(canvas.marks[2].at == CGPoint(x: 100, y: 152))
        #expect(canvas.marks[2].fit == TextFit(200, 74))
        #expect(canvas.marks[2].style == "body")
        #expect(canvas.marks[2].baseline == "alphabetic")
        #expect(canvas.boards.isEmpty)
    }

    @Test func legendGolden() throws {
        var canvas = makeCanvas(unit: 1.125)
        let width = try canvas.legend(200, 397.4, [("blue", "corn"), ("coral", "rye")])
        #expect(canvas.marks.count == 4)
        #expect(nearPoint(canvas.marks[0].at, 205, 392.9, 1e-9))
        #expect(canvas.marks[0].r == 5)
        #expect(canvas.marks[0].role == .key)
        #expect(canvas.marks[0].fill == "blue")
        #expect(nearPoint(canvas.marks[2].at, 267.2, 392.9, 1e-9))
        #expect(canvas.marks[1].at == CGPoint(x: 217, y: 397.4))
        #expect(nearPoint(canvas.marks[3].at, 279.2, 397.4, 1e-9))
        #expect(canvas.marks[1].tone == "grey")
        #expect(canvas.marks[1].place == false)
        #expect(near(width, 62.2 + 10 + 7 + 3 * 15 * 0.42))
    }

    @Test func legendSkipsEmptyWords() throws {
        var canvas = makeCanvas()
        #expect(try canvas.legend(0, 100, [("mint", nil), ("", "words")], ["size": 20]) > 0)
        #expect(canvas.marks.count == 2)
        #expect(canvas.marks[0].tone == "grey")
        #expect(canvas.marks[0].r == 6)
        var empty = makeCanvas()
        #expect(try empty.legend(0, 100, []) == 0)
    }

    @Test func sourcesUnderABoardGolden() throws {
        var canvas = makeCanvas(unit: 1.125)
        try canvas.paper(200, 160, 420, 260, ["title": "Mash bills", "heading": "Corn vs rye", "subtitle": "what changes"])
        let before = canvas.marks.count
        try canvas.sources(200, 430, [(domain: "techcrunch.com", name: "TechCrunch"), (domain: "https://www.techcrunch.com/x", name: "dup"), (domain: "bbc.co.uk", name: "BBC")])
        let m = Array(canvas.marks[before...])
        #expect(m.count == 5)
        #expect(nearPoint(m[0].at, 200, 450.433, 5e-4))
        #expect(m[0].text == "Sources")
        #expect(nearPoint(m[1].at, 254.22, 439.773, 5e-3))
        #expect(m[1].w == 12)
        #expect(near(m[1].r!, 1.778, 5e-4))
        #expect(m[1].query == "favicon: techcrunch.com")
        #expect(m[1].role == .source)
        #expect(nearPoint(m[2].at, 271.22, 450.433, 5e-3))
        #expect(m[2].text == "TechCrunch")
        #expect(nearPoint(m[3].at, 341.82, 439.773, 5e-3))
        #expect(nearPoint(m[4].at, 358.82, 450.433, 5e-3))
        #expect(m[4].text == "BBC")
        for mark in m {
            #expect(mark.onWindow == CGPoint(x: 200, y: 160))
            #expect(near(mark.sourceLine!, 450.433, 5e-4))
            #expect(mark.sourceSize == 13)
        }
    }

    @Test func loneSourcesSitOnAPlateGolden() throws {
        var canvas = makeCanvas()
        try canvas.sources(50, 700, [(domain: "a.com", name: "Aye"), (domain: "b.com", name: "Bee"), (domain: "a.com", name: "dup")])
        let m = canvas.marks
        #expect(m.count == 7)
        #expect(m[0].role == .source)
        #expect(m[0].fillAlpha == 0.08)
        #expect(m[1].role == .paper)
        #expect(m[1].sourcePlate == true)
        #expect(m[1].fill == "#EFF2F6")
        #expect(m[2].text == "Sources")
        #expect(nearPoint(m[2].at, 50, 700, 1e-9))
        #expect(nearPoint(m[3].at, 104, 689, 0.5))
        #expect(m[4].text == "Aye")
        #expect(nearPoint(m[4].at, 121, 700, 0.5))
        #expect(nearPoint(m[5].at, 154, 689, 0.5))
        #expect(m[6].text == "Bee")
        #expect(nearPoint(m[6].at, 171, 700, 0.5))
        #expect(ProgramAnalysis(marks: m, says: []).picture == false)
    }

    @Test func hiddenLoneSourcesDrawNothing() throws {
        var canvas = makeCanvas(host: CanvasHost(hidesLoneSources: true))
        try canvas.sources(50, 700, [(domain: "a.com", name: "Aye")])
        #expect(canvas.marks.isEmpty)
    }

    @Test func noSitesDrawNothing() throws {
        var canvas = makeCanvas()
        try canvas.sources(50, 700, [(domain: "", name: "x"), (domain: nil, name: nil)])
        #expect(canvas.marks.isEmpty)
    }

    @Test func sourcesPickTheBoardTheyAreUnder() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 200, 100)
        try canvas.paper(600, 100, 200, 100)
        try canvas.sources(150, 150, [(domain: "a.com", name: nil)])
        #expect(canvas.marks[2].onWindow == CGPoint(x: 100, y: 100))
        // Far from both: the nearest board.
        try canvas.sources(790, 780, [(domain: "b.com", name: "B")])
        #expect(canvas.marks[5].onWindow == CGPoint(x: 600, y: 100))
    }

    @Test func sourcesWrapByMaxWidth() throws {
        var canvas = makeCanvas()
        try canvas.sources(50, 300, [(domain: "a.com", name: "Aaaaaaaa"), (domain: "b.com", name: "Bbbbbbbb")], ["maxWidth": 100])
        let lines = Set(canvas.marks.filter { $0.kind == .text }.map { Double($0.at!.y) })
        #expect(lines.count >= 2)
    }

    @Test func sourceCredit() throws {
        var canvas = makeCanvas(unit: 2)
        let mark = try canvas.source(50, 100, "https://www.bbc.co.uk/news?x=1", "BBC", ["tone": "red"])
        #expect(canvas.marks[0].query == "favicon: bbc.co.uk")
        #expect(canvas.marks[0].at == CGPoint(x: 50, y: 100 - 15 * 0.82))
        #expect(canvas.marks[0].w == 14)
        #expect(canvas.marks[0].r == 1)
        #expect(mark.at == CGPoint(x: 50 + 14 + 6, y: 100))
        #expect(mark.tone == "red")
        #expect(mark.place == false)
        var bare = makeCanvas()
        let words = try bare.source(50, 100, "", "No site")
        #expect(bare.marks.count == 1)
        #expect(words.at == CGPoint(x: 50, y: 100))
    }

    @Test func hostNames() {
        #expect(MarkCanvas.hostName(" HTTPS://WWW.Example.com/a?b ") == "example.com")
        #expect(MarkCanvas.hostName("bbc.co.uk") == "bbc.co.uk")
        #expect(MarkCanvas.hostName(nil) == "")
    }

    @Test func tieGeometry() throws {
        var canvas = makeCanvas()
        let b = Box(400, 100, 100, 100)
        let mark = try #require(try canvas.tie(CGPoint(x: 100, y: 150), to: b))
        // cx 450, cy 150; dx −350, reach = (50+6)/350 = 0.16.
        #expect(nearPoint(mark.pts?[1], 450 - 350 * 0.16, 150, 1e-9))
        #expect(mark.bend == .amount(22))
        #expect(mark.size == 2.5)
        #expect(mark.taper == 1)
        #expect(mark.glow == nil)
        #expect(mark.head == 8)
        #expect(mark.headAngle == 0.5)
        #expect(mark.tone == "#3380FF")
        #expect(mark.role == .tie)
        #expect(mark.tieTo == TieTarget(box: b, gap: 6, pad: 8))
    }

    @Test func aTieFromInsideOrTheCentreIsNothing() throws {
        var canvas = makeCanvas()
        #expect(try canvas.tie(CGPoint(x: 450, y: 150), to: Box(400, 100, 100, 100)) == nil)
        #expect(try canvas.tie(CGPoint(x: 410, y: 150), to: Box(400, 100, 100, 100)) == nil)
        #expect(canvas.marks.isEmpty)
    }

    @Test func aTieKeepsItsRoleAgainstOverrides() throws {
        var canvas = makeCanvas()
        let mark = try #require(try canvas.tie(CGPoint(x: 100, y: 150), to: Box(400, 100, 100, 100), ["role": "ring", "tone": "coral", "bend": 0.1]))
        #expect(mark.role == .tie)
        #expect(mark.tone == "coral")
        #expect(mark.bend == .amount(0.1))
    }

    /// Once only, the start snaps to the real end of the row.
    @Test func aTieSnapsToTheEndOfItsRow() throws {
        var canvas = makeCanvas()
        try canvas.text(100, 150, "a row of words")
        try canvas.tie(CGPoint(x: 400, y: 150), to: Box(600, 100, 100, 100))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        _ = board.draw(1, now: 1, pace: 1)
        let tie = board.marks[1]
        let rowEnd = 100 + 14 * 20 * 0.47 // the words' measured end
        #expect(near(Double(tie.pts![0].x), rowEnd + 8, 1e-9))
        #expect(tie.isTied)
    }

    @Test func aTieIgnoresWordsPastItsTarget() throws {
        var canvas = makeCanvas()
        try canvas.text(650, 150, "beyond")
        try canvas.tie(CGPoint(x: 400, y: 150), to: Box(600, 100, 100, 100))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        _ = board.draw(1, now: 1, pace: 1)
        #expect(board.marks[1].pts?[0] == CGPoint(x: 400, y: 150))
    }

    /// A mark past a window's padding pushes that side out.
    @Test func aWindowGrowsToHoldItsMarks() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 200, 100)
        try canvas.text(120, 300, "a row well below the writing area")
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        let original = board.mark(0)
        #expect(original?.h == 176)
        // Too far below to belong: the window stays as it was.
        let result = board.draw(1, now: 1, pace: 1)
        #expect(result.windowUpdates.isEmpty)
        #expect(board.mark(0)?.h == 176)
    }

    @Test func aRowJustPastTheBottomGrowsTheWindow() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 200, 100)
        let bottom = 100.0 + 100 + 24
        try canvas.text(120, bottom + 30, "row")
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(0, now: 0, pace: 1)
        let result = board.draw(1, now: 1, pace: 1)
        let update = try #require(result.windowUpdates.first)
        // The words' box ends at top + 26 under the stub metrics; the padding of 24 stays around them.
        let textBottom = bottom + 30 - 16 + 26
        #expect(near(update.box.y + update.box.h, textBottom + 24, 1e-9))
        #expect(board.mark(0)?.h == update.box.h)
        guard case .window(let node)? = board.nodes(of: 0).first?.content else {
            Issue.record("a window")
            return
        }
        #expect(node.box == update.box)
    }

    @Test func creditsLineUpWithTheContentAndGoUnderIt() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 400, 100)
        // Its top is within 48 of the card's bottom and it overlaps widely, so it belongs: left 140, bottom 214 + 26.
        try canvas.text(140, 230, "indented content")
        try canvas.sources(100, 400, [(domain: "a.com", name: "A")])
        let board = drawn(canvas)
        let line = try #require(board.marks.first { $0.text == "Sources" })
        #expect(line.isAligned)
        #expect(near(line.sourceLine!, 233.1, 1e-9))
        #expect(near(Double(line.at!.x), 140, 1e-9))
        // lineTop = 233.1 − 13·0.82 = 222.44, gap 24, so the line drops 240 + 24 − 222.44.
        #expect(near(Double(line.at!.y), 233.1 + 41.56, 1e-9))
    }

    @Test func aStageOnACardMakesItsBoardPlain() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 400, 300)
        let stage = try canvas.standStage(120, 150, 200, 200)
        #expect(stage.id == "st1")
        #expect(stage.ink == "#30333A")
        #expect(canvas.marks[0].board == "plain")
        let mark = try #require(canvas.marks.last)
        #expect(mark.kind == .stage3d)
        #expect(mark.cardWindow == Box(100, 100, 400, 300))
        #expect(mark.camera == ["tilt": 15, "fov": 35, "spin": 0.7])
        #expect(canvas.stageBoxes == [Box(120, 150, 200, 200)])
    }

    @Test func aStageOnABusyScreenGetsAWindowOfItsOwn() throws {
        var canvas = makeCanvas(host: CanvasHost(busyFor: { _, _, _, _ in 0.5 }))
        try canvas.standStage(300, 200, 200, 200, ["title": "T"])
        #expect(canvas.marks.count == 2)
        #expect(canvas.marks[0].kind == .window)
        #expect(canvas.marks[0].board == "plain")
        #expect(canvas.marks[0].title == "T")
        #expect(canvas.boards == [Box(300, 200, 200, 200)])
        #expect(canvas.marks[1].ink == "#30333A")
    }

    @Test func aFloatingStageTakesTheScreensInk() throws {
        var canvas = makeCanvas(host: CanvasHost(inkFor: { _, _, _, _ in "#15171C" }, figuresFloat: { true }))
        try canvas.paper(100, 100, 400, 300)
        try canvas.standStage(120, 150, 200, 200, ["card": true, "tilt": 200, "spin": 9])
        #expect(canvas.marks.count == 2)
        #expect(canvas.marks[1].ink == "#15171C")
        #expect(canvas.marks[1].cardWindow == nil)
        #expect(canvas.marks[1].camera == ["tilt": 80, "fov": 35, "spin": 2])
    }

    @Test func aPaperPieceStepsOffAFigure() throws {
        var canvas = makeCanvas()
        try canvas.standStage(100, 100, 200, 200, ["card": false])
        try canvas.sticky(120, 120, "x")
        // Nearest free spot beside the figure: below, right or left of it by gap 10.
        let sheet = canvas.marks[3]
        #expect(canvas.warnings.contains("shifted a paper piece clear of a 3D figure"))
        #expect(!sheet.pts!.contains { Double($0.x) > 100 && Double($0.x) < 300 && Double($0.y) > 100 && Double($0.y) < 300 })
    }
}

@Suite("Tour pieces")
struct TourPieceTests {
    @Test func jobTicketGolden() throws {
        var canvas = makeCanvas()
        let result = try canvas.jobTicket(100, 100, ["title": "Your 8-bar mashup", "steps": ["listen to both", "match the tempo", "pick the lead and more"], "time": "10 min", "photo": "Ableton Live", "web": true, "color": "sky", "handOff": ["task": "t"]])
        #expect(canvas.marks.count == 12)
        let stub = canvas.marks[2]
        #expect(stub.fill == "#CFE6FF")
        #expect(stub.pts?.first == CGPoint(x: 192, y: 100))
        #expect(stub.pts?.last == CGPoint(x: 192, y: 222))
        let image = try #require(canvas.marks.first { $0.kind == .image })
        #expect(image.at == CGPoint(x: 113, y: 110))
        #expect(image.w == 66)
        #expect(image.h == 66)
        #expect(image.query == "web: Ableton Live")
        let steps = try #require(canvas.marks.first { $0.text?.hasPrefix("I'll") == true })
        #expect(steps.text == "I'll listen to both \u{00B7} match the tempo")
        #expect(steps.at == CGPoint(x: 210, y: 162))
        #expect(steps.fit == TextFit(188, 40))
        #expect(result.button == Box(214, 206.5, 174, 31))
        #expect(result.box == Box(100, 100, 310, 122))
        let button = try #require(canvas.marks.last)
        #expect(button.role == .button)
        #expect(button.box == Box(214, 206.5, 174, 31))
    }

    @Test func jobTicketLayers() throws {
        var canvas = makeCanvas()
        let result = try canvas.jobTicket(100, 100, ["title": "T", "time": "1h"])
        let m = canvas.marks
        #expect(m[0].fill == "ink" && m[0].fillAlpha == 0.12)
        #expect(nearPoint(m[0].pts?[0], 100 + 310 - 12 + 1, 105, 1e-9))
        #expect(m[1].fill == "#FFFDF7" && m[1].snd == "paper-place")
        #expect(m[2].fill == "#BFEFCF")
        #expect(m[3].tone == "ink" && m[3].size == 1.8 && m[3].fillAlpha == 0 && m[3].fill == nil && m[3].outline == nil)
        #expect(m[4].tone == "grey" && m[4].size == 1.6 && m[4].dash == .automatic && m[4].smooth == false && m[4].role == nil)
        #expect(m[4].pts == pts([[192, 110], [192, 212]]))
        #expect(result.button == nil)
        let time = try #require(m.first { $0.style == "caps" })
        #expect(time.size == 12)
        #expect(time.at == CGPoint(x: 146, y: 210))
        #expect(time.fit == TextFit(82, 16))
    }

    /// The time line asks for 12 and paints at the floor of 13, given metrics whose box fits its 16-unit row.
    @Test func theTimeLineRisesToTheFloor() throws {
        var canvas = makeCanvas(host: CanvasHost(textMeasure: LineBoxMeasure(heightPerSize: 1.2)))
        try canvas.jobTicket(100, 100, ["title": "T", "time": "1h"])
        let board = drawn(canvas)
        let i = canvas.marks.firstIndex { $0.style == "caps" }!
        #expect(textNode(board.nodes(of: i))?.description.size == 13)
        #expect(board.report.warnings.contains { $0.contains("text size 12 is too small to read, used 13") })
    }

    /// Under the stub's 1.3 line box, 16.9 overflows the row, so one 8% shrink takes it to 11.96, printed to one
    /// decimal.
    @Test func aFitCanShrinkBelowTheFloor() throws {
        var canvas = makeCanvas()
        try canvas.jobTicket(100, 100, ["title": "T", "time": "1h"])
        let board = drawn(canvas)
        let i = canvas.marks.firstIndex { $0.style == "caps" }!
        #expect(textNode(board.nodes(of: i))?.description.size == 12)
    }

    @Test func stepsDropFromTheEnd() throws {
        var canvas = makeCanvas()
        try canvas.jobTicket(100, 100, ["title": "T", "steps": ["a.", "b..", "c", "d"]])
        #expect(canvas.marks.last?.text == "I'll a \u{00B7} b \u{00B7} c")
    }

    @Test func everyIconDraws() throws {
        let counts: [String: Int] = ["search": 2, "reviews": 4, "page": 5, "people": 4, "mail": 3, "chart": 4, "list": 7, "map": 2, "code": 3, "calendar": 7, "chat": 3, "spark": 1]
        for (icon, count) in counts {
            var canvas = makeCanvas()
            try canvas.jobTicket(100, 100, ["title": "T", "icon": .string(icon)])
            // shadow, ticket, stub, edge, perforation, then the icon, then the title.
            #expect(canvas.marks.count == 5 + count + 1)
        }
        var unknown = makeCanvas()
        try unknown.jobTicket(100, 100, ["title": "T", "icon": "nope"])
        #expect(unknown.marks.count == 5 + 1 + 1)
        #expect(unknown.marks[5].pts?.count == 8)
    }

    @Test func aSearchIconMatchesTheTable() throws {
        var canvas = makeCanvas()
        try canvas.jobTicket(100, 100, ["title": "T", "icon": "search"])
        let cx = 146.0, cy = 149.0
        #expect(nearPoint(canvas.marks[5].at, cx - 40 * 0.12, cy - 40 * 0.12, 1e-9))
        #expect(near(canvas.marks[5].r!, 12, 1e-9))
        #expect(canvas.marks[5].size == 2.4)
        #expect(nearPoint(canvas.marks[6].pts?[0], cx + 4, cy + 4, 1e-9))
        #expect(canvas.marks[6].size == 3.2)
    }

    @Test func dreamMedalGolden() throws {
        var canvas = makeCanvas()
        let result = try canvas.dreamMedal(400, 300, "$1", ["caption": "from a stranger"])
        let m = canvas.marks
        #expect(m.count == 9)
        #expect(m[0].r == 104)
        #expect(m[0].fill == "#FFF6D6")
        #expect(m[0].role == .paper)
        #expect(m[1].r == 104)
        #expect(m[1].dash == .automatic)
        #expect(m[2].kind == .path)
        #expect(m[3].at == CGPoint(x: 402, y: 305))
        #expect(m[4].r == 62)
        #expect(m[4].fill == "sun")
        #expect(m[4].snd == "sparkle")
        #expect(m[5].r == 52)
        #expect(m[5].tone == "#B7791F")
        #expect(m[6].at == CGPoint(x: 400, y: 318))
        #expect(m[6].size == 54)
        #expect(m[6].fit == TextFit(100, 70))
        #expect(m[7].pts?[0] == CGPoint(x: 293.5, y: 376))
        #expect(m[8].at == CGPoint(x: 400, y: 396))
        #expect(m[8].fit == TextFit(175, 28))
        #expect(m[8].tone == "#FFFFFF")
        #expect(result.box == Box(296, 196, 208, 246))
    }

    @Test func aMedalRimIsSolidBecauseOnlyARestyleDashesAClosedShape() throws {
        var canvas = makeCanvas()
        try canvas.dreamMedal(400, 300, "$1")
        let board = drawn(canvas)
        #expect(board.masks(of: 1).count == 1)
    }

    @Test func medalBigTextSizes() throws {
        var canvas = makeCanvas()
        try canvas.dreamMedal(400, 300, "10K")
        #expect(canvas.marks.last?.size == 40)
        #expect(canvas.marks.last?.at == CGPoint(x: 400, y: 312))
        var long = makeCanvas()
        try long.dreamMedal(400, 300, "Longer")
        #expect(long.marks.last?.size == 30)
    }

    @Test func spotlightGolden() throws {
        var canvas = makeCanvas()
        let result = try canvas.spotlight()
        let m = canvas.marks[0]
        #expect(m.d == "M0,0 L1280,0 L1280,800 L0,800 Z")
        #expect(m.fill == "#0B0D11")
        #expect(m.fillAlpha == 0.84)
        #expect(m.role == .stage)
        #expect(m.snd == "whoosh")
        #expect(m.outline == false)
        #expect(m.wash == false)
        #expect(result.box == Box(0, 0, 0, 0))
    }

    @Test func aSpotlightHoleIsReversed() throws {
        var canvas = makeCanvas()
        let result = try canvas.spotlight(Box(100, 100, 200, 80), ["pad": 4, "r": 0, "alpha": 0.5])
        #expect(result.box == Box(96, 96, 208, 88))
        let d = try #require(canvas.marks[0].d)
        #expect(d.hasPrefix("M0,0 L1280,0 L1280,800 L0,800 Z M"))
        #expect(d.hasSuffix(" Z"))
        #expect(canvas.marks[0].fillAlpha == 0.5)
    }

    @Test func tourMarksAreInvisibleSpots() throws {
        var canvas = makeCanvas()
        try canvas.tourJob(["title": "t", "pitch": "p"])
        try canvas.tourJob("only title")
        try canvas.tuckJobs()
        try canvas.showNotch()
        try canvas.showNotch(["apps": true])
        try canvas.fadeAway()
        try canvas.nextQuestions([["a", "plan"], ["text": "b", "ask": "asked"], "c", ["plan": "none"]])
        let m = canvas.marks
        #expect(m.allSatisfy { $0.isHostSpot && $0.at == CGPoint(x: 6, y: 2) && $0.r == 0.1 && $0.tone == "#FFFFFF" })
        #expect(m.map(\.role) == [.tourJob, .tourJob, .tourTuck, .tourNotch, .tourNotch, .tourFade, .tourAsks])
        #expect(m[0].payload == "{\"title\":\"t\",\"pitch\":\"p\"}")
        #expect(m[1].payload == "{\"title\":\"only title\"}")
        #expect(m[2].payload == "tuck")
        #expect(m[3].payload == "notch")
        #expect(m[4].payload == "apps")
        #expect(m[5].payload == "fade")
        #expect(m[6].payload == "[{\"text\":\"a\",\"plan\":\"plan\"},{\"text\":\"b\",\"plan\":\"asked\"},{\"text\":\"c\",\"plan\":\"\"}]")
    }
}

@Suite("Screen pieces")
struct ScreenPieceTests {
    @Test func aPillIsSixLayersAndItsWords() throws {
        var canvas = makeCanvas()
        let box = try #require(try canvas.label(100, 100, "Save"))
        #expect(box == Box(100, 100, 51, 23))
        let m = canvas.marks
        #expect(m.count == 7)
        #expect(m.prefix(6).allSatisfy { $0.outline == false && $0.wash == false && $0.role == .label })
        #expect(m[0].fill == "#1C1E24" && m[0].fillAlpha == 0.1 && m[0].together == true && m[0].snd == "gel-pop")
        #expect(nearPoint(m[0].pts?[0], 100 + 51 - 11.5, 101, 1e-9))
        #expect(m[1].fill == "#221898" && m[1].fillAlpha == 1)
        #expect(nearPoint(m[1].pts?[0], 99 + 53 - 12.5, 99, 1e-9))
        #expect(m[2].fill == "#A2D2F7")
        #expect(m[3].fill == "#A2C7FF" && m[3].pts?.count == 22)
        #expect(m[4].fill == "#EDF4FF" && m[4].fillAlpha == 0.75)
        #expect(m[5].fill == "#FFFFFF" && m[5].fillAlpha == 0.6 && m[5].together == false)
        let words = m[6]
        #expect(words.at == CGPoint(x: 125.5, y: 100 + 23 * 0.68))
        #expect(words.style == "ui")
        #expect(words.weight?.value == 600)
        #expect(words.size == 12)
        #expect(words.tone == "#15171C")
        #expect(words.anchor == .middle)
        #expect(words.fit == TextFit(39, 23))
        #expect(words.place == false)
        #expect(words.role == .label)
    }

    @Test func pillSizesFollowPoints() throws {
        var canvas = makeCanvas(unit: 2)
        let box = try #require(try canvas.label(100, 100, "Pill"))
        #expect(canvas.marks.last?.size == 6)
        #expect(box.h == JS.round(6 * 1.9))
    }

    @Test func theGelSoundFollowsTheRole() throws {
        var canvas = makeCanvas()
        try canvas.label(0, 0, "a", ["role": "cheer"])
        #expect(canvas.marks[0].snd == "boing")
        try canvas.gel(0, 0, 10, 10, role: .num)
        #expect(canvas.marks[7].snd == "badge-pop")
        try canvas.gel(0, 0, 10, 10, role: .button)
        #expect(canvas.marks[13].snd == "button-appear")
    }

    @Test func anEmptyLabelDrawsNothing() throws {
        var canvas = makeCanvas()
        #expect(try canvas.label(0, 0, "   ") == nil)
        #expect(try canvas.label(0, 0, nil) == nil)
        #expect(canvas.marks.isEmpty)
    }

    @Test func aPillOnAPillStepsDownThenUp() throws {
        var canvas = makeCanvas()
        let a = try #require(try canvas.label(100, 100, "A"))
        let b = try #require(try canvas.label(100, 100, "A"))
        #expect(b.y == a.y + a.h + 4)
        let c = try #require(try canvas.label(100, 100, "A"))
        #expect(c.y == a.y + 2 * (a.h + 4))
        let d = try #require(try canvas.label(100, 100, "A"))
        #expect(d.y == a.y + 3 * (a.h + 4))
        let e = try #require(try canvas.label(100, 100, "A"))
        #expect(e.y == a.y - (a.h + 4))
    }

    @Test func aMiddleAnchoredPillCentres() throws {
        var canvas = makeCanvas()
        let box = try #require(try canvas.label(640, 100, "Save", ["anchor": "middle"]))
        #expect(box.x == 640 - 25.5)
    }

    @Test func aPillIsClampedToTheCanvas() throws {
        var canvas = makeCanvas()
        let box = try #require(try canvas.label(1270, 790, "Save"))
        #expect(box == Box(1280 - 4 - 51, 800 - 4 - 23, 51, 23))
    }

    @Test func ringNamingGolden() throws {
        var calm = makeCanvas()
        try calm.ring(300, 110, 100, 30, "Save")
        let words = try #require(calm.marks.last)
        #expect(nearPoint(words.at, 321.5, 93.64, 1e-9))

        var busy = makeCanvas(host: CanvasHost(busyFor: { _, y, _, _ in y < 100 ? 0.5 : 0 }))
        try busy.ring(300, 110, 100, 30, "Save")
        let moved = try #require(busy.marks.last)
        #expect(nearPoint(moved.at, 321.5, 164.64, 1e-9))
    }

    @Test func ringMarksAndRadius() throws {
        var canvas = makeCanvas()
        try canvas.ring(300, 110, 100, 30)
        let line = canvas.marks[0]
        #expect(line.kind == .line)
        #expect(line.pts?.count == 30)
        #expect(line.bow == "pen")
        #expect(line.taper == 0)
        #expect(line.size == 3.5)
        #expect(line.glow == GlowSpec(opacity: 0.65, radius: 12))
        #expect(line.role == .ring)
        #expect(line.tone == "#3380FF")
        #expect(canvas.marks.count == 1)
        #expect(canvas.marked == [Box(296, 106, 108, 38)])
    }

    /// The spot order, and cost = busy + 0.004·k +.
    @Test func nameSpotsAreTriedInOrder() throws {
        // Only the row beside the box is calm: spots 0 and 1 cost more than spot 2.
        var canvas = makeCanvas(host: CanvasHost(busyFor: { _, y, _, _ in y == 128.5 ? 0 : 1 }))
        let box = try #require(try canvas.nameMark(Box(300, 120, 100, 40), "Save"))
        // Right middle: (bx+bw+gap, midY).
        #expect(box == Box(405, 128.5, 51, 23))
    }

    @Test func aNearSpotBeatsACalmerFarOneByItsPenalty() throws {
        // Spot 1 slightly busy: 0.015 is still under the 0.02 far-ring penalty, but above 0.004·k for spot 2.
        var canvas = makeCanvas(host: CanvasHost(busyFor: { _, y, _, _ in y < 100 ? 0.015 : 0 }))
        let box = try #require(try canvas.nameMark(Box(300, 120, 100, 40), "Save"))
        #expect(box.y == 120 + 40 + 5)
    }

    @Test func nameMarkAvoidsOtherMarkedBoxes() throws {
        var canvas = makeCanvas()
        // Spot 0 would be [300,92,51,23], which overlaps this box. Spot 1 is free.
        try canvas.nameMark(Box(300, 80, 100, 20), nil)
        let box = try #require(try canvas.nameMark(Box(300, 120, 100, 40), "Save"))
        #expect(box.y == 165)
        #expect(canvas.marked.count == 2)
    }

    @Test func anEmptyNameOnlyRecordsTheBox() throws {
        var canvas = makeCanvas()
        #expect(try canvas.nameMark(Box(1, 2, 3, 4), "  ") == nil)
        #expect(canvas.marked == [Box(1, 2, 3, 4)])
        #expect(canvas.marks.isEmpty)
    }

    @Test func noFreeSpotFallsBackToTheClampedFirst() throws {
        var canvas = makeCanvas()
        let box = try #require(try canvas.nameMark(Box(0, 0, 1280, 800), "Save"))
        #expect(box.x == 4 && box.y == 4)
    }

    @Test func pointRingsAndDots() throws {
        var canvas = makeCanvas()
        try canvas.point(200, 200, "Spot")
        let m = canvas.marks
        #expect(m.count == 9)
        #expect(m[0].kind == .circle && m[0].r == 12 && m[0].wobble == 0.4 && m[0].role == .point && m[0].label == "Spot" && m[0].tone == "#3380FF")
        #expect(m[1].kind == .dot && m[1].r == 3 && m[1].fill == "#3380FF" && m[1].role == .point)
    }

    @Test func targetsAreHostDrawnSpots() throws {
        var canvas = makeCanvas()
        try canvas.target(300, 200, 80, 30, "Save")
        let boxed = canvas.marks[0]
        #expect(boxed.isHostSpot)
        #expect(boxed.at == CGPoint(x: 340, y: 215))
        #expect(boxed.ring == 21)
        #expect(boxed.box == Box(300, 200, 80, 30))
        #expect(boxed.label == "Save")
        #expect(boxed.role == .target)
        try canvas.target(x: 10, y: 20, r: nil, name: "Old")
        #expect(canvas.marks[1].ring == 22)
        #expect(canvas.marks[1].box == nil)
        try canvas.hover(x: 10, y: 20, r: 5)
        #expect(canvas.marks[2].ring == 5)
        #expect(canvas.marks[2].role == .hover)
        #expect(canvas.marked.isEmpty)
    }

    /// `frame(650,600,200,90,'Area')` at unit 1.125.
    @Test func frameGolden() throws {
        var canvas = makeCanvas(unit: 1.125)
        try canvas.frame(650, 600, 200, 90, "Area")
        let tint = canvas.marks[0]
        let box = try #require(tint.marquee)
        #expect(near(box.x, 647.333, 5e-4))
        #expect(near(box.y, 597.333, 5e-4))
        #expect(near(box.w, 205.333, 5e-4))
        #expect(near(box.h, 95.333, 5e-4))
        #expect(near(box.radius, 7.111, 5e-4))
        #expect(tint.fill == "#3380FF" && tint.fillAlpha == 0.07 && tint.outline == false && tint.wash == false && tint.role == .frame)
        let line = canvas.marks[1]
        #expect(line.dash == .length(8 / 1.125))
        #expect(near(line.dashGap!, 4.444, 5e-4))
        #expect(line.smooth == false)
        #expect(line.wobble == 0)
        #expect(line.marquee == box)
        #expect(line.pts?.count == 29)
        #expect(line.pts?.first == line.pts?.last)
        #expect(line.label == "Area")
        #expect(canvas.marks.count == 9)
    }

    @Test func frameRadiusRules() throws {
        var bar = makeCanvas()
        try bar.frame(100, 100, 300, 30)
        #expect(bar.marks[0].marquee?.radius == 18)
        var given = makeCanvas()
        try given.frame(100, 100, 200, 100, nil, ["r": 20])
        #expect(given.marks[0].marquee?.radius == 23)
        var plain = makeCanvas()
        try plain.frame(100, 100, 200, 100)
        #expect(plain.marks[0].marquee?.radius == 8)
    }

    @Test func inkMergesTheScreenPen() throws {
        var canvas = makeCanvas()
        let plain = try canvas.ink(pts([[0, 0], [10, 0]]))
        #expect(plain.kind == .line)
        #expect(plain.size == 3.5)
        #expect(plain.taper == 0)
        let curved = try canvas.ink(pts([[0, 0], [10, 0], [20, 5]]), ["curve": true, "tone": "coral"])
        #expect(curved.smooth == true)
        #expect(curved.tone == "coral")
        let arrow = try canvas.ink(pts([[0, 0], [10, 0]]), ["arrow": true, "head": 3])
        #expect(arrow.kind == .arrow)
        #expect(arrow.head == 3)
        #expect(arrow.extra == nil)
    }

    @Test func inkLabelsNameTheMiddlePoint() throws {
        var canvas = makeCanvas()
        try canvas.ink(pts([[100, 100], [200, 100], [300, 100]]), ["label": "mid"])
        #expect(canvas.marked == [Box(200 - 22, 100 - 11.5, 44, 23)])
    }

    @Test func inkCircleUsesTheScreenPen() throws {
        var canvas = makeCanvas()
        let m = try canvas.inkCircle(10, 10, 5, ["tone": "mint"])
        #expect(m.size == 3.5 && m.tone == "mint" && m.taper == 0)
    }

    @Test func writeAsksTheScreenForItsInk() throws {
        var canvas = makeCanvas(host: CanvasHost(inkFor: { x, y, w, h in x == 40 && y == 76 && w == 120 && h == 30 ? "#15171C" : "#FFFFFF" }))
        try canvas.write(100, 100, "abcdefghij", ["anchor": "middle"])
        #expect(canvas.marks[0].tone == "#15171C")
        #expect(canvas.marks[0].size == 24)
        #expect(canvas.marks[0].style == "hand")
        try canvas.write(100, 200, "x", ["tone": "coral"])
        #expect(canvas.marks[1].tone == "coral")
    }

    @Test func numBadges() throws {
        var canvas = makeCanvas()
        try canvas.num(100, 100, "7")
        #expect(canvas.marks.count == 7)
        #expect(canvas.marks[0].snd == "badge-pop")
        let digit = canvas.marks[6]
        let size = 9 * 1.15
        #expect(nearPoint(digit.at, 100, 100 + size * 0.355 + 0.8, 1e-9))
        #expect(digit.size == size)
        #expect(digit.weight?.value == 700)
        #expect(canvas.pills == [Box(91, 91, 18, 18)])
        try canvas.num(200, 100, "11")
        #expect(nearPoint(canvas.marks[13].at, 200 + size * 0.032, 100 + size * 0.355 + 0.8, 1e-9))
    }

    @Test func aBadgeStartingARowSnapsToTheBoardEdge() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 300, 200)
        try canvas.num(100, 150, "1")
        #expect(canvas.pills.last == Box(100, 141, 18, 18))
    }

    @Test func underlineSitsBelowTheLetters() throws {
        var canvas = makeCanvas()
        let m = try canvas.underline(10, 20, 100)
        #expect(m.pts == pts([[10, 23], [110, 23]]))
        #expect(m.size == 3)
        #expect(m.wobble == 0.3)
        #expect(m.smooth == false)
        #expect(m.role == .underline)
    }

    @Test func connectIsABentArrow() throws {
        var canvas = makeCanvas()
        let m = try canvas.connect(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), ["role": "ring"])
        #expect(m.kind == .arrow)
        #expect(m.bend == .amount(0.2))
        #expect(m.role == .connect)
        #expect(m.head == 16)
    }

    @Test func traceFillQuirk() throws {
        var canvas = makeCanvas()
        let m = try canvas.trace(pts([[0, 0], [10, 0], [10, 10]]), ["fill": true])
        // The option spread overwrites the tint with `true`, then deletes it.
        #expect(m.fill == nil)
        #expect(m.fillAlpha == 0.18)
        #expect(m.wash == false)
        #expect(m.smooth == true)
        #expect(m.role == .trace)
    }

    @Test func traceStraightAndNamed() throws {
        var canvas = makeCanvas()
        let m = try canvas.trace(pts([[10, 10], [110, 10], [110, 60]]), ["straight": true, "label": "Region"])
        #expect(m.smooth == false && m.bow == "pen" && m.jitter == 2 && m.wobble == 1)
        #expect(canvas.marked == [Box(10, 10, 100, 50)])
        #expect(m.extra == nil)
    }

    @Test func checkAndCross() throws {
        var canvas = makeCanvas()
        let tick = try canvas.check(100, 100)
        #expect(nearList(tick.pts!, [[92.8, 100], [98.2, 106], [108.4, 92.8]], 1e-9))
        try canvas.cross(200, 200, 20)
        #expect(canvas.marks[1].pts == pts([[190, 190], [210, 210]]))
        #expect(canvas.marks[2].pts == pts([[210, 190], [190, 210]]))
        let strike = try canvas.strike(10, 20, 30)
        #expect(strike.pts == pts([[8, 20], [42, 20]]))
        #expect(strike.size == 3)
    }

    @Test func scrollChevrons() throws {
        var canvas = makeCanvas()
        try canvas.scroll(100, 100)
        #expect(canvas.marks[0].pts == pts([[100, 78], [100, 122]]))
        #expect(canvas.marks[1].pts == pts([[93, 109.9], [100, 116.9], [107, 109.9]]))
        #expect(canvas.marks[1].smooth == false)
        #expect(canvas.marks.last?.text == "scroll down")
        var up = makeCanvas()
        try up.scroll(100, 100, direction: "up", "More")
        #expect(up.marks[0].pts == pts([[100, 122], [100, 78]]))
        #expect(up.marks.last?.text == "More")
    }

    @Test func cheerOncePerProgram() throws {
        var canvas = makeCanvas()
        #expect(try canvas.cheer(100, 100) != nil)
        #expect(canvas.marks.last?.text == "(^_^)v")
        #expect(canvas.marks.last?.role == .cheer)
        #expect(try canvas.cheer(200, 200, "x") == nil)
    }

    /// More than 2000 marks throws.
    @Test func theMarkBudget() throws {
        var canvas = makeCanvas()
        for _ in 0..<2000 { try canvas.dot(1, 1, 1) }
        #expect(throws: MarkProgramError.tooManyMarks) { try canvas.dot(1, 1, 1) }
        #expect(canvas.marks.count == 2000)
        #expect(MarkProgramError.tooManyMarks.description == "too many marks (the limit is 2000)")
    }

    @Test func aMarkTakesItsStepTurnAndCue() throws {
        var canvas = makeCanvas()
        canvas.step(3)
        canvas.say("Hello")
        let first = try canvas.line(pts([[0, 0], [1, 1]]))
        #expect(first.step == 3)
        #expect(first.say == "Hello")
        #expect(first.turn == nil)
        let second = try canvas.line(pts([[0, 0], [1, 1]]))
        #expect(second.say == nil)
        canvas.say("Again")
        let edit = try canvas.erase("p1")
        #expect(edit.say == nil)
        let third = try canvas.dot(1, 1, 1)
        #expect(third.say == "Again")
        #expect(canvas.says.map(\.at) == [0, 2])
        try canvas.beginTurn(2, keep: 1)
        let later = try canvas.dot(1, 1, 1)
        #expect(later.turn == 2)
        #expect(later.step == 1)
        #expect(canvas.says.last?.turn == nil)
        canvas.say("Turn two")
        #expect(canvas.says.last?.turn == 2)
    }

    @Test func optionsOverrideAnything() throws {
        var canvas = makeCanvas()
        let m = try canvas.line(pts([[0, 0], [1, 1]]), ["do": "arrow", "step": 9, "pts": [[5, 5], [6, 6]], "nonsense": 1])
        #expect(m.kind == .arrow)
        #expect(m.step == 9)
        #expect(m.pts == pts([[5, 5], [6, 6]]))
        #expect(m.extra?["nonsense"] == 1)
    }

    @Test func warningsAreDistinctAndCapped() throws {
        var canvas = makeCanvas()
        for k in 0..<60 { canvas.warn("w\(k)") }
        canvas.warn("w0")
        #expect(canvas.warnings.count == 40)
    }

    @Test func capturingReturnsAPiecesMarks() throws {
        var canvas = makeCanvas()
        try canvas.dot(1, 1, 1)
        let result = try canvas.capturing { try $0.label(10, 10, "Pill") }
        #expect(result.marks.count == 7)
        #expect(result.output == Box(10, 10, JS.round(4 * 12 * 0.58 + 22.8), 23))
    }
}

@Suite("Links in text")
struct LinkedTextTests {
    @Test func aMarkdownLinkShowsItsLabel() {
        let t = LinkedText("cited ([best buy](https://bestbuy.com/x)) here")
        #expect(t.text == "cited (best buy) here")
        #expect(t.link == "https://bestbuy.com/x")
    }

    @Test func aLongBareURLIsShortened() {
        let t = LinkedText("see https://www.example.com/a/very/long/path/that/goes/on and more")
        #expect(t.text == "see example.com/… and more")
        #expect(t.link == "https://www.example.com/a/very/long/path/that/goes/on")
    }

    @Test func aShortBareURLStaysButIsLinked() {
        let t = LinkedText("short https://a.co/b")
        #expect(t.text == "short https://a.co/b")
        #expect(t.link == "https://a.co/b")
    }

    @Test func aLongHostWithNoPathShowsHostAlone() {
        let t = LinkedText("https://www.a-very-long-host-name-for-this-test.com/")
        #expect(t.text == "a-very-long-host-name-for-this-test.com")
    }

    @Test func plainTextHasNoLink() {
        let t = LinkedText("nothing here")
        #expect(t.text == "nothing here")
        #expect(t.link == nil)
    }

    @Test func aTextMarkKeepsItsLink() throws {
        var canvas = makeCanvas()
        let m = try canvas.text(1, 2, "[a](https://b.c)")
        #expect(m.text == "a")
        #expect(m.link == "https://b.c")
    }
}

@Suite("Buttons and actions")
struct ActionTests {
    @Test func buttonGolden() throws {
        var canvas = makeCanvas()
        try canvas.text(100, 100, "Words here on the card", ["size": 20])
        #expect(try canvas.button(100, 90, "Go now", ["ask": "why?"]) == Box(100, 127, 91, 31))

        var anchored = makeCanvas()
        #expect(try anchored.button(on: Box(300, 300, 200, 100), "Buy", ["open": "https://x.y"]) == Box(366, 384.5, 68, 31))

        var edge = makeCanvas()
        #expect(try edge.button(1200, 780, "Edge one", ["copy": "c"]) == Box(1170, 765, 106, 31))

        var none = makeCanvas()
        #expect(try none.button(10, 10, "", ["ask": "x"]) == nil)
        #expect(try none.button(10, 10, "Go", [:]) == nil)
        #expect(none.marks.isEmpty)
    }

    @Test func aButtonIsAnInvisibleSpotWithAPayload() throws {
        var canvas = makeCanvas()
        let box = try #require(try canvas.button(100, 100, " Open ", ["open": "https://x.y"]))
        let m = canvas.marks[0]
        #expect(m.isHostSpot)
        #expect(m.role == .button)
        #expect(m.box == box)
        #expect(m.at == CGPoint(x: box.x, y: box.y))
        #expect(m.payload == "{\"text\":\"Open\",\"kind\":\"open\",\"value\":\"https://x.y\"}")
        #expect(canvas.pills == [box])
    }

    @Test func buttonKindsInOrder() throws {
        var canvas = makeCanvas()
        try canvas.button(100, 100, "a", ["copy": "c", "open": "u"])
        try canvas.button(100, 200, "b", ["ask": "q"])
        try canvas.button(100, 300, "c", ["handOff": ["task": "t"]])
        try canvas.button(100, 400, "d", ["card": 1])
        #expect(canvas.marks[0].payload == "{\"text\":\"a\",\"kind\":\"open\",\"value\":\"u\"}")
        #expect(canvas.marks[1].payload == "{\"text\":\"b\",\"kind\":\"ask\",\"value\":\"q\"}")
        #expect(canvas.marks[2].payload == "{\"text\":\"c\",\"kind\":\"handoff\",\"value\":{\"task\":\"t\"}}")
        #expect(canvas.marks[3].payload == "{\"text\":\"d\",\"kind\":\"card\",\"value\":1}")
    }

    @Test func actionMarksSitOnSentinels() throws {
        var canvas = makeCanvas()
        try canvas.typeText(10, 20, "hello")
        try canvas.copyText("copied")
        try canvas.openPage("https://x.y")
        try canvas.handOff(["task": "do", "label": "go"])
        try canvas.handOff("plain")
        try canvas.sfx("ding")
        try canvas.copyText(nil)
        let m = canvas.marks
        #expect(m.allSatisfy { $0.isHostSpot })
        #expect(m[0].at == CGPoint(x: 10, y: 20) && m[0].role == .type && m[0].payload == "hello")
        #expect(m[1].at == CGPoint(x: 2, y: 2) && m[1].role == .copy && m[1].payload == "copied")
        #expect(m[2].at == CGPoint(x: 4, y: 2) && m[2].role == .open)
        #expect(m[3].at == CGPoint(x: 6, y: 2) && m[3].role == .handoff && m[3].payload == "{\"task\":\"do\",\"label\":\"go\"}")
        #expect(m[4].payload == "{\"task\":\"plain\"}")
        #expect(m[5].at == CGPoint(x: 8, y: 2) && m[5].role == .sfx && m[5].payload == "ding")
        #expect(m[6].payload == "")
        #expect(m.allSatisfy { MarkTiming.natural($0) == MarkDuration(dur: 0.25, adv: 0.06) })
    }
}

@Suite("Calling by name")
struct PieceCallTests {
    @Test func aCallReturnsWhatTheProgramGets() throws {
        var canvas = makeCanvas()
        #expect(try canvas.call("label", [10, 10, "Pill"]) == Box(10, 10, 51, 23).asValue)
        #expect(try canvas.call("label", [10, 10, "  "]) == .null)
        let area = try canvas.call("paper", [100, 100, 300, 200])
        #expect(area == ["x": 100, "y": 100, "w": 300, "h": 200])
        let box = try canvas.call("photo", [10, 10, 100, 100, "q", "c"])
        #expect(box.asObject?["box"] != nil)
        #expect(try canvas.call("legend", [0, 100, []]) == 0)
        #expect(try canvas.call("plan", ["anything"]) == .null)
        #expect(try canvas.call("task", ["x"]) == .null)
        #expect(try canvas.call("seen", ["x"]) == .null)
    }

    @Test func anUnknownNameThrows() {
        var canvas = makeCanvas()
        #expect(throws: MarkCanvas.CallError.unknownCall("nope")) { try canvas.call("nope", []) }
    }

    @Test func argumentFormsResolve() throws {
        var canvas = makeCanvas()
        try canvas.call("target", [10, 20, 30, 40, "boxed"])
        #expect(canvas.marks[0].box == Box(10, 20, 30, 40))
        try canvas.call("target", [10, 20, 30, "centre"])
        #expect(canvas.marks[1].ring == 30)
        #expect(canvas.marks[1].label == "centre")
        try canvas.call("hover", [10, 20])
        #expect(canvas.marks[2].ring == 22)
        #expect(canvas.marks[2].role == .hover)
        try canvas.call("highlight", [1, 2, 3, 4, ["tone": "mint"]])
        #expect(canvas.marks[3].kind == .highlight)
        try canvas.call("highlight", ["p1", "mint"])
        #expect(canvas.marks[4].op?.kind == .highlight)
        #expect(canvas.marks[4].op?.options["color"] == "mint")
        try canvas.call("highlight", [["p1", "p2"], ["color": "red"]])
        #expect(canvas.marks[5].op?.target == .list(["p1", "p2"]))
        #expect(canvas.marks[5].op?.options["color"] == "red")
        try canvas.call("spotlight", [["alpha": 0.3]])
        #expect(canvas.marks[6].fillAlpha == 0.3)
        try canvas.call("spotlight", [10, 10, 20, 20])
        #expect(canvas.marks[7].d?.contains(" M") == true)
        try canvas.call("button", [[100, 100, 200, 100], "Buy", ["open": "u"]])
        try canvas.call("button", [["box": [300, 300, 200, 100]], "Buy", ["open": "u"]])
        #expect(canvas.marks[8].box?.y == 200 - 15.5)
        #expect(canvas.marks[9].box?.y == 400 - 15.5)
        try canvas.call("erase", [3])
        #expect(canvas.marks[10].op?.target == .single("p3"))
        try canvas.call("recolor", ["p1", ["fill": "mint"]])
        #expect(canvas.marks[11].op?.options["fill"] == "mint")
        try canvas.call("move", ["p1", 3])
        #expect(canvas.marks[12].op?.dx == 3)
        #expect(canvas.marks[12].op?.dy == 0)
        try canvas.call("__turn", [2, 7])
        #expect(canvas.marks[13].op?.turn == 2)
        #expect(canvas.marks[13].op?.keep == 7)
    }

    @Test func checkTakesItsDefaultSize() throws {
        var canvas = makeCanvas()
        try canvas.call("check", [100, 100])
        #expect(nearPoint(canvas.marks[0].pts?[0], 100 - 12 * 0.6, 100, 1e-9))
    }

    @Test func tieAcceptsABoxOrAPhotoResult() throws {
        var canvas = makeCanvas()
        #expect(try canvas.call("tie", [[100, 150], [400, 100, 100, 100]]) != .null)
        #expect(try canvas.call("tie", [[100, 150], ["box": [400, 100, 100, 100]]]) != .null)
        #expect(try canvas.call("tie", [[450, 150], [400, 100, 100, 100]]) == .null)
        #expect(try canvas.call("tie", [[100, 150], "nothing"]) == .null)
    }

    @Test func everyCallableNameIsAccepted() throws {
        for name in MarkCanvas.callableNames.sorted() {
            var canvas = makeCanvas()
            let args: [MarkValue]
            switch name {
            case "line", "curve", "arrow", "poly", "ink", "trace": args = [[[0, 0], [10, 10], [20, 0]]]
            case "connect": args = [[0, 0], [10, 10]]
            case "tie": args = [[0, 0], [100, 100, 10, 10]]
            case "path": args = ["M0 0 L1 1"]
            case "erase", "recolor", "restyle", "move", "moveTo", "scale": args = ["p1", 1, 1]
            case "sources", "legend": args = [10, 10, [["a.com", "A"]]]
            case "receipt": args = [10, 10, "T", ["a"]]
            case "button": args = [10, 10, "Go", ["ask": "x"]]
            case "molecule": args = ["CCO", 1, 1, 1, 1]
            case "nextQuestions": args = [["a"]]
            case "say": args = ["line"]
            case "step": args = [2]
            case "__turn": args = [2]
            case "startOver", "random", "__inkBoxes", "tuckJobs", "showNotch", "fadeAway", "spotlight", "seen", "noted", "plan", "lessonTitle", "task", "waitForUser", "onScreen": args = []
            case "add", "sub", "mid", "dist", "angle", "perp", "mul", "along", "rotate": args = [[1, 2], [3, 4], 1]
            case "handOff", "tourJob", "copyText", "openPage", "sfx": args = ["x"]
            default: args = [10, 10, 10, 10, "x"]
            }
            #expect(throws: Never.self) { try canvas.call(name, args) }
        }
    }
}

@Suite("Mark fields")
struct MarkFieldTests {
    @Test func optionsMapToTypedFields() {
        let m = Mark(kind: .line, options: [
            "pts": [[0, 0], [1, 1]], "tone": "coral", "size": 3, "smooth": false, "dash": 6, "dashGap": 2, "bend": true, "glow": [0.5, 4], "taper": 0, "brush": "marker", "role": "ring",
            "fit": [100, 20], "weight": "bold", "anchor": "middle", "marquee": [1, 2, 3, 4, 5], "tieTo": [1, 2, 3, 4, 5, 6], "onWindow": [7, 8], "box": [1, 2, 3, 4], "text": 5, "together": true,
        ])
        #expect(m.pts == pts([[0, 0], [1, 1]]))
        #expect(m.tone == "coral")
        #expect(m.size == 3)
        #expect(m.smooth == false)
        #expect(m.dash == .length(6))
        #expect(m.dashGap == 2)
        #expect(m.bend == .automatic)
        #expect(m.glow == GlowSpec(opacity: 0.5, radius: 4))
        #expect(m.taper == 0)
        #expect(m.brush == .marker)
        #expect(m.role == .ring)
        #expect(m.fit == TextFit(100, 20))
        #expect(m.weight?.value == 700)
        #expect(m.anchor == .middle)
        #expect(m.marquee == MarqueeBox(x: 1, y: 2, w: 3, h: 4, radius: 5))
        #expect(m.tieTo == TieTarget(box: Box(1, 2, 3, 4), gap: 5, pad: 6))
        #expect(m.onWindow == CGPoint(x: 7, y: 8))
        #expect(m.box == Box(1, 2, 3, 4))
        #expect(m.text == "5")
        #expect(m.together == true)
    }

    @Test func nullClearsAField() {
        var m = Mark(kind: .line, options: ["glow": [0.5, 4], "tone": "red", "dash": true])
        m.apply(["glow": .null, "tone": .null, "dash": false])
        #expect(m.glow == nil)
        #expect(m.tone == nil)
        #expect(m.dash == nil)
    }

    @Test func badValuesLeaveAFieldEmpty() {
        let m = Mark(kind: .line, options: ["glow": [1], "brush": "crayon", "anchor": "left", "fit": 3, "at": "x"])
        #expect(m.glow == nil)
        #expect(m.brush == nil)
        #expect(m.anchor == nil)
        #expect(m.fit == nil)
        #expect(m.at == nil)
    }

    @Test func aFitWithOneNumberHasNoHeightLimit() {
        let m = Mark(kind: .text, options: ["fit": [100]])
        #expect(m.fit?.width == 100)
        #expect(m.fit?.height == .infinity)
    }

    @Test func aMarkRoundTripsThroughItsValue() throws {
        var canvas = makeCanvas()
        try canvas.frame(100, 100, 200, 100, "Area")
        for mark in canvas.marks {
            let back = Mark(kind: mark.kind, options: try #require(mark.asValue.asObject))
            #expect(back.pts == mark.pts)
            #expect(back.fill == mark.fill)
            #expect(back.marquee == mark.marquee)
            #expect(back.role == mark.role)
            #expect(back.dash == mark.dash)
            #expect(back.step == mark.step)
            #expect(back.glow == mark.glow)
            #expect(back.text == mark.text)
            #expect(back.fit == mark.fit)
        }
    }

    @Test func marksEncodeToJSONAndBack() throws {
        var canvas = makeCanvas()
        try canvas.button(10, 10, "Go", ["handOff": ["task": "t"]])
        try canvas.line(pts([[0, 0], [1, 1]]), ["camera": ["tilt": 3]])
        let data = try JSONEncoder().encode(canvas.marks)
        let decoded = try JSONDecoder().decode([Mark].self, from: data)
        #expect(decoded == canvas.marks)
    }

    @Test func valueCoercions() {
        #expect(MarkValue.string("12").numberValue == 12)
        #expect(MarkValue.string("").numberValue == 0)
        #expect(MarkValue.string("x").numberValue == nil)
        #expect(MarkValue.bool(true).numberValue == 1)
        #expect(MarkValue.number(1.5).stringValue == "1.5")
        #expect(MarkValue.array([1, "a"]).stringValue == "1,a")
        #expect(MarkValue.number(0).isTruthy == false)
        #expect(MarkValue.string("").isTruthy == false)
        #expect(MarkValue.array([]).isTruthy == true)
    }

    @Test func jsonMatchesStringify() {
        let value: MarkValue = ["a": 1, "b": [true, .null, "x\"y\n"], "c": 1.5]
        #expect(value.jsonString == "{\"a\":1,\"b\":[true,null,\"x\\\"y\\n\"],\"c\":1.5}")
    }

    @Test func valuesFromFoundationObjects() {
        let object: [String: Any] = ["n": 3, "b": true, "s": "t", "a": [1, "x"], "z": NSNull()]
        let value = MarkValue(any: object)
        #expect(value.asObject?["n"] == 3)
        #expect(value.asObject?["b"] == true)
        #expect(value.asObject?["s"] == "t")
        #expect(value.asObject?["a"] == [1, "x"])
        #expect(value.asObject?["z"] == .null)
        #expect(MarkValue(any: nil) == .null)
    }

    @Test func optionsKeepInsertionOrderAndOverwriteInPlace() {
        var o: MarkOptions = ["b": 1, "a": 2]
        o["b"] = 3
        #expect(o.fields.map(\.key) == ["b", "a"])
        o["b"] = nil
        #expect(o.fields.map(\.key) == ["a"])
        let merged = o.merging(["a": 9, "c": 1])
        #expect(merged["a"] == 9)
        #expect(merged.fields.map(\.key) == ["a", "c"])
    }

    @Test func roleRules() {
        var m = Mark(kind: .line)
        m.role = .ring
        #expect(m.pointsAtScreen)
        #expect(!m.isCardMark)
        m.role = .tie
        #expect(!m.pointsAtScreen)
        m.role = .paper
        #expect(m.isCardMark)
        var band = Mark(kind: .highlight)
        #expect(band.pointsAtScreen)
        band.role = .paper
        #expect(band.pointsAtScreen && band.isCardMark)
        var image = Mark(kind: .image)
        #expect(image.isCardMark)
        image.role = .source
        #expect(!image.isCardMark)
        #expect(Mark(kind: .part3d).isCardMark)
        #expect(Mark(kind: .label3d).isCardMark)
        #expect(!Mark(kind: .stage3d).isCardMark)
        var staged = Mark(kind: .line)
        staged.stage = "st1"
        #expect(staged.isCardMark)
        var spot = Mark(kind: .dot)
        spot.fillAlpha = 0
        spot.outline = false
        #expect(spot.isHostSpot)
    }
}

@Suite("Graph")
struct GraphTests {
    private func labels(_ canvas: MarkCanvas) -> [String] { canvas.marks.filter { $0.kind == .text }.compactMap(\.text) }

    @Test func graphGolden() throws {
        var canvas = makeCanvas()
        let g = try canvas.graph(100, 100, 400, 300, ["x": [-1, 10], "y": [-5, 5], "ticks": true, "grid": true, "xLabel": "time", "yLabel": "v"])
        let axes = canvas.marks.filter { $0.kind == .arrow }
        #expect(axes[0].pts.map { nearList($0, [[94, 250], [512, 250]]) } == true)
        #expect(nearList(axes[1].pts!, [[136.36363636363637, 406], [136.36363636363637, 88]], 1e-9))
        #expect(near(Double(axes[1].pts![0].x), 136.4, 0.05))
        #expect(axes[0].size == 1.8 && axes[0].head == 8 && axes[0].piece == "graph")
        let words = canvas.marks.filter { $0.kind == .text }
        #expect(words.prefix(8).map(\.text) == ["2.5", "5", "7.5", "10", "-4", "-2", "2", "4"])
        let xLabel = try #require(words.first { $0.text == "time" })
        #expect(xLabel.at == CGPoint(x: 512, y: 298))
        #expect(xLabel.anchor == .end)
        let yLabel = try #require(words.first { $0.text == "v" })
        #expect(nearPoint(yLabel.at, 132.36363636363637, 76, 1e-9))

        let before = canvas.marks.count
        let series = try g.plot({ $0 - 2 }, ["label": "a"], on: &canvas)
        let line = canvas.marks[before]
        #expect(nearPoint(line.pts?[0], 100, 340, 1e-9))
        #expect(line.tone == "blue")
        #expect(line.size == 4)
        let label = try #require(canvas.marks.last)
        #expect(nearPoint(label.at, 398.9, 106, 0.05))
        #expect(series.label == "a")
    }

    @Test func gridAndTicks() throws {
        var canvas = makeCanvas()
        _ = try canvas.graph(100, 100, 100, 100, ["xTicks": [0, 5, [10, "ten"]], "grid": true])
        let grid = canvas.marks.prefix(3)
        #expect(grid.allSatisfy { $0.tone == "grey" && $0.size == 1.4 && $0.alpha == 0.4 && $0.smooth == false })
        // The y axis sits at X(0) here, so the tick at 0 is skipped while its grid line stays.
        #expect(labels(canvas) == ["5", "ten"])
        #expect(grid.first?.pts == pts([[100, 100], [100, 200]]))
        let tick = canvas.marks.first { $0.size == 1.6 }
        #expect(tick?.pts == pts([[150, 196], [150, 204]]))
    }

    @Test func tickLabelsReadShort() throws {
        var canvas = makeCanvas()
        _ = try canvas.graph(0, 0, 100, 100, ["xTicks": [1_500_000, 80000, 15000, 150, 12.345, 0.5]])
        #expect(labels(canvas) == ["1.5M", "80k", "15k", "150", "12.35", "0.5"])
    }

    @Test func niceTickSteps() throws {
        var canvas = makeCanvas()
        _ = try canvas.graph(0, 0, 100, 100, ["x": [0, 100], "xTicks": true])
        #expect(labels(canvas) == ["20", "40", "60", "80", "100"])
        var centred = makeCanvas()
        _ = try centred.graph(0, 0, 100, 100, ["x": [-10, 90], "xTicks": true])
        #expect(labels(centred) == ["20", "40", "60", "80"])
        var shifted = makeCanvas()
        _ = try shifted.graph(0, 0, 100, 100, ["x": [1, 11], "xTicks": true])
        #expect(labels(shifted) == ["2", "4", "6", "8", "10"])
    }

    @Test func noTicksByDefault() throws {
        var canvas = makeCanvas()
        _ = try canvas.graph(0, 0, 100, 100, ["xLabel": "x"])
        #expect(canvas.marks.count == 3)
        #expect(canvas.marks[2].at == CGPoint(x: 112, y: 130))
    }

    @Test func mapping() throws {
        var canvas = makeCanvas()
        let g = try canvas.graph(100, 100, 200, 100, ["x": [0, 10], "y": [0, 100]])
        #expect(g.x(5) == 200)
        #expect(g.y(100) == 100)
        #expect(g.at(10, 0) == CGPoint(x: 300, y: 200))
        #expect(g.origin == CGPoint(x: 100, y: 200))
        var flat = makeCanvas()
        let degenerate = try flat.graph(0, 0, 100, 100, ["x": [3, 3]])
        #expect(degenerate.x(3) == 0)
    }

    @Test func seriesClipsAndWarnsOutside() throws {
        var canvas = makeCanvas()
        let g = try canvas.graph(0, 0, 100, 100)
        let before = canvas.marks.count
        let series = try g.plot(points: pts([[0, 0], [5, 20], [10, 0]]), on: &canvas)
        #expect(canvas.marks.count == before + 2)
        #expect(canvas.marks[before].pts?.count == 2)
        #expect(canvas.marks[before].smooth == false)
        #expect(near(Double(canvas.marks[before].pts![1].y), g.y(10), 1e-4))
        #expect(series.straight)
        let gone = try g.plot(points: pts([[0, 50], [10, 50]]), on: &canvas)
        #expect(canvas.warnings.contains("graph: one line falls entirely outside the graph ranges"))
        #expect(gone.pts.count == 2)
    }

    @Test func longPointListsReadAsCurves() throws {
        var canvas = makeCanvas()
        let g = try canvas.graph(0, 0, 100, 100)
        let long = (0..<9).map { CGPoint(x: Double($0), y: Double($0)) }
        #expect(try g.plot(points: long, on: &canvas).straight == false)
        #expect(try g.plot(points: long, ["straight": true], on: &canvas).straight == true)
        #expect(try g.plot(points: Array(long.prefix(3)), ["smooth": true], on: &canvas).straight == false)
    }

    @Test func labelsFlipNearEdges() throws {
        var canvas = MarkCanvas(config: CanvasConfig(width: 300, height: 300))
        let g = try canvas.graph(0, 50, 290, 200)
        try g.line(CGPoint(x: 0, y: 5), CGPoint(x: 10, y: 5), ["label": "edge"], on: &canvas)
        let end = try #require(canvas.marks.last)
        #expect(end.anchor == .end)
        #expect(near(Double(end.at!.x), 286))
        try g.line(CGPoint(x: 0, y: 5), CGPoint(x: 10, y: 5), ["label": "first", "labelAt": "start"], on: &canvas)
        let start = try #require(canvas.marks.last)
        #expect(start.anchor == .start)
        #expect(start.at!.x == 4)
    }

    @Test func seriesAnchors() throws {
        var canvas = makeCanvas()
        let g = try canvas.graph(0, 0, 100, 100)
        let s = try g.line(CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10), on: &canvas)
        #expect(s.y(5) == 5)
        #expect(s.y(50) == nil)
        #expect(s.at(5) == CGPoint(x: 50, y: 50))
        #expect(s.start == CGPoint(x: 0, y: 100))
        #expect(s.end == CGPoint(x: 100, y: 0))
        #expect(s.midData == CGPoint(x: 5, y: 5))
    }

    @Test func shiftDrawsACopyAndAnArrow() throws {
        var canvas = makeCanvas()
        let g = try canvas.graph(0, 0, 100, 100)
        let s = try g.line(CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 5), ["tone": "coral", "size": 2], on: &canvas)
        let before = canvas.marks.count
        let moved = try g.shift(s, dx: 3, dy: 0, on: &canvas)
        #expect(moved.tone == "coral")
        #expect(moved.size == 2)
        #expect(canvas.marks.count == before + 2)
        let arrow = try #require(canvas.marks.last)
        #expect(arrow.kind == .arrow)
        #expect(arrow.size == 3)
        #expect(arrow.head == 9)
        #expect(near(Double(arrow.pts![0].x), 25 + 30 * 0.18, 1e-9))
        #expect(near(Double(arrow.pts![1].x), 25 + 30 * 0.82, 1e-9))
        _ = try g.shift(s, dx: 3, dy: 0, ["arrow": false], on: &canvas)
        #expect(canvas.marks.last?.kind == .line)
    }

    @Test func crossFindsTheFirstIntersection() throws {
        var canvas = makeCanvas()
        let g = try canvas.graph(0, 0, 100, 100)
        let a = try g.line(CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10), on: &canvas)
        let b = try g.line(CGPoint(x: 0, y: 10), CGPoint(x: 10, y: 0), on: &canvas)
        #expect(g.cross(a, b, on: &canvas) == CGPoint(x: 5, y: 5))
        let c = try g.line(CGPoint(x: 0, y: 1), CGPoint(x: 10, y: 11), on: &canvas)
        #expect(g.cross(a, c, on: &canvas) == nil)
        #expect(canvas.warnings.contains("graph: the two lines never meet within the graph"))
    }

    @Test func pointWithGuidesAndLabels() throws {
        var canvas = makeCanvas()
        let g = try canvas.graph(0, 0, 100, 100)
        let before = canvas.marks.count
        let p = try g.point(5, 5, ["guides": true, "xTick": "x", "yTick": "y", "label": "here"], on: &canvas)
        #expect(p == CGPoint(x: 50, y: 50))
        let m = Array(canvas.marks[before...])
        #expect(m.count == 6)
        #expect(m[0].pts == pts([[50, 50], [50, 100]]))
        #expect(m[0].dash == .automatic)
        #expect(m[0].size == 2.4)
        #expect(m[1].pts == pts([[50, 50], [0, 50]]))
        #expect(m[2].kind == .dot && m[2].r == 6.5)
        #expect(m[3].at == CGPoint(x: 50, y: 124))
        #expect(m[3].anchor == .middle && m[3].size == 16)
        #expect(m[4].at == CGPoint(x: -10, y: 55))
        #expect(m[5].at == CGPoint(x: 62, y: 38))
        #expect(m[5].size == 17)
        #expect(try g.point(.nan, 1, on: &canvas) == nil)
    }
}

@Suite("Timeline")
struct TimelineTests {
    @Test func timelineGolden() throws {
        var canvas = makeCanvas()
        let t = try canvas.timeline(100, 400, 800, [[1990, "Start"], [1995, "Middle one with a long label that wraps"], ["date": 2010, "label": "End", "show": "now"]], ["slots": "alternate"])
        #expect(t.events.map(\.x) == [160, 327, 828])
        let words = canvas.marks.filter { $0.kind == .text }
        #expect(words[0].text == "1990")
        #expect(words[0].at == CGPoint(x: 160, y: 430))
        #expect(t.slot(0) == TimelineHandle.Slot(x: 85, y: 490, w: 150, h: 110, cx: 160, cy: 545))
        let second = try #require(words.first { $0.text == "Middle one with a long label that wraps" })
        #expect(second.at == CGPoint(x: 327, y: 346))
        #expect(words[1].fit?.width == 184)
        #expect(words[1].fit?.height == 44)
        #expect(words.last?.text == "End")
        #expect(words[words.count - 2].text == "now")
    }

    @Test func marksInOrder() throws {
        var canvas = makeCanvas()
        _ = try canvas.timeline(100, 400, 800, [[1990, "Start"]])
        let m = canvas.marks
        #expect(m[0].kind == .arrow && m[0].size == 2 && m[0].head == 9 && m[0].piece == "timeline")
        #expect(m[1].kind == .line && m[1].size == 3 && m[1].smooth == false)
        #expect(m[1].pts == pts([[494, 391], [494, 409]]))
        #expect(m[2].kind == .dot && m[2].r == 5.5 && m[2].tone == "coral")
        #expect(m[3].at == CGPoint(x: 494, y: 430))
        #expect(m[3].size == 18)
        #expect(m[4].at == CGPoint(x: 494, y: 456))
        #expect(m[4].size == 17)
    }

    @Test func noEventsWarns() throws {
        var canvas = makeCanvas()
        let t = try canvas.timeline(0, 100, 100, [])
        #expect(t.events.isEmpty)
        #expect(t.slot(0) == nil)
        #expect(canvas.warnings.contains("timeline: no events"))
        #expect(t.at(5) == CGPoint(x: 0, y: 100))
    }

    @Test func wordDatesSpreadEvenly() throws {
        var canvas = makeCanvas()
        let t = try canvas.timeline(100, 300, 800, ["alpha", "beta", ["text": "words", "date": "gamma"], ["delta", .null, "shown"]], ["slots": "below"])
        let inset = 60.0, span = 800 - 120.0 - 12
        #expect(near(t.events[1].x, 100 + inset + span / 3, 1e-9))
        let words = canvas.marks.filter { $0.kind == .text }.compactMap(\.text)
        #expect(words == ["alpha", "beta", "gamma", "words", "shown"])
        // Below: words above the line, the slot under it.
        #expect(canvas.marks.first { $0.text == "alpha" }?.at == CGPoint(x: t.events[0].x, y: 282))
        #expect(t.slot(0)?.y == 316)
    }

    @Test func closeDatesSpreadAndWarn() throws {
        var canvas = makeCanvas()
        let t = try canvas.timeline(0, 300, 1000, [[2000, "a"], [2000.1, "b"], [2010, "c"]])
        #expect(t.events[1].x - t.events[0].x >= 96)
        #expect(canvas.warnings.contains("timeline: dates sat too close together, so their marks were pushed apart"))
    }

    @Test func atInterpolatesAndExtrapolates() throws {
        var canvas = makeCanvas()
        let t = try canvas.timeline(100, 400, 800, [[1990, "a"], [2010, "b"]])
        #expect(t.at(.number(2000)) == CGPoint(x: (t.events[0].x + t.events[1].x) / 2, y: 400))
        let span = 800 - 120.0 - 12
        #expect(near(Double(t.at(.number(1980)).x), t.events[0].x - 10.0 / 20 * span, 1e-9))
        #expect(near(Double(t.at(.number(2020)).x), t.events[1].x + 10.0 / 20 * span, 1e-9))
    }

    @Test func wordDatesMatchExactly() throws {
        var canvas = makeCanvas()
        let t = try canvas.timeline(100, 400, 800, ["a", "b"])
        #expect(t.at("b") == CGPoint(x: t.events[1].x, y: 400))
        #expect(t.at("zzz") == CGPoint(x: 100, y: 400))
    }

    @Test func aSingleDateCentres() throws {
        var canvas = makeCanvas()
        let t = try canvas.timeline(100, 400, 800, [[1990, "a"]])
        let span: Double = 800 - 120 - 12
        #expect(t.events[0].x == 160 + span / 2)
    }

    @Test func optionsApply() throws {
        var canvas = makeCanvas()
        let t = try canvas.timeline(100, 400, 800, [[1, "a"], [2, "b"]], ["inset": 10, "from": 0, "to": 4, "slotW": 50, "slotH": 60, "tone": "blue", "dotTone": "mint", "dateSize": 22, "labelSize": 15, "dateTone": "red", "even": false])
        let span: Double = 800 - 20 - 12
        #expect(t.events[0].x == 110 + 0.25 * span)
        #expect(t.slot(0)?.w == 50)
        #expect(t.slot(0)?.h == 60)
        #expect(canvas.marks[2].tone == "mint")
        #expect(canvas.marks[3].size == 22)
        #expect(canvas.marks[3].tone == "red")
        #expect(canvas.marks[4].size == 15)
    }
}
