import AppKit
import SwiftUI

/// `NotchTextInputFocusBridge` and `NotchTextInputFocusProbeView`, also used for the chat composer's staged attempts.
/// Makes the window key and activates the app only while `NotchFocusRetryState` allows forcing.
struct NotchFocusProbe: NSViewRepresentable {
    var retries: [TimeInterval]
    var usesGentleTimer = false
    var clearsDragTypes = false
    var isFocused: () -> Bool
    var focus: (NSWindow) -> Void

    func makeNSView(context: Context) -> NotchFocusProbeView {
        NotchFocusProbeView(retries: retries, usesGentleTimer: usesGentleTimer, clearsDragTypes: clearsDragTypes, forcesActivation: true, isFocused: isFocused) { [focus] window in
            focus(window)
        }
    }

    func updateNSView(_ view: NotchFocusProbeView, context: Context) {
        view.isFocused = isFocused
    }

    static func dismantleNSView(_ view: NotchFocusProbeView, coordinator: ()) { view.stop() }
}

final class NotchFocusProbeView: NSView {
    private let retries: [TimeInterval]
    private let usesGentleTimer: Bool
    private let clearsDragTypes: Bool
    private let forcesActivation: Bool
    var isFocused: () -> Bool
    private let focusAction: (NSWindow) -> Void
    private var state = NotchFocusRetryState()
    private var generation = 0
    private var gentleTimer: Timer?
    private var dragTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(retries: [TimeInterval], usesGentleTimer: Bool = false, clearsDragTypes: Bool = false, forcesActivation: Bool, isFocused: @escaping () -> Bool, focus: @escaping (NSWindow) -> Void) {
        self.retries = retries
        self.usesGentleTimer = usesGentleTimer
        self.clearsDragTypes = clearsDragTypes
        self.forcesActivation = forcesActivation
        self.isFocused = isFocused
        focusAction = focus
        super.init(frame: .zero)
    }

    convenience init(retries: [TimeInterval], forcesActivation: Bool, isFocused: @escaping () -> Bool, focus: @escaping () -> Void) {
        self.init(retries: retries, forcesActivation: forcesActivation, isFocused: isFocused, focus: { _ in focus() })
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        generation += 1
        let current = generation
        for delay in retries {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.generation == current else { return }
                self.attempt()
            }
        }
        if usesGentleTimer {
            gentleTimer = Timer.scheduledTimer(withTimeInterval: NotchFocusTiming.gentleInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.state.takeGentleAttempt() { self.attempt() } else { self.gentleTimer?.invalidate() }
                }
            }
            let center = NSWorkspace.shared.notificationCenter
            let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier { self?.state.noteOtherAppActivated() }
                }
            }
            observers.append(token)
        }
        if clearsDragTypes {
            dragTimer = Timer.scheduledTimer(withTimeInterval: NotchFocusTiming.dragTypeClearInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.clearDragTypes() }
            }
        }
    }

    private func attempt() {
        guard let window else { return }
        if isFocused() {
            state.noteFocused()
            return
        }
        guard state.mayForceFocus else { return }
        if forcesActivation {
            if !window.isKeyWindow { window.makeKey() }
            if !NSApp.isActive { NSApp.activate() }
        }
        focusAction(window)
    }

    /// The field must never eat a file drop.
    private func clearDragTypes() {
        (window?.firstResponder as? NSView)?.unregisterDraggedTypes()
    }

    func stop() {
        generation += 1
        gentleTimer?.invalidate()
        dragTimer?.invalidate()
        gentleTimer = nil
        dragTimer = nil
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
    }

    static func firstTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let text = view as? HelpiiGrowingTextView.ComposerTextView { return text }
        for child in view.subviews {
            if let found = firstTextView(in: child) { return found }
        }
        return nil
    }
}
