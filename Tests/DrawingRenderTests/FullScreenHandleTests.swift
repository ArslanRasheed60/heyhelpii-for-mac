import AppKit
import CoreText
import DrawingMarks
import Testing

@testable import DrawingRender

@MainActor @Suite struct FullScreenHandleTests {
    let map = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000), canvasSize: CGSize(width: 1000, height: 1000))

    func card(full: Bool = false, holds3D: Bool = false) -> DraggableCard {
        DraggableCard(box: Box(100, 100, 400, 300), marks: [1], units: [10], window: .init(box: Box(100, 100, 400, 300), titleBarHeight: 28, scale: 1, isFullScreen: full, title: "t", holds3DFigure: holds3D))
    }

    @Test func aFullScreenPanelIsTheDisplayOtherwiseTheCardGrownByTwo() {
        let full = CardHandleLayout(card: card(full: true), mapping: map)
        #expect(full.panelFrame == map.displayFrame)
        #expect(full.press(at: CGPoint(x: 5, y: 5), clickCount: 1) == .outsideFullScreenCard)
        let windowed = CardHandleLayout(card: card(), mapping: map)
        #expect(windowed.panelFrame == windowed.cardRect.insetBy(dx: -2, dy: -2))
    }

    @Test func aClickOutsideGoesBackOnRelease() {
        var buttons: [WindowChromeLayout.Button] = []
        let services = CardHandleServices(onWindowButton: { b, _, _ in buttons.append(b) }, onDownload: { _, _ in }, onMove: { _, _, _ in }, setCursor: { _ in })
        let i = CardHandleInteraction(card: card(full: true), mapping: map, services: services, painter: nil, riders: { [] }, scheduler: RunLoopRenderScheduler())
        i.mouseDown(CGPoint(x: 5, y: 5), clickCount: 1)
        i.mouseUp(CGPoint(x: 5, y: 5))
        #expect(buttons == [.fullScreen])
    }

    @Test func aFullScreenCardGainingAFigureKeepsItsButton() {
        let l = CardHandleLayout(card: card(full: true, holds3D: true), mapping: map)
        #expect(l.canGoFullScreen)
        #expect(l.buttons.map(\.button).contains(.fullScreen))
    }

    @Test func onlyTheFullScreenCardHasAHandle() {
        let other = DraggableCard(box: Box(0, 0, 50, 50), marks: [2], units: [], window: nil)
        #expect(CardDragHandles.eligible([other, card(full: true)]).map(\.marks) == [[1]])
        #expect(CardDragHandles.eligible([other, card()]).count == 2)
    }

    @Test func aFailedSaveShowsNoTickAndCanRetry() {
        var dones: [(Bool) -> Void] = []
        let services = CardHandleServices(onWindowButton: { _, _, _ in }, onDownload: { _, d in dones.append(d) }, onMove: { _, _, _ in }, setCursor: { _ in })
        let i = CardHandleInteraction(card: card(), mapping: map, services: services, painter: nil, riders: { [] }, scheduler: RunLoopRenderScheduler())
        let at = CGPoint(x: 482, y: 886)
        i.mouseDown(at, clickCount: 1)
        i.mouseUp(at)
        dones[0](false)
        #expect(!i.showsDownloadDone && !i.isSavingDownload)
    }

    @Test func tintFollowsTheCursorColourBlueHasNone() {
        #expect(ActionButtonLayout.cursorTintHex(cursorHex: "#ff4c4c") == "#FFB8B0")
        #expect(ActionButtonLayout.cursorTintHex(cursorHex: "#D4A017") == "#FFDF8A")
        #expect(ActionButtonLayout.cursorTintHex(cursorHex: "#26C281") == "#C9F0CF")
        #expect(ActionButtonLayout.cursorTintHex(cursorHex: "#3380FF") == nil)
        #expect(ActionButtonLayout.cursorTintHex(cursorHex: nil) == nil)
    }

    @Test func namedFamiliesUseTheirRealWeight() {
        let bold = CoreTextShaper.familyFont("Georgia", weight: 700, size: 12)
        #expect(CTFontGetSymbolicTraits(bold).contains(.traitBold))
        let regular = CoreTextShaper.familyFont("Georgia", weight: 400, size: 12)
        #expect(!CTFontGetSymbolicTraits(regular).contains(.traitBold))
        let line = [TextDescription.Line(x: 0, dy: 0, text: "a")]
        let shaped = CoreTextShaper().shape(TextDescription(family: "Georgia", size: 18, weight: 700, anchor: .start, baseline: "auto", x: 0, y: 0, lines: line))
        #expect(shaped.syntheticBoldWidth == 0)
    }

    @Test func weightTraitsAndBarlowCutsAreNearest() {
        #expect(CoreTextShaper.weightTrait(100) == -0.8)
        #expect(CoreTextShaper.weightTrait(400) == 0)
        #expect(CoreTextShaper.weightTrait(700) == 0.4)
        #expect(CoreTextShaper.weightTrait(900) == 0.62)
        #expect(CoreTextShaper.barlowCut(weight: 490) == "HelpiiDraw-Barlow-Medium")
        #expect(CoreTextShaper.barlowCut(weight: 800) == "HelpiiDraw-Barlow-SemiBold")
    }
}
