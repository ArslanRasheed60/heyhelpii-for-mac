import AppKit
import CoreGraphics
import DrawingMarks
import Testing
@testable import DrawingRender

private func near(_ a: Double, _ b: Double, _ eps: Double = 1e-9) -> Bool { abs(a - b) < eps }

@Suite("Pin button on cards")
struct PinButtonTests {
    let map = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000), canvasSize: CGSize(width: 1000, height: 1000))

    func windowCard(holds3D: Bool = false, full: Bool = false) -> DraggableCard {
        DraggableCard(box: Box(100, 100, 400, 300), marks: [0], units: [], window: .init(box: Box(100, 100, 400, 300), titleBarHeight: 28, scale: 1, isFullScreen: full, title: "t", holds3DFigure: holds3D))
    }

    @Test func everyButtonIsShownAndThePinSitsBetweenCloseAndFullScreen() {
        let allShown = WindowChromeLayout.Button.allCases.allSatisfy { $0.isShownOnCards }
        #expect(allShown)
        let layout = CardHandleLayout(card: windowCard(), mapping: map)
        #expect(layout.buttons.map(\.button) == [.close, .pin, .fullScreen])
        let pin = layout.buttons[1].rect
        #expect(pin == CGRect(x: 130, y: 1000 - 114 - 6, width: 12, height: 12))
        #expect(layout.press(at: CGPoint(x: pin.midX, y: pin.midY), clickCount: 1) == .button(.pin))
        #expect(layout.cursor(at: CGPoint(x: pin.midX, y: pin.midY)) == .pointingHand)
        // A card holding a figure loses only full screen; the pin stays.
        #expect(CardHandleLayout(card: windowCard(holds3D: true), mapping: map).buttons.map(\.button) == [.close, .pin])
        // A full-screen card keeps its pin too.
        #expect(CardHandleLayout(card: windowCard(full: true), mapping: map).buttons.map(\.button).contains(.pin))
    }

    @MainActor @Test func aPinPressReleasedOverItReachesTheCanvas() {
        var pressed: [WindowChromeLayout.Button] = []
        let services = CardHandleServices(onWindowButton: { b, _, _ in pressed.append(b) }, onDownload: { _, _ in }, onMove: { _, _, _ in }, setCursor: { _ in })
        let i = CardHandleInteraction(card: windowCard(), mapping: map, services: services, painter: nil, riders: { [] }, scheduler: RunLoopRenderScheduler())
        let at = CGPoint(x: 136, y: 886)
        i.mouseDown(at, clickCount: 1)
        i.mouseUp(at)
        #expect(pressed == [.pin])
        i.mouseDown(at, clickCount: 1)
        i.mouseDragged(CGPoint(x: 300, y: 500))
        i.mouseUp(CGPoint(x: 300, y: 500))
        #expect(pressed == [.pin])
    }

    @Test func helpTextAndPinArt() {
        #expect(WindowChromeLayout.Button.close.helpText == "Close")
        #expect(WindowChromeLayout.Button.pin.helpText == "Pin to the side of the screen")
        #expect(WindowChromeLayout.Button.fullScreen.helpText == "Full screen")
        let pin = CardDiskArt.colours(.pin)
        #expect(pin.fill == CSSColor(red: 254 / 255, green: 188 / 255, blue: 46 / 255))
        #expect(pin.stroke == CSSColor(red: 209 / 255, green: 155 / 255, blue: 38 / 255))
        #expect(pin.glyph == CSSColor(red: 107 / 255, green: 69 / 255, blue: 0))
        #expect(CardDiskArt.pinSymbolName(isPinned: false) == "pin.fill")
        #expect(CardDiskArt.pinSymbolName(isPinned: true) == "pin.slash.fill")
        #expect(CardDiskArt.pinPointSize(side: 12) == 5.76)
        #expect(CardDiskArt.pinPointSize(side: 8) == 5)
    }

    @Test func symbolInkIsTheBoxOfPixelsAtLeastTwentyFiveOpaque() {
        let alpha: [[UInt8]] = [
            [0, 0, 0, 0, 0, 0, 0, 0],
            [0, 24, 0, 0, 0, 0, 0, 0],
            [0, 0, 25, 200, 0, 0, 0, 0],
            [0, 0, 0, 255, 255, 0, 0, 0],
        ]
        let ink = SymbolInk.inkBounds(width: 8, height: 4) { x, y in alpha[y][x] }
        #expect(ink == CGRect(x: 0.5, y: 0.5, width: 0.75, height: 0.5))
        #expect(SymbolInk.inkBounds(width: 8, height: 4) { _, _ in 24 } == nil)
        let origins = SymbolInk.drawOrigin(centre: CGPoint(x: 10, y: 10), ink: CGRect(x: 1, y: 2, width: 4, height: 4), imageSize: CGSize(width: 8, height: 10))
        #expect(origins.flipped == CGPoint(x: 7, y: 6))
        #expect(origins.unflipped == CGPoint(x: 7, y: 4))
        #expect(SymbolInk.drawOrigin(centre: .zero, ink: nil, imageSize: CGSize(width: 8, height: 10)).flipped == CGPoint(x: -4, y: -5))
    }

    @MainActor @Test func thePinGlyphDrawsInkNearTheDiskCentre() throws {
        let ctx = try #require(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        CardButtonGlyph.draw(.pin, in: CGRect(x: 10, y: 10, width: 20, height: 20), context: ctx, isFullScreen: false, isPinned: false)
        NSGraphicsContext.restoreGraphicsState()
        let data = try #require(ctx.data?.assumingMemoryBound(to: UInt8.self))
        let ink = try #require(SymbolInk.inkBounds(width: 40, height: 40) { x, y in data[y * 160 + x * 4 + 3] })
        // Scan pixels are quarter points, so ×4 back to pixels: the ink's centre is within 1.5 px of the disk's centre (20, 20).
        #expect(abs(ink.midX * 4 - 20) < 1.5 && abs(ink.midY * 4 - 20) < 1.5)
    }
}

@Suite("Pinned card geometry")
struct PinnedCardGeometryTests {
    @Test func pinnedCardConstants() {
        #expect(PinnedCardLayout.stackWidth == 444 && PinnedCardLayout.peek == 30)
        #expect(PinnedCardLayout.stackLevel == 3 && PinnedCardLayout.viewerLevel == 4 && PinnedCardLayout.flightLevel == 999)
        let hover = PinnedCardLayout.hoverCurve, flight = PinnedCardLayout.flightCurve
        #expect(PinnedCardLayout.hoverDuration == 0.32 && [hover.0, hover.1, hover.2, hover.3] == [0.2, 0.9, 0.25, 1])
        #expect(PinnedCardLayout.leaveGrace == 0.35 && PinnedCardLayout.pointerWatchInterval == 0.08 && PinnedCardLayout.pointerWatchGrowth == 24)
        #expect(PinnedCardLayout.removeDuration == 0.22 && PinnedCardLayout.emptyOrderOutDelay == 0.3)
        #expect(PinnedCardLayout.flightDuration == 0.55 && [flight.0, flight.1, flight.2, flight.3] == [0.3, 0, 0.2, 1])
        let shadows = [PinnedCardLayout.flightShadow, PinnedCardLayout.viewShadow, PinnedCardLayout.viewerShadow].map { [$0.opacity, $0.radius, $0.offsetY] }
        #expect(shadows == [[0.25, 14, -8], [0.2, 10, -6], [0.3, 24, -12]])
        #expect(PinnedCardLayout.settleValues == [0, -9, 0] && PinnedCardLayout.settleKeyTimes == [0, 0.4, 1] && PinnedCardLayout.settleDuration == 0.4)
        #expect(PinnedCardLayout.viewerBackdropAlpha == 0.42 && PinnedCardLayout.viewerFade == 0.22 && PinnedCardLayout.viewerFadeOut == 0.18)
        #expect(PinnedCardLayout.flightFadeOpacities == [1, 1, 0] && PinnedCardLayout.flightFadeKeyTimes == [0, 0.7, 1])
    }

    @Test func thePanelIsTheRightOf444OfTheVisibleFrame() {
        #expect(PinnedCardLayout.panelFrame(visibleFrame: CGRect(x: 0, y: 25, width: 1512, height: 920)) == CGRect(x: 1068, y: 25, width: 444, height: 920))
        #expect(PinnedCardLayout.panelFrame(visibleFrame: nil) == CGRect(x: 996, y: 0, width: 444, height: 900))
    }

    @Test func cardsRestWithThirtyPointsShowingAndStackFromFiftySix() {
        let sizes = [CGSize(width: 300, height: 220), CGSize(width: 100, height: 50), CGSize(width: 150, height: 440)]
        #expect(PinnedCardLayout.slotFrame(sizes: sizes, index: 0) == CGRect(x: 414, y: 56, width: 150, height: 110))
        #expect(PinnedCardLayout.slotFrame(sizes: sizes, index: 1) == CGRect(x: 414, y: 176, width: 100, height: 50))
        #expect(PinnedCardLayout.slotFrame(sizes: sizes, index: 2) == CGRect(x: 414, y: 236, width: 37.5, height: 110))
        #expect(PinnedCardLayout.slotFrame(sizes: sizes, index: 3) == .zero)
    }

    @Test func aHoveredCardComesOutBesideItsRow() {
        let sizes = [CGSize(width: 800, height: 400), CGSize(width: 200, height: 1000)]
        // min(1, 400/800, 0.7·900/400) = 0.5 → 400×200, x = 444 − 18 − 400, centred on the row's middle (56 + 37.5) but kept 8 inside.
        let first = PinnedCardLayout.expandedFrame(sizes: sizes, index: 0, stackHeight: 900)
        #expect(first == CGRect(x: 26, y: 8, width: 400, height: 200))
        // min(1, 2, 0.63) → 126×630; centred on its row (196) it would start above the top, so 8.
        let second = PinnedCardLayout.expandedFrame(sizes: sizes, index: 1, stackHeight: 900)
        #expect(near(second.width, 126) && near(second.height, 630) && near(second.minX, 444 - 18 - 126) && second.minY == 8)
        // Low on the screen the bottom keeps it 8 inside: min(max(800 − 100, 8), max(8, 900 − 200 − 8)) = 692.
        #expect(PinnedCardLayout.hoverOrigin(anchorMaxX: 444, rowMidY: 800, scaled: CGSize(width: 100, height: 200), panelHeight: 900) == CGPoint(x: 326, y: 692))
        // Taller than the room: the top margin wins over the bottom.
        #expect(PinnedCardLayout.hoverOrigin(anchorMaxX: 444, rowMidY: 500, scaled: CGSize(width: 10, height: 600), panelHeight: 610).y == 8)
    }

    @Test func stackRectsMapToTheScreenAndLeaveToTheRight() {
        let panel = CGRect(x: 1068, y: 25, width: 444, height: 920)
        #expect(PinnedCardLayout.screenRect(ofStackRect: CGRect(x: 414, y: 56, width: 150, height: 110), panelFrame: panel) == CGRect(x: 1482, y: 779, width: 150, height: 110))
        #expect(PinnedCardLayout.removalFrame(CGRect(x: 26, y: 8, width: 400, height: 200)) == CGRect(x: 470, y: 8, width: 400, height: 200))
    }

    @Test func theFlightArcsAboveTheHigherEnd() {
        let path = PinnedCardLayout.flightPath(from: CGRect(x: 100, y: 100, width: 200, height: 100), to: CGRect(x: 1400, y: 700, width: 100, height: 50))
        #expect(path.start == CGPoint(x: 200, y: 150))
        #expect(path.end == CGPoint(x: 1450, y: 725))
        #expect(path.control.x == 825)
        #expect(near(path.control.y, 725 + 80))  // 0.12·hypot = 165 → capped at 80
        let short = PinnedCardLayout.flightPath(from: CGRect(x: 0, y: 0, width: 10, height: 10), to: CGRect(x: 10, y: 0, width: 10, height: 10))
        let shortArc: CGFloat = 5 + 30  // the 30 floor
        #expect(short.control.y == shortArc)
    }

    @Test func theViewerFitsTheCardNoLargerThanItsPixels() {
        let visible = CGRect(x: 0, y: 0, width: 1128, height: 912)
        #expect(PinnedCardLayout.nativeWidth(pixelWidth: 600, backingScale: 2) == 300)
        #expect(PinnedCardLayout.nativeWidth(pixelWidth: 600, backingScale: 0.5) == 600)
        // Box 1000×800: min(10, 8, max(300/100, 1)) = 3.
        #expect(PinnedCardLayout.viewerScale(CGSize(width: 100, height: 100), nativeWidth: 300, visibleFrame: visible) == 3)
        let frame = PinnedCardLayout.viewerFrame(CGSize(width: 100, height: 50), nativeWidth: 50, visibleFrame: visible)
        #expect(frame == CGRect(x: 514, y: 431, width: 100, height: 50))
    }

    @Test func viewButtonsSitInTheCapturedTitleBar() {
        // A 300-wide card shown at 150: s = 0.5, box inset 0.5, title bar 14, disks 6.
        let rects = PinnedCardLayout.buttonRects(bounds: CGRect(x: 0, y: 0, width: 150, height: 100), cardWidth: 300)
        #expect(rects.map(\.button) == [.close, .pin, .fullScreen])
        #expect(rects[0].rect == CGRect(x: 5.5, y: 4.5, width: 6, height: 6))
        #expect(rects[1].rect.midX == 18.5 && rects[2].rect.midX == 28.5)
        #expect(PinnedCardLayout.button(at: CGPoint(x: 0.6, y: 7.5), in: rects) == .close)  // grown 5
        #expect(PinnedCardLayout.button(at: CGPoint(x: 60, y: 60), in: rects) == nil)
        #expect(PinnedCardLayout.buttonGroupRect(rects, growth: 4) == CGRect(x: 1.5, y: 0.5, width: 34, height: 14))
    }
}

/// The edge view's press and the viewer's glyphs.
@Suite("Pinned card presses")
struct PinnedCardPressTests {
    let bounds = CGRect(x: 0, y: 0, width: 150, height: 110)

    @Test func aClickOnACardAtRestBringsItOut() {
        var press = PinnedCardViewPress()
        #expect(press.mouseDown(at: CGPoint(x: 20, y: 20), clickCount: 1, isExpanded: false, bounds: bounds, button: nil) == .none)
        #expect(press.pressStartedOnBody)
        #expect(press.mouseUp(at: CGPoint(x: 20, y: 20), isExpanded: false, bounds: bounds, button: nil) == .expand)
        #expect(!press.pressStartedOnBody)
        // Released off the card: nothing.
        _ = press.mouseDown(at: CGPoint(x: 20, y: 20), clickCount: 1, isExpanded: false, bounds: bounds, button: nil)
        #expect(press.mouseUp(at: CGPoint(x: 400, y: 20), isExpanded: false, bounds: bounds, button: nil) == .none)
    }

    @Test func aDoubleClickOnACardThatIsOutShowsItBig() {
        var press = PinnedCardViewPress()
        #expect(press.mouseDown(at: CGPoint(x: 50, y: 50), clickCount: 2, isExpanded: true, bounds: bounds, button: nil) == .showBig)
        #expect(press.mouseUp(at: CGPoint(x: 50, y: 50), isExpanded: true, bounds: bounds, button: nil) == .none)
        #expect(press.mouseDown(at: CGPoint(x: 50, y: 50), clickCount: 2, isExpanded: false, bounds: bounds, button: nil) == .none)
    }

    @Test func glyphsActOnlyWhenReleasedOverThemselves() {
        var press = PinnedCardViewPress()
        _ = press.mouseDown(at: .zero, clickCount: 1, isExpanded: true, bounds: bounds, button: .close)
        #expect(press.pressedButton == .close)
        #expect(press.mouseUp(at: .zero, isExpanded: true, bounds: bounds, button: .close) == .unpin)
        _ = press.mouseDown(at: .zero, clickCount: 1, isExpanded: true, bounds: bounds, button: .pin)
        #expect(press.mouseUp(at: .zero, isExpanded: true, bounds: bounds, button: .pin) == .unpin)
        _ = press.mouseDown(at: .zero, clickCount: 1, isExpanded: true, bounds: bounds, button: .fullScreen)
        #expect(press.mouseUp(at: .zero, isExpanded: true, bounds: bounds, button: .fullScreen) == .showBig)
        _ = press.mouseDown(at: .zero, clickCount: 1, isExpanded: true, bounds: bounds, button: .fullScreen)
        #expect(press.mouseUp(at: .zero, isExpanded: true, bounds: bounds, button: .close) == .none)
        #expect(press.pressedButton == nil)
        // A card at rest has no glyphs to press.
        _ = press.mouseDown(at: .zero, clickCount: 1, isExpanded: false, bounds: bounds, button: .close)
        #expect(press.pressedButton == nil)
        _ = press.mouseDown(at: .zero, clickCount: 1, isExpanded: true, bounds: bounds, button: .pin)
        press.cancel()
        #expect(press.pressedButton == nil)
    }

    @Test func viewerGlyphs() {
        #expect(PinnedCardViewerAction(.close) == .dismissAndUnpin)
        #expect(PinnedCardViewerAction(.pin) == .dismissAndUnpin)
        #expect(PinnedCardViewerAction(.fullScreen) == .dismiss)
    }
}
