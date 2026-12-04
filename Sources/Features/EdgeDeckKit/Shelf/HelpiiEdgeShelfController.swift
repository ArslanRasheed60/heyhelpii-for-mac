import AppKit
import Combine
import SwiftUI
import HelpiiDesign

/// `HelpiiEdgeShelfPanel`: takes key focus only for text entry.
public final class HelpiiEdgeShelfPanel: NSPanel {
    public static let level = 27
    public var allowsKeyFocusForTextEntry = false
    public override var canBecomeKey: Bool { allowsKeyFocusForTextEntry }
    public override var canBecomeMain: Bool { false }

    public static func make(frame: CGRect) -> HelpiiEdgeShelfPanel {
        let panel = HelpiiEdgeShelfPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: level)
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        return panel
    }
}

/// `HelpiiEdgeShelfHostingView`: hit testing follows the engine, not SwiftUI's bounds.
public final class HelpiiEdgeShelfHostingView<Content: View>: NSHostingView<Content> {
    public var allowsHit: (CGPoint) -> Bool = { _ in true }

    /// See `NotchHostingView`.
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let topLeft = CGPoint(x: local.x, y: isFlipped ? local.y : bounds.height - local.y)
        return allowsHit(topLeft) ? super.hitTest(point) : nil
    }
}

/// `NotchKeyboardFocusReleasePanel`: 1 x 1 clear click-through panel at level 3 that takes key focus away.
final class KeyboardFocusReleasePanel: NSPanel {
    override var canBecomeKey: Bool { true }

    static func make() -> KeyboardFocusReleasePanel {
        let panel = KeyboardFocusReleasePanel(contentRect: CGRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless], backing: .buffered, defer: true)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: 3)
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        return panel
    }
}

/// `ShelfAnimating` over SwiftUI transactions.
@MainActor
public final class SwiftUIShelfAnimator: ShelfAnimating {
    public init() {}

    public func perform(_ motion: ShelfMotion, _ body: () -> Void) {
        switch motion {
        case .spring(let response, let damping):
            withAnimation(.spring(response: response, dampingFraction: damping, blendDuration: 0), body)
        case .disabled:
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, body)
        }
    }
}

/// What the controller asks of the host app besides the engine's services.
@MainActor
public protocol EdgeShelfControllerHost: AnyObject {
    var isSetupDone: Bool { get }
    var areVisualsSuppressed: Bool { get }
    var isYieldingToSystemPicker: Bool { get }
    /// Notch's chosen screen, used when `arcDisplayIdentifier` does not match.
    var notchScreen: NSScreen? { get }
    func applyCapturePolicy(_ window: NSWindow)
    func releaseNotchOccupancy()
    func frontCardSizeDidChange(_ size: CGSize)
    /// Build a card for an item. The app builds `HelpiiArcCardContent` from its stores.
    func cardContent(for item: DeckItem) -> HelpiiArcCardContent
    func cardActions(for item: DeckItem) -> ArcCardActions
    /// The note on a card, when it has one.
    func noteFace(for content: HelpiiArcCardContent) -> AnyView?
    func prewarm(item: DeckItem) async
    func renderNoteImages(scale: CGFloat) async
    /// The voice pill's arc copy, drawn over the deck at the top of the panel. Nil draws none.
    func voicePill() -> AnyView?
}

public extension EdgeShelfControllerHost {
    func noteFace(for content: HelpiiArcCardContent) -> AnyView? { nil }
    func voicePill() -> AnyView? { nil }
}

/// `HelpiiEdgeShelfController`: the one full-screen panel.
@MainActor
public final class HelpiiEdgeShelfController {
    public static let debounce: TimeInterval = 0.25
    /// QuickLook and file icons for cards. Host supplied, read when the panel is built.
    public var fileThumbnails: (any ArcFileThumbnailLoading)?

    public static let driverRateHz = 60.0
    public static let driverSlowInterval = 1.0

    public let engine: EdgeShelfEngine
    public var arcDisplayIdentifier: UInt32?
    public private(set) var isRunning = false
    public private(set) var panel: HelpiiEdgeShelfPanel?

    private weak var host: (any EdgeShelfControllerHost)?
    private let driver: any EdgeShelfPointerDriving
    private let screenObserver = NotificationCenter.default
    private var observers: [NSObjectProtocol] = []
    private var scrollMonitor: Any?
    private var pendingRefresh: DispatchWorkItem?
    private var prewarmTask: Task<Void, Never>?
    private var hasWarmedCards = false
    private var announcedFrontSize: CGSize?
    private lazy var keyboardReleasePanel = KeyboardFocusReleasePanel.make()

    public init(engine: EdgeShelfEngine, driver: any EdgeShelfPointerDriving, host: any EdgeShelfControllerHost) {
        self.engine = engine
        self.driver = driver
        self.host = host
        engine.onIgnoresMouseChanged = { [weak self] in self?.panel?.ignoresMouseEvents = $0 }
        engine.pointer = { [weak self] in self?.pointerInPanel() ?? .zero }
        engine.onWake = { [weak driver] in driver?.requestEvaluation(atTime: $0) }
        engine.onReevaluate = { [weak driver] in driver?.requestEvaluation() }
    }

    /// Merge the app's pins, roster, notch and job publishers into `membershipDidChange()`.
    public func start() {
        isRunning = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        refresh()
    }

    public func stop() {
        isRunning = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        prewarmTask?.cancel()
        prewarmTask = nil
        pendingRefresh?.cancel()
        hide(reason: ShelfReason.Hide.stopped)
    }

    /// 250 ms debounce on the main run loop.
    public func membershipDidChange() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounce, execute: work)
    }

    public func refresh() {
        guard let host else { return }
        if let reason = EdgeShelfGate.hideReason(isRunning: isRunning, isSetupDone: host.isSetupDone, areVisualsSuppressed: host.areVisualsSuppressed) {
            hide(reason: reason)
            return
        }
        show()
    }

    private func chosenScreen() -> NSScreen? {
        if let id = arcDisplayIdentifier,
           let match = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }) {
            return match
        }
        return host?.notchScreen ?? NSScreen.main
    }

    private func show() {
        guard let screen = chosenScreen(), let host else { return }
        let metrics = TopArcScreenMetrics(screen: Self.inputs(screen), notchSurface: engine.model.topArcMetrics?.notchSurface)
        if panel == nil { createPanel(frame: screen.frame) }
        guard let panel else { return }
        if panel.frame != screen.frame || panel.level.rawValue != HelpiiEdgeShelfPanel.level || engine.model.topArcMetrics != metrics {
            panel.setFrame(screen.frame, display: false)
            panel.level = NSWindow.Level(rawValue: HelpiiEdgeShelfPanel.level)
            engine.model.topArcMetrics = metrics
        }
        if !panel.isVisible, !host.isYieldingToSystemPicker { panel.orderFrontRegardless() }
        driver.start()
        installScrollMonitor()
        announceFrontSize(metrics)
        prewarmIfNeeded()
    }

    private func announceFrontSize(_ metrics: TopArcScreenMetrics) {
        let scale = TopArcLayout.widths[0] * TopArcLayout.fit(metrics)
        let size = CGSize(width: TopArcLayout.cardSize.width * scale, height: TopArcLayout.cardSize.height * scale)
        if size != announcedFrontSize {
            announcedFrontSize = size
            host?.frontCardSizeDidChange(size)
        }
    }

    private func hide(reason: String) {
        engine.panelHidden(reason: reason)
        host?.releaseNotchOccupancy()
        driver.stop()
        removeScrollMonitor()
        panel?.orderOut(nil)
        pendingRefresh?.cancel()
    }

    public func systemPickerYieldChanged() {
        guard let host, let panel else { return }
        if host.isYieldingToSystemPicker { panel.orderOut(nil) } else if isRunning { panel.orderFrontRegardless() }
    }

    public func notchOpened(onDisplay id: UInt32) {
        guard id != arcDisplayIdentifier else { return }
        engine.close(keepArcOpen: false, animated: false, reason: ShelfReason.otherDisplay)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.arcDisplayIdentifier = id
                self?.refresh()
            }
        }
    }

    public func fullscreenDisplayChanged(_ id: UInt32?) {
        engine.setTucked(id != nil && id == arcDisplayIdentifier)
    }

    /// Live notch window frame, screen coordinates.
    public func notchSurfaceChanged(_ frame: CGRect?, compactSize: CGSize) {
        guard let panel else { return }
        var metrics = engine.model.topArcMetrics ?? .fallback
        metrics.notchSurface = frame.map { CGRect(x: $0.minX - panel.frame.minX, y: panel.frame.maxY - $0.maxY, width: $0.width, height: $0.height) }
        engine.model.topArcMetrics = metrics
        engine.model.isNotchExpanded = frame.map { TopArcScreenMetrics.isNotchExpanded(notchSize: $0.size, compactSize: compactSize) } ?? false
    }

    /// One driver tick.
    public func evaluate() {
        engine.evaluate(pointer: pointerInPanel(), isPanelVisible: panel?.isVisible == true)
    }

    private func pointerInPanel() -> CGPoint {
        guard let panel else { return .zero }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
    }

    private func createPanel(frame: CGRect) {
        let panel = HelpiiEdgeShelfPanel.make(frame: frame)
        host?.applyCapturePolicy(panel)
        let root = EdgeShelfRootView(
            model: engine.model,
            actions: engine.actions,
            content: { [weak self] in self?.host?.cardContent(for: $0) ?? HelpiiArcCardContent(railKey: $0.key, title: $0.title, state: .idle) },
            cardActions: { [weak self] in self?.host?.cardActions(for: $0) ?? ArcCardActions() },
            voicePill: { [weak self] in self?.host?.voicePill() }
        )
        let hosting = HelpiiEdgeShelfHostingView(rootView: AnyView(root.environment(\.arcFileThumbnails, fileThumbnails).environment(\.arcCardNoteFace, ArcCardNoteFace { [weak self] in self?.host?.noteFace(for: $0) })))
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.allowsHit = { [weak engine] point in engine?.hitTest(point) ?? false }
        panel.contentView = hosting
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endTextEntry() }
        })
        self.panel = panel
    }

    /// Local monitor on scrollWheel (mask 0x400000).
    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            let input = EdgeShelfEngine.ScrollInput(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                hasBegan: event.phase.contains(.began),
                hasPhase: !event.phase.isEmpty,
                isMomentum: !event.momentumPhase.isEmpty
            )
            return engine.handleScroll(input, pointer: pointerInPanel()) ? nil : event
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    public func beginTextEntry(key: String) {
        guard let panel else { return }
        panel.allowsKeyFocusForTextEntry = true
        panel.ignoresMouseEvents = false
        panel.makeKey()
        engine.model.composingSlug = key
    }

    public func endTextEntry() {
        guard let panel, panel.allowsKeyFocusForTextEntry else { return }
        panel.allowsKeyFocusForTextEntry = false
        engine.model.composingSlug = nil
        if panel.isKeyWindow {
            keyboardReleasePanel.makeKey()
            keyboardReleasePanel.orderOut(nil)
        }
    }

    /// Wait 0.3 s, warm each Helpii, pause 1.5 s, render note images.
    private func prewarmIfNeeded() {
        guard !hasWarmedCards, !engine.model.items.isEmpty else { return }
        hasWarmedCards = true
        let items = engine.model.items
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        prewarmTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            for item in items {
                guard !Task.isCancelled else { return }
                await self?.host?.prewarm(item: item)
                await Task.yield()
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.host?.renderNoteImages(scale: scale)
        }
    }

    public static func inputs(_ screen: NSScreen) -> TopArcScreenMetrics.ScreenInputs {
        TopArcScreenMetrics.ScreenInputs(
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea,
            statusBarThickness: NSStatusBar.system.thickness
        )
    }
}
