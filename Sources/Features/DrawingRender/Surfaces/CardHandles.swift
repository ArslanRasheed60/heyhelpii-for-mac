import AppKit
import DrawingMarks

/// The painter's side of a drag.
@MainActor
public protocol CardDragPainting: AnyObject {
    func beginCardDrag(units: [Int])
    func updateCardDrag(dx: Double, dy: Double)
    func endCardDrag()
    func performWithoutActions(_ body: () -> Void)
}

/// A panel that rides a card during a drag: an action button.
@MainActor
public protocol RidingPanel: AnyObject {
    var rideOrigin: CGPoint { get }
    func setRideOrigin(_ origin: CGPoint)
    /// Screen rect a handle should let clicks through to.
    var passThroughRect: CGRect { get }
}

/// What a card handle reports upward. The canvas does close and full screen; the engine does the move.
@MainActor
public struct CardHandleServices {
    public var onWindowButton: (WindowChromeLayout.Button, DraggableCard, CGRect) -> Void
    /// `done` runs after the attempt, true when the picture was saved. Only then does the tick show.
    public var onDownload: (DraggableCard, @escaping (Bool) -> Void) -> Void
    /// `moveCard` on the board.
    public var onMove: (Double, Double, [Int]) -> Void
    public var setCursor: @MainActor (CardCursor) -> Void
    public var log: (String) -> Void

    public init(onWindowButton: @escaping (WindowChromeLayout.Button, DraggableCard, CGRect) -> Void,
                onDownload: @escaping (DraggableCard, @escaping (Bool) -> Void) -> Void,
                onMove: @escaping (Double, Double, [Int]) -> Void,
                setCursor: @escaping @MainActor (CardCursor) -> Void = { CardHandleServices.systemCursor($0) },
                log: @escaping (String) -> Void = { _ in }) {
        self.onWindowButton = onWindowButton
        self.onDownload = onDownload
        self.onMove = onMove
        self.setCursor = setCursor
        self.log = log
    }

    public static func systemCursor(_ cursor: CardCursor) {
        switch cursor {
        case .arrow: NSCursor.arrow.set()
        case .pointingHand: NSCursor.pointingHand.set()
        case .openHand: NSCursor.openHand.set()
        case .closedHand: NSCursor.closedHand.set()
        }
    }
}

/// One card's interaction state, free of AppKit events: screen points in, effects out.
@MainActor
public final class CardHandleInteraction {
    public private(set) var card: DraggableCard
    public private(set) var layout: CardHandleLayout
    public private(set) var press: CardPress = .none
    public private(set) var areButtonsRevealed = false
    public private(set) var showsGlyphs = false
    public private(set) var isHoveringDownload = false
    public private(set) var pressIsUnderPointer = false
    public private(set) var showsDownloadDone = false
    public private(set) var isSavingDownload = false
    public private(set) var dragOffset: CGVector?
    public var onVisualChange: (() -> Void)?

    private var mapping: CanvasScreenMapping
    private let services: CardHandleServices
    private weak var painter: (any CardDragPainting)?
    private let riders: () -> [any RidingPanel]
    private var drag: (math: CardDragMath, panelStart: CGPoint, buttons: [(any RidingPanel, CGPoint)])?
    private let scheduler: any RenderScheduler
    public var panelOriginChanged: ((CGPoint) -> Void)?
    public var currentPanelOrigin: () -> CGPoint = { .zero }

    public init(card: DraggableCard, mapping: CanvasScreenMapping, services: CardHandleServices, painter: (any CardDragPainting)?, riders: @escaping () -> [any RidingPanel], scheduler: any RenderScheduler) {
        self.card = card
        self.mapping = mapping
        layout = CardHandleLayout(card: card, mapping: mapping)
        self.services = services
        self.painter = painter
        self.riders = riders
        self.scheduler = scheduler
    }

    public func update(card: DraggableCard, mapping: CanvasScreenMapping) {
        self.card = card
        self.mapping = mapping
        layout = CardHandleLayout(card: card, mapping: mapping)
        onVisualChange?()
    }

    public func pointerMoved(_ p: CGPoint?) {
        syncHover(p)
        if case .drag = press { return }
        if let p {
            let inside = layout.panelFrame.contains(p)
            if inside { services.setCursor(layout.cursor(at: p)) }
            if !inside, case .none = press { services.setCursor(.arrow) }
        }
    }

    private func syncHover(_ p: CGPoint?) {
        let revealed = layout.revealsButtons(pointer: p, press: press)
        let glyphs = layout.showsGlyphs(pointer: p)
        let download = p.map { layout.downloadRect?.contains($0) ?? false } ?? false
        guard revealed != areButtonsRevealed || glyphs != showsGlyphs || download != isHoveringDownload else { return }
        areButtonsRevealed = revealed
        showsGlyphs = glyphs
        isHoveringDownload = download
        onVisualChange?()
    }

    public func mouseDown(_ p: CGPoint, clickCount: Int) {
        press = layout.press(at: p, clickCount: clickCount)
        pressIsUnderPointer = true
        if case .drag = press { beginDrag(p) }
        syncHover(p)
        onVisualChange?()
    }

    private func beginDrag(_ p: CGPoint) {
        let math = CardDragMath(box: card.box, canvasSize: mapping.canvasSize, scale: mapping.scale, startPointer: p)
        drag = (math, currentPanelOrigin(), riders().map { ($0, $0.rideOrigin) })
        dragOffset = .zero
        painter?.beginCardDrag(units: card.units)
        services.setCursor(.closedHand)
    }

    public func mouseDragged(_ p: CGPoint) {
        switch press {
        case .drag:
            guard let drag else { return }
            let offset = drag.math.offset(pointer: p)
            dragOffset = offset
            painter?.updateCardDrag(dx: offset.dx, dy: offset.dy)
            panelOriginChanged?(drag.math.panelOrigin(start: drag.panelStart, offset: offset))
            for (panel, origin) in drag.buttons { panel.setRideOrigin(drag.math.panelOrigin(start: origin, offset: offset)) }
            services.setCursor(.closedHand)
        case .button(let button):
            let under = layout.buttons.first { $0.button == button }.map { $0.rect.insetBy(dx: -CardHandleLayout.buttonHitGrowth, dy: -CardHandleLayout.buttonHitGrowth).contains(p) } ?? false
            setUnder(under)
        case .download:
            let under = layout.downloadRect?.insetBy(dx: -CardHandleLayout.downloadHitGrowth, dy: -CardHandleLayout.downloadHitGrowth).contains(p) ?? false
            setUnder(under)
        default:
            break
        }
    }

    private func setUnder(_ under: Bool) {
        guard under != pressIsUnderPointer else { return }
        pressIsUnderPointer = under
        onVisualChange?()
    }

    public func mouseUp(_ p: CGPoint) {
        let finished = press
        press = .none
        switch finished {
        case .drag:
            endDrag()
            services.setCursor(.openHand)
        case .button(let button):
            if pressIsUnderPointer, let rect = layout.buttons.first(where: { $0.button == button })?.rect {
                services.onWindowButton(button, card, rect)
            }
        case .download:
            if pressIsUnderPointer, !isSavingDownload { startDownload() }
        case .titleBarDoubleClick, .outsideFullScreenCard:
            services.onWindowButton(.fullScreen, card, layout.cardRect)  // effect on release.
        case .none:
            break
        }
        syncHover(p)
        onVisualChange?()
    }

    private func startDownload() {
        isSavingDownload = true
        services.onDownload(card) { [weak self] saved in
            guard let self else { return }
            self.isSavingDownload = false
            guard saved else {
                self.onVisualChange?()
                return
            }
            self.showsDownloadDone = true
            self.onVisualChange?()
            self.scheduler.schedule(after: CardHandleLayout.doneDuration) { [weak self] in
                self?.showsDownloadDone = false
                self?.onVisualChange?()
            }
        }
    }

    /// Restoration and the true move land in one transaction.
    private func endDrag() {
        let offset = dragOffset ?? .zero
        let marks = card.marks
        let moved = CardDragMath.moved(offset)
        if let painter {
            painter.performWithoutActions {
                painter.endCardDrag()
                if moved { services.onMove(offset.dx, offset.dy, marks) }
            }
        } else if moved {
            services.onMove(offset.dx, offset.dy, marks)
        }
        if moved { services.log("the user moved a card (\(marks.count) marks) by \(offset.dx), \(offset.dy)") }
        drag = nil
        dragOffset = nil
    }
}

final class HandlePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Draws disks and the download mark in a y-down view.
final class CardWindowButtonsView: NSView {
    var rects: [(button: WindowChromeLayout.Button, rect: CGRect)] = []
    var downloadRect: CGRect?
    var showsGlyphs = false
    var pressedButton: WindowChromeLayout.Button?
    var isFullScreen = false
    var downloadPressed = false
    var downloadHover = false
    var downloadDone = false

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for item in rects { drawDisk(item.button, item.rect, ctx) }
        if let downloadRect { drawDownload(downloadRect, ctx) }
    }

    private func drawDisk(_ button: WindowChromeLayout.Button, _ r: CGRect, _ ctx: CGContext) {
        let art = CardDiskArt.colours(button)
        let w = r.width
        let lw = CardDiskArt.strokeWidth(side: w)
        let oval = r.insetBy(dx: lw / 2, dy: lw / 2)
        ctx.setFillColor(art.fill.cgColor)
        ctx.fillEllipse(in: oval)
        ctx.setStrokeColor(art.stroke.cgColor)
        ctx.setLineWidth(lw)
        ctx.strokeEllipse(in: oval)
        ctx.setFillColor(CGColor(gray: 1, alpha: CardDiskArt.shineAlpha))
        ctx.fillEllipse(in: CardDiskArt.shineRect(r, flipped: true))
        if pressedButton == button {
            ctx.setFillColor(CGColor(gray: 0, alpha: CardDiskArt.pressedAlpha))
            ctx.fillEllipse(in: oval)
        }
        guard showsGlyphs else { return }
        CardButtonGlyph.draw(button, in: r, context: ctx, isFullScreen: isFullScreen, isPinned: false)
    }

    private func drawDownload(_ r: CGRect, _ ctx: CGContext) {
        let background = CardDiskArt.downloadBackgroundAlpha(pressed: downloadPressed, hovering: downloadHover)
        if background > 0 {
            ctx.setFillColor(CGColor(gray: 0, alpha: background))
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 0.3 * r.height, cornerHeight: 0.3 * r.height, transform: nil))
            ctx.fillPath()
        }
        let active = downloadPressed || downloadHover || downloadDone
        ctx.setStrokeColor(CGColor(gray: 0.2, alpha: CardDiskArt.downloadStrokeAlpha(active: active)))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let c = CGPoint(x: r.midX, y: r.midY)
        let art = CardDiskArt.downloadArrow(centre: c, side: r.width)
        ctx.setLineWidth(art.lineWidth)
        for line in downloadDone ? [CardDiskArt.downloadDone(centre: c, side: r.width)] : art.polylines {
            ctx.addLines(between: line)
            ctx.strokePath()
        }
    }
}

/// `CardHandleView`: forwards events to the interaction, passes clicks through riding buttons.
final class CardHandleView: NSView {
    let interaction: CardHandleInteraction
    let buttonsView = CardWindowButtonsView()
    var passThroughRects: () -> [CGRect] = { [] }
    private var trackingArea: NSTrackingArea?
    private var revealedShown = false

    init(interaction: CardHandleInteraction) {
        self.interaction = interaction
        super.init(frame: .zero)
        buttonsView.alphaValue = 0
        buttonsView.autoresizingMask = [.width, .height]
        addSubview(buttonsView)
        interaction.onVisualChange = { [weak self] in self?.syncVisuals() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let window else { return super.hitTest(point) }
        let screen = window.convertPoint(toScreen: convert(point, from: superview))
        if passThroughRects().contains(where: { $0.contains(screen) }) { return nil }
        return super.hitTest(point)
    }

    private func screenPoint() -> CGPoint { NSEvent.mouseLocation }
    override func mouseMoved(with event: NSEvent) { interaction.pointerMoved(screenPoint()) }
    override func mouseEntered(with event: NSEvent) { interaction.pointerMoved(screenPoint()) }
    override func mouseExited(with event: NSEvent) { interaction.pointerMoved(nil) }
    override func mouseDown(with event: NSEvent) { interaction.mouseDown(screenPoint(), clickCount: event.clickCount) }
    override func mouseDragged(with event: NSEvent) { interaction.mouseDragged(screenPoint()) }
    override func mouseUp(with event: NSEvent) { interaction.mouseUp(screenPoint()) }

    /// Screen rects to the y-down buttons view.
    func syncVisuals() {
        let layout = interaction.layout
        let frame = layout.panelFrame
        func local(_ r: CGRect) -> CGRect { CGRect(x: r.minX - frame.minX, y: frame.maxY - r.maxY, width: r.width, height: r.height) }
        buttonsView.rects = layout.buttons.map { (button: $0.button, rect: local($0.rect)) }
        buttonsView.downloadRect = layout.downloadRect.map(local)
        buttonsView.isFullScreen = layout.isFullScreen
        buttonsView.showsGlyphs = interaction.showsGlyphs
        if case .button(let b) = interaction.press, interaction.pressIsUnderPointer { buttonsView.pressedButton = b } else { buttonsView.pressedButton = nil }
        if case .download = interaction.press { buttonsView.downloadPressed = interaction.pressIsUnderPointer } else { buttonsView.downloadPressed = false }
        buttonsView.downloadHover = interaction.isHoveringDownload
        buttonsView.downloadDone = interaction.showsDownloadDone
        buttonsView.needsDisplay = true
        if interaction.areButtonsRevealed != revealedShown {
            revealedShown = interaction.areButtonsRevealed
            let show = revealedShown
            NSAnimationContext.runAnimationGroup { context in
                context.duration = show ? CardHandleLayout.revealDuration : CardHandleLayout.hideDuration
                context.timingFunction = CAMediaTimingFunction(name: show ? .easeOut : .easeInEaseOut)
                buttonsView.animator().alphaValue = show ? 1 : 0
            }
        }
    }
}

/// `ScreenDrawingCardDragHandles`: panels by index, reused across updates.
@MainActor
public final class CardDragHandles {
    private struct Handle {
        var panel: NSPanel
        var view: CardHandleView
        var interaction: CardHandleInteraction
    }

    private var handles: [Handle] = []
    private let services: CardHandleServices
    private weak var painter: (any CardDragPainting)?
    private weak var canvasWindow: NSWindow?
    private let scheduler: any RenderScheduler
    public var buttonsRidingCard: (DraggableCard) -> [any RidingPanel] = { _ in [] }

    public init(services: CardHandleServices, painter: (any CardDragPainting)?, canvasWindow: NSWindow?, scheduler: any RenderScheduler = RunLoopRenderScheduler()) {
        self.services = services
        self.painter = painter
        self.canvasWindow = canvasWindow
        self.scheduler = scheduler
    }

    public static func eligible(_ cards: [DraggableCard]) -> [DraggableCard] {
        let draggable = cards.filter(\.isDraggable)
        if let full = draggable.first(where: { $0.window?.isFullScreen == true }) { return [full] }
        return draggable
    }

    public func update(cards: [DraggableCard], mapping: CanvasScreenMapping) {
        let shown = Self.eligible(cards)
        services.log("card handles: \(shown.count) card(s) can be dragged")
        for (i, card) in shown.enumerated() {
            if i < handles.count {
                handles[i].interaction.update(card: card, mapping: mapping)
                handles[i].panel.setFrame(handles[i].interaction.layout.panelFrame, display: false)
            } else {
                handles.append(makeHandle(card, mapping: mapping))
            }
            let handle = handles[i]
            handle.view.syncVisuals()
            if let canvasWindow, canvasWindow.isVisible {
                handle.panel.level = canvasWindow.level
                handle.panel.order(.above, relativeTo: canvasWindow.windowNumber)
            } else {
                handle.panel.orderFrontRegardless()
            }
        }
        if handles.count > shown.count {
            for handle in handles[shown.count...] { handle.panel.orderOut(nil) }
        }
    }

    public func tearDown() {
        for handle in handles {
            handle.panel.orderOut(nil)
            handle.panel.contentView = nil
        }
        handles.removeAll()
    }

    private func makeHandle(_ card: DraggableCard, mapping: CanvasScreenMapping) -> Handle {
        let interaction = CardHandleInteraction(card: card, mapping: mapping, services: services, painter: painter, riders: { [weak self] in
            self?.buttonsRidingCard(card) ?? []
        }, scheduler: scheduler)
        let panel = HandlePanel(contentRect: interaction.layout.panelFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: ActionButtonLayout.fallbackLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = CardHandleView(interaction: interaction)
        view.frame = NSRect(origin: .zero, size: interaction.layout.panelFrame.size)
        view.autoresizingMask = [.width, .height]
        view.buttonsView.frame = view.bounds
        view.passThroughRects = { [weak self, weak interaction] in
            guard let interaction else { return [] }
            return self?.buttonsRidingCard(interaction.card).map(\.passThroughRect) ?? []
        }
        interaction.currentPanelOrigin = { [weak panel] in panel?.frame.origin ?? .zero }
        interaction.panelOriginChanged = { [weak panel] in panel?.setFrameOrigin($0) }
        panel.contentView = view
        return Handle(panel: panel, view: view, interaction: interaction)
    }
}
