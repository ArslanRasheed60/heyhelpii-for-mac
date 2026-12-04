import AppKit
import HelpiiDesign
import SwiftUI

/// What a press does. The host implements these; approvals and connected-app guards stay in the host.
@MainActor
public protocol ActionButtonServices: AnyObject {
    func perform(_ action: ActionButton.Action)
    /// `HelpiiChimeWarmer` at the given volume.
    func playAskChime(volume: Double)
    func askPressed()
    func log(_ message: String)
}

final class ButtonPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Tracks the pointer: pointing hand on move, restore on exit.
final class PointerContainerView: NSView {
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func mouseEntered(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }
}

/// State behind one button's view. Drives press effects with an injected scheduler.
@MainActor
public final class ActionButtonViewModel: ObservableObject {
    @Published public private(set) var state: ActionButtonState
    @Published public var isHovering = false
    public let latch: SingleUsePressLatch
    private weak var services: (any ActionButtonServices)?
    private let scheduler: any RenderScheduler
    /// Runs when an ask button should retire.
    public var retire: () -> Void = {}

    public init(button: ActionButton, services: (any ActionButtonServices)?, scheduler: any RenderScheduler) {
        state = ActionButtonState(button: button)
        self.services = services
        self.scheduler = scheduler
        latch = SingleUsePressLatch(onPressed: {})
    }

    /// Ask panels pass only the first press. Copy can repeat; run-once kinds are disabled once finished.
    public func press() {
        switch state.button.action {
        case .ask:
            guard latch.claim() else { return }
            state.isFinishedAsk = true
            services?.perform(state.button.action)
            services?.playAskChime(volume: ActionButtonLayout.askChimeVolume)
            services?.askPressed()
            scheduler.schedule(after: ActionButtonLayout.askRetireDelay) { [weak self] in self?.retire() }
        case .copy:
            services?.perform(state.button.action)
            state.didCopy = true
            scheduler.schedule(after: ActionButtonLayout.copiedDuration) { [weak self] in self?.state.didCopy = false }
        case .handOff, .startSuggestion:
            guard latch.claim() else { return }
            state.didRunOnce = true
            services?.perform(state.button.action)
        case .open, .link, .dismiss:
            services?.perform(state.button.action)
        }
    }
}

public struct ActionButtonView: View {
    @ObservedObject var model: ActionButtonViewModel

    public init(model: ActionButtonViewModel) { self.model = model }

    public var body: some View {
        let state = model.state
        if state.button.action.isLink {
            Color.clear
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(linkColour.opacity(ActionButtonLayout.linkUnderlineAlpha))
                        .frame(height: ActionButtonLayout.defaultLinkUnderlineHeight)
                        .opacity(model.isHovering ? 1 : 0)
                }
                .help(linkHelp(state.button.action))
                .onHover { model.isHovering = $0 }
                .onTapGesture { model.press() }
        } else {
            HelpiiGelButton(
                state.shownTitle, systemImageName: state.shownImage, appearance: .primaryBlue,
                tint: state.usesHandOffTint ? Color(red: 1, green: 197.0 / 255, blue: 138.0 / 255) : cursorTint,
                cornerRadius: ActionButtonLayout.cornerRadius, minimumHeight: ActionButtonLayout.minimumHeight
            ) { model.press() }
                .disabled(state.isDisabled)
        }
    }

    /// The pale tint of the chosen cursor colour; blue and anything unmatched have none.
    private var cursorTint: Color? {
        ActionButtonLayout.cursorTintHex(cursorHex: UserDefaults.standard.string(forKey: DS.Colors.overlayCursorColorHexKey)).map { HelpiiColorValue(hex: $0).color }
    }

    /// `NSColor.linkColor` when the cursor colour gives no tint.
    private var linkColour: Color {
        cursorTint ?? Color(nsColor: .linkColor)
    }

    private func linkHelp(_ action: ActionButton.Action) -> String {
        if case .link(let url) = action { return url.absoluteString }
        return ""
    }
}

/// The view being measured is thrown away before any press.
@MainActor private final class MeasuringScheduler: RenderScheduler {
    private final class Never: RenderTimer {
        func cancel() {}
    }

    func schedule(after delay: Double, _ work: @escaping @MainActor () -> Void) -> RenderTimer { Never() }
}

/// `ScreenDrawingActionButtonPanel`: one nonactivating panel per button.
@MainActor
public final class ActionButtonPanel: RidingPanel {
    public let model: ActionButtonViewModel
    public let mark: Int?
    public private(set) var panel: NSPanel
    public private(set) var isRetired = false
    public var isHiddenForFullScreenCard = false { didSet { syncVisibility() } }
    public var isCoveredByNotch = false { didSet { syncVisibility() } }
    public var isLink: Bool { model.state.button.action.isLink }
    public var isAsk: Bool { model.state.button.action.isAsk }

    /// The real view's fitting size, plus the panel's inset. A throwaway view, never shown.
    public static func measuredSize(of button: ActionButton) -> CGSize {
        let hosting = FirstClickHostingView(rootView: ActionButtonView(model: ActionButtonViewModel(button: button, services: nil, scheduler: MeasuringScheduler())))
        hosting.layoutSubtreeIfNeeded()
        return ActionButtonLayout.panelSize(fitting: hosting.fittingSize, titleCount: button.title.count)
    }

    /// `box` is the button's canvas rect; `ppu` the painter's points per unit.
    public init(button: ActionButton, mark: Int?, box: CGRect, mapping: CanvasScreenMapping, pointsPerUnit ppu: Double, canvasWindow: NSWindow?, services: (any ActionButtonServices)?, scheduler: any RenderScheduler = RunLoopRenderScheduler()) {
        model = ActionButtonViewModel(button: button, services: services, scheduler: scheduler)
        self.mark = mark
        let hosting = FirstClickHostingView(rootView: ActionButtonView(model: model))
        let size: CGSize
        if button.action.isLink {
            size = ActionButtonLayout.linkPanelSize(box: box.size, pointsPerUnit: ppu)
            hosting.frame = CGRect(origin: .zero, size: size)
        } else {
            size = ActionButtonLayout.panelSize(fitting: hosting.fittingSize, titleCount: button.title.count)
            hosting.frame = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
        }
        let origin = ActionButtonLayout.panelOrigin(box: box, size: size, mapping: mapping)
        let panel = ButtonPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = canvasWindow?.level ?? NSWindow.Level(rawValue: ActionButtonLayout.fallbackLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let container = PointerContainerView(frame: CGRect(origin: .zero, size: size))
        container.addSubview(hosting)
        panel.contentView = container
        self.panel = panel
        services?.log("button \"\(button.title)\" at \(box) (button \(Int(size.width))x\(Int(size.height)))")
        model.retire = { [weak self] in self?.retire() }
    }

    /// Alpha 0, ordered above the canvas if visible, 0.25 s to 1. The sound is the engine's.
    public func show(above canvas: NSWindow?) {
        panel.alphaValue = 0
        if let canvas, canvas.isVisible {
            panel.order(.above, relativeTo: canvas.windowNumber)
        } else {
            panel.orderFrontRegardless()
        }
        animateAlpha(to: 1, duration: ActionButtonLayout.appearDuration)
    }

    private func animateAlpha(to alpha: CGFloat, duration: Double, completion: (@MainActor @Sendable () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            panel.animator().alphaValue = alpha
        }, completionHandler: { completion?() })
    }

    private func syncVisibility() {
        let hidden = isHiddenForFullScreenCard || isCoveredByNotch
        panel.ignoresMouseEvents = hidden
        animateAlpha(to: hidden ? 0 : 1, duration: ActionButtonLayout.visibilityDuration)
    }

    public func retire() {
        guard !isRetired else { return }
        isRetired = true
        restoreCursorIfInside()
        panel.ignoresMouseEvents = true
        animateAlpha(to: 0, duration: ActionButtonLayout.retireDuration) { [weak self] in self?.panel.orderOut(nil) }
    }

    public func tearDown() {
        restoreCursorIfInside()
        panel.orderOut(nil)
        panel.contentView = nil
    }

    private func restoreCursorIfInside() {
        if panel.frame.contains(NSEvent.mouseLocation) { NSCursor.arrow.set() }
    }

    public var rideOrigin: CGPoint { panel.frame.origin }
    public func setRideOrigin(_ origin: CGPoint) { panel.setFrameOrigin(origin) }
    public var passThroughRect: CGRect { panel.frame }
}
