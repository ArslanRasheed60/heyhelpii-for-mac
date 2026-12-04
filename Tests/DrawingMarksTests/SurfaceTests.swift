import CoreGraphics
import Foundation
import Testing
@testable import DrawingMarks

/// The program's arithmetic, with values worked from its formulas.
@Suite("Program arithmetic")
struct ArithmeticTests {
    private func call(_ name: String, _ args: [MarkValue]) throws -> MarkValue {
        var canvas = makeCanvas()
        return try canvas.call(name, args)
    }

    private func pair(_ value: MarkValue) -> (Double, Double)? {
        guard let a = value.asArray, a.count == 2, let x = a[0].asNumber, let y = a[1].asNumber else { return nil }
        return (x, y)
    }

    @Test func rangeCountsFromZero() throws {
        #expect(try call("range", [3]) == [0, 1, 2])
        #expect(try call("range", [2.9]) == [0, 1])
        #expect(try call("range", [0]) == [])
        #expect(try call("range", [-4]) == [])
    }

    @Test func scalars() throws {
        #expect(try call("lerp", [10, 20, 0.25]) == 12.5)
        #expect(try call("dist", [[0, 0], [3, 4]]) == 5)
        #expect(try call("angle", [[1, 1], [1, 3]]).asNumber == Double.pi / 2)
    }

    @Test func vectors() throws {
        #expect(try call("add", [[1, 2], [3, 4]]) == [4, 6])
        #expect(try call("sub", [[1, 2], [3, 5]]) == [-2, -3])
        #expect(try call("mul", [[1, 2], 3]) == [3, 6])
        #expect(try call("mid", [[0, 2], [4, 4]]) == [2, 3])
        #expect(try call("along", [[0, 0], [10, 20], 0.5]) == [5, 10])
    }

    @Test func polarAndRotate() throws {
        let p = try #require(pair(try call("polar", [10, 20, 5, 0])))
        #expect(p == (15, 20))
        let q = try #require(pair(try call("rotate", [[2, 1], [1, 1], .number(Double.pi / 2)])))
        #expect(near(q.0, 1, 1e-12) && near(q.1, 2, 1e-12))
    }

    @Test func perpIsAUnitQuarterTurn() throws {
        #expect(try call("perp", [[0, 0], [0, 2]]) == [-1, 0])
        // A zero length divides by one.
        #expect(try call("perp", [[3, 3], [3, 3]]).asArray?[1] == 0)
    }

    @Test func nothingForAVectorThrows() {
        var canvas = makeCanvas()
        #expect(throws: MarkCanvas.CallError.notAVector("add")) { try canvas.call("add", [[1, 2]]) }
        #expect(throws: MarkCanvas.CallError.notAVector("mid")) { try canvas.call("mid", [.null, [1, 2]]) }
    }

    @Test func theNativeHelpersAgree() {
        let (a, b) = (CGPoint(x: 1, y: 1), CGPoint(x: 4, y: 5))
        #expect(MarkMath.distance(a, b) == 5)
        #expect(MarkMath.mid(a, b) == CGPoint(x: 2.5, y: 3))
        #expect(MarkMath.along(a, b, 2) == CGPoint(x: 7, y: 9))
        #expect(MarkMath.polar(1, 2, 3, 0) == CGPoint(x: 4, y: 2))
        #expect(MarkMath.lerp(1, 3, 0.5) == 2)
        #expect(MarkMath.perp(a, b) == CGPoint(x: -0.8, y: 0.6))
        #expect(MarkMath.angle(a, CGPoint(x: 2, y: 1)) == 0)
        #expect(MarkMath.perp(a, a) == CGPoint(x: -0.0, y: 0))
    }
}

@Suite("Constants")
struct ConstantTests {
    @Test func painter() {
        #expect(PainterConstants.maskRemovalSlack == 0.05)
        #expect(PainterConstants.maskRemovalMinimumStrokeEnd == 0.999)
        #expect(PainterConstants.maskRemovalTimerFloor == 0.01)
        #expect(PainterConstants.minimumHostDuration == 0.001)
        #expect(PainterConstants.windowFadeStartScale == 0.96)
        #expect(PainterConstants.windowGrowthDuration == 0.5)
        #expect(PainterConstants.defaultWindowBackground == "#FAF5EA")
        #expect(PainterConstants.defaultWindowTint == "#0F7FFF")
        #expect(PainterConstants.photoArrivalDuration == 0.45)
        #expect(PainterConstants.photoArrivalStartScale == 1.03)
        #expect(PainterConstants.highlightOpacity == 0.72)
        #expect(PainterConstants.highlightDefaultTone == "butter")
        #expect(PainterConstants.markLimit == 2000)
        #expect(PainterConstants.editMarkBase == 2000)
        #expect(PainterConstants.warningLimit == 40)
    }

    @Test func curves() {
        #expect(CubicBezier.screenPen == CubicBezier(0.35, 0.2, 0.55, 0.95))
        #expect(CubicBezier.labPen == CubicBezier(0.4, 0.1, 0.3, 1))
        #expect(CubicBezier.easeOut == CubicBezier(0, 0, 0.58, 1))
        #expect(CubicBezier.hostDefault == CubicBezier(0.25, 0.1, 0.25, 1))
        #expect(CubicBezier.editMotion == CubicBezier(0.455, 0.03, 0.515, 0.955))
        #expect(CubicBezier.letter == CubicBezier(0.2, 0.7, 0.3, 1))
        #expect(CubicBezier.grow == CubicBezier(0.22, 1, 0.36, 1))
        #expect(CubicBezier.frameCursor == CubicBezier(0.2, 0.85, 0.3, 1))
    }

    @Test func aCurveStartsAndEndsWhereItShould() {
        #expect(CubicBezier.editMotion.value(at: 0) == 0)
        #expect(CubicBezier.editMotion.value(at: 1) == 1)
        // A linear curve answers its own time.
        #expect(near(CubicBezier(1.0 / 3, 1.0 / 3, 2.0 / 3, 2.0 / 3).value(at: 0.3), 0.3, 1e-9))
    }

    @Test func pens() {
        #expect(PenConfig.screen.duration(forLength: 0) == 0.3)
        #expect(PenConfig.screen.duration(forLength: 700) == 0.75)
        #expect(PenConfig.screen.duration(forLength: 100000) == 1.4)
        #expect(PenConfig.screen.washMaxArea == 60000)
        #expect(PenConfig.screen.curve == .screenPen)
        #expect(PenConfig.lab.duration(forLength: 60) == 0.14)
        #expect(PenConfig.lab.duration(forLength: 300) == 0.5)
        #expect(PenConfig.lab.duration(forLength: 6000) == 0.7)
        #expect(PenConfig.lab.curve == .labPen)
        #expect(PenConfig.screen.halo(forColour: "#ffffff")?.first == HaloBand(colour: "#080E1E", opacity: 0.16, width: 7))
        #expect(PenConfig.screen.halo(forColour: "#30333A") == nil)
    }

    @Test func textFaces() {
        #expect(TextFaces.family(forStyle: nil) == "'Patrick Hand', cursive")
        #expect(TextFaces.family(forStyle: "mono") == "'Patrick Hand', cursive")
        #expect(TextFaces.family(forStyle: "ui") == "system-ui, sans-serif")
        #expect(TextFaces.family(forStyle: "serif") == "Georgia, 'Times New Roman', serif")
        #expect(TextFaces.family(forStyle: "hand", usesCardType: true) == "'Barlow', sans-serif")
        #expect(TextFaces.family(forStyle: "ui", usesCardType: true) == "system-ui, sans-serif")
        #expect(TextFaces.defaultSize(forStyle: "title") == 24)
        #expect(TextFaces.defaultSize(forStyle: "body") == 17)
        #expect(TextFaces.defaultSize(forStyle: "caps") == 14)
        #expect(TextFaces.defaultSize(forStyle: "hand") == 20)
        #expect(TextFaces.minimumSize(forStyle: "hand", unitPoints: 2) == 13)
        #expect(TextFaces.minimumSize(forStyle: "ui", unitPoints: 2) == 4)
        #expect(TextFaces.capsText("ab") == "A\u{200A}B")
    }

    @Test func chromaticMeansAWideChannelSpread() {
        #expect(Tones.isChromatic("#F2706B"))
        #expect(!Tones.isChromatic("#7E838D"))
        #expect(!Tones.isChromatic("#30333A"))
    }

    @Test func marksKnowTheirKinds() {
        #expect(MarkKind.part3d.is3D && MarkKind.stage3d.is3D && MarkKind.label3d.is3D && MarkKind.tick3d.is3D && MarkKind.motion3d.is3D && MarkKind.camera3d.is3D)
        #expect(!MarkKind.line.is3D && !MarkKind.window.is3D)
    }

    @Test func dashLengths() {
        #expect(DashSpec.automatic.onLength(size: 2) == 8)
        #expect(DashSpec.automatic.onLength(size: 4) == 12)
        #expect(DashSpec.length(5).onLength(size: 4) == 5)
    }
}

@Suite("Boxes and transforms")
struct BoxArithmeticTests {
    @Test func edgesAndBoxesConvert() {
        let e = Edges(1, 2, 4, 6)
        #expect(e.width == 3)
        #expect(e.height == 4)
        #expect(e.centre == CGPoint(x: 2.5, y: 4))
        #expect(Box(1, 2, 3, 4).edges == e)
    }

    @Test func aUnionTakesTheOuterEdges() {
        #expect(Edges(0, 0, 1, 1).union(Edges(-1, 2, 3, 4)) == Edges(-1, 0, 3, 4))
        #expect(Edges.union([nil, Edges(0, 0, 1, 1), nil, Edges(1, 1, 2, 2)]) == Edges(0, 0, 2, 2))
        #expect(Edges.union([nil]) == nil)
    }

    @Test func aTransformScalesThenMoves() {
        let t = MarkTransform(k: 2, tx: 5, ty: -5)
        #expect(Edges(1, 1, 2, 2).applying(t) == Edges(7, -3, 9, -1))
    }

    /// k to 4 decimals, the shifts to 2, as the host receives them.
    @Test func aRenderedTransformIsQuantized() {
        let r = MarkTransform(k: 1.234567, tx: 1.005001, ty: -2.5).rendered
        #expect(r.k == 1.2346)
        #expect(r.tx == 1.01)
        #expect(r.ty == -2.5)
    }

    @Test func aLiveBoxAddsItsNudgeThenItsTransform() {
        let b = Box(10, 10, 20, 10)
        #expect(Placement.liveBox(b, nudge: nil, transform: nil) == b)
        #expect(Placement.liveBox(b, nudge: CGPoint(x: 1, y: 2), transform: nil) == Box(11, 12, 20, 10))
        #expect(Placement.liveBox(b, nudge: CGPoint(x: 1, y: 2), transform: MarkTransform(k: 2, tx: 3, ty: 4)) == Box(25, 28, 40, 20))
    }
}

@Suite("Geometry helpers")
struct GeometryHelperTests {
    /// 28 points, 7 per corner, top-right first, at half the height's radius.
    @Test func aCapsuleIsARoundRectOfFullRadius() {
        let ring = HandGeometry.capsule(10, 20, 100, 20)
        #expect(ring.count == 28)
        #expect(nearPoint(ring.first, 100, 20, 1e-9))
        #expect(ring.allSatisfy { Double($0.x) >= 10 - 1e-9 && Double($0.x) <= 110 + 1e-9 && Double($0.y) >= 20 - 1e-9 && Double($0.y) <= 40 + 1e-9 })
    }

    @Test func aPlainCornerListWalksClockwise() {
        #expect(HandGeometry.corners(1, 2, 3, 4) == pts([[1, 2], [4, 2], [4, 6], [1, 6]]))
    }

    @Test func aPathMakesACoreGraphicsPathWithTheSameBox() {
        let d = "M0 2 Q50 -1 100 1 L100 20 Z"
        let path = SVGPath(d)
        let box = path.cgPath.boundingBoxOfPath
        let bounds = path.bounds!
        #expect(near(Double(box.minX), bounds.x, 1e-6))
        #expect(near(Double(box.minY), bounds.y, 1e-6))
        #expect(near(Double(box.width), bounds.w, 1e-6))
        #expect(near(Double(box.height), bounds.h, 1e-6))
    }
}

@Suite("Pieces at another ink and unit")
struct OtherInkTests {
    /// Ink `#ABCDEF`, unit 2.
    @Test func thePiecesUseTheInksTones() throws {
        var canvas = makeCanvas(unit: 2, ink: "#ABCDEF")
        try canvas.label(100, 100, "Pill")
        let m = canvas.marks
        #expect(m.map(\.fill).prefix(6) == ["#1C1E24", "#4D5C6C", "#D5E6F7", "#D9E9F8", "#F7FAFD", "#FFFFFF"])
        #expect(m[6].size == 6)
        #expect(m[6].tone == "#15171C")
        try canvas.paper(300, 300, 100, 100)
        let window = try #require(canvas.marks.last)
        #expect(window.bg == "#F6F3EA")
        #expect(window.tint == "#ABCDEF")
        #expect(window.tintAlpha == 0.09)
        #expect(window.header == 14)
        #expect(window.pad == 12)
    }

    @Test func aTagIsALabel() throws {
        var a = makeCanvas()
        var b = makeCanvas()
        #expect(try a.tag(100, 100, "Name") == b.label(100, 100, "Name"))
        #expect(a.marks == b.marks)
    }

    /// A legend key keeps its colour on a dark screen, through the whole pipeline.
    @Test func aLegendKeyKeepsItsTone() throws {
        var canvas = makeCanvas(host: CanvasHost(lumFor: { _, _, _, _ in 0.1 }))
        try canvas.legend(200, 400, [("ink", "words")])
        let board = drawn(canvas)
        guard case .disc(let disc)? = board.nodes(of: 0).first?.content else {
            Issue.record("a key is a dot")
            return
        }
        #expect(disc.colour == "#30333A")
    }

    /// `beginStream` gives units and points; `unitPoints` is their ratio.
    @Test func unitPointsFollowTheDisplay() {
        #expect(CanvasConfig(width: 1280, height: 800, displayWidth: 1440).unitPoints == 1.125)
        #expect(CanvasConfig(width: 1280, height: 800, displayWidth: 0).unitPoints == 1)
        #expect(CanvasConfig(width: 0, height: 800, displayWidth: 100).unitPoints == 1)
        #expect(CanvasConfig(width: 1280, height: 800, unitPoints: -1).unitPoints == 1)
        #expect(CanvasConfig(width: 1280, height: 800, unitPoints: 2).pt(12) == 6)
        #expect(CanvasConfig(width: 1280, height: 800, ink: "#abcdef").ink == "#ABCDEF")
    }
}

@Suite("Board timing")
struct BoardTimingTests {
    @Test func aFirstEligibleMarkFliesForNearlyHalfASecond() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [100, 0]]))
        try canvas.line(pts([[0, 10], [100, 10]]))
        try canvas.line(pts([[1000, 700], [1100, 700]]))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        let first = board.draw(0, now: 0, pace: 1)
        #expect(near(first.placed?.start ?? -1, 0.47, 1e-9))
        // Under 110 away: no flight, but it waits for the pen's landing.
        let second = board.draw(1, now: 0, pace: 1)
        #expect(near(second.placed?.start ?? -1, 0.47, 1e-9))
        // Far: min(0.55, 0.2 + distance/2400), from the mark centre to the pen's last spot.
        let third = board.draw(2, now: 0, pace: 1)
        let distance = hypot(1050.0 - 50, 700.0 - 10)
        #expect(near(third.placed?.start ?? -1, 0.47 + Swift.min(0.55, 0.2 + distance / 2400), 1e-9))
    }

    @Test func actionsDoNotMoveThePen() throws {
        var canvas = makeCanvas()
        try canvas.copyText("x")
        try canvas.openPage("https://x.y")
        try canvas.handOff("t")
        try canvas.typeText(100, 100, "x")
        try canvas.button(100, 100, "Go", ["ask": "x"])
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        for i in canvas.marks.indices {
            #expect(near(board.draw(i, now: 0, pace: 1).placed?.start ?? -1, 0.02, 1e-9))
        }
    }

    @Test func startsInIsAPlacedMarksDelay() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [700, 0]]))
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        for m in canvas.marks { board.arrive(m) }
        #expect(board.startsIn(0, now: 0) == nil)
        _ = board.draw(0, now: 0, pace: 1)
        let spot = try #require(board.startsIn(0, now: 0.1))
        #expect(near(spot.delay, 0.37, 1e-9))
        #expect(near(spot.duration, 0.75, 1e-9))
        #expect(board.startsIn(99, now: 0) == nil)
    }

    @Test func dropNowTakesMarksOffBriskly() throws {
        var canvas = makeCanvas()
        try canvas.line(pts([[0, 0], [100, 0]]))
        try canvas.text(100, 100, "x")
        var board = drawn(canvas)
        #expect(board.visibleCount == 2)
        let motions = board.dropNow([0, 1], now: 3)
        #expect(motions.count == 2)
        #expect(board.visibleCount == 0)
        #expect(board.mark(0)?.isDropped == true)
    }
}

@Suite("Vocabulary")
struct VocabularyTests {
    /// The app reads these from the program text. They draw nothing.
    @Test func noMarkCallsDrawNothing() throws {
        for name in PieceVocabulary.noMarkCalls {
            var canvas = makeCanvas()
            #expect(try canvas.call(name, ["words"]) == .null)
            #expect(canvas.marks.isEmpty)
        }
    }

    /// Everything else in the vocabulary draws, given sensible arguments.
    @Test func everyOtherPieceMakesMarks() throws {
        let boxed: [MarkValue] = [100, 100, 100, 40, "Name"]
        let args: [String: [MarkValue]] = [
            "label": [100, 100, "Name"], "tag": [100, 100, "Name"], "point": [100, 100, "Name"], "target": boxed, "hover": boxed, "frame": boxed, "ring": boxed,
            "ink": [[[0, 0], [10, 10]]], "inkCircle": [100, 100, 10], "write": [100, 100, "Words"], "num": [100, 100, "1"], "underline": [10, 10, 100],
            "connect": [[0, 0], [100, 100]], "trace": [[[0, 0], [10, 10], [0, 10]]], "check": [100, 100], "cross": [100, 100], "strike": [10, 10, 100], "scroll": [100, 100], "cheer": [100, 100],
            "photo": [100, 100, 100, 100, "cat", "A cat"], "tie": [[0, 0], [100, 100, 10, 10]], "source": [10, 10, "a.com", "A"], "sources": [10, 10, [["a.com", "A"]]],
            "typeText": [1, 1, "x"], "copyText": ["x"], "openPage": ["https://x.y"], "button": [10, 10, "Go", ["ask": "x"]], "handOff": ["x"], "tuckJobs": [], "showNotch": [], "fadeAway": [],
            "nextQuestions": [["a"]], "tourJob": ["x"], "sfx": ["ding"], "sticky": [100, 100, "x"], "spotlight": [], "jobTicket": [100, 100, ["title": "T"]], "dreamMedal": [100, 100, "$1"],
            "receipt": [100, 100, "T", ["a"]], "clipping": [100, 100, 200, "T", "B", "s.com"], "legend": [10, 10, [["blue", "a"]]], "paper": [100, 100, 200, 200],
        ]
        for name in PieceVocabulary.pieceNames.subtracting(PieceVocabulary.noMarkCalls) {
            var canvas = makeCanvas()
            let given = try #require(args[name], "no arguments for \(name)")
            _ = try canvas.call(name, given)
            #expect(!canvas.marks.isEmpty, "\(name) drew nothing")
        }
    }

    @Test func pieceNamesAreAllCallable() {
        #expect(PieceVocabulary.pieceNames.isSubset(of: MarkCanvas.callableNames))
        #expect(MarkCanvas.callableNames.contains("random"))
    }
}

@Suite("Values")
struct ValueAccessTests {
    @Test func accessorsAnswerOnlyTheirOwnType() {
        let number: MarkValue = 3
        #expect(number.asNumber == 3)
        #expect(number.asString == nil)
        #expect(number.asArray == nil)
        #expect(number.asObject == nil)
        #expect(!number.isNull)
        #expect(MarkValue.null.isNull)
        let text: MarkValue = "t"
        #expect(text.asString == "t")
        let point: MarkValue = [1, 2]
        #expect(point.asPoint == CGPoint(x: 1, y: 2))
        #expect(MarkValue.array([1]).asPoint == nil)
        #expect(MarkValue.number(1).asPoint == nil)
    }

    @Test func optionReaders() {
        let o: MarkOptions = ["zero": 0, "n": 2, "empty": "", "s": "t", "off": false, "nothing": .null]
        #expect(o.truthyNumber("zero") == nil)
        #expect(o.truthyNumber("n") == 2)
        #expect(o.number("zero") == 0)
        #expect(o.truthyString("empty") == nil)
        #expect(o.truthyString("s") == "t")
        #expect(o.present("nothing") == nil)
        #expect(o.present("off") == false)
        #expect(o.isTruthy("off") == false)
        #expect(o.isTruthy("n"))
        #expect(o.isTruthy("absent") == false)
    }
}
