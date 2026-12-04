import CoreGraphics
import Foundation
import Testing
@testable import DrawingMarks

/// `paint()` case by case.
@Suite("Painted descriptors")
struct PaintTests {
    private func paint(_ build: (inout MarkCanvas) throws -> Void, host: CanvasHost = CanvasHost(), unit: Double = 1) rethrows -> (DrawingBoard, MarkCanvas) {
        var canvas = makeCanvas(unit: unit, host: host)
        try build(&canvas)
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        return (board, canvas)
    }

    @Test func aPenStrokeRevealsAFinishedOutlineThroughAWideMask() throws {
        var (board, _) = try paint { try $0.line(pts([[0, 0], [700, 0]]), ["size": 3, "tone": "blue"]) }
        let result = board.draw(0, now: 10, pace: 1)
        let painted = try #require(result.painted)
        let mask = try #require(painted.masks.first)
        #expect(mask.strokeWidth == 3 * 2 + 4)
        #expect(near(mask.penDuration, 0.75))
        #expect(mask.animation.name == .pen)
        #expect(mask.animation.duration == 0.75)
        #expect(mask.animation.curve == .screenPen)
        // The first mark flies 0.45 after the 0.02 release offset.
        #expect(mask.animation.delay == 0.47)
        #expect(painted.duration == mask.penDuration)
        let ink = try #require(inkNodes(painted.nodes).first)
        #expect(ink.colour == "#1F5FCC")
        #expect(ink.opacity == 1)
        #expect(ink.maskID == mask.id)
        // Default lines have no wobble: a straight run densified every 12 units.
        #expect(mask.centreline.allSatisfy { $0.y == 0 })
        #expect(result.placed == PlacedRange(start: 10.47, end: 11.22))
    }

    @Test func animationTimesAreQuantizedAndPaceFloorsAtPointThreeFive() throws {
        var (board, _) = try paint { try $0.line(pts([[0, 0], [100, 0]])) }
        let painted = try #require(board.draw(0, now: 0, pace: 0.1).painted)
        // pen(100) = 0.3214…; at the floor it paints in 0.1125, printed 0.11.
        #expect(painted.masks[0].animation.duration == 0.11)
        #expect(near(painted.masks[0].animation.unscaledDuration, 0.25 + 100.0 / 1400))
    }

    @Test func aHostDurationIsFloored() {
        let spec = AnimationSpec(name: .set, duration: 0, delay: 0, curve: .easeOut, unscaledDuration: 0.01)
        #expect(spec.hostDuration == 0.001)
        #expect(spec.hostBegin(declaredAt: 5, now: 7) == 7)
        #expect(spec.hostBegin(declaredAt: 9, now: 7) == 9)
    }

    @Test func haloAndGlowAreExclusive() throws {
        let glow: MarkValue = [0.65, 12]
        var (board, _) = try paint {
            try $0.line(pts([[0, 0], [100, 0]]), ["tone": "#3380FF", "glow": glow])
            try $0.line(pts([[0, 50], [100, 50]]), ["tone": "#ffffff", "glow": glow])
            try $0.line(pts([[0, 90], [100, 90]]), ["tone": "#15171C"])
        }
        let first = try #require(board.draw(0, now: 0, pace: 1).painted)
        let plainGlow = try #require(inkNodes(first.nodes)[0].glow)
        #expect(plainGlow.opacity == 0.65)
        #expect(plainGlow.radius == 12)
        #expect(plainGlow.maskWidth == first.masks[0].strokeWidth + 12)
        #expect(first.nodes.count == 1)

        let second = try #require(board.draw(1, now: 0, pace: 1).painted)
        #expect(inkNodes(second.nodes)[0].glow == nil)
        let halos = second.nodes.compactMap { node -> HaloBand? in if case .halo(let h) = node.content { return h.band } else { return nil } }
        #expect(halos == [HaloBand(colour: "#080E1E", opacity: 0.16, width: 7), HaloBand(colour: "#080E1E", opacity: 0.45, width: 3)])
        // Halo layers come first and share the ink's mask.
        if case .ink = second.nodes.last?.content {} else { Issue.record("ink should be last") }

        let third = try #require(board.draw(2, now: 0, pace: 1).painted)
        let darkHalos = third.nodes.compactMap { node -> HaloBand? in if case .halo(let h) = node.content { return h.band } else { return nil } }
        #expect(darkHalos == [HaloBand(colour: "#FFFFFF", opacity: 0.35, width: 7), HaloBand(colour: "#FFFFFF", opacity: 0.85, width: 3)])
    }

    @Test func aGlowNeedsTwoPositiveNumbers() throws {
        var (board, _) = try paint {
            try $0.line(pts([[0, 0], [100, 0]]), ["glow": [0, 12]])
            try $0.line(pts([[0, 50], [100, 50]]), ["glow": [3, 4]])
        }
        #expect(inkNodes(try #require(board.draw(0, now: 0, pace: 1).painted).nodes)[0].glow == nil)
        #expect(inkNodes(try #require(board.draw(1, now: 0, pace: 1).painted).nodes)[0].glow?.opacity == 1)
    }

    @Test func aPencilGainsGrainAndABrushItsOwnSizeAndAlpha() throws {
        var (board, _) = try paint {
            try $0.line(pts([[0, 0], [100, 0]]), ["brush": "pencil"])
            try $0.line(pts([[0, 50], [100, 50]]), ["brush": "marker", "alpha": 0.4])
        }
        let pencil = try #require(board.draw(0, now: 0, pace: 1).painted)
        #expect(inkNodes(pencil.nodes)[0].grain)
        #expect(inkNodes(pencil.nodes)[0].opacity == 0.85)
        #expect(pencil.masks[0].strokeWidth == 1.8 * 2 + 4)
        let marker = try #require(board.draw(1, now: 0, pace: 1).painted)
        #expect(!inkNodes(marker.nodes)[0].grain)
        #expect(inkNodes(marker.nodes)[0].opacity == 0.4)
        #expect(marker.masks[0].strokeWidth == 8 * 2 + 4)
    }

    @Test func onlySmoothFalseOrAPenBowWobbles() throws {
        var (board, _) = try paint {
            try $0.line(pts([[0, 0], [300, 0]]))
            try $0.line(pts([[0, 50], [300, 50]]), ["smooth": false])
            try $0.line(pts([[0, 90], [300, 90]]), ["bow": "pen"])
            try $0.line(pts([[0, 130], [300, 130]]), ["smooth": false, "wobble": 0])
        }
        let straight = try #require(board.draw(0, now: 0, pace: 1).painted).masks[0].centreline
        #expect(straight.allSatisfy { $0.y == 0 })
        let hand = try #require(board.draw(1, now: 0, pace: 1).painted).masks[0].centreline
        #expect(hand.contains { $0.y != 50 })
        let pen = try #require(board.draw(2, now: 0, pace: 1).painted).masks[0].centreline
        #expect(pen.contains { $0.y != 90 })
        let crisp = try #require(board.draw(3, now: 0, pace: 1).painted).masks[0].centreline
        #expect(crisp.allSatisfy { $0.y == 130 })
    }

    @Test func dashedLinesStaggerTheirPiecesAcrossASpan() throws {
        var (board, _) = try paint { try $0.line(pts([[0, 0], [450, 0]]), ["dash": 12, "dashGap": 6]) }
        let result = board.draw(0, now: 0, pace: 1)
        let painted = try #require(result.painted)
        #expect(near(painted.duration, 0.7))
        let count = painted.masks.count
        #expect(count > 10)
        let start = painted.masks[0].animation.delay
        #expect(near(painted.masks[1].animation.delay - start, JS.fixed(0.47 + 0.7 / Double(count), 2) - 0.47, 0.011))
        // Each dash has its own mask, and a dashed stroke tapers 0.3 unless the mark's taper is 0.
        #expect(painted.masks.allSatisfy { $0.penDuration == 0.3 })
    }

    @Test func anArrowHeadStartsAtTheUnscaledShaftEnd() throws {
        var (board, _) = try paint { try $0.arrow(pts([[0, 0], [700, 0]]), ["taper": 0]) }
        let painted = try #require(board.draw(0, now: 0, pace: 0.8).painted)
        #expect(painted.masks.count == 2)
        let shaft = painted.masks[0], head = painted.masks[1]
        #expect(shaft.animation.duration == JS.fixed(0.75 * 0.8, 2))
        #expect(near(head.animation.delay - shaft.animation.delay, 0.75, 0.011))
        #expect(head.animation.duration == JS.fixed(0.3 * 0.8, 2))
        // What the mark returns is the head's duration alone.
        #expect(painted.duration == 0.3)
    }

    @Test func arrowDefaultsAndOverrides() throws {
        var (board, _) = try paint {
            try $0.arrow(pts([[0, 0], [100, 0]]), ["size": 2])
            try $0.arrow(pts([[0, 100], [100, 100]]), ["size": 4, "head": 20, "headAngle": 0.8])
        }
        let plain = try #require(board.draw(0, now: 0, pace: 1).painted)
        // head = max(9, 3·size) at.
        let barbs = plain.masks[1].centreline
        let (backward, aside) = (9 * cos(0.5), 9 * sin(0.5))
        #expect(nearList(barbs, [[100 - backward, aside], [100, 0], [100 - backward, -aside]], 0.11))
        let custom = try #require(board.draw(1, now: 0, pace: 1).painted)
        #expect(nearPoint(custom.masks[1].centreline[0], JS.fixed(100 - 20 * cos(0.8), 1), JS.fixed(100 + 20 * sin(0.8), 1), 1e-9))
    }

    /// Screen, paper, scroll and tie heads.
    @Test func headOverridesOfTheVocabulary() throws {
        var canvas = makeCanvas(unit: 2)
        let screen = try canvas.ink(pts([[0, 0], [100, 0]]), ["arrow": true])
        #expect(screen.head == 8)
        #expect(near(screen.headAngle!, Double.pi / 7))
        #expect(screen.taper == 0)
        try canvas.scroll(300, 300)
        let scroll = canvas.marks[1]
        #expect(scroll.head == 5)
        #expect(near(scroll.headAngle!, Double.pi / 7))
        let tie = try #require(try canvas.tie(CGPoint(x: 0, y: 500), to: Box(400, 480, 100, 100)))
        #expect(tie.head == 4)
        #expect(tie.headAngle == 0.5)
        #expect(tie.taper == 1)
        #expect(tie.glow == nil)
        #expect(tie.size == 1.25)
        var graph = makeCanvas()
        _ = try graph.graph(0, 0, 100, 100)
        #expect(graph.marks[0].head == 8)
    }

    @Test func aBendOverridesTheCentreline() throws {
        var (board, _) = try paint {
            try $0.arrow(pts([[0, 0], [100, 0]]), ["bend": true])
            try $0.arrow(pts([[0, 100], [100, 100]]), ["bend": 50])
            try $0.arrow(pts([[0, 200], [100, 200]]), ["bend": 2])
        }
        // k = 0.15: the mid control sits 15 above the chord; Catmull-Rom passes through it.
        let bent = try #require(board.draw(0, now: 0, pace: 1).painted).masks[0].centreline
        #expect(bent.contains { nearPoint($0, 50, 15, 0.11) })
        // |k| > 1 means canvas units: 50/100 = 0.5.
        let units = try #require(board.draw(1, now: 0, pace: 1).painted).masks[0].centreline
        #expect(units.contains { nearPoint($0, 50, 150, 0.11) })
        // Too strong is clamped to 0.6 with a warning: 2/100 is fine, so a raw 2 means 0.02.
        let small = try #require(board.draw(2, now: 0, pace: 1).painted).masks[0].centreline
        #expect(small.contains { nearPoint($0, 50, 202, 0.11) })
    }

    @Test func aTooStrongBendClampsWithAWarning() throws {
        var (board, _) = try paint { try $0.arrow(pts([[0, 0], [10, 0]]), ["bend": 0.9]) }
        let centre = try #require(board.draw(0, now: 0, pace: 1).painted).masks[0].centreline
        #expect(centre.contains { nearPoint($0, 5, 6, 0.11) })
        #expect(board.report.warnings.contains { $0.contains("too strong") })
    }

    @Test func aShaftLabelFadesInAfterTheHead() throws {
        var (board, _) = try paint { try $0.arrow(pts([[0, 0], [700, 0]]), ["label": "note", "labelDx": 2, "labelDy": 3, "labelSize": 17]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        let node = try #require(painted.nodes.first { $0.textNode != nil })
        #expect(node.group == .main)
        #expect(node.animation?.name == .fadein)
        #expect(node.animation?.duration == 0.3)
        let text = try #require(node.textNode)
        #expect(text.description.size == 17)
        #expect(text.description.anchor == .middle)
        #expect(near(text.description.y, -8 + 3, 0.2))
    }

    @Test func aFilledOutlinedShapeFadesIndependentlyOfItsPen() throws {
        var (board, _) = try paint { try $0.circle(200, 200, 50, ["fill": "sky", "tone": "ink"]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        let fillNode = try #require(painted.nodes.first)
        guard case .fill(let fill) = fillNode.content else {
            Issue.record("the wash paints first")
            return
        }
        #expect(fill.colour == "#5AA8F5")
        #expect(fill.opacity == 1)
        #expect(fill.washed)
        #expect(fillNode.animation?.name == .fadein)
        #expect(fillNode.animation?.duration == 0.35)
        #expect(fillNode.animation?.delay == JS.fixed(0.47 + 0.18, 2))
        #expect(painted.masks[0].animation.delay == 0.47)
    }

    @Test func noOutlineMeansNoPenAndAnUndelayedFade() throws {
        var (board, _) = try paint { try $0.rect(10, 10, 50, 50, ["fill": "mint", "outline": false, "wash": false]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        #expect(painted.masks.isEmpty)
        #expect(painted.duration == 0.3)
        guard case .fill(let fill) = painted.nodes[0].content else {
            Issue.record("a fill")
            return
        }
        #expect(!fill.washed)
        #expect(painted.nodes[0].animation?.delay == 0.47)
    }

    @Test func aFillEdgeTakesADeeperShadeOfTheFill() throws {
        var (board, _) = try paint { try $0.rect(10, 10, 50, 50, ["fill": "#646464"]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        let ink = try #require(inkNodes(painted.nodes).first)
        #expect(ink.colour == "#444444")
        #expect(painted.masks[0].strokeWidth == 1.6 * 2 + 4)
    }

    @Test func aBigFillSkipsTheWash() throws {
        var (board, _) = try paint { try $0.rect(0, 0, 300, 300, ["fill": "mint"]) }
        guard case .fill(let fill)? = try #require(board.draw(0, now: 0, pace: 1).painted).nodes.first?.content else {
            Issue.record("a fill")
            return
        }
        #expect(!fill.washed)
    }

    @Test func fillArea() {
        var m = Mark(kind: .poly)
        m.pts = pts([[0, 0], [10, 0], [10, 20]])
        #expect(WashFilter.fillArea(m) == 200)
        var r = Mark(kind: .rect)
        r.w = -5
        r.h = 4
        #expect(WashFilter.fillArea(r) == 20)
        var c = Mark(kind: .circle)
        c.r = 3
        #expect(WashFilter.fillArea(c) == 36)
        var e = Mark(kind: .ellipse)
        e.rx = 2
        e.ry = 3
        #expect(WashFilter.fillArea(e) == 24)
        #expect(WashFilter.fillArea(Mark(kind: .path)) == 0)
    }

    @Test func aSharpRectOverrunsItsStart() throws {
        var (board, _) = try paint { try $0.rect(100, 100, 200, 100, ["wobble": 0]) }
        let centre = try #require(board.draw(0, now: 0, pace: 1).painted).masks[0].centreline
        // Past the closing corner toward (x + min(6, 0.06·w), y + 1).
        let end = try #require(centre.last)
        #expect(nearPoint(end, 106, 101, 1e-9))
    }

    @Test func aRoundedRectIsClosedByHand() throws {
        var (board, _) = try paint { try $0.rect(100, 100, 200, 100, ["r": 500]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        let centre = painted.masks[0].centreline
        #expect(centre.first == centre.last)
        // cr clamped to half the shorter side.
        #expect(nearPoint(centre.first, 250, 100, 0.11))
    }

    @Test func aPolyClosesItsStrokeUnlessToldNot() throws {
        var (board, _) = try paint {
            try $0.poly(pts([[0, 0], [50, 0], [50, 50]]))
            try $0.poly(pts([[100, 0], [150, 0], [150, 50]]), ["close": false, "fill": "sky"])
        }
        let closed = try #require(board.draw(0, now: 0, pace: 1).painted).masks[0].centreline
        #expect(closed.first == closed.last)
        let open = try #require(board.draw(1, now: 0, pace: 1).painted)
        #expect(open.masks[0].centreline.first != open.masks[0].centreline.last)
        if case .fill(let fill) = open.nodes[0].content {
            #expect(fill.path.svgData.hasSuffix(" Z"))
        } else {
            Issue.record("the wash still closes")
        }
    }

    @Test func aDotPopsAndIgnoresItsFill() throws {
        var (board, _) = try paint { try $0.dot(40, 50, 6, ["tone": "coral", "fill": "mint", "fillAlpha": 0]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        guard case .disc(let disc) = painted.nodes[0].content else {
            Issue.record("a disc")
            return
        }
        #expect(disc.radius == 6)
        #expect(disc.colour == "#F2706B")
        #expect(painted.nodes[0].animation?.name == .pop)
        #expect(painted.nodes[0].animation?.duration == 0.25)
        #expect(painted.duration == 0.12)
    }

    @Test func dotRadiusDefaultsToThree() throws {
        var (board, _) = try paint { try $0.dot(40, 50, 0) }
        guard case .disc(let disc)? = try #require(board.draw(0, now: 0, pace: 1).painted).nodes.first?.content else {
            Issue.record("a disc")
            return
        }
        #expect(disc.radius == 3)
    }

    @Test func aHighlightSwipesInMultiply() throws {
        var (board, _) = try paint { try $0.highlight(10, 20, 100, 30) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        let node = painted.nodes[0]
        #expect(node.group == .hl)
        guard case .highlight(let band) = node.content else {
            Issue.record("a band")
            return
        }
        #expect(band.colour == "#FFD84D")
        #expect(band.opacity == 0.72)
        #expect(band.multiply)
        #expect(band.origin == CGPoint(x: 10, y: 20))
        #expect(band.path.svgData == "M10 22 Q60 19 110 21 L109 50 Q60 52 11 49 Z")
        #expect(node.animation?.name == .swipe)
        #expect(node.animation?.duration == 0.35)
        #expect(painted.duration == 0.35)
    }

    @Test func aPathDrawsItsPiecesInSequence() throws {
        var (board, _) = try paint { try $0.path("M0 0 L100 0 M0 50 L100 50", ["fill": "sky", "tone": "ink"]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        #expect(painted.masks.count == 2)
        // Each run is penDur(100) = 0.25 + 100/1400, one after the other, after the fill's 0.47 lead.
        let run = 0.25 + 100.0 / 1400
        #expect(near(painted.duration, 2 * run, 0.002))
        #expect(near(painted.masks[1].animation.delay, 0.47 + run, 0.011))
        guard case .fill(let fill) = painted.nodes[0].content else {
            Issue.record("the fill comes first")
            return
        }
        #expect(fill.path == .data("M0 0 L100 0 M0 50 L100 50"))
    }

    @Test func aRelativeMoveInsideAPieceSplitsItsSamples() throws {
        var (board, _) = try paint { try $0.path("M0 0 L100 0 m100 0 l100 0") }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        #expect(painted.masks.count == 2)
    }

    @Test func aPointLikeRunPopsACircle() throws {
        var (board, _) = try paint { try $0.path("M5 5 L5 5", ["size": 10]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        guard case .disc(let disc) = painted.nodes[0].content else {
            Issue.record("a disc")
            return
        }
        #expect(disc.radius == 6)
        #expect(painted.nodes[0].animation?.duration == 0.2)
        #expect(near(painted.duration, 0.04))
    }

    @Test func aShiftedPathMovesItsRunsAndNudgesItsFill() throws {
        var mark = Mark(kind: .path)
        mark.d = "M0 0 L10 0 L10 10 Z"
        mark.fill = "sky"
        mark.shift = CGPoint(x: 5, y: 7)
        var (board, _) = try paint { try $0.add(mark) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        if case .fill(let fill) = painted.nodes[0].content {
            #expect(fill.translate == CGPoint(x: 5.8, y: 8))
        } else {
            Issue.record("a fill")
        }
        #expect(nearPoint(painted.masks[0].centreline[0], 5, 7, 1e-9))
    }

    @Test func anImageCarriesItsQuery() throws {
        var (board, _) = try paint { try $0.image(1, 2, 30, 40, ["query": "web: x", "r": 3, "rot": -2]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        guard case .photo(let photo) = painted.nodes[0].content else {
            Issue.record("a photo")
            return
        }
        #expect(photo == PhotoNode(box: Box(1, 2, 30, 40), query: "web: x", radius: 3, rotation: -2))
        #expect(painted.nodes[0].animation?.duration == 0.5)
        #expect(painted.duration == 0.5)
    }

    @Test func aWindowFadesInAndDefaultsToAPlainBoard() throws {
        var (board, _) = try paint { try $0.window(1, 2, 300, 200, ["header": 28, "bg": "#FAF5EA", "tint": "#0F7FFF", "tintAlpha": 0.08]) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        guard case .window(let window) = painted.nodes[0].content else {
            Issue.record("a window")
            return
        }
        #expect(window.board == "plain")
        #expect(window.title == nil)
        #expect(painted.nodes[0].animation?.duration == 0.45)
        #expect(painted.duration == 0.45)
    }

    @Test func threeDMarksHaveTheirTiming() throws {
        var part = Mark(kind: .part3d)
        part.id = "st1p1"
        part.stage = "st1"
        var label3 = Mark(kind: .label3d)
        label3.text = "abc"
        label3.stage = "st1"
        var tick = Mark(kind: .tick3d)
        tick.id = "t1"
        var motion = Mark(kind: .motion3d)
        motion.motion = ["kind": "spin", "target": "st1p1"]
        var (board, _) = try paint {
            try $0.standStage(100, 100, 200, 200)
            try $0.add(part)
            try $0.add(label3)
            try $0.add(tick)
            try $0.add(motion)
            try $0.add(Mark(kind: .camera3d))
        }
        let stage = try #require(board.draw(0, now: 0, pace: 1).painted)
        #expect(stage.nodes[0].animation?.duration == 0.35)
        #expect(stage.duration == 0.12)
        let builtPart = try #require(board.draw(1, now: 0, pace: 1).painted)
        #expect(builtPart.nodes[0].animation?.name == .grow)
        #expect(builtPart.duration == 0.12)
        let word = try #require(board.draw(2, now: 0, pace: 1).painted)
        #expect(word.nodes[0].group == .words)
        #expect(word.nodes[0].animation?.name == .write)
        #expect(near(word.duration, 0.35 + 3 * 0.012))
        for i in 3...5 {
            let marker = try #require(board.draw(i, now: 0, pace: 1).painted)
            #expect(marker.duration == 0)
            #expect(marker.nodes[0].animation?.name == .set)
        }
    }

    @Test func moleculesPaintAnEmptyGroupAndReportWhy() throws {
        var (board, _) = try paint { try $0.molecule("CCO", 1, 2, 30, 40) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        #expect(painted.duration == 0.6)
        #expect(board.report.errors == ["molecule pieces require SmilesDrawer to be loaded"])
    }

    @Test func anUnknownMarkReportsAndPaintsNothing() throws {
        var (board, _) = try paint { try $0.add(Mark(kind: "wiggle")) }
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        #expect(painted.nodes.isEmpty)
        #expect(painted.duration == 0.3)
        #expect(board.report.errors == ["unknown mark \"wiggle\" (0)"])
    }

    @Test func aFarAwayPointWarns() throws {
        var (board, _) = try paint { try $0.line(pts([[-500, 0], [100, 0]])) }
        let result = board.draw(0, now: 0, pace: 1)
        #expect(result.warnings == ["0: a point of this line is far outside the card"])
    }

    /// The clock advances from the unscaled duration, by 0.5 for a dot and 0.7 otherwise.
    @Test func theUnpacedClockFollowsTheBudget() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [700, 0]]))
        try canvas.dot(10, 10, 4)
        try canvas.line(pts([[0, 50], [700, 50]]))
        canvas.step(2)
        try canvas.line(pts([[0, 90], [700, 90]]))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        board.loadWhole(canvas.marks)
        let results = board.drawWhole()
        // Step 1 estimates 0.3 + 0.05 + 0.3, under the 2.6 budget: pace 1.
        #expect(results[0].placed?.start == 0.15)
        #expect(near(results[1].placed!.start, 0.15 + 0.75 * 0.7, 1e-3))
        #expect(near(results[2].placed!.start, 0.15 + 0.75 * 0.7 + 0.12 * 0.5, 1e-3))
        // A step change adds 0.3.
        #expect(near(results[3].placed!.start, 0.15 + 0.75 * 0.7 + 0.12 * 0.5 + 0.75 * 0.7 + 0.3, 1e-3))
    }

    @Test func aLongStepScalesItsPace() throws {
        var canvas = makeCanvas()
        for k in 0..<26 { try canvas.line(pts([[0, Double(k)], [100, Double(k)]])) }
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        board.loadWhole(canvas.marks)
        let results = board.drawWhole()
        // 26 × 0.3 = 7.8; pace = 2.6/7.8 = 1/3, printed durations floor at 0.35.
        #expect(results[0].painted?.masks[0].animation.duration == JS.fixed((0.25 + 100.0 / 1400) * 0.35, 2))
    }

    @Test func aScheduledDrawUsesItsStartAndPace() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [700, 0]]))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        board.arrive(canvas.marks[0])
        let result = board.draw(0, scheduledAt: 2, pace: 0.5)
        #expect(result.placed == PlacedRange(start: 2, end: 2.375))
    }

    @Test func aSkippedMarkIsPassedOverWithItsFallbackSoundTiming() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [100, 0]]))
        try canvas.erase("m0")
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        board.program = ProgramText()
        for m in canvas.marks { board.arrive(m) }
        _ = board.draw(1, now: 0, pace: 1)
        let result = board.draw(0, now: 1, pace: 1)
        #expect(result.painted == nil)
        #expect(result.sound.delay == 0.02)
        #expect(result.sound.duration == 0.4)
        #expect(board.marks[0].isPassed)
    }
}

/// The writer's path.
@Suite("Text painting")
struct TextPaintTests {
    private func written(_ text: String, _ o: MarkOptions = [:], unit: Double = 1) throws -> (TextNode, PaintNode, Double) {
        var canvas = makeCanvas(unit: unit)
        try canvas.text(100, 200, text, o)
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        board.arrive(canvas.marks[0])
        let painted = try #require(board.draw(0, now: 0, pace: 1).painted)
        let node = try #require(painted.nodes.first)
        return (try #require(node.textNode), node, painted.duration)
    }

    @Test func defaultSizesPerStyle() throws {
        #expect(try written("a").0.description.size == 20)
        #expect(try written("a", ["style": "title"]).0.description.size == 24)
        #expect(try written("a", ["style": "body"]).0.description.size == 17)
        #expect(try written("a", ["style": "caps"]).0.description.size == 14)
        #expect(try written("a", ["style": "ui"]).0.description.size == 20)
    }

    @Test func faces() throws {
        #expect(try written("a").0.description.family == "'Patrick Hand', cursive")
        #expect(try written("a", ["style": "mono"]).0.description.family == "'Patrick Hand', cursive")
        #expect(try written("a", ["style": "ui"]).0.description.family == "system-ui, sans-serif")
        #expect(try written("a", ["style": "serif"]).0.description.family == "Georgia, 'Times New Roman', serif")
        #expect(TextFaces.family(forStyle: "hand", usesCardType: true) == "'Barlow', sans-serif")
        #expect(TextFaces.family(forStyle: "ui", usesCardType: true) == "system-ui, sans-serif")
    }

    @Test func titleForcesWeightSixHundred() throws {
        let (node, _, _) = try written("a", ["style": "title", "weight": 300])
        #expect(node.description.weight == 600)
    }

    @Test func weightNames() {
        #expect(TextWeight(label: "bold").value == 700)
        #expect(TextWeight(label: "normal").value == 400)
        #expect(TextWeight(label: "650").value == 650)
        #expect(TextWeight(label: "heavy").value == 400)
    }

    @Test func capsAreUppercaseWithHairSpacesAndAnExpandedDuration() throws {
        let (node, paintNode, duration) = try written("abc", ["style": "caps"])
        #expect(node.description.lines[0].text == "A\u{200A}B\u{200A}C")
        #expect(node.description.weight == 600)
        // The write uses the expanded length 2n−1 = 5.
        #expect(paintNode.animation?.duration == JS.fixed(0.4 + 5 * 0.015, 2))
        #expect(near(duration, 0.35 + 5 * 0.012))
    }

    @Test func theWriteNameCarriesTheSpecDuration() throws {
        let (_, paintNode, duration) = try written("Hello world")
        #expect(paintNode.animation?.name == .write)
        // 0.4 + 11·0.015 lands just under 0.565, so it prints as 0.56.
        #expect(paintNode.animation?.duration == 0.56)
        #expect(paintNode.group == .words)
        #expect(near(duration, 0.35 + 11 * 0.012))
    }

    @Test func aSmallSizeIsRaisedToTheFloor() throws {
        #expect(try written("a", ["size": 12]).0.description.size == 13)
        // ui floors at 8 points: at unit 2 that is 4 units.
        #expect(try written("a", ["size": 6, "style": "ui"], unit: 2).0.description.size == 6)
        #expect(try written("a", ["size": 3, "style": "ui"], unit: 2).0.description.size == 4)
    }

    @Test func wrappingGreedilyOnSpacesAndLiftingTheFirstLine() throws {
        // Estimated width 0.47 per character at size 20: 9.4 units a character. maxW 60 fits "aaa bbb" no, "aaa" yes.
        let (node, _, _) = try written("aaa bbb ccc", ["wrap": 40])
        #expect(node.description.lines.map(\.text) == ["aaa", "bbb", "ccc"])
        #expect(node.description.lines.map(\.dy) == [0, 26, 26])
        #expect(node.description.y == 200 - 2 * 20 * 1.3 / 2)
        #expect(node.description.lines[1].x == 100)
    }

    @Test func alphabeticBaselineAndTopSkipTheLift() throws {
        let (alphabetic, _, _) = try written("aaa bbb", ["wrap": 40, "baseline": "alphabetic"])
        #expect(alphabetic.description.y == 200)
        #expect(alphabetic.description.lines.count == 2)
        let (top, _, _) = try written("aaa bbb", ["wrap": 40, "top": true])
        #expect(top.description.y == 200)
        #expect(top.description.baseline == "alphabetic")
    }

    @Test func explicitLinesLiftOnlyWithFitOrWrap() throws {
        let (plain, _, _) = try written("a\nb")
        #expect(plain.description.y == 200)
        #expect(plain.description.lines.map(\.text) == ["a", "b"])
        let (lifted, _, _) = try written("a\nb", ["fit": [500, 500]])
        #expect(lifted.description.y == 200 - 13)
    }

    @Test func lineHeightOverridesAboveZeroPointEight() throws {
        #expect(try written("a\nb", ["lineHeight": 1.1]).0.description.lines[1].dy == 22)
        #expect(try written("a\nb", ["lineHeight": 0.5]).0.description.lines[1].dy == 26)
    }

    @Test func fitShrinksByEightPercentStepsToOneDecimal() throws {
        // "abcdefgh" at 20 is 75.2 wide. To fit 60: 20 → 18.4 → 16.9 → 15.6 (58.7 wide once printed to one decimal).
        let (node, _, _) = try written("abcdefgh", ["fit": [60, 100]])
        #expect(node.description.size == 15.6)
    }

    @Test func fitDoesNotRecomputeTheLift() throws {
        let (node, _, _) = try written("a\nb", ["fit": [500, 30]])
        #expect(node.description.y == 200 - 13)
        #expect(node.description.size < 20)
        #expect(node.description.lines[1].dy < 26)
    }

    @Test func rotationIsInDegreesAboutTheAnchorPoint() throws {
        let (node, _, _) = try written("a", ["rot": 12])
        #expect(node.rotation == 12)
        #expect(node.rotationCentre == CGPoint(x: 100, y: 200))
    }

    @Test func knockoutComesFromACardGround() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 400, 300)
        try canvas.text(200, 250, "on card")
        try canvas.text(900, 700, "loose")
        let board = drawn(canvas)
        let onCard = try #require(textNode(board.nodes(of: 1)))
        #expect(onCard.knockoutColour == "#EFF2F6")
        #expect(onCard.knockoutWidth == 9)
        let loose = try #require(textNode(board.nodes(of: 2)))
        #expect(loose.knockoutColour == nil)
    }

    @Test func aKnockoutBlendsWhatWasDrawnOnTheCard() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 400, 300)
        try canvas.rect(200, 200, 100, 100, ["fill": "#000000", "fillAlpha": 0.5])
        try canvas.rect(320, 200, 100, 100, ["fill": "#102030"])
        try canvas.text(250, 250, "half", ["anchor": "middle"])
        try canvas.text(370, 250, "solid", ["anchor": "middle"])
        let board = drawn(canvas)
        #expect(textNode(board.nodes(of: 3))?.knockoutColour == "#78797b")
        // A solid shape is the newest ground, and only cards and windows lend a colour.
        #expect(textNode(board.nodes(of: 4))?.knockoutColour == nil)
    }

    @Test func knockoutCanBeOff() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 400, 300)
        try canvas.text(200, 250, "a", ["knockout": false])
        #expect(textNode(drawn(canvas).nodes(of: 1))?.knockoutColour == nil)
    }

    @Test func wordsAreDodgedOnlyWhenPlaceable() throws {
        var canvas = makeCanvas()
        try canvas.text(100, 100, "first words")
        try canvas.text(100, 100, "second words")
        try canvas.text(100, 100, "third words", ["place": false])
        let board = drawn(canvas)
        #expect(textNode(board.nodes(of: 0))?.nudge == nil)
        #expect(textNode(board.nodes(of: 1))?.nudge != nil)
        #expect(textNode(board.nodes(of: 2))?.nudge == nil)
        #expect(board.report.warnings.contains { $0.hasPrefix("moved label \"second words\"") })
    }

    @Test func offCanvasWordsShiftJustEnoughToFit() throws {
        var canvas = makeCanvas()
        try canvas.text(1270, 100, "abc")
        let node = try #require(textNode(drawn(canvas).nodes(of: 0)))
        let nudge = try #require(node.nudge)
        // Width 28.2: right edge 1298.2 pulled to 1276.
        #expect(near(Double(nudge.x), 1276 - 1298.2, 1e-9))
        #expect(nudge.y == 0)
    }

    @Test func multiLineWordsDoNotDodgeButStillFit() throws {
        var canvas = makeCanvas()
        try canvas.text(100, 100, "aaa")
        try canvas.text(100, 100, "aaa\nbbb")
        #expect(textNode(drawn(canvas).nodes(of: 1))?.nudge == nil)
    }

    @Test func renderedNudgeHasOneDecimal() {
        let node = TextNode(description: TextDescription(family: "", size: 1, weight: 400, anchor: .start, baseline: "auto", x: 0, y: 0, lines: []), fill: "", weight: nil, rotation: nil, rotationCentre: nil, knockoutColour: nil, knockoutWidth: nil, nudge: CGPoint(x: 12.909, y: -3.25), box: Box(0, 0, 0, 0))
        #expect(node.renderedNudge == CGPoint(x: 12.9, y: -3.3))
    }

    @Test func wrapHelperKeepsAnOverlongFirstWord() {
        let lines = TextFaces.wrapped("aaaaaaaaaa b", maxWidth: 3) { Double($0.count) }
        #expect(lines == ["aaaaaaaaaa", "b"])
    }
}

/// The host's per-letter model. Numbers worked from those formulas.
@Suite("Writer timing")
struct WriterTimingTests {
    private let line = TextWritePlan.Line(x: 10, baseline: 100, width: 30, glyphs: [
        TextWritePlan.Glyph(x: 0, advance: 10), TextWritePlan.Glyph(x: 10, advance: 10), TextWritePlan.Glyph(x: 20, advance: 10),
    ])

    @Test func lettersAreLinearInWritingDistance() {
        let plan = TextWritePlan(lines: [line], fontSize: 20, duration: 0.5, begin: 2)
        #expect(plan.total == 30)
        #expect(plan.letterDuration == 0.11)
        #expect(near(plan.span, 0.39))
        #expect(near(plan.letters[0].begin, 2 + 0.39 * 5 / 30))
        #expect(near(plan.letters[1].begin, 2 + 0.39 * 15 / 30))
        #expect(near(plan.letters[2].begin, 2 + 0.39 * 25 / 30))
        #expect(plan.letters[0].centre == CGPoint(x: 15, y: 100 - 0.32 * 20))
        #expect(plan.letters[2].centre == CGPoint(x: 35, y: 100 - 0.32 * 20))
    }

    @Test func aLineBreakCostsWritingDistance() {
        let second = TextWritePlan.Line(x: 10, baseline: 126, width: 10, glyphs: [TextWritePlan.Glyph(x: 0, advance: 10)])
        let plan = TextWritePlan(lines: [line, second], fontSize: 20, duration: 1, begin: 0)
        // 30 + 0.8·20 + 10 = 56, and the last break is not counted.
        #expect(plan.total == 56)
        #expect(plan.letters[3].along == 30 + 16 + 5)
        #expect(plan.penLines[1].alongStart == 46)
        #expect(plan.penLines[1].alongEnd == 56)
        #expect(plan.penLines[1].y == 126 - 0.3 * 20)
    }

    @Test func letterDurationIsClamped() {
        #expect(TextWritePlan(lines: [line], fontSize: 20, duration: 0.1, begin: 0).letterDuration == 0.07)
        #expect(TextWritePlan(lines: [line], fontSize: 20, duration: 2, begin: 0).letterDuration == 0.16)
    }

    @Test func spanHasAFloor() {
        #expect(TextWritePlan(lines: [line], fontSize: 20, duration: 0.05, begin: 0).span == 0.01)
    }

    @Test func totalHasAFloorOfOne() {
        let plan = TextWritePlan(lines: [TextWritePlan.Line(x: 0, baseline: 0, width: 0, glyphs: [])], fontSize: 20, duration: 1, begin: 0)
        #expect(plan.total == 1)
    }

    @Test func penLineTiming() {
        let plan = TextWritePlan(lines: [line], fontSize: 20, duration: 0.5, begin: 2)
        let pen = plan.penLines[0]
        #expect(near(pen.begin, 2 + 0.5 * 0.11))
        #expect(near(pen.duration, 0.39))
        let brief = TextWritePlan(lines: [TextWritePlan.Line(x: 0, baseline: 0, width: 1, glyphs: [TextWritePlan.Glyph(x: 0, advance: 1)])], fontSize: 20, duration: 0.02, begin: 0)
        #expect(brief.penLines[0].duration == 0.05)
    }

    @Test func aLineWithNoWidthGetsNoPenStroke() {
        let plan = TextWritePlan(lines: [TextWritePlan.Line(x: 5, baseline: 0, width: 0, glyphs: [])], fontSize: 20, duration: 1, begin: 0)
        #expect(plan.penLines.isEmpty)
    }

    @Test func aLetterStartsSmallAndLow() {
        let start = TextWritePlan.startTransform(fontSize: 50)
        #expect(start.opacity == 0)
        #expect(start.scale == 0.86)
        #expect(start.translateY == 3)
        #expect(TextWritePlan.letterCurve == CubicBezier(0.2, 0.7, 0.3, 1))
    }
}

@Suite("Text shaping constants")
struct TextShapingTests {
    @Test func syntheticBold() {
        #expect(near(TextShaping.syntheticBoldWidth(fontSize: 9), 9.0 / 24))
        #expect(near(TextShaping.syntheticBoldWidth(fontSize: 36), 36 * (1.0 / 24 - 1.0 / 96)))
        #expect(near(TextShaping.syntheticBoldWidth(fontSize: 22.5), 22.5 * (1.0 / 24 - 0.5 / 96)))
    }

    @Test func dilationCapsAtPointSevenPixels() {
        #expect(near(TextShaping.dilation(fontSize: 20, pixelsPerUnit: 2), 0.0128 * 20))
        #expect(near(TextShaping.dilation(fontSize: 100, pixelsPerUnit: 2), 0.35))
        #expect(TextShaping.dilation(fontSize: 0.1, pixelsPerUnit: 1) == 0)
        #expect(near(TextShaping.glyphStrokeWidth(fontSize: 20, pixelsPerUnit: 2, syntheticBold: true), 0.0128 * 20 + TextShaping.syntheticBoldWidth(fontSize: 20)))
    }

    @Test func glyphGrid() {
        #expect(TextShaping.glyphGridPixels(fontSize: 33.5, pixelsPerUnit: 1) == 1)
        #expect(TextShaping.glyphGridPixels(fontSize: 33.4, pixelsPerUnit: 1) == 0.5)
        #expect(TextShaping.snapped(10.3, gridPixels: 0.5) == 10)
        #expect(TextShaping.snapped(10.4999, gridPixels: 0.5) == 10.5)
        #expect(TextShaping.snapsGlyphs(linearPartIsIdentity: true, pixelsPerUnit: 2))
        #expect(!TextShaping.snapsGlyphs(linearPartIsIdentity: false, pixelsPerUnit: 2))
    }

    @Test func baselineOffsets() {
        let offset = { (b: String) in TextShaping.baselineOffset(b, ascent: 10, descent: 2, xHeight: 6) }
        #expect(offset("middle") == 3)
        #expect(offset("central") == 4)
        #expect(offset("hanging") == 8)
        #expect(offset("mathematical") == 5)
        #expect(offset("text-before-edge") == 10)
        #expect(offset("ideographic") == -2)
        #expect(offset("auto") == 0)
        #expect(offset("alphabetic") == 0)
    }

    @Test func anchors() {
        #expect(TextShaping.anchorOffset(.start, advance: 10) == 0)
        #expect(TextShaping.anchorOffset(.middle, advance: 10) == -5)
        #expect(TextShaping.anchorOffset(.end, advance: 10) == -10)
    }

    @Test func familyListsResolve() {
        #expect(TextShaping.face(forFamily: "'Patrick Hand', cursive") == .patrickHand)
        #expect(TextShaping.face(forFamily: "'Barlow', sans-serif") == .barlow)
        #expect(TextShaping.face(forFamily: "system-ui, sans-serif") == .systemUI)
        #expect(TextShaping.face(forFamily: "Georgia, 'Times New Roman', serif") == .georgia)
        #expect(TextShaping.face(forFamily: "cursive") == .appleChancery)
        #expect(TextShaping.face(forFamily: "nothing known") == .helvetica)
    }

    @Test func textGlowIsKeyedOnTheExactFill() {
        let white = TextShaping.textGlow(forFill: "#FFFFFF")
        #expect(white?.tight.radius == 0.6)
        #expect(white?.wide.opacity == 0.55)
        #expect(white?.wide.offsetY == 1)
        let dark = TextShaping.textGlow(forFill: "#15171C")
        #expect(dark?.tight.radius == 0.7)
        #expect(dark?.wide.radius == 2)
        #expect(TextShaping.textGlow(forFill: "#ffffff") == nil)
    }
}

@Suite("Marquee")
struct MarqueeTests {
    /// "At D=0.55: response 0.4785, stiffness ≈172.4, damping ≈17.9."
    @Test func theSpringAtTheDefaultDuration() {
        let spring = MarqueeSpring()
        #expect(near(spring.response, 0.4785, 1e-9))
        #expect(near(spring.stiffness, 172.4, 0.05))
        #expect(near(spring.damping, 17.9, 0.05))
        #expect(spring.mass == 1)
        #expect(near(spring.damping, 1.36 * spring.stiffness.squareRoot()))
    }

    @Test func aShortSpringHasAFloorOnItsResponse() {
        #expect(MarqueeSpring(duration: 0.1).response == 0.15)
    }

    @Test func thePlanMatchesTheLayerTable() {
        let plan = MarqueePlan(box: MarqueeBox(x: 100, y: 50, w: 200, h: 80, radius: 10), pointsPerUnit: 2)
        let u = 0.5
        #expect(plan.unitsPerPoint == u)
        #expect(plan.finalBox.radius == 10)
        #expect(plan.startBox.w == 4)
        #expect(near(plan.startBox.h, 1.6))
        #expect(plan.startBox.radius == 0.2)
        #expect(plan.mainShadowOpacity == 0.55)
        #expect(plan.mainShadowRadius == 12 * u)
        #expect(plan.ghostAlpha == 0.18)
        #expect(plan.ghostWidth == u)
        #expect(plan.ghostDash == [5 * u, 6 * u])
        #expect(near(plan.ghostFade.duration, 1.2 * 0.55))
        #expect(plan.ghostFade.delay == 0)
        #expect(plan.bandAlpha == 0.45)
        #expect(plan.bandWidth == 1.5 * u)
        #expect(plan.bandDash == [4 * u, 4 * u])
        #expect(plan.bandStart == CGPoint(x: 100 + 3 * u, y: 50 + 3 * u))
        #expect(plan.bandEndTo == CGPoint(x: 300 - 3 * u, y: 130 - 3 * u))
        #expect(near(plan.bandFade.delay, 0.4 * 0.55))
        #expect(near(plan.bandFade.duration, 0.8 * 0.55))
        #expect(plan.knobRadius == 3.5 * u)
        #expect(plan.knobStrokeWidth == 2 * u)
        #expect(near(plan.knobFade.delay, 0.8))
        #expect(plan.knobFade.duration == 0.3)
        #expect(plan.hostBoundsInset == -10)
        #expect(MarqueePlan.cursorCurve == CubicBezier(0.2, 0.85, 0.3, 1))
    }

    @Test func theRadiusStaysUnderHalfTheShorterSide() {
        let plan = MarqueePlan(box: MarqueeBox(x: 0, y: 0, w: 100, h: 20, radius: 50), pointsPerUnit: 1)
        #expect(near(plan.finalBox.radius, 9.999))
    }

    @Test func aFramePaintsATintAndAHandle() throws {
        var canvas = makeCanvas(unit: 1.125)
        try canvas.frame(650, 600, 200, 90, "Area")
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        let tint = try #require(board.draw(0, now: 0, pace: 1).painted)
        guard case .marqueeTint(let t) = tint.nodes[0].content else {
            Issue.record("the tint")
            return
        }
        #expect(t.colour == "#3380FF")
        #expect(t.opacity == 0.07)
        #expect(tint.nodes[0].animation?.name == .marquee)
        #expect(tint.nodes[0].animation?.duration == 0.55)
        #expect(tint.duration == 0.3)
        let line = try #require(board.draw(1, now: 0, pace: 1).painted)
        guard case .marqueeLine(let l) = line.nodes[0].content else {
            Issue.record("the handle")
            return
        }
        #expect(l.dashOn == 7.11)
        #expect(l.dashOff == 4.44)
        #expect(l.box.radius == 7.11)
        #expect(line.duration == 0.55)
        #expect(line.masks.isEmpty)
    }
}

@Suite("Wash and grain")
struct FilterTests {
    @Test func theDisplacementShift() {
        // Int(3.5·ppu·n + 0.5 − 1.75·ppu)
        #expect(WashFilter.shift(sample: 0.5, pixelsPerUnit: 2) == 0)
        #expect(WashFilter.shift(sample: 1, pixelsPerUnit: 2) == 4)
        #expect(WashFilter.shift(sample: 0, pixelsPerUnit: 2) == -3)
        let sample = WashFilter.samplePosition(pixelX: 3, pixelY: 5, pixelsPerUnit: 2)
        #expect(sample.x == 2)
        #expect(sample.y == 3)
    }

    @Test func grainAlpha() {
        #expect(GrainFilter.alpha(sample: 0) == 1)
        #expect(near(GrainFilter.alpha(sample: 0.5), 0.5))
        #expect(GrainFilter.alpha(sample: 1) == 0)
    }

    /// The filter specification's own check on its generator.
    @Test func theGeneratorMatchesItsPublishedVector() {
        var seed = 1
        for _ in 0..<10000 { seed = SVGTurbulence.random(seed) }
        #expect(seed == 1_043_618_065)
    }

    @Test func noiseStaysInRangeAndRepeats() {
        let a = WashFilter.noise(), b = WashFilter.noise()
        var seen: Set<Double> = []
        for k in 0..<200 {
            let x = Double(k) * 3.7, y = Double(k) * 1.3
            let value = a.sample(x: x, y: y)
            #expect(value >= 0 && value <= 1)
            #expect(value == b.sample(x: x, y: y))
            seen.insert(value)
        }
        #expect(seen.count > 100)
        #expect(GrainFilter.noise().sample(x: 1.5, y: 2.5) != WashFilter.noise().sample(x: 1.5, y: 2.5))
    }

    @Test func filterParameters() {
        #expect(WashFilter.seed == 3)
        #expect(WashFilter.baseFrequency == 0.035)
        #expect(WashFilter.octaves == 2)
        #expect(WashFilter.displacementScale == 3.5)
        #expect(GrainFilter.seed == 7)
        #expect(GrainFilter.baseFrequency == 0.9)
        #expect(GrainFilter.octaves == 1)
    }
}
