import AppKit
import CursorMotionKit

/// The notch size: `safeAreaInsets` and the auxiliary top areas.
extension CursorDisplay {
    @MainActor
    public init(screen: NSScreen) {
        var notch = CGSize.zero
        if screen.safeAreaInsets.top > 0 {
            let left = screen.auxiliaryTopLeftArea?.width ?? 0
            let right = screen.auxiliaryTopRightArea?.width ?? 0
            notch = CGSize(width: max(0, screen.frame.width - left - right), height: screen.safeAreaInsets.top)
        }
        self.init(
            frame: screen.frame, visibleFrame: screen.visibleFrame,
            maximumFramesPerSecond: screen.maximumFramesPerSecond, notchSize: notch)
    }
}

/// `OverlayWindow`: full-screen, click-through, nonactivating, level 1000.
public final class OverlayWindow: NSPanel {
    public init(screenFrame: CGRect) {
        super.init(
            contentRect: screenFrame, styleMask: NSWindow.StyleMask(rawValue: OverlayWindowConfiguration.styleMaskRawValue),
            backing: NSWindow.BackingStoreType(rawValue: OverlayWindowConfiguration.backingStoreRawValue) ?? .buffered,
            defer: OverlayWindowConfiguration.defersWindowCreation)
        isOpaque = OverlayWindowConfiguration.isOpaque
        backgroundColor = .clear
        isFloatingPanel = OverlayWindowConfiguration.isFloatingPanel
        level = NSWindow.Level(rawValue: OverlayWindowConfiguration.level)
        ignoresMouseEvents = OverlayWindowConfiguration.ignoresMouseEvents
        collectionBehavior = NSWindow.CollectionBehavior(rawValue: OverlayWindowConfiguration.collectionBehaviorRawValue)
        isReleasedWhenClosed = OverlayWindowConfiguration.isReleasedWhenClosed
        hasShadow = OverlayWindowConfiguration.hasShadow
        hidesOnDeactivate = OverlayWindowConfiguration.hidesOnDeactivate
        setFrame(screenFrame, display: true)
        setFrameOrigin(screenFrame.origin)
    }

    public override var canBecomeKey: Bool { OverlayWindowConfiguration.canBecomeKey }
    public override var canBecomeMain: Bool { OverlayWindowConfiguration.canBecomeMain }
}

/// The 60 × 60 panel that catches clicks on the detached cursor.
public final class DetachedCursorClickPanel: NSPanel {
    public init() {
        let side = DetachedCursorClickPanelConfiguration.side
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: side, height: side),
            styleMask: NSWindow.StyleMask(rawValue: DetachedCursorClickPanelConfiguration.styleMaskRawValue),
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = NSWindow.Level(rawValue: DetachedCursorClickPanelConfiguration.level)
        ignoresMouseEvents = DetachedCursorClickPanelConfiguration.ignoresMouseEvents
        collectionBehavior = NSWindow.CollectionBehavior(
            rawValue: DetachedCursorClickPanelConfiguration.collectionBehaviorRawValue)
        isReleasedWhenClosed = false
        hasShadow = false
        hidesOnDeactivate = false
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

public final class DetachedCursorClickCatcherView: NSView {
    public var onHoverChanged: ((Bool) -> Void)?
    public var onClicked: (() -> Void)?

    private var trackingArea: NSTrackingArea?

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: NSTrackingArea.Options(rawValue: DetachedCursorClickPanelConfiguration.trackingAreaOptionsRawValue),
            owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) { onHoverChanged?(true) }
    public override func mouseExited(with event: NSEvent) { onHoverChanged?(false) }
    public override func mouseDown(with event: NSEvent) { onClicked?() }
}

// MARK: Manager

/// One display's window, as the manager sees it. The real one is `AppKitOverlayWindowEntry`.
@MainActor
public protocol OverlayWindowEntry: AnyObject {
    func orderFrontRegardless()
    func orderOut()
    /// Animates alpha to 0 with `easeIn`, then `completion`.
    func fadeOut(duration: TimeInterval, completion: @escaping () -> Void)
    /// `disappear`, then `contentView = nil`.
    func tearDown(isRebuildingForDisplayChange: Bool)
}

/// The detached click panel, as the manager sees it.
@MainActor
public protocol DetachedClickPanelHosting: AnyObject {
    func install(onHoverChanged: ((Bool) -> Void)?, onClicked: (() -> Void)?)
    func show(frame: CGRect)
    func hide()
}

/// Applies `OverlayWindowLifecycle` commands to real windows and rebuilds them on a display change.
@MainActor
public final class OverlayWindowManager {
    public let lifecycle: OverlayWindowLifecycle
    public private(set) var entries: [any OverlayWindowEntry] = []
    public var onLog: ((String) -> Void)?

    private let displays: () -> [CursorDisplay]
    private let makeEntry: (CursorDisplay, _ isFirstAppearance: Bool) -> any OverlayWindowEntry
    private let makeDetachedPanel: () -> any DetachedClickPanelHosting
    private var detachedPanel: (any DetachedClickPanelHosting)?
    private var screenObserver: NSObjectProtocol?
    private let notificationCenter: NotificationCenter

    public init(
        lifecycle: OverlayWindowLifecycle, displays: @escaping () -> [CursorDisplay],
        makeEntry: @escaping (CursorDisplay, Bool) -> any OverlayWindowEntry,
        makeDetachedPanel: @escaping () -> any DetachedClickPanelHosting,
        notificationCenter: NotificationCenter = .default
    ) {
        self.lifecycle = lifecycle
        self.displays = displays
        self.makeEntry = makeEntry
        self.makeDetachedPanel = makeDetachedPanel
        self.notificationCenter = notificationCenter
        lifecycle.output = { [weak self] command in
            MainActor.assumeIsolated { self?.apply(command) }
        }
    }

    public func startObservingScreenChanges() {
        guard screenObserver == nil else { return }
        screenObserver = notificationCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.lifecycle.displayParametersChanged() }
        }
    }

    public func stopObservingScreenChanges() {
        if let screenObserver { notificationCenter.removeObserver(screenObserver) }
        screenObserver = nil
    }

    public func apply(_ command: OverlayWindowLifecycle.Command) {
        switch command {
        case .createWindows(let isFirstAppearance, let orderFront):
            createWindows(isFirstAppearance: isFirstAppearance, orderFront: orderFront)
        case .hideWindows:
            hideDetachedPanel()
            tearDownEntries()
        case .fadeOutWindows(let duration):
            let fading = entries
            entries = []
            for entry in fading {
                entry.fadeOut(duration: duration) { [weak entry] in
                    entry?.orderOut()
                    entry?.tearDown(isRebuildingForDisplayChange: false)
                }
            }
        case .orderOutWindows:
            entries.forEach { $0.orderOut() }
        case .orderFrontWindows:
            entries.forEach { $0.orderFrontRegardless() }
        case .log(let line):
            onLog?(line)
        }
    }

    /// Tear down first, then one window per screen.
    private func createWindows(isFirstAppearance: Bool, orderFront: Bool) {
        tearDownEntries()
        for display in displays() {
            let entry = makeEntry(display, isFirstAppearance)
            entries.append(entry)
            if orderFront { entry.orderFrontRegardless() }
        }
    }

    private func tearDownEntries() {
        let rebuilding = lifecycle.isRebuildingOverlayForDisplayChange
        for entry in entries {
            entry.orderOut()
            entry.tearDown(isRebuildingForDisplayChange: rebuilding)
        }
        entries = []
    }

    // MARK: Detached click panel

    /// Lazily creates the panel. A 60 × 60 square centred on the rect's centre.
    public func showDetachedPanel(
        around rect: CGRect, onHoverChanged: @escaping (Bool) -> Void, onClicked: @escaping () -> Void
    ) {
        let panel = detachedPanel ?? makeDetachedPanel()
        detachedPanel = panel
        panel.install(onHoverChanged: onHoverChanged, onClicked: onClicked)
        panel.show(frame: DetachedCursorClickPanelConfiguration.frame(around: rect))
    }

    /// Nils both closures and orders out. Slot 37.
    public func hideDetachedPanel() {
        detachedPanel?.install(onHoverChanged: nil, onClicked: nil)
        detachedPanel?.hide()
    }
}

/// The real window for one display: the panel hosting a controller's root view.
@MainActor
public final class AppKitOverlayWindowEntry: OverlayWindowEntry {
    public let window: OverlayWindow
    public let controller: CursorOverlayController

    /// Starts the overlay.
    public init(
        display: CursorDisplay, controller: CursorOverlayController, lifecycle: OverlayWindowLifecycle,
        onRegister: ((NSWindow) -> Void)? = nil
    ) {
        window = OverlayWindow(screenFrame: display.frame)
        self.controller = controller
        let root = controller.rootHostingView
        root.autoresizingMask = [.width, .height]
        window.contentView = root
        onRegister?(window)
        let frame = display.frame
        controller.onRenderedPosition = { [weak lifecycle] position in
            lifecycle?.setRenderedPosition(position, forScreen: frame)
        }
        controller.start()
    }

    public func orderFrontRegardless() { window.orderFrontRegardless() }
    public func orderOut() { window.orderOut(nil) }

    public func fadeOut(duration: TimeInterval, completion: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                window.animator().alphaValue = 0
            },
            completionHandler: { MainActor.assumeIsolated(completion) })
    }

    public func tearDown(isRebuildingForDisplayChange: Bool) {
        controller.stop(isRebuildingForDisplayChange: isRebuildingForDisplayChange)
        window.contentView = nil
    }
}

/// The real detached click panel.
@MainActor
public final class AppKitDetachedClickPanel: DetachedClickPanelHosting {
    public let panel = DetachedCursorClickPanel()
    public let catcher = DetachedCursorClickCatcherView()

    public init(onRegister: ((NSWindow) -> Void)? = nil) {
        catcher.frame = panel.contentLayoutRect
        catcher.autoresizingMask = [.width, .height]
        panel.contentView = catcher
        onRegister?(panel)
    }

    public func install(onHoverChanged: ((Bool) -> Void)?, onClicked: (() -> Void)?) {
        catcher.onHoverChanged = onHoverChanged
        catcher.onClicked = onClicked
    }

    public func show(frame: CGRect) {
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
    }

    public func hide() { panel.orderOut(nil) }
}
