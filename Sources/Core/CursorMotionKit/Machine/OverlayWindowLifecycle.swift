import CoreGraphics
import Foundation

/// `OverlayWindow` properties for the host's `NSPanel`, as raw values. One per display, full-screen, click-through.
public enum OverlayWindowConfiguration {
    public static let styleMaskRawValue: UInt = 0x80
    public static let backingStoreRawValue: UInt = 2
    public static let defersWindowCreation = false
    public static let isOpaque = false
    public static let isFloatingPanel = true
    public static let level = CursorConstants.overlayWindowLevel
    public static let ignoresMouseEvents = true
    public static let collectionBehaviorRawValue: UInt = 0x1 | 0x8 | 0x100
    public static let isReleasedWhenClosed = false
    public static let hasShadow = false
    public static let hidesOnDeactivate = false
    public static let canBecomeKey = false
    public static let canBecomeMain = false
}

/// `DetachedCursorClickPanel`: the same panel but catching the mouse, 60 × 60.
public enum DetachedCursorClickPanelConfiguration {
    public static let side = CursorConstants.detachedClickPanelSide
    public static let level = CursorConstants.overlayWindowLevel
    public static let ignoresMouseEvents = false
    public static let collectionBehaviorRawValue = OverlayWindowConfiguration.collectionBehaviorRawValue
    public static let styleMaskRawValue = OverlayWindowConfiguration.styleMaskRawValue
    public static let trackingAreaOptionsRawValue: UInt = 0x1 | 0x80 | 0x200

    /// A 60 × 60 square centred on the rect's centre.
    public static func frame(around rect: CGRect) -> CGRect {
        CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
    }
}

/// When overlay windows exist and whether they are ordered front.
public final class OverlayWindowLifecycle {
    public enum Command: Sendable, Equatable {
        /// Tear down, then for each screen make a window and a view with this flag, ordering it front unless yielding.
        case createWindows(isFirstAppearance: Bool, orderFront: Bool)
        /// Hide the click panel, clear rendered positions, `orderOut` and nil content for every window, remove entries.
        case hideWindows
        /// Clear positions and entries, fade each window's alpha to 0 with `easeIn`, then `orderOut` and nil content.
        case fadeOutWindows(duration: TimeInterval)
        case orderOutWindows
        case orderFrontWindows
        case log(String)
    }

    public private(set) var hasShownOverlayBefore = false
    public private(set) var isRebuildingOverlayForDisplayChange = false
    /// Secure commerce or system capture compatibility mode.
    public var isCompatibilityModeActive = false
    /// The system window picker yield set is non-empty.
    public private(set) var isYieldingToWindowPicker = false
    public var output: ((Command) -> Void)?

    private let scheduler: any CursorScheduling
    private var rebuildReset: (any CursorScheduledTask)?
    private var renderedPositionsByScreen: [ScreenFrameKey: (frame: CGRect, position: CGPoint)] = [:]

    public init(scheduler: any CursorScheduling) {
        self.scheduler = scheduler
    }

    private func send(_ command: Command) { output?(command) }

    public func show() {
        guard !isCompatibilityModeActive else {
            hide()
            return
        }
        let isFirst = !hasShownOverlayBefore
        hasShownOverlayBefore = true
        send(.createWindows(isFirstAppearance: isFirst, orderFront: !isYieldingToWindowPicker))
    }

    /// Shown because of a detach.
    public func showForDetach() {
        hasShownOverlayBefore = true
        show()
    }

    public func hide() {
        renderedPositionsByScreen = [:]
        send(.hideWindows)
    }

    public func refresh() {
        guard !isCompatibilityModeActive else {
            hide()
            return
        }
        send(.createWindows(isFirstAppearance: false, orderFront: !isYieldingToWindowPicker))
    }

    public func displayParametersChanged() {
        guard !isCompatibilityModeActive else {
            send(.log("overlay_hide:display_rebuild_suppressed"))
            hide()
            return
        }
        send(.log("display_rebuild"))
        rebuildReset?.cancel()
        isRebuildingOverlayForDisplayChange = true
        send(.createWindows(isFirstAppearance: false, orderFront: !isYieldingToWindowPicker))
        rebuildReset = scheduler.after(CursorConstants.displayRebuildReset) { [weak self] in
            self?.isRebuildingOverlayForDisplayChange = false
        }
    }

    public func fadeOut(duration: TimeInterval) {
        renderedPositionsByScreen = [:]
        send(.fadeOutWindows(duration: duration))
    }

    public func setYieldingToWindowPicker(_ yielding: Bool) {
        isYieldingToWindowPicker = yielding
        send(yielding ? .orderOutWindows : .orderFrontWindows)
    }

    public func setRenderedPosition(_ position: CGPoint?, forScreen frame: CGRect) {
        renderedPositionsByScreen[ScreenFrameKey(frame)] = position.map { (frame, $0) }
    }

    /// The entry for the screen holding the mouse, otherwise any first value.
    public func renderedPosition(mouse: CGPoint) -> CGPoint? {
        if let match = renderedPositionsByScreen.values.first(where: { $0.frame.contains(mouse) }) {
            return match.position
        }
        return renderedPositionsByScreen.values.first?.position
    }
}
