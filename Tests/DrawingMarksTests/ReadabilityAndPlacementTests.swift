import CoreGraphics
import Foundation
import Testing
@testable import DrawingMarks

@Suite("Colours")
struct ColourTests {
    @Test func toneResolution() {
        #expect(Tones.resolve("coral") == "#F2706B")
        #expect(Tones.resolve("#123456") == "#123456")
        #expect(Tones.resolve(nil) == "#30333A")
        #expect(Tones.resolve("", fallback: "#111111") == "#111111")
        #expect(Tones.resolveReal("coral") == "#C1604F")
        #expect(Tones.names.count == 19)
        #expect(Tones.names.allSatisfy { Tones.screen[$0] != nil && Tones.real[$0] != nil })
    }

    @Test func shadeRoundsEachChannelLowercase() {
        #expect(Tones.shade("#ABCDEF", 0.5) == "#566778")
        #expect(Tones.shade("not hex", 0.5) == "not hex")
        #expect(Tones.shade("#5AA8F5", 0.1) == "#5197dd")
    }

    @Test func theTwoMixesDifferInCaseAndFormula() {
        #expect(Tones.mix("#F2706B", "#FFFFFF", 0.1) == "#f37e7a")
        #expect(Tones.mixUppercase("#ABCDEF", "#FFFFFF", 0.9) == "#F7FAFD")
        #expect(Tones.mix("oops", "#FFFFFF", 0.1) == "oops")
    }

    @Test func lumaIsRec709OnBytes() {
        #expect(near(Tones.luma("#FFFFFF")!, 1))
        #expect(Tones.luma("#000000") == 0)
        #expect(near(Tones.luma("#102030")!, (0.2126 * 16 + 0.7152 * 32 + 0.0722 * 48) / 255))
        #expect(Tones.luma("coral") == Tones.luma("#F2706B"))
        #expect(Tones.luma("nonsense") == nil)
    }

    @Test func colourWordsNormalize() {
        #expect(Tones.normalize("Yellow") == "sun")
        #expect(Tones.normalize("dark-green") == "leaf")
        #expect(Tones.normalize("sky blue") == "sky")
        #expect(Tones.normalize("TEAL") == "#2A9D8F")
        #expect(Tones.normalize("turquoise") == "#2EC4B6")
        #expect(Tones.normalize("Coral") == "coral")
        #expect(Tones.normalize(" #abc ") == "#abc")
        #expect(Tones.normalize(nil) == nil)
    }

    @Test func darkerTones() {
        #expect(Tones.darker("butter") == "orange")
        #expect(Tones.darker("coral") == "red")
        #expect(Tones.darker("red") == "#A32A2E")
        #expect(Tones.darker("ink") == "ink")
        #expect(Tones.darker("#646464") == "#3e3e3e")
    }

    @Test func inkPalettes() {
        let blue = InkPalette(ink: "#3380FF")
        #expect([blue.gelTop, blue.gelMid, blue.gelLow, blue.gelRim] == ["#EDF4FF", "#A2C7FF", "#A2D2F7", "#221898"])
        #expect([blue.paperCard, blue.paperNews, blue.paperPrint] == ["#EFF2F6", "#E8ECF1", "#E9EEF4"])
        #expect(blue.washColour == "#0F7FFF" && blue.washAlpha == 0.08)
        let red = InkPalette(ink: "#ff4c4c")
        #expect(red.ink == "#FF4C4C")
        #expect([red.gelTop, red.gelMid, red.gelLow, red.gelRim] == ["#FFF1EF", "#FFB8B0", "#FFC8C0", "#7A1E1E"])
        #expect(red.washColour == "#FF5A4C" && red.washAlpha == 0.08)
        let yellow = InkPalette(ink: "#D4A017")
        #expect(yellow.paperCard == "#FAF5EA" && yellow.washColour == "#FEEA3D" && yellow.washAlpha == 0.12)
        let green = InkPalette(ink: "#26C281")
        #expect(green.gelRim == "#17603F" && green.paperPrint == "#E9F1E5" && green.washAlpha == 0.1)
    }

    /// Ink `#ABCDEF`.
    @Test func anotherInkMixes() {
        let p = InkPalette(ink: "#ABCDEF")
        #expect(p.gelRim == "#4D5C6C")
        #expect(p.gelLow == "#D5E6F7")
        #expect(p.gelMid == "#D9E9F8")
        #expect(p.gelTop == "#F7FAFD")
        #expect(p.paperCard == "#F6F3EA")
        #expect(p.washColour == "#ABCDEF")
        #expect(p.washAlpha == 0.09)
    }

    @Test func aBadInkFallsBack() {
        #expect(InkPalette(ink: "oops").ink == "#3380FF")
        #expect(InkPalette(ink: nil).ink == "#3380FF")
        #expect(InkPalette(ink: "123456").ink == "#3380FF")
    }

    @Test func stickyPapers() {
        let p = InkPalette(ink: "#3380FF")
        #expect(p.paper(named: "butter") == "#FFE27A")
        #expect(p.paper(named: "mint") == "#BFEFCF")
        #expect(p.paper(named: "peach") == "#FFD0BC")
        #expect(p.paper(named: "lilac") == "#D9D1FB")
        #expect(p.paper(named: "sky") == "#CFE6FF")
        #expect(p.paper(named: "white") == "#EFF2F6")
        #expect(p.paper(named: "news") == "#E8ECF1")
        #expect(p.paper(named: "#AABBCC") == nil)
    }
}

/// "Readable colours, ground from lumFor band".
@Suite("Readable colour")
struct ReadabilityTests {
    private func colour(_ tone: String, on lum: Double, kind: MarkKind = .text) -> String {
        var m = Mark(kind: kind)
        m.at = CGPoint(x: 100, y: 100)
        m.text = "words"
        m.pts = kind == .line ? pts([[0, 0], [100, 0]]) : nil
        return Readability.readableColour(m, colour: Tones.resolve(tone), grounds: GroundTracker(), lumFor: { _, _, _, _ in lum }, mark: { _ in nil })
    }

    @Test func goldenColoursOverTheScreen() {
        #expect(colour("blue", on: 0.1, kind: .line) == "#1F5FCC")
        #expect(colour("ink", on: 0.1) == "#FFFFFF")
        #expect(colour("grey", on: 0.1) == "#C9CDD4")
        #expect(colour("grey", on: 0.9) == "#7E838D")
        #expect(colour("white", on: 0.9) == "#15171C")
        #expect(colour("sky", on: 0.9) == "#5197dd")
        #expect(colour("coral", on: 0.15) == "#f48581")
        #expect(colour("ink", on: 0.15, kind: .line) == "#FFFFFF")
    }

    @Test func anUnknownScreenKeepsTheColour() {
        var m = Mark(kind: .text)
        m.at = .zero
        m.text = "a"
        #expect(Readability.readableColour(m, colour: "#30333A", grounds: GroundTracker(), lumFor: { _, _, _, _ in -1 }, mark: { _ in nil }) == "#30333A")
    }

    @Test func someMarksKeepTheirColour() {
        let lum: CanvasHost.Region = { _, _, _, _ in 0.1 }
        var key = Mark(kind: .dot)
        key.at = .zero
        key.role = .key
        #expect(Readability.readableColour(key, colour: "#30333A", grounds: GroundTracker(), lumFor: lum, mark: { _ in nil }) == "#30333A")
        var image = Mark(kind: .image)
        image.at = .zero
        #expect(Readability.readableColour(image, colour: "#30333A", grounds: GroundTracker(), lumFor: lum, mark: { _ in nil }) == "#30333A")
        var line = Mark(kind: .line)
        line.pts = pts([[0, 0], [10, 0]])
        #expect(Readability.readableColour(line, colour: "#30333A", grounds: GroundTracker(), surfaceIsNone: false, lumFor: lum, mark: { _ in nil }) == "#30333A")
    }

    @Test func neededContrast() {
        #expect(Readability.neededContrast(isText: false, under: 0.9) == 0.2)
        #expect(Readability.neededContrast(isText: true, under: 0.9) == 0.3)
        #expect(Readability.neededContrast(isText: true, under: 0.58) == 0.45)
    }

    @Test func theBandIsFourStripsOutsideTheBox() {
        var calls: [(Double, Double, Double, Double)] = []
        let recorder = LockedRecorder()
        let value = Readability.bandLuma(Edges(10, 20, 110, 70)) { x, y, w, h in
            recorder.add(x, y, w, h)
            return y < 20 ? 0.8 : -1
        }
        calls = recorder.all
        #expect(calls.count == 4)
        #expect(calls[0] == (2, 12, 116, 8))
        #expect(calls[1] == (2, 70, 116, 8))
        #expect(calls[2] == (2, 20, 8, 50))
        #expect(calls[3] == (110, 20, 8, 50))
        #expect(near(value, 0.8))
        #expect(Readability.bandLuma(Edges(0, 0, 1, 1), lumFor: { _, _, _, _ in -1 }) == -1)
    }

    @Test func fillEdge() {
        var m = Mark(kind: .rect)
        m.fill = "#646464"
        #expect(Readability.fillEdge(m) == "#444444")
        m.tone = "ink"
        #expect(Readability.fillEdge(m) == nil)
        var dot = Mark(kind: .dot)
        dot.fill = "#646464"
        #expect(Readability.fillEdge(dot) == nil)
    }

    /// On a paper card white text turns dark, and grey stays, both with the card's knockout.
    @Test func textOnACard() throws {
        var canvas = makeCanvas(host: CanvasHost(lumFor: { _, _, _, _ in 0.1 }))
        try canvas.paper(500, 100, 400, 300)
        try canvas.text(520, 300, "white", ["tone": "white", "size": 20])
        try canvas.text(520, 340, "grey", ["tone": "grey", "size": 20])
        let board = drawn(canvas)
        let white = try #require(textNode(board.nodes(of: 1)))
        #expect(white.fill == "#15171C")
        #expect(white.knockoutColour == "#EFF2F6")
        #expect(white.knockoutWidth == 9)
        let grey = try #require(textNode(board.nodes(of: 2)))
        #expect(grey.fill == "#7E838D")
        #expect(grey.knockoutColour == "#EFF2F6")
    }

    @Test func inkTurnedWhiteForContrastGainsHalosAndLosesItsGlow() throws {
        var canvas = makeCanvas(host: CanvasHost(lumFor: { _, _, _, _ in 0.15 }))
        try canvas.line(pts([[10, 300], [100, 300]]), ["tone": "ink", "glow": [0.5, 8]])
        let nodes = drawn(canvas).nodes(of: 0)
        let halos = nodes.filter(\.isHalo)
        #expect(halos.count == 2)
        if case .halo(let n) = halos[0].content { #expect(n.band.colour == "#080E1E") }
        #expect(inkNodes(nodes)[0].colour == "#FFFFFF")
        #expect(inkNodes(nodes)[0].glow == nil)
    }

    @Test func aFilledShapeGroundsWhatIsDrawnOnIt() throws {
        var canvas = makeCanvas(host: CanvasHost(lumFor: { _, _, _, _ in 0.9 }))
        try canvas.rect(100, 100, 200, 100, ["fill": "#000000", "outline": false])
        try canvas.text(200, 150, "on black", ["anchor": "middle", "tone": "ink"])
        let board = drawn(canvas)
        #expect(textNode(board.nodes(of: 1))?.fill == "#FFFFFF")
    }

    @Test func aFaintFillIsNotAGround() {
        var tracker = GroundTracker()
        var faint = Mark(kind: .rect)
        faint.at = .zero
        faint.w = 10
        faint.h = 10
        faint.fill = "#000000"
        faint.fillAlpha = 0.5
        tracker.note(faint, index: 0)
        #expect(tracker.grounds.isEmpty)
        #expect(tracker.surfaces.count == 1)
        faint.fillAlpha = 0.05
        var second = GroundTracker()
        second.note(faint, index: 0)
        #expect(second.surfaces.isEmpty)
    }

    @Test func onlyAFullPaperFillLendsItsColour() {
        var tracker = GroundTracker()
        var card = Mark(kind: .poly)
        card.pts = pts([[0, 0], [10, 0], [10, 10]])
        card.fill = "mint"
        card.role = .paper
        tracker.note(card, index: 0)
        #expect(tracker.grounds[0].colour == "#7ED6A0")
        #expect(tracker.surfaces.isEmpty)
        var shape = card
        shape.role = nil
        tracker.note(shape, index: 1)
        #expect(tracker.grounds[1].colour == nil)
    }

    @Test func aWindowGroundReadsItsLiveBox() {
        var tracker = GroundTracker()
        var window = Mark(kind: .window)
        window.at = .zero
        window.w = 100
        window.h = 100
        window.bg = "#FAF5EA"
        tracker.note(window, index: 3)
        var grown = window
        grown.h = 300
        #expect(tracker.ground(atX: 50, y: 200, mark: { _ in window }) == nil)
        #expect(tracker.ground(atX: 50, y: 200, mark: { _ in grown })?.colour == "#FAF5EA")
    }

    @Test func aMarkAboutToGrowAWindowCountsItsGround() {
        var tracker = GroundTracker()
        var window = Mark(kind: .window)
        window.at = CGPoint(x: 100, y: 100)
        window.w = 200
        window.h = 100
        window.bg = "#FAF5EA"
        window.inner = Box(120, 150, 160, 40)
        tracker.note(window, index: 0)
        var text = Mark(kind: .text)
        text.at = CGPoint(x: 110, y: 230)
        text.text = "row just past the bottom edge"
        text.size = 10
        let box = MarkBoxes.markBox(text)!
        #expect(tracker.ground(for: text, box: box, mark: { _ in window })?.windowMark == 0)
    }
}

private final class LockedRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(Double, Double, Double, Double)] = []
    func add(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        lock.lock()
        calls.append((x, y, w, h))
        lock.unlock()
    }
    var all: [(Double, Double, Double, Double)] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }
}

@Suite("Boxes")
struct BoxTests {
    private func mark(_ kind: MarkKind, _ change: (inout Mark) -> Void) -> Mark {
        var m = Mark(kind: kind)
        change(&m)
        return m
    }

    @Test func markBoxTable() {
        #expect(MarkBoxes.markBox(mark(.line) { $0.pts = pts([[0, 0], [10, 20]]); $0.size = 4 }) == Edges(-2, -2, 12, 22))
        #expect(MarkBoxes.markBox(mark(.line) { $0.pts = pts([[0, 0], [10, 20]]) }) == Edges(-1.5, -1.5, 11.5, 21.5))
        #expect(MarkBoxes.markBox(mark(.circle) { $0.at = CGPoint(x: 50, y: 50); $0.r = 10 }) == Edges(38.5, 38.5, 61.5, 61.5))
        #expect(MarkBoxes.markBox(mark(.ellipse) { $0.at = CGPoint(x: 50, y: 50); $0.rx = 10; $0.ry = 5; $0.rot = 0.5 }) == Edges(38.5, 38.5, 61.5, 61.5))
        #expect(MarkBoxes.markBox(mark(.dot) { $0.at = CGPoint(x: 50, y: 50) }) == Edges(47, 47, 53, 53))
        #expect(MarkBoxes.markBox(mark(.rect) { $0.at = CGPoint(x: 50, y: 50); $0.w = -10; $0.h = 20 }) == Edges(40, 50, 50, 70))
        #expect(MarkBoxes.markBox(mark(.window) { $0.at = CGPoint(x: 1, y: 2); $0.w = 3; $0.h = 4 }) == Edges(1, 2, 4, 6))
        #expect(MarkBoxes.markBox(Mark(kind: .edit)) == nil)
        #expect(MarkBoxes.markBox(Mark(kind: .part3d)) == nil)
    }

    @Test func textBoxesAreEstimated() {
        let plain = MarkBoxes.markBox(mark(.text) { $0.at = CGPoint(x: 100, y: 100); $0.text = "abcd" })!
        #expect(near(plain.x1 - plain.x0, 4 * 20 * 0.47))
        #expect(plain.y0 == 84)
        #expect(plain.y1 == 84 + 21)
        let title = MarkBoxes.markBox(mark(.text) { $0.at = CGPoint(x: 100, y: 100); $0.text = "abcd"; $0.style = "title" })!
        #expect(near(title.x1 - title.x0, 4 * 24 * 0.56))
        // Caps counts as 20 here though it paints at 14.
        let caps = MarkBoxes.markBox(mark(.text) { $0.at = CGPoint(x: 100, y: 100); $0.text = "abcd"; $0.style = "caps" })!
        #expect(near(caps.x1 - caps.x0, 4 * 20 * 0.47))
        let middle = MarkBoxes.markBox(mark(.text) { $0.at = CGPoint(x: 100, y: 100); $0.text = "abcd"; $0.anchor = .middle })!
        #expect(near(middle.x0, 100 - 2 * 20 * 0.47))
    }

    @Test func aFitTextLiftsByItsEstimatedLines() {
        let box = MarkBoxes.markBox(mark(.text) { $0.at = CGPoint(x: 100, y: 100); $0.text = String(repeating: "a", count: 20); $0.fit = TextFit(100, 100) })!
        // lw = 188, w = 100, n = 2.
        #expect(box.x1 - box.x0 == 100)
        #expect(near(box.y0, 100 - 16 - 13))
        #expect(near(box.y1 - box.y0, 21 + 26))
    }

    @Test func aPathBoxNeedsAbsoluteCommands() {
        let abs = MarkBoxes.markBox(mark(.path) { $0.d = "M0 0 L10 20"; $0.shift = CGPoint(x: 1, y: 1) })!
        #expect(abs == Edges(-0.5, -0.5, 12.5, 22.5))
        #expect(MarkBoxes.markBox(mark(.path) { $0.d = "M0 0 l10 20" }) == nil)
    }

    @Test func anEditTransformMapsTheCorners() {
        let box = MarkBoxes.markBox(mark(.rect) { $0.at = CGPoint(x: 10, y: 10); $0.w = 10; $0.h = 10; $0.xf = MarkTransform(k: 2, tx: 5, ty: -5) })
        #expect(box == Edges(25, 15, 45, 35))
    }

    @Test func inkBoxesGolden() throws {
        var canvas = makeCanvas()
        try canvas.text(100, 100, "abc", ["size": 20])
        try canvas.line(pts([[0, 0], [10, 10]]), ["size": 4])
        try canvas.rect(5, 5, 20, 20)
        try canvas.circle(50, 50, 10)
        try canvas.ellipse(70, 70, 5, 6)
        try canvas.copyText("spot")
        try canvas.image(1, 1, 5, 5)
        let boxes = canvas.inkBoxes
        #expect(boxes == [Box(100, 84, 30, 21), Box(-2, -2, 14, 14), Box(5, 5, 20, 20), Box(38.5, 38.5, 23, 23), Box(63.5, 62.5, 13, 15), Box(1, 1, 5, 5)])
    }

    @Test func inkBoxesSkipTheCardsTheySitOn() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 200, 200)
        try canvas.button(100, 100, "Go", ["ask": "why"])
        try canvas.openPage("https://x.y")
        try canvas.handOff(["task": "x"])
        #expect(canvas.inkBoxes.isEmpty)
    }
}

@Suite("Placement")
struct PlacementTests {
    @Test func pillSize() {
        let s = Placement.pillSize("Save", size: 12)
        #expect(s.w == 51)
        #expect(s.h == 23)
    }

    @Test func overlapsUseAFourUnitMargin() {
        let b = Box(0, 0, 10, 10)
        #expect(Placement.overlaps(b, [Box(13, 0, 5, 5)]))
        #expect(!Placement.overlaps(b, [Box(14, 0, 5, 5)]))
    }

    @Test func canvasMargins() {
        #expect(Placement.onCanvas(Box(4, 4, 10, 10), width: 100, height: 100))
        #expect(!Placement.onCanvas(Box(3, 4, 10, 10), width: 100, height: 100))
        #expect(Placement.clamp(Box(-5, 95, 10, 10), width: 100, height: 100) == Box(4, 86, 10, 10))
    }

    @Test func ringRadiusRule() {
        let c = CanvasConfig(width: 1280, height: 800)
        #expect(Placement.ringRadius(100, 30, config: c) == 15)
        #expect(Placement.ringRadius(100, 80, config: c) == 40)
        #expect(Placement.ringRadius(200, 150, config: c) == 18)
        #expect(Placement.ringRadius(400, 60, config: c) == 8)
    }

    @Test func clearOfFiguresStepsToTheNearestCalmSpot() {
        let stage = [Box(100, 100, 200, 200)]
        let calm: CanvasHost.Region = { _, _, _, _ in 0 }
        let free = Placement.clearOfFigures(x: 500, y: 500, w: 50, h: 50, stageBoxes: stage, width: 1280, height: 800, busyFor: calm)
        #expect(free.point == CGPoint(x: 500, y: 500))
        #expect(free.warning == nil)
        let moved = Placement.clearOfFigures(x: 120, y: 120, w: 50, h: 50, stageBoxes: stage, width: 1280, height: 800, busyFor: calm)
        #expect(moved.point == CGPoint(x: 40, y: 120))
        #expect(moved.warning == "shifted a paper piece clear of a 3D figure")
    }

    @Test func clearOfFiguresRespectsBusiness() {
        let stage = [Box(100, 100, 200, 200)]
        let busyLeft: CanvasHost.Region = { x, _, _, _ in x < 100 ? 1 : 0 }
        let moved = Placement.clearOfFigures(x: 120, y: 120, w: 50, h: 50, stageBoxes: stage, width: 1280, height: 800, busyFor: busyLeft)
        #expect(moved.point != CGPoint(x: 40, y: 120))
        let stuck = Placement.clearOfFigures(x: 10, y: 10, w: 1260, h: 780, stageBoxes: stage, width: 1280, height: 800, busyFor: { _, _, _, _ in 0 })
        #expect(stuck.point == CGPoint(x: 10, y: 10))
        #expect(stuck.warning == "a paper piece overlaps a 3D figure (no free spot next to it)")
    }

    @Test func buttonSpotGolden() {
        let clear = Placement.buttonSpot(box: Box(100, 300, 100, 28), gap: 6, others: [Box(100, 300, 100, 28)], width: 1280, height: 800)
        #expect(clear == Box(100, 335, 100, 28))
        let unchanged = Placement.buttonSpot(box: Box(100, 300, 100, 28), gap: 6, others: [], width: 1280, height: 800)
        #expect(unchanged == Box(100, 300, 100, 28))
        // Step 7, so 283 is just short of clearing a gap of 6.
        let moved = Placement.buttonSpot(box: Box(200, 255, 120, 28), gap: 6, others: [Box(200, 251.4, 141, 26)], width: 1280, height: 800)
        #expect(moved == Box(200, 290, 120, 28))
        let noGap = Placement.buttonSpot(box: Box(200, 255, 120, 28), gap: nil, others: [Box(200, 251.4, 141, 26)], width: 1280, height: 800)
        #expect(noGap == Box(200, 283, 120, 28))
    }

    @Test func aHiddenSpotKeepsTheOriginalBox() {
        let full = [Box(0, 0, 1280, 800)]
        #expect(Placement.buttonSpot(box: Box(10, 10, 100, 28), gap: 0, others: full, width: 1280, height: 800) == Box(10, 10, 100, 28))
    }

    @Test func buttonClearOfInkOrder() {
        let c = CanvasConfig(width: 1280, height: 800)
        let b = Box(100, 100, 50, 20)
        #expect(Placement.buttonClearOfInk(b, ink: [], pills: [], config: c) == b)
        #expect(Placement.buttonClearOfInk(b, ink: [Box(100, 100, 50, 20)], pills: [], config: c) == Box(100, 126, 50, 20))
        #expect(Placement.buttonClearOfInk(b, ink: [Box(100, 100, 50, 60)], pills: [], config: c) == Box(100, 74, 50, 20))
    }

    @Test func labelDodging() {
        let b = Box(100, 100, 50, 20)
        let free = Placement.placeLabel(box: b, hasMultipleLines: false, otherTexts: [], shapes: [], width: 1280, height: 800)
        #expect(free.shift == .zero)
        #expect(!free.moved)
        let dodged = Placement.placeLabel(box: b, hasMultipleLines: false, otherTexts: [b], shapes: [], width: 1280, height: 800)
        #expect(dodged.moved)
        // step = max(10, 0.9h) = 18, side step 0.35w + 6 = 23.5. (±23.5, 0) come first by distance and still overlap; at (0, 18) the middle bands part.
        #expect(dodged.shift == CGPoint(x: 0, y: 18))
    }

    @Test func aLabelInsideItsContainerStays() {
        let b = Box(100, 100, 50, 20)
        let free = Placement.placeLabel(box: b, hasMultipleLines: false, otherTexts: [], shapes: [Box(50, 50, 300, 300)], width: 1280, height: 800)
        #expect(free.shift == .zero)
    }

    @Test func aLineAcrossALabelPushesIt() {
        let b = Box(100, 100, 50, 20)
        let crossed = Placement.placeLabel(box: b, hasMultipleLines: false, otherTexts: [], shapes: [Box(90, 109, 70, 2)], width: 1280, height: 800)
        #expect(crossed.moved)
    }

    @Test func aLargeBoxFitsOnTheOtherFormula() {
        // `min(max(0,4−x), W−4−x−w)`, nonzero here, so it stands: min(104, −624).
        let huge = Placement.placeLabel(box: Box(-100, 10, 2000, 20), hasMultipleLines: false, otherTexts: [], shapes: [], width: 1280, height: 800)
        #expect(huge.shift.x == -624)
        #expect(huge.shift.y == 0)
        #expect(!huge.moved)
    }

    @Test func belongsToWindowRules() {
        let inside = { (b: Edges, tagged: Bool) in Placement.belongsToWindow(b, x0: 100, y0: 100, x1: 300, y1: 200, tagged: tagged) }
        #expect(inside(Edges(0, 0, 1, 1), true))
        #expect(inside(Edges(120, 120, 140, 140), false))
        // ≥40% of its area overlapping.
        #expect(inside(Edges(90, 110, 110, 120), false))
        // Its centre inside.
        #expect(inside(Edges(0, 150, 300, 151), false))
        // A row just past the bottom edge: wide overlap, top within 48 below, height ≤ 120.
        #expect(inside(Edges(110, 240, 200, 260), false))
        #expect(!inside(Edges(110, 250, 200, 270), false))
        #expect(!inside(Edges(110, 240, 200, 400), false))
        #expect(!inside(Edges(500, 500, 600, 600), false))
    }

    @Test func onCardTest() {
        #expect(Placement.onCardTest([]) == nil)
        let test = Placement.onCardTest([Edges(100, 100, 200, 200)])!
        #expect(test(Edges(205, 150, 215, 160)))
        #expect(!test(Edges(208, 150, 218, 160)))
    }
}

@Suite("Box nudging")
struct LayoutTests {
    private func arrive(_ canvas: MarkCanvas) -> (MarkLayout, [Mark]) {
        var layout = MarkLayout(width: canvas.width, height: canvas.height)
        var out: [Mark] = []
        for (i, m) in canvas.marks.enumerated() {
            var copy = m
            layout.add(&copy, index: i)
            out.append(copy)
        }
        return (layout, out)
    }

    @Test func aLabelledBoxMovesAndItsWordsFollow() throws {
        var canvas = makeCanvas()
        canvas.step(1)
        try canvas.rect(100, 100, 200, 100)
        try canvas.text(200, 150, "first")
        canvas.step(2)
        try canvas.rect(150, 120, 200, 100)
        try canvas.text(250, 170, "second")
        let (layout, marks) = arrive(canvas)
        #expect(marks[2].at == CGPoint(x: 150, y: 192))
        #expect(marks[3].at == CGPoint(x: 250, y: 242))
        #expect(layout.moved == 1)
        #expect(layout.warnings == ["moved a box 0,72 so it no longer covers the box \"first\""])
    }

    @Test func aBoxInsideAnotherIsLeftAlone() throws {
        var canvas = makeCanvas()
        try canvas.rect(100, 100, 300, 200)
        try canvas.text(200, 150, "outer")
        try canvas.rect(150, 120, 100, 60)
        let (layout, marks) = arrive(canvas)
        #expect(marks[2].at == CGPoint(x: 150, y: 120))
        #expect(layout.moved == 0)
    }

    @Test func windowsAndPolygonsAreNeverNudged() throws {
        var canvas = makeCanvas()
        try canvas.paper(100, 100, 300, 200)
        try canvas.text(150, 150, "words")
        try canvas.paper(150, 120, 300, 200)
        let (layout, _) = arrive(canvas)
        #expect(layout.moved == 0)
    }

    @Test func differentKindsNeverClash() throws {
        var canvas = makeCanvas()
        try canvas.rect(100, 100, 200, 100)
        try canvas.text(200, 150, "box")
        try canvas.circle(300, 150, 60)
        let (layout, _) = arrive(canvas)
        #expect(layout.moved == 0)
    }

    @Test func nothingFreeWarns() throws {
        var canvas = MarkCanvas(config: CanvasConfig(width: 400, height: 300))
        // Each is 36% of the canvas, so both are containers, and neither radii up to 66 nor a clear move can part them.
        try canvas.rect(50, 50, 240, 180)
        try canvas.text(190, 140, "first")
        canvas.step(2)
        try canvas.rect(100, 60, 240, 180)
        let (layout, _) = arrive(canvas)
        #expect(layout.overlaps == 1)
        #expect(layout.warnings.first?.contains("overlaps the box \"first\"") == true)
    }

    @Test func anOpaqueShapeCoveringALabelledOneWarns() throws {
        var canvas = makeCanvas()
        try canvas.circle(300, 300, 60)
        try canvas.text(300, 300, "round")
        canvas.step(2)
        try canvas.rect(300, 240, 200, 200, ["fill": "mint", "outline": false])
        let (layout, _) = arrive(canvas)
        #expect(layout.covered == 1)
        #expect(layout.warnings == ["a shape in step 2 covers part of the labelled shape \"round\" from step 1"])
    }

    @Test func forgetAndResetClearThePaper() throws {
        var canvas = makeCanvas()
        canvas.step(1)
        try canvas.rect(100, 100, 200, 100)
        try canvas.text(200, 150, "first")
        var layout = MarkLayout(width: 1280, height: 800)
        var a = canvas.marks[0], b = canvas.marks[1]
        layout.add(&a, index: 0)
        layout.add(&b, index: 1)
        layout.forget([0, 1])
        var c = Mark(kind: .rect)
        c.at = CGPoint(x: 150, y: 120)
        c.w = 200
        c.h = 100
        c.step = 2
        layout.add(&c, index: 2)
        #expect(c.at == CGPoint(x: 150, y: 120))
        layout.reset()
        #expect(layout.moved == 0)
    }

    @Test func aLineFollowsOnlyWhereItIsNearTheMovedBox() throws {
        var canvas = makeCanvas()
        canvas.step(1)
        try canvas.rect(100, 100, 200, 100)
        try canvas.text(200, 150, "first")
        canvas.step(2)
        try canvas.rect(150, 120, 200, 100)
        try canvas.line(pts([[160, 130], [900, 700]]))
        let (_, marks) = arrive(canvas)
        #expect(marks[3].pts?[0] == CGPoint(x: 160, y: 202))
        #expect(marks[3].pts?[1] == CGPoint(x: 900, y: 700))
    }

    @Test func aPathInTheMovedBoxShifts() throws {
        var canvas = makeCanvas()
        canvas.step(1)
        try canvas.rect(100, 100, 200, 100)
        try canvas.text(200, 150, "first")
        canvas.step(2)
        try canvas.rect(150, 120, 200, 100)
        try canvas.circle(200, 150, 10)
        let (_, marks) = arrive(canvas)
        #expect(marks[3].at == CGPoint(x: 200, y: 222))
    }

    @Test func editsAndDroppedMarksPassThrough() {
        var layout = MarkLayout(width: 100, height: 100)
        var edit = Mark(kind: .edit)
        layout.add(&edit, index: 0)
        var dropped = Mark(kind: .rect)
        dropped.isDropped = true
        layout.add(&dropped, index: 1)
        #expect(layout.warnings.isEmpty)
    }
}

/// With the vectors that document derives from its formulas.
@Suite("Screen pixels")
struct ScreenPixelsTests {
    private func uniform(_ value: UInt8, w: Int = 400, h: Int = 300) -> ScreenPixels {
        ScreenPixels(width: w, height: h, rgba: Array(repeating: value, count: w * h * 4))!
    }

    @Test func stepsFollowTheRegion() {
        #expect(ScreenPixels.luminanceStep(columns: 200, rows: 100) == 7)
        #expect(ScreenPixels.luminanceStep(columns: 1, rows: 1) == 1)
    }

    @Test func aUniformRegion() {
        let screen = uniform(128)
        #expect(near(screen.luminance(x: 10, y: 10, w: 100, h: 50), 128.0 / 255, 1e-9))
        #expect(screen.busyness(x: 10, y: 10, w: 100, h: 50) == 0)
    }

    @Test func emptyRegionsAnswerNothing() {
        let screen = uniform(128)
        #expect(screen.luminance(x: 1000, y: 1000, w: 10, h: 10) == -1)
        #expect(screen.busyness(x: 1000, y: 1000, w: 10, h: 10) == 0)
        #expect(ScreenPixels(width: 0, height: 10, rgba: []) == nil)
        #expect(ScreenPixels(width: 2, height: 2, rgba: [0]) == nil)
    }

    @Test func inkTurnsAtFiftyEightPercent() {
        // 147/255 is 0.5765 and 148/255 is 0.5804.
        #expect(uniform(147).ink(x: 0, y: 0, w: 50, h: 50) == "#FFFFFF")
        #expect(uniform(148).ink(x: 0, y: 0, w: 50, h: 50) == "#15171C")
        #expect(uniform(255).ink(x: 1000, y: 1000, w: 5, h: 5) == "#FFFFFF")
    }

    @Test func theMostCommonBandWins() {
        var bytes = Array(repeating: UInt8(255), count: 100 * 100 * 4)
        for i in 0..<(100 * 20 * 4) { bytes[i] = 0 }
        let screen = ScreenPixels(width: 100, height: 100, rgba: bytes)!
        #expect(near(screen.luminance(x: 0, y: 0, w: 99, h: 99), 1))
    }

    @Test func edgesMakeARegionBusy() {
        var bytes = Array(repeating: UInt8(255), count: 100 * 100 * 4)
        for y in 0..<100 {
            for x in stride(from: 0, to: 100, by: 2) {
                let i = (y * 100 + x) * 4
                bytes[i] = 0
                bytes[i + 1] = 0
                bytes[i + 2] = 0
            }
        }
        let screen = ScreenPixels(width: 100, height: 100, rgba: bytes)!
        #expect(screen.busyness(x: 0, y: 0, w: 50, h: 50) > 0.4)
    }

    @Test func aHostCanAnswerFromPixels() {
        let host = CanvasHost(screen: uniform(255))
        #expect(host.inkFor(0, 0, 50, 50) == "#15171C")
        #expect(near(host.lumFor(0, 0, 50, 50), 1))
        #expect(host.busyFor(0, 0, 50, 50) == 0)
        let none = CanvasHost(screen: nil)
        #expect(none.inkFor(0, 0, 50, 50) == "#FFFFFF")
        #expect(none.lumFor(0, 0, 50, 50) == -1)
    }
}
