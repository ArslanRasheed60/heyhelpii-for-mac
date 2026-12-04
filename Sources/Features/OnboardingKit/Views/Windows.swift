import AppKit
import SwiftUI

/// Borderless but can become key and main.
public final class OnboardingTutorialPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }
}

public final class PreSignInIntroPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }
}

public final class IntroHatchFlightPanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

extension NSPanel {
    /// Applies a spec. Capture role goes through `HelpiiWindowCapturePolicy`, which the app owns.
    public func apply(_ spec: OnboardingPanelSpec) {
        isFloatingPanel = spec.isFloating
        level = NSWindow.Level(rawValue: spec.level)
        isOpaque = false
        backgroundColor = .clear
        // The onboarding screens are dark in Light mode too. Without this the system would draw its own parts for a
        // light window: dark spinners, a dark scroll bar and pale selected text on the dark panel.
        appearance = spec.isDark ? NSAppearance(named: .darkAqua) : nil
        hasShadow = spec.hasShadow
        hidesOnDeactivate = false
        ignoresMouseEvents = spec.ignoresMouse
        isMovableByWindowBackground = spec.movableByBackground
        isExcludedFromWindowsMenu = true
        collectionBehavior = NSWindow.CollectionBehavior(rawValue: spec.collectionBehaviorRaw)
    }
}

/// Tour window manager. Only the app calls `show`; tests never open it.
@MainActor public final class OnboardingTutorialWindowController {
    public private(set) var panel: OnboardingTutorialPanel?
    private var observers: [NSObjectProtocol] = []
    /// `capturePolicy(panel, role)` maps to `HelpiiWindowCapturePolicy`; nil role clears it.
    public var capturePolicy: ((NSWindow, Int?) -> Void)?

    public init() {}

    /// False when `compatibilityBlocked`, so the caller ends with `popup_suppressed`.
    @discardableResult
    public func show<Content: View>(content: Content, compatibilityBlocked: Bool) -> Bool {
        guard !compatibilityBlocked else { return false }
        close()
        let spec = OnboardingPanelSpec.tutorial
        let hosting = NSHostingView(rootView: content)
        hosting.frame = CGRect(origin: .zero, size: spec.contentSize)
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        hosting.layer?.isOpaque = false
        let panel = OnboardingTutorialPanel(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.apply(spec)
        panel.contentView = hosting
        capturePolicy?(panel, spec.captureRole)
        hosting.layoutSubtreeIfNeeded()
        if hosting.fittingSize.height > 0 {
            panel.setContentSize(CGSize(width: spec.contentSize.width, height: hosting.fittingSize.height))
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak panel] _ in
            MainActor.assumeIsolated {
                guard let panel else { return }
                panel.invalidateShadow()
                Self.recenter(panel, on: panel.screen ?? NSScreen.main ?? NSScreen.screens.first)
            }
        })
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        Self.recenter(panel, on: screen)
        NSApp.activate(ignoringOtherApps: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        self.panel = panel
        DispatchQueue.main.async { [weak panel] in
            MainActor.assumeIsolated {
                guard let panel else { return }
                Self.recenter(panel, on: screen)
                panel.alphaValue = 1
            }
        }
        return true
    }

    private static func recenter(_ panel: NSWindow, on screen: NSScreen?) {
        guard let visible = screen?.visibleFrame,
              TourWindowMetrics.needsRecenter(frame: panel.frame, visibleFrame: visible) else { return }
        panel.setFrameOrigin(CGPoint(x: visible.midX - panel.frame.width / 2, y: visible.midY - panel.frame.height / 2))
    }

    public func close() {
        guard let panel else { return }
        capturePolicy?(panel, nil)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        panel.orderOut(nil)
        panel.contentView = nil
        self.panel = nil
    }

    public func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    public func setHidden(_ hidden: Bool, fade duration: Double) {
        guard let panel else { return }
        guard hidden else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            return
        }
        guard duration > 0, panel.isVisible, panel.alphaValue > 0 else {
            panel.orderOut(nil)
            panel.alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak panel] in
            MainActor.assumeIsolated {
                panel?.orderOut(nil)
                panel?.alphaValue = 1
            }
        })
    }
}

/// Intro panel manager. Only the app calls `show`; tests never open it.
@MainActor public final class PreSignInIntroWindowController: NSObject, NSWindowDelegate {
    public private(set) var panel: PreSignInIntroPanel?
    /// Called when the panel closes, which only happens as the app quits.
    public var onClose: () -> Void = {}
    public var capturePolicy: ((NSWindow, Int?) -> Void)?
    private var observer: NSObjectProtocol?

    public override init() {}

    public func show<Content: View>(content: Content) {
        let panel = install(content: content)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        Self.center(panel)
    }

    /// Puts `content` in the panel, making the panel the first time, and leaves it off screen. `show` fronts it.
    @discardableResult
    func install<Content: View>(content: Content) -> PreSignInIntroPanel {
        let spec = OnboardingPanelSpec.intro
        let panel = self.panel ?? PreSignInIntroPanel(contentRect: CGRect(origin: .zero, size: spec.contentSize), styleMask: [.borderless], backing: .buffered, defer: false)
        panel.apply(spec)
        panel.delegate = self
        let hosting = NSHostingView(rootView: content.frame(width: spec.contentSize.width))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        hosting.layer?.isOpaque = false
        panel.contentView = hosting
        capturePolicy?(panel, spec.captureRole)
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak panel] _ in
                MainActor.assumeIsolated {
                    guard let panel else { return }
                    Self.center(panel)
                }
            }
        }
        self.panel = panel
        return panel
    }

    /// Centred in the visible frame of the panel's screen, the main screen or the first screen.
    private static func center(_ panel: NSWindow) {
        guard let visible = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrameOrigin(CGPoint(x: visible.midX - panel.frame.width / 2, y: visible.midY - panel.frame.height / 2))
    }

    public func contentHeightChanged(_ height: CGFloat) {
        guard let panel, height > 0, abs(panel.frame.height - height) > 0.5 else { return }
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true, animate: false)
    }

    /// `helpiiRequestPreSignInIntroAttention`: the window manager re-fronts the panel. A panel that gave up its
    /// content at the hand-off has nothing to show, so it stays where it is.
    public func bringForward() {
        guard let panel, panel.contentView != nil else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    /// `onHandoffToNotch`: order out, alpha back to 1. The intro is over for this run, so the panel also gives up its
    /// content: the pages, the animated logos on them and the view model behind them are released instead of being
    /// kept, hidden, until the app quits. After a reset, `show` puts fresh content in the same panel.
    public func orderOutForHandoff() {
        guard let panel else { return }
        panel.orderOut(nil)
        panel.alphaValue = 1
        panel.contentView = nil
    }

    public func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

/// Hatch overlay manager. Only the app calls `fly`; tests cover the timeline and view model.
@MainActor public final class IntroHatchFlightOverlay {
    private var panel: IntroHatchFlightPanel?
    public init() {}

    /// `start` and `landing` are screen points on `screen`. Events arrive in timeline order; the panel tears down at `completed`.
    public func fly(
        color: Color, start: CGPoint, landing: CGPoint, screen: NSScreen,
        clock: OnboardingClock = SystemOnboardingClock(), onEvent: @escaping @MainActor (HatchFlight.Event) -> Void
    ) {
        let spec = OnboardingPanelSpec.hatchFlight(screenSize: screen.frame.size)
        let panel = IntroHatchFlightPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.apply(spec)
        let toView = { (p: CGPoint) in CGPoint(x: p.x - screen.frame.minX, y: screen.frame.maxY - p.y) }
        let model = IntroHatchFlightViewModel(start: toView(start), landing: toView(landing), clock: clock)
        panel.contentView = NSHostingView(rootView: IntroHatchFlightView(model: model, color: color))
        panel.orderFrontRegardless()
        self.panel = panel
        Task { @MainActor [weak self] in
            await model.run { event in
                onEvent(event)
                if event == .completed {
                    self?.panel?.orderOut(nil)
                    self?.panel?.contentView = nil
                    self?.panel = nil
                }
            }
        }
    }
}
