import AppKit
import CoreGraphics
import DrawingRender
import Foundation
import QuartzCore


/// A card on the edge of the screen.
public struct PinnedCard: Identifiable {
    public let id: UUID
    public let picture: CGImage
    public let size: CGSize
    public let title: String?

    /// `Pinned card`, or `Pinned card: <title>` when there is a title.
    public var accessibilityLabel: String { title.map { "Pinned card: \($0)" } ?? "Pinned card" }
}

/// `ScreenDrawingPinnedCards` without AppKit: the cards, the one brought out by hover, and the pointer watch's state. The live presenter asks
/// it what to do and only moves views.
public final class PinnedCardStack {
    public static let limit = PinnedCardLayout.limit
    public private(set) var cards: [PinnedCard] = []
    public private(set) var expandedCardID: UUID?
    public private(set) var pointerLeftExpandedCardAt: Double?
    public private(set) var isWatchingPointer = false

    /// The new card (front of the stack) and the ones that lost their place past eight.
    public struct Insertion {
        public let card: PinnedCard
        public let dropped: [PinnedCard]
    }

    public struct Removal {
        public let card: PinnedCard
        public let wasExpanded: Bool
        /// Nothing left: the watch stops and the panel goes 0.3 s later if still empty.
        public let leftEmpty: Bool
    }

    public enum WatchTick: Equatable {
        case stop, keep
        case collapse(UUID)
    }

    public init() {}

    @discardableResult public func add(picture: CGImage, title: String?, size: CGSize, id: UUID = UUID()) -> Bool {
        insert(picture: picture, title: title, size: size, id: id) != nil
    }

    /// More than 4 points either way, newest first, eight at most.
    public func insert(picture: CGImage, title: String?, size: CGSize, id: UUID = UUID()) -> Insertion? {
        guard size.width > PinnedCardLayout.minimumSide, size.height > PinnedCardLayout.minimumSide else { return nil }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let card = PinnedCard(id: id, picture: picture, size: size, title: trimmed?.isEmpty == false ? trimmed : nil)
        cards.insert(card, at: 0)
        var dropped: [PinnedCard] = []
        while cards.count > Self.limit { dropped.append(cards.removeLast()) }
        return Insertion(card: card, dropped: dropped)
    }

    @discardableResult public func remove(_ id: UUID) -> Removal? {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return nil }
        let card = cards.remove(at: index)
        let wasExpanded = expandedCardID == id
        if wasExpanded { expandedCardID = nil }
        if cards.isEmpty { stopWatching() }
        return Removal(card: card, wasExpanded: wasExpanded, leftEmpty: cards.isEmpty)
    }

    /// Pointer on a card: it comes out, the watch starts. True when that changed which card is out (relayout, bring to
    /// front).
    public func hoverEntered(_ id: UUID) -> Bool {
        pointerLeftExpandedCardAt = nil
        guard expandedCardID != id else { return false }
        expandedCardID = id
        isWatchingPointer = true
        return true
    }

    /// That card folds back and the watch stops. True when it was out.
    @discardableResult public func collapse(_ id: UUID) -> Bool {
        guard expandedCardID == id else { return false }
        expandedCardID = nil
        stopWatching()
        return true
    }

    /// Every 0.08 s. A pressed glyph or the pointer within 24 of the card keeps it out; more than 0.35 s away folds it
    /// back. No card out, or its view not in a window: the watch stops.
    public func pointerWatchTick(now: Double, pointerIsNear: Bool, buttonPressed: Bool, cardIsShown: Bool) -> WatchTick {
        guard let id = expandedCardID, cardIsShown else {
            stopWatching()
            return .stop
        }
        if buttonPressed || pointerIsNear {
            pointerLeftExpandedCardAt = nil
            return .keep
        }
        guard let left = pointerLeftExpandedCardAt else {
            pointerLeftExpandedCardAt = now
            return .keep
        }
        guard now - left > PinnedCardLayout.leaveGrace else { return .keep }
        collapse(id)
        return .collapse(id)
    }

    /// The card folds back first, then the viewer opens. `collapsed` says whether it was out.
    public func showBig(_ id: UUID) -> (card: PinnedCard, collapsed: Bool)? {
        guard let card = cards.first(where: { $0.id == id }) else { return nil }
        return (card, collapse(id))
    }

    /// A card at rest in the flipped stack view.
    public func slotFrame(of id: UUID) -> CGRect? {
        cards.firstIndex { $0.id == id }.map { PinnedCardLayout.slotFrame(sizes: cards.map(\.size), index: $0) }
    }

    /// Every card's frame, out or at rest.
    public func layout(stackHeight: Double) -> [(id: UUID, frame: CGRect, isExpanded: Bool)] {
        let sizes = cards.map(\.size)
        return cards.enumerated().map { index, card in
            let out = card.id == expandedCardID
            let frame = out ? PinnedCardLayout.expandedFrame(sizes: sizes, index: index, stackHeight: stackHeight) : PinnedCardLayout.slotFrame(sizes: sizes, index: index)
            return (card.id, frame, out)
        }
    }

    private func stopWatching() {
        isWatchingPointer = false
        pointerLeftExpandedCardAt = nil
    }
}

/// Shows the stack. Live is `LivePinnedCardPanel`; a test passes a recorder so no panel is made.
@MainActor public protocol PinnedCardPresenting: AnyObject {
    /// After the insert: the card's view, its slot, the flight from `frame` (screen points, y up) and the settle.
    func pinned(_ insertion: PinnedCardStack.Insertion, in stack: PinnedCardStack, flyingFrom frame: CGRect)
}

private var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

/// The live stack: a panel at the side of the screen, a view per card, the flight, hover expansion with its pointer watch, removal and the
/// Show Big viewer. Numbers from `PinnedCardLayout`, decisions from `PinnedCardStack`.
@MainActor final class LivePinnedCardPanel: PinnedCardPresenting {
    private var stack: PinnedCardStack?
    private var panel: PinnedCardsPanel?
    private var stackView: PinnedCardsStackView?
    private var views: [UUID: PinnedCardView] = [:]
    private var pointerWatch: Timer?
    private var screenObserver: NSObjectProtocol?
    private let viewer = PinnedCardViewer()
    /// Every panel of the stack, its flights and the viewer follows the app's capture setting, as the drawing's own
    /// panels do.
    var applyCapturePolicy: (NSWindow) -> Void = { _ in } {
        didSet { viewer.applyCapturePolicy = applyCapturePolicy }
    }

    func pinned(_ insertion: PinnedCardStack.Insertion, in stack: PinnedCardStack, flyingFrom frame: CGRect) {
        self.stack = stack
        for gone in insertion.dropped { views.removeValue(forKey: gone.id)?.removeFromSuperview() }
        // The card's own display is taken here.
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } ?? NSScreen.main
        guard let stackView = ensurePanel(on: screen), let panel else { return }
        let card = insertion.card
        let view = PinnedCardView(card: card, owner: self)
        views[card.id] = view
        stackView.addSubview(view)
        view.isHidden = true
        relayout(animated: true, except: card.id)
        guard let slot = stack.slotFrame(of: card.id) else { return }
        view.frame = slot
        let target = PinnedCardLayout.screenRect(ofStackRect: slot, panelFrame: panel.frame)
        PinnedCardFlight.fly(picture: card.picture, from: frame, to: target, screen: panel.screen ?? screen, fadesOut: false, capture: applyCapturePolicy) { [weak view] in
            view?.isHidden = false
            view?.settle()
        }
    }

    /// The right 444 points of the visible frame, made once and kept in step with the screen.
    private func ensurePanel(on screen: NSScreen?) -> PinnedCardsStackView? {
        let frame = PinnedCardLayout.panelFrame(visibleFrame: (screen ?? NSScreen.main)?.visibleFrame)
        if let panel, let stackView {
            if panel.frame != frame {
                panel.setFrame(frame, display: true)
                stackView.frame = CGRect(origin: .zero, size: frame.size)
                relayout(animated: false, except: nil)
            }
            if !panel.isVisible { panel.orderFrontRegardless() }
            return stackView
        }
        let panel = PinnedCardsPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        applyCapturePolicy(panel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: PinnedCardLayout.stackLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        let stackView = PinnedCardsStackView(frame: CGRect(origin: .zero, size: frame.size))
        panel.contentView = stackView
        self.panel = panel
        self.stackView = stackView
        panel.orderFrontRegardless()
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenParametersChanged() }
            }
        }
        return stackView
    }

    private func screenParametersChanged() {
        guard let stack, !stack.cards.isEmpty else { return }
        _ = ensurePanel(on: panel?.screen ?? NSScreen.main)
    }

    /// Every view to its frame, 0.32 s on the hover curve when animated. Hover, fold-back and unpin always animate,
    /// since the stack is built around the 0.32 s hover animation.
    private func relayout(animated: Bool, except: UUID?) {
        guard let stack, let stackView else { return }
        let items = stack.layout(stackHeight: stackView.bounds.height)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated && !reducesMotion ? PinnedCardLayout.hoverDuration : 0
            let c = PinnedCardLayout.hoverCurve
            context.timingFunction = CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
            context.allowsImplicitAnimation = true
            for item in items where item.id != except {
                guard let view = views[item.id] else { continue }
                view.isExpanded = item.isExpanded
                if animated { view.animator().frame = item.frame } else { view.frame = item.frame }
            }
        }
    }

    // MARK: Events from a card view

    func hoverEntered(_ id: UUID) {
        guard let stack, stack.hoverEntered(id) else { return }
        if let view = views[id], let superview = view.superview { superview.addSubview(view, positioned: .above, relativeTo: nil) }
        relayout(animated: true, except: nil)
        startPointerWatch()
    }

    func perform(_ action: PinnedCardAction, on id: UUID) {
        switch action {
        case .none: break
        case .expand: hoverEntered(id)
        case .unpin: unpin(id)
        case .showBig: showBig(id)
        }
    }

    /// Out to the right and transparent in 0.22 s, the rest close up; with nothing left the panel goes 0.3 s later.
    func unpin(_ id: UUID) {
        guard let stack, let removal = stack.remove(id) else { return }
        if let view = views.removeValue(forKey: id) {
            let frame = view.frame
            if let window = view.window, let superview = view.superview, frame.contains(superview.convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
                NSCursor.arrow.set()
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = reducesMotion ? 0 : PinnedCardLayout.removeDuration
                view.animator().alphaValue = 0
                view.animator().frame = PinnedCardLayout.removalFrame(frame)
            }, completionHandler: { view.removeFromSuperview() })
        }
        relayout(animated: true, except: nil)
        guard removal.leftEmpty else { return }
        stopPointerWatch()
        DispatchQueue.main.asyncAfter(deadline: .now() + PinnedCardLayout.emptyOrderOutDelay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.stack?.cards.isEmpty ?? true else { return }
                self.panel?.orderOut(nil)
            }
        }
    }

    func showBig(_ id: UUID) {
        guard let stack, let shown = stack.showBig(id) else { return }
        if shown.collapsed {
            stopPointerWatch()
            relayout(animated: true, except: nil)
        }
        viewer.present(shown.card, screen: panel?.screen ?? NSScreen.main) { [weak self] in self?.unpin(id) }
    }

    // MARK: Pointer watch

    /// A repeating 0.08 s timer in the common modes.
    private func startPointerWatch() {
        guard pointerWatch == nil else { return }
        let timer = Timer(timeInterval: PinnedCardLayout.pointerWatchInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerWatchTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerWatch = timer
    }

    private func stopPointerWatch() {
        pointerWatch?.invalidate()
        pointerWatch = nil
    }

    private func pointerWatchTick() {
        guard let stack else { return stopPointerWatch() }
        let view = stack.expandedCardID.flatMap { views[$0] }
        var near = false
        if let view, let window = view.window {
            let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
            near = rect.insetBy(dx: -PinnedCardLayout.pointerWatchGrowth, dy: -PinnedCardLayout.pointerWatchGrowth).contains(NSEvent.mouseLocation)
        }
        switch stack.pointerWatchTick(now: CACurrentMediaTime(), pointerIsNear: near, buttonPressed: view?.press.pressedButton != nil, cardIsShown: view?.window != nil) {
        case .stop: stopPointerWatch()
        case .keep: break
        case .collapse:
            stopPointerWatch()
            relayout(animated: true, except: nil)
        }
    }
}

final class PinnedCardsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Flipped; takes a click only on a card, anything else falls through.
final class PinnedCardsStackView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// `PinnedCardView`: the picture, glyphs while out and hovered, the press, the menu, the settle.
final class PinnedCardView: NSView {
    let card: PinnedCard
    private weak var owner: LivePinnedCardPanel?
    private let picture: NSImage
    private var trackingArea: NSTrackingArea?
    private(set) var press = PinnedCardViewPress()
    private var isHoveringButtons = false {
        didSet { if oldValue != isHoveringButtons { needsDisplay = true } }
    }
    /// Folding back drops hover and press.
    var isExpanded = false {
        didSet {
            if !isExpanded {
                isHoveringButtons = false
                press.cancel()
            }
            needsDisplay = true
        }
    }

    init(card: PinnedCard, owner: LivePinnedCardPanel) {
        self.card = card
        self.owner = owner
        picture = NSImage(cgImage: card.picture, size: .zero)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        if let layer {
            layer.masksToBounds = false
            layer.contentsGravity = .resize
            layer.shadowColor = CGColor(gray: 0, alpha: 1)
            layer.shadowOpacity = Float(PinnedCardLayout.viewShadow.opacity)
            layer.shadowRadius = PinnedCardLayout.viewShadow.radius
            layer.shadowOffset = CGSize(width: 0, height: PinnedCardLayout.viewShadow.offsetY)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(card.accessibilityLabel)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var buttonRects: [(button: WindowChromeLayout.Button, rect: CGRect)] {
        PinnedCardLayout.buttonRects(bounds: bounds, cardWidth: card.size.width)
    }

    /// Glyphs answer only while out.
    private func button(at p: CGPoint) -> WindowChromeLayout.Button? {
        isExpanded ? PinnedCardLayout.button(at: p, in: buttonRects) : nil
    }

    /// Shadow path rounded `10·s`.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let r = PinnedCardLayout.cornerRadius * PinnedCardLayout.viewScale(bounds: bounds, cardWidth: card.size.width)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        picture.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        guard isExpanded, isHoveringButtons || press.pressedButton != nil, let ctx = NSGraphicsContext.current?.cgContext else { return }
        for item in buttonRects {
            if item.button == press.pressedButton {
                ctx.setFillColor(CGColor(gray: 0, alpha: PinnedCardLayout.pressedAlpha))
                ctx.fillEllipse(in: item.rect)
            }
            CardButtonGlyph.draw(item.button, in: item.rect, context: ctx, isFullScreen: false, isPinned: true)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    /// Glyphs show on the group grown 4; the pointer is a hand over the whole card.
    private func updateHover(_ event: NSEvent) {
        isHoveringButtons = isExpanded && PinnedCardLayout.buttonGroupRect(buttonRects, growth: PinnedCardLayout.buttonGroupGrowth).contains(point(event))
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        owner?.hoverEntered(card.id)
        updateHover(event)
    }

    override func mouseMoved(with event: NSEvent) {
        if !isExpanded { owner?.hoverEntered(card.id) }
        updateHover(event)
    }

    override func mouseExited(with event: NSEvent) {
        isHoveringButtons = false
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        let action = press.mouseDown(at: p, clickCount: event.clickCount, isExpanded: isExpanded, bounds: bounds, button: button(at: p))
        needsDisplay = true
        owner?.perform(action, on: card.id)
    }

    override func mouseUp(with event: NSEvent) {
        let p = point(event)
        let action = press.mouseUp(at: p, isExpanded: isExpanded, bounds: bounds, button: button(at: p))
        needsDisplay = true
        owner?.perform(action, on: card.id)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let big = NSMenuItem(title: "Show Big", action: #selector(showBigFromMenu), keyEquivalent: "")
        big.target = self
        menu.addItem(big)
        let unpin = NSMenuItem(title: "Unpin", action: #selector(unpinFromMenu), keyEquivalent: "")
        unpin.target = self
        menu.addItem(unpin)
        return menu
    }

    @objc private func showBigFromMenu() { owner?.showBig(card.id) }
    @objc private func unpinFromMenu() { owner?.unpin(card.id) }

    /// A small shake to the left as it lands.
    func settle() {
        guard let layer, !reducesMotion else { return }
        let settle = CAKeyframeAnimation(keyPath: "transform.translation.x")
        settle.values = PinnedCardLayout.settleValues
        settle.keyTimes = PinnedCardLayout.settleKeyTimes.map { NSNumber(value: $0) }
        settle.duration = PinnedCardLayout.settleDuration
        settle.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        layer.add(settle, forKey: "settle")
    }
}

/// Under reduce motion there is no flight and the completion runs at once.
@MainActor enum PinnedCardFlight {
    private static var flights: [NSPanel] = []

    static func fly(picture: CGImage, from source: CGRect, to target: CGRect, screen: NSScreen?, fadesOut: Bool,
                    duration: Double = PinnedCardLayout.flightDuration, capture: (NSWindow) -> Void = { _ in }, completion: @escaping () -> Void) {
        guard !reducesMotion else { return completion() }
        let screenFrame = (screen ?? NSScreen.main)?.frame ?? PinnedCardLayout.fallbackVisibleFrame
        let panel = NSPanel(contentRect: screenFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        capture(panel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: PinnedCardLayout.flightLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let content = NSView(frame: CGRect(origin: .zero, size: screenFrame.size))
        content.wantsLayer = true
        panel.contentView = content
        guard let host = content.layer else { return completion() }
        let from = source.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        let to = target.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        let layer = CALayer()
        layer.contents = picture
        layer.contentsGravity = .resize
        layer.minificationFilter = .trilinear
        layer.shadowColor = CGColor(gray: 0, alpha: 1)
        layer.shadowOpacity = Float(PinnedCardLayout.flightShadow.opacity)
        layer.shadowRadius = PinnedCardLayout.flightShadow.radius
        layer.shadowOffset = CGSize(width: 0, height: PinnedCardLayout.flightShadow.offsetY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = CGRect(origin: .zero, size: to.size)
        layer.position = CGPoint(x: to.midX, y: to.midY)
        host.addSublayer(layer)
        CATransaction.commit()
        panel.orderFrontRegardless()
        flights.append(panel)

        let curve = PinnedCardLayout.flightPath(from: from, to: to)
        let path = CGMutablePath()
        path.move(to: curve.start)
        path.addQuadCurve(to: curve.end, control: curve.control)
        let position = CAKeyframeAnimation(keyPath: "position")
        position.path = path
        let size = CABasicAnimation(keyPath: "bounds.size")
        size.fromValue = NSValue(size: from.size)
        size.toValue = NSValue(size: to.size)
        let group = CAAnimationGroup()
        group.animations = [position, size]
        if fadesOut {
            // Not on the pin's path: its call passes false. The shadow's end value is not legible; 0 is assumed.
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = PinnedCardLayout.flightFadeOpacities
            opacity.keyTimes = PinnedCardLayout.flightFadeKeyTimes.map { NSNumber(value: $0) }
            let shadow = CABasicAnimation(keyPath: "shadowOpacity")
            shadow.fromValue = PinnedCardLayout.flightShadow.opacity
            shadow.toValue = 0
            group.animations?.append(contentsOf: [opacity, shadow])
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 0
            CATransaction.commit()
        }
        group.duration = duration
        let c = PinnedCardLayout.flightCurve
        group.timingFunction = CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                completion()
                panel.orderOut(nil)
                flights.removeAll { $0 === panel }
            }
        }
        layer.add(group, forKey: "flight")
        CATransaction.commit()
    }
}

/// `ScreenDrawingPinnedCardViewer`, Show Big: the card over a dimmed screen, a click on the dim closes it.
@MainActor final class PinnedCardViewer {
    private var panel: NSPanel?
    var applyCapturePolicy: (NSWindow) -> Void = { _ in }

    func present(_ card: PinnedCard, screen: NSScreen?, onUnpin: @escaping () -> Void) {
        dismiss(animated: false)
        guard let screen = screen ?? NSScreen.main else { return }
        let frame = screen.frame
        let panel = PinnedCardsPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        applyCapturePolicy(panel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: PinnedCardLayout.viewerLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let backdrop = PinnedCardViewerBackdrop(frame: CGRect(origin: .zero, size: frame.size))
        backdrop.onClick = { [weak self] in self?.dismiss(animated: true) }
        panel.contentView = backdrop
        let visible = screen.visibleFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let native = PinnedCardLayout.nativeWidth(pixelWidth: card.picture.width, backingScale: screen.backingScaleFactor)
        let cardView = PinnedCardViewerCard(card: card, frame: PinnedCardLayout.viewerFrame(card.size, nativeWidth: native, visibleFrame: visible))
        cardView.onButton = { [weak self] button in
            self?.dismiss(animated: true)
            if PinnedCardViewerAction(button) == .dismissAndUnpin { onUnpin() }
        }
        backdrop.addSubview(cardView)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reducesMotion ? 0 : PinnedCardLayout.viewerFade
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }

    /// Fades 0.18 s and goes, or goes at once.
    func dismiss(animated: Bool) {
        guard let panel else { return }
        self.panel = nil
        if panel.frame.contains(NSEvent.mouseLocation) { NSCursor.arrow.set() }
        guard animated, !reducesMotion else { return panel.orderOut(nil) }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = PinnedCardLayout.viewerFadeOut
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.orderOut(nil) })
    }
}

/// `ViewerBackdropView`: black α0.42; a click (on release) closes.
final class PinnedCardViewerBackdrop: NSView {
    var onClick: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0, alpha: PinnedCardLayout.viewerBackdropAlpha)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onClick?() }
}

/// `ViewerCardView`: the picture, shadow black α0.3 radius 24 offset (0, −12), glyphs on hover.
final class PinnedCardViewerCard: NSView {
    var onButton: ((WindowChromeLayout.Button) -> Void)?
    private let card: PinnedCard
    private let picture: NSImage
    private var trackingArea: NSTrackingArea?
    private var pressedButton: WindowChromeLayout.Button? { didSet { needsDisplay = true } }
    private var isHoveringButtons = false { didSet { if oldValue != isHoveringButtons { needsDisplay = true } } }

    init(card: PinnedCard, frame: CGRect) {
        self.card = card
        picture = NSImage(cgImage: card.picture, size: .zero)
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        if let layer {
            layer.masksToBounds = false
            layer.shadowColor = CGColor(gray: 0, alpha: 1)
            layer.shadowOpacity = Float(PinnedCardLayout.viewerShadow.opacity)
            layer.shadowRadius = PinnedCardLayout.viewerShadow.radius
            layer.shadowOffset = CGSize(width: 0, height: PinnedCardLayout.viewerShadow.offsetY)
            let r = PinnedCardLayout.cornerRadius * PinnedCardLayout.viewScale(bounds: bounds, cardWidth: card.size.width)
            layer.shadowPath = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var buttonRects: [(button: WindowChromeLayout.Button, rect: CGRect)] {
        PinnedCardLayout.buttonRects(bounds: bounds, cardWidth: card.size.width)
    }

    override func draw(_ dirtyRect: NSRect) {
        picture.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        guard isHoveringButtons || pressedButton != nil, let ctx = NSGraphicsContext.current?.cgContext else { return }
        for item in buttonRects {
            if item.button == pressedButton {
                ctx.setFillColor(CGColor(gray: 0, alpha: PinnedCardLayout.pressedAlpha))
                ctx.fillEllipse(in: item.rect)
            }
            CardButtonGlyph.draw(item.button, in: item.rect, context: ctx, isFullScreen: true, isPinned: true)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    /// Glyphs show on the group grown 6; a hand over a glyph, else the arrow.
    private func updateHover(_ event: NSEvent) {
        let p = point(event)
        isHoveringButtons = PinnedCardLayout.buttonGroupRect(buttonRects, growth: PinnedCardLayout.viewerButtonGroupGrowth).contains(p)
        (PinnedCardLayout.button(at: p, in: buttonRects) == nil ? NSCursor.arrow : NSCursor.pointingHand).set()
    }

    override func mouseEntered(with event: NSEvent) { updateHover(event) }
    override func mouseMoved(with event: NSEvent) { updateHover(event) }
    override func mouseExited(with event: NSEvent) {
        isHoveringButtons = false
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) { pressedButton = PinnedCardLayout.button(at: point(event), in: buttonRects) }

    override func mouseUp(with event: NSEvent) {
        guard let pressed = pressedButton else { return }
        pressedButton = nil
        if PinnedCardLayout.button(at: point(event), in: buttonRects) == pressed { onButton?(pressed) }
    }
}
