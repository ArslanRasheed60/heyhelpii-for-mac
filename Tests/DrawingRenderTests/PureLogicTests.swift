import CoreGraphics
@testable import DrawingMarks
import Foundation
import Testing
@testable import DrawingRender

private func close(_ a: Double, _ b: Double, _ eps: Double = 1e-9) -> Bool { abs(a - b) < eps }

@Suite struct CSSColorTests {
    private func colour(_ s: String) -> CSSColor? {
        if case .colour(let c) = CSSColor.parse(s) { return c }
        return nil
    }

    @Test func noneAndTransparentGiveNoColour() {
        #expect(CSSColor.parse(" none ") == .noColour)
        #expect(CSSColor.parse("transparent") == .noColour)
        #expect(CSSColor.paint("none", opacity: 1, fallback: CSSColor(red: 0, green: 0, blue: 0)) == nil)
    }

    @Test func hexForms() {
        #expect(colour("#F00") == CSSColor(red: 1, green: 0, blue: 0))
        #expect(colour("#0F7FFF")?.green == Double(0x7F) / 255)
        #expect(colour("#00000080")?.alpha == Double(0x80) / 255)
        #expect(colour("#F008")?.alpha == Double(0x88) / 255)
        #expect(CSSColor.parse("#12345") == .invalid)
    }

    @Test func functionalForms() {
        #expect(colour("rgb(255, 0, 0)")?.red == 1)
        #expect(colour("rgb(255 128 0 / 0.5)")?.alpha == 0.5)
        let green = colour("hsl(120, 100%, 50%)")
        #expect(close(green?.green ?? 0, 1) && close(green?.red ?? 1, 0))
    }

    @Test func namedIncludesConfirmedEntry() {
        #expect(colour("aliceblue") == CSSColor(red: Double(0xF0) / 255, green: Double(0xF8) / 255, blue: 1))
        #expect(CSSColor.parse("notacolour") == .invalid)
    }

    @Test func opacityClampsAndMultiplies() {
        #expect(CSSColor(red: 0, green: 0, blue: 0, alpha: 0.5).multiplied(by: 2).alpha == 0.5)
        #expect(CSSColor(red: 0, green: 0, blue: 0, alpha: 0.5).multiplied(by: 0.5).alpha == 0.25)
        #expect(CSSColor.paint("nope", fallback: CSSColor(red: 0.2, green: 0.5, blue: 1))?.red == 0.2)
    }
}

@Suite struct TransformTests {
    @Test func composesInOrder() throws {
        let t = try #require(SVGTransform.parse("translate(10 20) scale(2)"))
        let p = CGPoint(x: 1, y: 1).applying(t)
        #expect(p == CGPoint(x: 12, y: 22))
    }

    @Test func badStringIsNil() { #expect(SVGTransform.parse("wobble(3)") == nil) }

    @Test func rotationAboutCentreKeepsCentre() throws {
        let t = try #require(SVGTransform.parse("rotate(90 5 5)"))
        let p = CGPoint(x: 5, y: 5).applying(t)
        #expect(close(p.x, 5) && close(p.y, 5))
    }

    @Test func linearIdentityAllowsTranslation() {
        #expect(SVGTransform.isLinearIdentity(nil))
        #expect(SVGTransform.isLinearIdentity(CGAffineTransform(translationX: 3, y: 4)))
        #expect(!SVGTransform.isLinearIdentity(CGAffineTransform(scaleX: 2, y: 2)))
    }
}

@Suite struct GeometryTests {
    @Test func configureFollowsContract() {
        let m = CanvasMetrics(canvasWidth: 1280, canvasHeight: 800, pointsWidth: 640, backing: 0.5)
        #expect(m.pointsPerUnit == 0.5)
        #expect(m.backingScale == 1)
        #expect(m.stageBounds == CGRect(x: 0, y: 0, width: 640, height: 400))
        #expect(m.u == 2)
        #expect(CanvasMetrics(canvasWidth: 0, canvasHeight: 1, pointsWidth: 640, backing: 2).pointsPerUnit == 1)
    }

    @Test func uHasFloor() {
        let m = CanvasMetrics(canvasWidth: 1000, canvasHeight: 1, pointsWidth: 1, backing: 2)
        #expect(m.u == 100)
    }

    @Test func layerFrameKeepsRealCoordinates() {
        let f = LayerFrame(rect: CGRect(x: 10, y: 20, width: 40, height: 80), anchor: .zero)
        #expect(f.anchorPoint == CGPoint(x: -0.25, y: -0.25))
        #expect(f.position == .zero)
        let empty = LayerFrame(rect: CGRect(x: 3, y: 4, width: 0, height: 5), anchor: CGPoint(x: 9, y: 9))
        #expect(empty.anchorPoint == .zero)
        #expect(empty.position == CGPoint(x: 3, y: 4))
    }

    @Test func rects() {
        let box = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(PaintRects.maskContainer(centrelineBox: box, lineWidth: 8) == box.insetBy(dx: -6, dy: -6))
        #expect(PaintRects.wash(pathBox: box) == CGRect(x: -10, y: -5, width: 120, height: 60))
        #expect(PaintRects.grain(box: box) == box.insetBy(dx: -2, dy: -2))
        #expect(PaintRects.shape(pathBox: box, lineWidth: 3, stroked: true) == box.insetBy(dx: -3, dy: -3))
        #expect(PaintRects.photo(Box(1, 2, 3, 4)) == CGRect(x: 1, y: 2, width: 8, height: 8))
    }

    @Test func depthKeepsArrivalWithinEqualDepth() {
        #expect(DepthOrder.insertionIndex(depth: 2, existing: [1, 2, 2, 3]) == 3)
        #expect(DepthOrder.insertionIndex(depth: 9, existing: [1, 2]) == 2)
        #expect(DepthOrder.insertionIndex(depth: 0, existing: [1, 2]) == 0)
    }

    @Test func mappingFlipsY() {
        let map = CanvasScreenMapping(displayFrame: CGRect(x: 100, y: 0, width: 1000, height: 500), canvasSize: CGSize(width: 2000, height: 1000))
        #expect(map.scale == 0.5)
        #expect(map.screenPoint(CGPoint(x: 200, y: 100)) == CGPoint(x: 200, y: 450))
        #expect(map.screenRect(CGRect(x: 0, y: 0, width: 200, height: 100)) == CGRect(x: 100, y: 450, width: 100, height: 50))
    }
}

@Suite struct SpecTests {
    private func spec(delay: Double, duration: Double) -> AnimationSpec {
        AnimationSpec(name: .pen, duration: duration, delay: delay, curve: .screenPen, unscaledDuration: duration)
    }

    @Test func lateSpecStartsNowAndPlaysInFull() {
        let r = ResolvedSpec(spec(delay: 0.5, duration: 1), declaredAt: 10, now: 20)
        #expect(r.begin == 20)
        #expect(r.duration == 1)
    }

    @Test func floorsDuration() {
        #expect(ResolvedSpec(spec(delay: 0, duration: 0), declaredAt: 0, now: 0).duration == 0.001)
    }

    @Test func maskRemovalQueue() {
        var q = MaskRemovalQueue<Int>()
        q.add(time: 5, generation: 1, item: 1)
        q.add(time: 3, generation: 1, item: 2)
        q.add(time: 1, generation: 0, item: 3)
        #expect(q.nextDelay(now: 0) == 1)
        #expect(q.nextDelay(now: 4.5) == 0.01) // floor 0.01 ahead of an old entry
        #expect(q.takeDue(now: 3, generation: 1) == [2])
        #expect(q.entries.count == 1)
    }

    @Test func maskStaysBelowThresholdOrWhileAnimating() {
        #expect(MaskRemovalQueue<Int>.shouldRemove(hasStrokeEndAnimation: false, strokeEnd: 0.999))
        #expect(!MaskRemovalQueue<Int>.shouldRemove(hasStrokeEndAnimation: false, strokeEnd: 0.99))
        #expect(!MaskRemovalQueue<Int>.shouldRemove(hasStrokeEndAnimation: true, strokeEnd: 1))
    }

    @Test func glowNeedsPositiveNumbers() {
        #expect(GlowRule.normalized(opacity: 2, radius: 3)?.opacity == 1)
        #expect(GlowRule.normalized(opacity: 0, radius: 3) == nil)
        #expect(GlowRule.normalized(opacity: 1, radius: 0) == nil)
    }

    @Test func photoPlan() {
        let photo = PhotoPlan(query: "red bike"), icon = PhotoPlan(query: "FAVICON:example.com")
        #expect(photo.placeholderColour == CSSColor(red: 0.88, green: 0.89, blue: 0.91))
        #expect(icon.placeholderColour == nil)
        #expect(icon.initialOpacity == 0.7 && photo.initialOpacity == 1)
        #expect(photo.arrival(hasImage: false, now: 9, promised: 1) == .keepPlaceholder)
        #expect(icon.arrival(hasImage: true, now: 9, promised: 1) == .setContents)
        #expect(photo.arrival(hasImage: true, now: 1, promised: 1) == .sublayerStill)
        #expect(photo.arrival(hasImage: true, now: 1.1, promised: 1) == .sublayerAnimated)
    }
}

@Suite struct ChromeLayoutTests {
    private func layout(w: Double = 400, h: Double = 300, x: Double = 10, y: Double = 20, board: String = "plain", u: Double = 1, header: Double? = nil) -> WindowChromeLayout {
        WindowChromeLayout(box: Box(x, y, w, h), header: header, board: board, u: u)
    }

    @Test func defaultsAndFloors() {
        let l = layout(w: 3, h: 3)
        #expect(l.frame.size == CGSize(width: 16, height: 16))
        #expect(l.cornerRadius == 8)
        #expect(layout().titleBarHeight == 28)
        #expect(layout(u: 2).titleBarHeight == 56)
        #expect(layout(header: 40).head == 40)
        #expect(layout(h: 16, header: 40).head == 16)
        #expect(layout(board: "weird").board == .plain)
    }

    @Test func titleBarLinesAndShadow() {
        let l = layout(u: 2)
        #expect(l.cornerRadius == 20)
        #expect(l.shadowRadius == 12 && l.shadowOffsetY == 6)
        #expect(l.baseLineRect == CGRect(x: 10, y: 20 + 56 - 1, width: 400, height: 1))
        #expect(l.topHighlightRect == CGRect(x: 10, y: 22, width: 400, height: 2))
    }

    @Test func gradientAndAlphas() {
        #expect(WindowChromeLayout.gradientColours == [0xD6D5D7, 0xF0F0F0, 0xD6D5D7])
        #expect(WindowChromeLayout.gridAlpha == 0.055 && WindowChromeLayout.dotAlpha == 0.2 && WindowChromeLayout.titleAlpha == 0.4)
    }

    @Test func dotsAlignToCanvasOriginNotCard() {
        let l = layout(w: 100, h: 100, x: 5, y: 5, board: "dots", header: 10)
        // body (5,15)-(105,105), step 16, inset 6.4: x in 11.4...98.6, y in 21.4...98.6
        let xs = Set(l.dotCentres.map(\.x)), ys = Set(l.dotCentres.map(\.y))
        #expect(xs == Set([16, 32, 48, 64, 80, 96].map { CGFloat($0) }))
        #expect(ys == Set([32, 48, 64, 80, 96].map { CGFloat($0) }))
        #expect(l.dotRadius == 1.1)
    }

    @Test func gridStrictlyInsideBody() {
        let l = layout(w: 80, h: 80, x: 0, y: 0, board: "grid", header: 20)
        #expect(l.gridLines.verticalXs == [20, 40, 60])
        #expect(l.gridLines.horizontalYs == [40, 60])
        #expect(l.gridLineWidth == 0.6)
    }

    @Test func plainHasNoBoard() {
        #expect(layout().lattice.xs.isEmpty)
        #expect(layout().dotCentres.isEmpty)
    }

    @Test func titleLowercasedTrimmedAndCut() {
        let l = layout(w: 200)
        // max width 64, one unit per character
        #expect(l.fittedTitle("  Hello  ", width: { Double($0.count) }) == "hello")
        let long = l.fittedTitle("ABCDEFGH IJKL", width: { Double($0.count) * 10 })
        #expect(long == "abcde…")
        #expect(l.fittedTitle("   ", width: { _ in 0 }) == nil)
        #expect(l.fittedTitle(nil, width: { _ in 0 }) == nil)
        #expect(layout(w: 150).fittedTitle("x", width: { _ in 1 }) == nil)
    }

    @Test func titleOriginCentresOnBar() {
        let o = layout().titleOrigin(advance: 100, ascent: 12, descent: 4)
        #expect(o == CGPoint(x: 210 - 50, y: 34 + 4))
    }

    @Test func borderFadeEndpoints() {
        #expect(close(WindowChromeLayout.borderStripAlpha(0), 1 - 0.9 * 0.5 / 24))
        #expect(close(WindowChromeLayout.borderStripAlpha(23), 1 - 0.9 * 23.5 / 24))
        let l = layout(u: 2)
        #expect(l.borderRect == l.frame.insetBy(dx: 1, dy: 1))
        #expect(l.borderRadius == 19)
    }

    /// With the pin gate open the index list is every case: close, pin, full screen at 16u, 36u, 56u.
    @Test func buttonCentresWithThePinShown() {
        let box = CGRect(x: 100, y: 50, width: 400, height: 300)
        #expect(WindowChromeLayout.buttonCentre(.close, box: box, titleBarHeight: 28, u: 1) == CGPoint(x: 116, y: 64))
        #expect(WindowChromeLayout.buttonCentre(.pin, box: box, titleBarHeight: 28, u: 1) == CGPoint(x: 136, y: 64))
        #expect(WindowChromeLayout.buttonCentre(.fullScreen, box: box, titleBarHeight: 28, u: 1) == CGPoint(x: 156, y: 64))
        #expect(WindowChromeLayout.downloadCentre(box: box, titleBarHeight: 28, u: 1) == CGPoint(x: 482, y: 64))
    }
}

@Suite struct CardHandleLogicTests {
    private let map = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000), canvasSize: CGSize(width: 1000, height: 1000))

    private func windowCard(fullScreen: Bool = false, holds3D: Bool = false, scale: Double = 1) -> DraggableCard {
        DraggableCard(box: Box(100, 100, 400, 300), marks: [1], units: [10], window: .init(box: Box(100, 100, 400, 300), titleBarHeight: 28, scale: scale, isFullScreen: fullScreen, title: "t", holds3DFigure: holds3D))
    }

    @Test func eligibility() {
        #expect(DraggableCard(box: Box(0, 0, 8, 8), marks: [1], units: [], window: nil).isDraggable)
        #expect(!DraggableCard(box: Box(0, 0, 7, 8), marks: [1], units: [], window: nil).isDraggable)
        #expect(!DraggableCard(box: Box(0, 0, 8, 8), marks: [], units: [], window: nil).isDraggable)
    }

    @Test func layoutRects() throws {
        let l = CardHandleLayout(card: windowCard(), mapping: map)
        #expect(l.buttons.map(\.button) == [.close, .pin, .fullScreen])
        #expect(l.buttons[0].rect == CGRect(x: 110, y: 1000 - 114 - 6, width: 12, height: 12))
        #expect(l.buttons[1].rect.midX == 136)
        #expect(l.buttons[2].rect.midX == 156)
        #expect(try #require(l.downloadRect).size == CGSize(width: 20, height: 20))
        #expect(try #require(l.titleBarRect) == CGRect(x: 100, y: 872, width: 400, height: 28))
    }

    @Test func holding3DHidesFullScreen() {
        let l = CardHandleLayout(card: windowCard(holds3D: true), mapping: map)
        #expect(l.buttons.map(\.button) == [.close, .pin])
        #expect(!l.canGoFullScreen)
    }

    @Test func zoomScalesChromeButPointsStayTimesScale() {
        let l = CardHandleLayout(card: windowCard(scale: 2), mapping: map)
        #expect(l.buttons[0].rect.width == 24)
        #expect(close(l.buttons[0].rect.midX, 132)) // 16·u' with u' = 2
    }

    @Test func windowlessGrowsAndDragsAnywhere() {
        let card = DraggableCard(box: Box(100, 100, 50, 50), marks: [1], units: [], window: nil)
        let l = CardHandleLayout(card: card, mapping: map)
        #expect(l.panelFrame == l.cardRect.insetBy(dx: -2, dy: -2))
        #expect(l.press(at: CGPoint(x: 120, y: 870), clickCount: 1) == .drag)
        #expect(l.cursor(at: CGPoint(x: 120, y: 870)) == .openHand)
    }

    @Test func pressOrder() {
        let l = CardHandleLayout(card: windowCard(), mapping: map)
        #expect(l.press(at: CGPoint(x: 116, y: 886), clickCount: 1) == .button(.close))
        #expect(l.press(at: CGPoint(x: 123.5, y: 886), clickCount: 1) == .button(.close)) // within 2.5
        #expect(l.press(at: CGPoint(x: 482, y: 886), clickCount: 1) == .download)
        #expect(l.press(at: CGPoint(x: 300, y: 886), clickCount: 1) == .drag)
        #expect(l.press(at: CGPoint(x: 300, y: 886), clickCount: 2) == .titleBarDoubleClick)
        #expect(l.press(at: CGPoint(x: 300, y: 870.5), clickCount: 1) == .drag) // grown 3 vertically
        #expect(l.press(at: CGPoint(x: 300, y: 700), clickCount: 1) == .none) // windows move only by the title bar
    }

    @Test func fullScreenPress() {
        let l = CardHandleLayout(card: windowCard(fullScreen: true), mapping: map)
        #expect(l.press(at: CGPoint(x: 10, y: 10), clickCount: 1) == .outsideFullScreenCard)
        #expect(l.press(at: CGPoint(x: 300, y: 886), clickCount: 1) == .none)
        #expect(l.press(at: CGPoint(x: 300, y: 886), clickCount: 2) == .titleBarDoubleClick)
        #expect(l.cursor(at: CGPoint(x: 300, y: 886)) == .arrow)
    }

    @Test func cursorAndReveal() {
        let l = CardHandleLayout(card: windowCard(), mapping: map)
        #expect(l.cursor(at: CGPoint(x: 116, y: 886)) == .pointingHand)
        #expect(l.cursor(at: CGPoint(x: 300, y: 886)) == .openHand)
        #expect(l.cursor(at: CGPoint(x: 300, y: 700)) == .arrow)
        #expect(l.revealsButtons(pointer: CGPoint(x: 99, y: 700), press: .none))
        #expect(!l.revealsButtons(pointer: CGPoint(x: 97, y: 700), press: .none))
        #expect(l.revealsButtons(pointer: nil, press: .drag))
        #expect(l.showsGlyphs(pointer: CGPoint(x: 124, y: 886)))
        #expect(!l.showsGlyphs(pointer: CGPoint(x: 300, y: 886)))
    }

    @Test func dragClampKeeps40Units() {
        let m = CardDragMath(box: Box(100, 100, 400, 300), canvasSize: CGSize(width: 1000, height: 1000), scale: 2, startPointer: .zero)
        let o = m.offset(pointer: CGPoint(x: 20, y: -10))
        #expect(o == CGVector(dx: 10, dy: 5))
        #expect(m.offset(pointer: CGPoint(x: -99999, y: 99999)) == CGVector(dx: 40 - 500, dy: 40 - 400))
        #expect(m.offset(pointer: CGPoint(x: 99999, y: -99999)) == CGVector(dx: 960 - 100, dy: 960 - 100))
        #expect(m.panelOrigin(start: CGPoint(x: 5, y: 5), offset: o) == CGPoint(x: 25, y: -5))
        #expect(CardDragMath.moved(CGVector(dx: 0.5, dy: 0)))
        #expect(!CardDragMath.moved(CGVector(dx: 0.49, dy: 0.49)))
    }

    @Test func diskArt() {
        #expect(CardDiskArt.strokeWidth(side: 24) == 1)
        #expect(CardDiskArt.colours(.close).fill.red == 1)
        let s = CardDiskArt.shineRect(CGRect(x: 0, y: 0, width: 100, height: 100), flipped: true)
        #expect(s == CGRect(x: 20, y: 8, width: 60, height: 42))
        let x = CardDiskArt.closeGlyph(centre: .zero, side: 12)
        #expect(close(x.lineWidth, 1.32))
        #expect(CardDiskArt.closeGlyph(centre: .zero, side: 5).lineWidth == 1)
    }

    @Test func fullScreenGlyphDirections() {
        let inward = CardDiskArt.fullScreenTriangles(centre: .zero, side: 100, isFullScreen: false)
        #expect(close(inward[1][0].x, 27) && close(inward[1][1].x, -3))
        let outward = CardDiskArt.fullScreenTriangles(centre: .zero, side: 100, isFullScreen: true)
        #expect(close(outward[1][0].x, 6) && close(outward[1][1].x, 36))
    }

    @Test func downloadArt() {
        let a = CardDiskArt.downloadArrow(centre: .zero, side: 20)
        #expect(a.lineWidth == 1.5)
        #expect(a.polylines[0] == [CGPoint(x: 0, y: -5.5), CGPoint(x: 0, y: 1.8)])
        #expect(CardDiskArt.downloadDone(centre: .zero, side: 20).last == CGPoint(x: 4.8, y: -3.4))
        #expect(CardDiskArt.downloadBackgroundAlpha(pressed: true, hovering: true) == 0.12)
        #expect(CardDiskArt.downloadStrokeAlpha(active: false) == 0.5)
    }

    @Test func fromBoardCard() {
        let chrome = DrawingCard.Chrome(mark: 1, box: Box(0, 0, 100, 100), header: 28, scale: 1, isZoomed: true, title: "x", has3D: true)
        let card = DraggableCard(DrawingCard(box: Box(0, 0, 100, 100), marks: [1], nodes: [5], window: chrome))
        #expect(card.units == [5] && card.window?.isFullScreen == true && card.window?.holds3DFigure == true)
    }
}

@Suite struct ActionButtonTests {
    private func parse(_ object: [String: Any], cards: [String: UUID] = [:]) -> ActionButton? {
        ActionButton(payload: try! JSONSerialization.data(withJSONObject: object), suggestionCards: cards)
    }

    @Test func kinds() throws {
        #expect(parse(["text": " Go ", "kind": "open", "value": "HTTPS://example.com/a"])?.title == "Go")
        #expect(parse(["text": "x", "kind": "open", "value": "ftp://example.com"]) == nil)
        #expect(parse(["text": "x", "kind": "open", "value": "https://"]) == nil)
        #expect(parse(["text": "x", "kind": "copy", "value": ""]) == nil)
        #expect(parse(["text": "", "kind": "copy", "value": "a"]) == nil)
        #expect(parse(["text": "x", "kind": "nope", "value": "a"]) == nil)
        #expect(parse(["text": "x", "kind": "handoff", "value": "not a dict"]) == nil)
        if case .handOff(let d) = try #require(parse(["text": "x", "kind": "handoff", "value": ["task": "t"]])).action {
            #expect(String(data: d, encoding: .utf8) == #"{"task":"t"}"#)
        } else {
            Issue.record("expected handOff")
        }
        let id = UUID()
        #expect(parse(["text": "x", "kind": "card", "value": " Fare "], cards: ["fare": id])?.action == .startSuggestion(id))
        #expect(parse(["text": "x", "kind": "card", "value": "unknown"], cards: ["fare": id]) == nil)
    }

    @Test func titleLimitByKind() {
        let long = String(repeating: "a", count: 50)
        #expect(parse(["text": long, "kind": "ask", "value": "q"])?.title == long)
        let cut = parse(["text": long, "kind": "copy", "value": "q"])?.title
        #expect(cut == String(repeating: "a", count: 39) + "…")
    }

    @Test func limitCutsAtSpaceAndPunctuation() {
        #expect(ActionButton.limited("hello, wonderful world", to: 12) == "hello…")
        #expect(ActionButton.limited("short", to: 12) == "short")
    }

    @Test func icons() {
        #expect(ActionButton.Action.copy("x").systemImage == "doc.on.doc")
        #expect(ActionButton.Action.ask("x").systemImage == "bubble.left")
        #expect(ActionButton.Action.dismiss.systemImage == "xmark")
        #expect(ActionButton.Action.startSuggestion(UUID()).systemImage == "arrow.right.circle")
    }

    @Test func sizes() {
        #expect(ActionButtonLayout.panelSize(fitting: CGSize(width: 100, height: 34), titleCount: 3) == CGSize(width: 112, height: 46))
        #expect(ActionButtonLayout.panelSize(fitting: .zero, titleCount: 4) == CGSize(width: 94, height: 36))
        #expect(ActionButtonLayout.linkPanelSize(box: CGSize(width: 2, height: 100), pointsPerUnit: 1) == CGSize(width: 12, height: 104))
    }

    @Test func positionCentresAndClamps() {
        let map = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000), canvasSize: CGSize(width: 1000, height: 1000))
        #expect(ActionButtonLayout.panelOrigin(box: CGRect(x: 400, y: 400, width: 100, height: 40), size: CGSize(width: 100, height: 40), mapping: map) == CGPoint(x: 400, y: 560))
        #expect(ActionButtonLayout.panelOrigin(box: CGRect(x: -500, y: -500, width: 10, height: 10), size: CGSize(width: 100, height: 40), mapping: map) == CGPoint(x: 4, y: 956))
    }

    @Test func stateTitles() {
        var ask = ActionButtonState(button: ActionButton(title: "Why", action: .ask("why")))
        #expect(ask.shownTitle == "Why")
        ask.isFinishedAsk = true
        #expect(ask.shownTitle == "Asked" && ask.isDisabled)
        var job = ActionButtonState(button: ActionButton(title: "Go", action: .handOff(Data())))
        job.didRunOnce = true
        #expect(job.shownTitle == "On it" && job.usesHandOffTint)
        var copy = ActionButtonState(button: ActionButton(title: "C", action: .copy("x")))
        copy.didCopy = true
        #expect(copy.shownTitle == "Copied" && copy.shownImage == "checkmark" && !copy.isDisabled)
    }

    @Test func latchOnce() {
        var n = 0
        let latch = SingleUsePressLatch { n += 1 }
        #expect(latch.claim())
        #expect(!latch.claim())
        #expect(n == 1)
    }
}

@Suite struct PinnedLayoutTests {
    @Test func numbers() {
        #expect(PinnedCardLayout.thumbnailScale(CGSize(width: 300, height: 110)) == 0.5)
        #expect(PinnedCardLayout.thumbnailScale(CGSize(width: 10, height: 10)) == 1)
        #expect(PinnedCardLayout.rowTops(heights: [110, 50]) == [56, 176])
        #expect(PinnedCardLayout.hoverScale(CGSize(width: 800, height: 100), panelHeight: 900) == 0.5)
        #expect(PinnedCardLayout.flightArc(from: .zero, to: CGPoint(x: 10, y: 0)) == 30)
        #expect(PinnedCardLayout.flightArc(from: .zero, to: CGPoint(x: 10000, y: 0)) == 80)
        #expect(PinnedCardLayout.hoverOrigin(anchorMaxX: 500, rowMidY: 5, scaled: CGSize(width: 100, height: 100), panelHeight: 900) == CGPoint(x: 382, y: 8))
        #expect(PinnedCardLayout.viewerScale(CGSize(width: 100, height: 100), nativeWidth: 200, visibleFrame: CGRect(x: 0, y: 0, width: 1128, height: 912)) == 2)
    }
}

@Suite struct RasterTests {
    @Test func grainImageSized() throws {
        let image = try #require(FilterRasters.grain(rect: CGRect(x: 0, y: 0, width: 10, height: 5), pxu: 2))
        #expect(image.width == 20 && image.height == 10)
    }

    @Test func washKeepsOutOfBoundsTransparentAndPaintsInside() throws {
        let rect = CGRect(x: 0, y: 0, width: 40, height: 40)
        let path = CGPath(rect: CGRect(x: 10, y: 10, width: 20, height: 20), transform: nil)
        let image = try #require(FilterRasters.wash(path: path, colour: CSSColor(red: 1, green: 0, blue: 0), rect: rect, pxu: 1))
        let data = try #require(image.dataProvider?.data) as Data
        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[y * image.bytesPerRow + x * 4 + 3] }
        #expect(alpha(20, 20) == 255)
        #expect(alpha(1, 1) == 0)
        #expect(alpha(38, 38) == 0)
    }

    @Test func washRowZeroIsSmallestY() throws {
        let rect = CGRect(x: 0, y: 0, width: 20, height: 40)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: 20, height: 10), transform: nil)
        let image = try #require(FilterRasters.wash(path: path, colour: CSSColor(red: 1, green: 0, blue: 0), rect: rect, pxu: 1))
        let data = try #require(image.dataProvider?.data) as Data
        #expect(data[4 * image.bytesPerRow + 40 + 3] == 255)
        #expect(data[35 * image.bytesPerRow + 40 + 3] == 0)
    }
}
