import HelpiiDesign
import AppKit
import Combine
import SwiftUI

/// `HeyHelpiiWindow`: blocks programmatic focus on editable text without a user event.
public final class HeyHelpiiWindow: NSWindow {
    public override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if Self.isEditableText(responder) {
            let event = NSApp.currentEvent
            let allowed = HeyHelpiiWindowResponderGate.allowsEditableResponder(
                eventType: event?.type.rawValue,
                keyCode: event.flatMap { $0.type == .keyDown ? $0.keyCode : nil },
                eventBelongsToWindow: event?.window === self
            )
            if !allowed { return false }
        }
        return super.makeFirstResponder(responder)
    }

    static func isEditableText(_ responder: NSResponder?) -> Bool {
        (responder as? NSTextView)?.isEditable == true
    }

    /// Construction values of.
    public static func make(frame: CGRect) -> HeyHelpiiWindow {
        let window = HeyHelpiiWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.setFrame(frame, display: false)
        window.title = HeyHelpiiWindowCopy.windowTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        window.isOpaque = true
        window.backgroundColor = HomeSpaceWindowColors.background
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = HeyHelpiiWindowMetrics.windowMinimumSize
        return window
    }
}



/// The Home window as glass. The window turns see-through and a sheet of system glass sits behind the content;
/// switching it off restores the solid window exactly as `make` builds it.
enum HeyHelpiiWindowGlass {
    /// A veil over the glass so the window's own text colours stay readable on any desktop: dark in dark mode, light in light mode.
    static let tint = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.black.withAlphaComponent(0.38) : NSColor.white.withAlphaComponent(0.34)
    }

    @MainActor
    static func apply(_ on: Bool, to window: NSWindow) {
        window.isOpaque = !on
        window.backgroundColor = on ? .clear : HomeSpaceWindowColors.background
        (window.contentView as? HeyHelpiiWindowContentContainerView)?.setGlass(on)
        window.invalidateShadow()
    }
}

enum HomeSpaceWindowColors {
    static var background: NSColor { HomeSpaceWindowTheme.Token.windowBackground.nsColor }

    /// The flight's fill, resolved under the app's appearance, never the current drawing one.
    @MainActor
    static func flightBackground(appearance: NSAppearance? = nil) -> CGColor {
        HomeSpaceWindowTheme.Token.windowBackground.cgColor(in: appearance ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing())
    }
}

/// Local monitors run on the main thread; this carries the event across the `assumeIsolated` boundary.
private struct UnsafeEventBox: @unchecked Sendable {
    var event: NSEvent!
    var passthrough: NSEvent?
    var result: NSEvent? { event ?? passthrough }

    init(event: NSEvent?, passthrough: NSEvent? = nil) {
        self.event = event
        self.passthrough = passthrough
    }
}

/// `HeyHelpiiWindowController`. The app holds one and calls `show`. It owns the single reusable window.
@MainActor
public final class HeyHelpiiWindowController: NSObject, NSWindowDelegate {
    public let model: HeyHelpiiWindowModel
    public private(set) var window: HeyHelpiiWindow?

    private let defaults: HeyHelpiiWindowDefaultsStore
    private let analytics: HeyHelpiiWindowAnalytics
    private let makeRootView: (HeyHelpiiWindowController) -> AnyView
    private let keyExists: (String) -> Bool
    private var keyMonitor: Any?
    private var hostingView: NSView?
    private var activeFlight: HeyHelpiiOpeningFlight?
    private var glassWatch: AnyCancellable?
    /// `orderOut` posts no `willClose`, so a notification can't carry this.
    public var onClosed: (() -> Void)?

    /// `makeRootView` builds `HeyHelpiiWindowContent`, closing over the app's view model, actions and settings page.
    public init(
        model: HeyHelpiiWindowModel,
        defaults: HeyHelpiiWindowDefaultsStore,
        analytics: HeyHelpiiWindowAnalytics = HeyHelpiiWindowNoAnalytics(),
        keyExists: @escaping (String) -> Bool = { _ in true },
        makeRootView: @escaping (HeyHelpiiWindowController) -> AnyView
    ) {
        self.model = model
        self.defaults = defaults
        self.analytics = analytics
        self.keyExists = keyExists
        self.makeRootView = makeRootView
        super.init()
        model.documentOpener = { [weak self] path, threadID in
            self?.openDocument(path: path, threadID: threadID)
        }
    }

    /// `sourceRect` is the notch rect for the opening flight.
    public func show(key: String?, documentPath: String? = nil, documentThreadID: String? = nil, sourceRect: CGRect? = nil, screen: NSScreen? = nil) {
        if let key { select(key) }
        model.validateSelection(exists: keyExists)
        if window != nil {
            reshow(animated: true)
            if let documentPath { openDocument(path: documentPath, threadID: documentThreadID) }
            return
        }
        create(documentPath: documentPath, documentThreadID: documentThreadID, sourceRect: sourceRect, screen: screen)
    }

    private func select(_ key: String) {
        withAnimation(HeyHelpiiWindowAnimation.columns) { model.select(key) }
    }

    private func create(documentPath: String?, documentThreadID: String?, sourceRect: CGRect?, screen: NSScreen?) {
        guard let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let target = Self.info(targetScreen)
        var frame = HeyHelpiiWindowGeometry.parseSavedFrame(defaults.object(forKey: HeyHelpiiWindowDefaultsKey.frame) as? String)
            .map { HeyHelpiiWindowGeometry.restoredFrame(saved: $0, screens: NSScreen.screens.map(Self.info), target: target) }
            ?? HeyHelpiiWindowGeometry.defaultFrame(in: target.visibleFrame)
        if let documentPath {
            _ = model.setDocument(path: documentPath, threadID: documentThreadID)
            frame = HeyHelpiiWindowGeometry.widenedFrame(frame, documentWidth: model.documentWidth, sidebarShown: model.isSidebarShown, visible: target.visibleFrame)
        }

        let window = HeyHelpiiWindow.make(frame: frame)
        window.delegate = self
        self.window = window

        let hosting = NSHostingView(rootView: makeRootView(self))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.autoresizingMask = [.width, .height]
        hostingView = hosting

        ensureRegularActivation()
        installKeyMonitor()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let sourceRect, !reduceMotion {
            let contentRect = window.contentRect(forFrameRect: frame)
            let flight = HeyHelpiiOpeningFlight(source: sourceRect, target: contentRect, screen: targetScreen, hostingView: hosting)
            activeFlight = flight
            window.alphaValue = 0
            window.orderFront(nil)
            flight.run { [weak self, weak window] in
                guard let self, let window else { return }
                self.adoptHosting(hosting, in: window)
                window.alphaValue = 1
                self.activeFlight = nil
            }
        } else {
            adoptHosting(hosting, in: window)
        }
        analytics.record(action: HeyHelpiiWindowAnalyticsAction.opened, properties: [:])
    }

    private func adoptHosting(_ hosting: NSView, in window: NSWindow) {
        hosting.frame = window.contentView?.bounds ?? window.contentRect(forFrameRect: window.frame)
        window.contentView = HeyHelpiiWindowContentContainerView(
            content: hosting,
            canAcceptDrop: { [weak self] in self?.model.canAcceptFileDrop ?? false },
            onDragOverChanged: { [weak self] in self?.model.setFileDragOverWindow($0) },
            onFilesDropped: { [weak self] urls in self?.model.appendDroppedFiles(urls.map(\.path)) }
        )
        HeyHelpiiWindowGlass.apply(HelpiiGlass.shared.isActive, to: window)
        glassWatch = HelpiiGlass.shared.$isActive.dropFirst().sink { [weak window] on in
            guard let window else { return }
            HeyHelpiiWindowGlass.apply(on, to: window)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        window.orderFrontRegardless()
    }

    private func ensureRegularActivation() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    private func reshow(animated: Bool) {
        guard let window else { return }
        ensureRegularActivation()
        let isFullScreen = window.styleMask.contains(.fullScreen)
        let alreadyVisible = window.isVisible && !window.isMiniaturized && window.isOnActiveSpace && window.occlusionState.contains(.visible)
        if window.isMiniaturized { window.deminiaturize(nil) }
        let originalBehavior = window.collectionBehavior
        if !window.isOnActiveSpace, !isFullScreen {
            window.collectionBehavior.insert(.moveToActiveSpace)
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let origin = window.frame.origin
        guard animated, !alreadyVisible, !isFullScreen, !reduceMotion else {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            window.collectionBehavior = originalBehavior
            return
        }
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: origin.x, y: origin.y + HeyHelpiiWindowMetrics.reshowSlide))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = HeyHelpiiWindowMetrics.reshowDuration
            let curve = HeyHelpiiWindowMetrics.reshowCurve
            context.timingFunction = CAMediaTimingFunction(controlPoints: curve[0], curve[1], curve[2], curve[3])
            window.animator().alphaValue = 1
            window.animator().setFrameOrigin(origin)
        }, completionHandler: { [weak window] in
            MainActor.assumeIsolated {
                window?.alphaValue = 1
                window?.collectionBehavior = originalBehavior
            }
        })
    }

    public func openDocument(path: String, threadID: String?) {
        let wasOpen = withAnimation(HeyHelpiiWindowAnimation.columns) { model.setDocument(path: path, threadID: threadID) }
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        guard HeyHelpiiWindowGeometry.shouldWiden(
            documentWasOpen: wasOpen,
            isFullScreen: window.styleMask.contains(.fullScreen),
            flightInProgress: activeFlight != nil
        ) else { return }
        let widened = HeyHelpiiWindowGeometry.widenedFrame(window.frame, documentWidth: model.documentWidth, sidebarShown: model.isSidebarShown, visible: screen.visibleFrame)
        guard widened != window.frame else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.setFrame(widened, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HeyHelpiiWindowMetrics.widenDuration
            let curve = HeyHelpiiWindowMetrics.widenCurve
            context.timingFunction = CAMediaTimingFunction(controlPoints: curve[0], curve[1], curve[2], curve[3])
            context.allowsImplicitAnimation = true
            window.animator().setFrame(widened, display: true)
        }
    }

    public func close() {
        guard let window else { return }
        removeKeyMonitor()
        window.delegate = nil
        window.orderOut(nil)
        model.windowClosed()
        self.window = nil
        hostingView = nil
        analytics.record(action: HeyHelpiiWindowAnalyticsAction.closed, properties: [:])
        onClosed?()
    }

    /// The chat a voice press speaks to. The window must be shown and not minimised, the pointer inside its frame with
    /// no other window above it there, and the selected chat an agent's.
    public func directVoiceKey(pointer: CGPoint = NSEvent.mouseLocation) -> String? {
        guard let window, window.isVisible, !window.isMiniaturized, window.frame.contains(pointer),
              NSWindow.windowNumber(at: pointer, belowWindowWithWindowNumber: 0) == window.windowNumber else { return nil }
        return Self.isDirectVoiceKey(model.selectedKey) ? model.selectedKey : nil
    }

    public nonisolated static func isDirectVoiceKey(_ key: String?) -> Bool {
        guard let key else { return false }
        return key != HeyHelpiiWindowKey.mainRaw && key != HeyHelpiiWindowKey.settingsRaw
    }

    public func miniaturize() { window?.miniaturize(nil) }
    public func toggleFullScreen() { window?.toggleFullScreen(nil) }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let box = UnsafeEventBox(event: event)
            return MainActor.assumeIsolated { UnsafeEventBox(event: self?.handleKey(box.event) ?? nil, passthrough: self == nil ? box.event : nil) }.result
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        let responder = window.firstResponder
        let decision = HeyHelpiiWindowKeyDecision.decide(
            keyCode: event.keyCode,
            hasCommand: event.modifierFlags.contains(.command),
            isEditingText: HeyHelpiiWindow.isEditableText(responder),
            hasDocument: model.documentPath != nil
        )
        switch decision {
        case .closeWindow:
            close()
            return nil
        case .resignEditing:
            _ = window.makeFirstResponder(nil)
            return nil
        case .closeDocument:
            withAnimation(HeyHelpiiWindowAnimation.columns) { _ = model.setDocument(path: nil, threadID: nil) }
            return nil
        case .pass:
            return event
        }
    }

    private func saveFrame() {
        guard let window, HeyHelpiiWindowGeometry.shouldSaveFrame(
            alpha: window.alphaValue,
            isFullScreen: window.styleMask.contains(.fullScreen),
            isMiniaturized: window.isMiniaturized
        ) else { return }
        defaults.set(NSStringFromRect(window.frame), forKey: HeyHelpiiWindowDefaultsKey.frame)
    }

    private func reclampDocument() {
        guard let window else { return }
        model.setDocumentWidth(proposed: model.documentWidth, windowWidth: window.frame.width)
    }

    public func windowDidMove(_ notification: Notification) { saveFrame() }
    public func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }

    public func windowDidResize(_ notification: Notification) {
        reclampDocument()
        if window?.inLiveResize == false { saveFrame() }
    }

    public func windowDidEnterFullScreen(_ notification: Notification) { model.isFullScreen = true }
    public func windowDidExitFullScreen(_ notification: Notification) { model.isFullScreen = false }
    public func windowWillClose(_ notification: Notification) { close() }

    private static func info(_ screen: NSScreen) -> HeyHelpiiWindowScreenInfo {
        HeyHelpiiWindowScreenInfo(frame: screen.frame, visibleFrame: screen.visibleFrame)
    }
}
