import AppKit
import QuartzCore

/// The real glow window: a click-through, nonactivating panel over one screen. Never created by tests.
@MainActor
public final class AppKitDriveGlowPresenter: DriveGlowPresenting {
    private var panel: NSPanel?
    private var holder: CALayer?
    /// `HelpiiWindowCapturePolicy.apply(panel, role 1)`: keeps the glow out of the app's own captures.
    private let applyCapturePolicy: @MainActor (NSWindow) -> Void

    public init(applyCapturePolicy: @escaping @MainActor (NSWindow) -> Void = { $0.sharingType = .none }) {
        self.applyCapturePolicy = applyCapturePolicy
    }

    public func present(on screen: DriveScreen, accent: DriveColor, reduceMotion: Bool) {
        hide(animated: false)
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        applyCapturePolicy(panel)

        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        let backing = CALayer()
        backing.frame = view.bounds
        view.layer = backing
        panel.contentView = view

        let spec = DriveGlowSpec(viewSize: view.bounds.size, screenWidth: screen.frame.width, safeAreaTopInset: screen.safeAreaTopInset)
        let scale = NSScreen.screens.first(where: { $0.frame == screen.frame })?.backingScaleFactor ?? 2
        let tree = DriveGlowLayers.makeTree(spec: spec, accent: accent, reduceMotion: reduceMotion, contentsScale: scale)
        backing.addSublayer(tree.holder)

        panel.setFrame(screen.frame, display: false)
        panel.orderFrontRegardless()
        self.panel = panel
        holder = tree.holder
    }

    public func setActing(_ acting: Bool) {
        holder?.opacity = acting ? DriveGlowSpec.actingOpacity : DriveGlowSpec.restingOpacity
    }

    public func hide(animated: Bool) {
        guard let panel else { return }
        let holder = holder
        self.panel = nil
        self.holder = nil
        guard animated, let holder else {
            panel.orderOut(nil)
            return
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(DriveGlowSpec.hideDuration)
        CATransaction.setCompletionBlock { panel.orderOut(nil) }
        holder.opacity = 0
        CATransaction.commit()
    }
}
