import AppKit
import Combine
import NotchCore
import SwiftUI

public final class NotchPanel: NSPanel {
    public var isTemporarilyRefusingKeyStatus = false
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    public override var canBecomeKey: Bool { !isTemporarilyRefusingKeyStatus }
    public override var canBecomeMain: Bool { false }
}

public final class NotchKeyboardFocusReleasePanel: NSPanel {
    public override var canBecomeKey: Bool { true }
}

/// `NotchHostingView`: passes through outside the silhouette.
public final class NotchHostingView: NSHostingView<AnyView> {
    public var visibleSilhouetteRectInHostBounds = CGRect.zero

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        NotchHitTesting.acceptsPoint(point, visibleSilhouetteRect: visibleSilhouetteRectInHostBounds) ? super.hitTest(point) : nil
    }
}

/// `NotchPanelContentView`: same hit rule and file drops inside the silhouette.
public final class NotchPanelContentView: NSView {
    public weak var hostingView: NotchHostingView?
    public var onFileURLsDropped: ([URL]) -> Void = { _ in }
    public var shouldAcceptFileDrops: () -> Bool = { false }
    public var onFileDragHoverChanged: (Bool) -> Void = { _ in }
    public var onFileDragSessionEnded: () -> Void = {}

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .clear
        autoresizingMask = [.width, .height]
        registerForDraggedTypes([.fileURL])
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var silhouette: CGRect { hostingView?.visibleSilhouetteRectInHostBounds ?? .zero }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        NotchHitTesting.acceptsPoint(point, visibleSilhouetteRect: silhouette) ? super.hitTest(point) : nil
    }

    private func fileURLs(_ info: any NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
    }

    private func dragOperation(_ info: any NSDraggingInfo) -> NSDragOperation {
        let source = info.draggingSource as? NSView
        let ownSource = source?.window === window && source?.isDescendant(of: self) == true
        let accepted = NotchHitTesting.acceptsFileDrag(
            sourceIsOwnNotchView: ownSource, shouldAcceptFileDrops: shouldAcceptFileDrops(),
            location: convert(info.draggingLocation, from: nil), visibleSilhouetteRect: silhouette,
            pasteboardHasFileURLs: !fileURLs(info).isEmpty
        )
        onFileDragHoverChanged(accepted)
        return accepted ? .copy : []
    }

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { dragOperation(sender) }
    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { dragOperation(sender) }
    public override func draggingExited(_ sender: (any NSDraggingInfo)?) { onFileDragHoverChanged(false) }
    public override func draggingEnded(_ sender: any NSDraggingInfo) { onFileDragSessionEnded() }
    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return false }
        onFileURLsDropped(urls)
        return true
    }
}

/// What the window manager does to one display's panel. A fake stands in for tests, so nothing opens.
@MainActor
public protocol NotchPanelHosting: AnyObject {
    var frame: CGRect { get }
    var isKey: Bool { get }
    var isVisible: Bool { get }
    var level: Int { get }
    var isRefusingKey: Bool { get set }
    var store: NotchPanelViewStore { get }
    func setEnvelope(_ frame: CGRect)
    func setSilhouetteRect(_ rect: CGRect)
    func setLevel(_ level: Int)
    func setCollectionBehavior(rawValue: UInt)
    func makeKeyAndOrderFront()
    func orderFront()
    func orderOut()
}

/// Ordering is the caller's choice.
@MainActor
public final class NotchPanelHost: NotchPanelHosting {
    public let panel: NotchPanel
    public let contentView: NotchPanelContentView
    public let hostingView: NotchHostingView
    public let store: NotchPanelViewStore

    public init(envelope: CGRect, collectionBehaviorRawValue: UInt, store: NotchPanelViewStore, root: (NotchPanelViewStore) -> AnyView, deferCreation: Bool = false) {
        self.store = store
        panel = NotchPanel(contentRect: envelope, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: deferCreation)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = NSWindow.Level(rawValue: NotchSystemOverlayLevels.notch)
        panel.collectionBehavior = NSWindow.CollectionBehavior(rawValue: collectionBehaviorRawValue)
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false

        contentView = NotchPanelContentView(frame: CGRect(origin: .zero, size: envelope.size))
        hostingView = NotchHostingView(rootView: root(store))
        hostingView.frame = contentView.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear
        contentView.addSubview(hostingView)
        contentView.hostingView = hostingView
        panel.contentView = contentView
        panel.setFrame(envelope, display: false)
    }

    public var frame: CGRect { panel.frame }
    public var isKey: Bool { panel.isKeyWindow }
    public var isVisible: Bool { panel.isVisible }
    public var level: Int { panel.level.rawValue }
    public var isRefusingKey: Bool {
        get { panel.isTemporarilyRefusingKeyStatus }
        set { panel.isTemporarilyRefusingKeyStatus = newValue }
    }
    public func setEnvelope(_ frame: CGRect) {
        panel.setFrame(frame, display: true)
        hostingView.frame = CGRect(origin: .zero, size: frame.size)
    }
    public func setSilhouetteRect(_ rect: CGRect) { hostingView.visibleSilhouetteRectInHostBounds = rect }
    public func setLevel(_ level: Int) {
        if panel.level.rawValue != level { panel.level = NSWindow.Level(rawValue: level) }
    }
    public func setCollectionBehavior(rawValue: UInt) { panel.collectionBehavior = NSWindow.CollectionBehavior(rawValue: rawValue) }
    public func makeKeyAndOrderFront() { panel.makeKeyAndOrderFront(nil) }
    public func orderFront() { panel.orderFrontRegardless() }
    public func orderOut() { panel.orderOut(nil) }
}

public enum NotchSystemOverlayLevels {
    public static let notch = 26
    public static let focusRelease = 25
}

/// Moves key status off the notch.
@MainActor
public protocol NotchFocusReleasing: AnyObject {
    func release(from host: any NotchPanelHosting)
}

@MainActor
public final class NotchKeyboardFocusRelease: NotchFocusReleasing {
    private lazy var panel: NotchKeyboardFocusReleasePanel = {
        let panel = NotchKeyboardFocusReleasePanel(
            contentRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.ignoresMouseEvents = true
        panel.animationBehavior = NSWindow.AnimationBehavior(rawValue: 2) ?? .none
        panel.level = NSWindow.Level(rawValue: NotchSystemOverlayLevels.focusRelease)
        panel.collectionBehavior = NSWindow.CollectionBehavior(rawValue: 1 | 0x10 | 0x100 | 0x40)
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false
        return panel
    }()

    public init() {}

    public func release(from host: any NotchPanelHosting) {
        panel.setFrameOrigin(CGPoint(x: host.frame.midX, y: host.frame.maxY - 1))
        panel.makeKeyAndOrderFront(nil)
        panel.orderOut(nil)
        if host.isKey {
            host.orderOut()
            host.orderFront()
        }
    }
}

/// Performs `NotchWindowCommand`s on per-display panels. One instance per app.
@MainActor
public final class NotchPanelManager {
    public private(set) var hosts: [NotchDisplayIdentifier: any NotchPanelHosting] = [:]
    public var isWindowPickerYieldActive = false
    /// Commands that are not about panels: hover dwell, probes, chimes, notifications, tutorial focus.
    public var onUnhandled: (NotchWindowCommand) -> Void = { _ in }

    private let makeHost: (_ id: NotchDisplayIdentifier, _ envelope: CGRect, _ behavior: UInt) -> any NotchPanelHosting
    private let focusRelease: any NotchFocusReleasing
    private var collectionBehavior: UInt

    public init(
        focusRelease: (any NotchFocusReleasing)? = nil,
        makeHost: @escaping (NotchDisplayIdentifier, CGRect, UInt) -> any NotchPanelHosting
    ) {
        self.focusRelease = focusRelease ?? NotchKeyboardFocusRelease()
        self.makeHost = makeHost
        collectionBehavior = NotchWindowModel.collectionBehaviorRawValue(keepsVisibleThroughMissionControl: false)
    }

    public var currentPanelFrames: [NotchDisplayIdentifier: CGRect] { hosts.mapValues(\.frame) }
    public var anyPanelIsKey: Bool { hosts.values.contains(where: \.isKey) }

    public func perform(_ command: NotchWindowCommand) {
        switch command {
        case .createPanel(let id, let envelope):
            let host = makeHost(id, envelope, collectionBehavior)
            hosts[id] = host
            if !isWindowPickerYieldActive { host.orderFront() }
        case .setPanelFrame(let id, let envelope):
            hosts[id]?.setEnvelope(envelope)
        case .removePanel(let id):
            hosts[id]?.orderOut()
            hosts[id] = nil
        case .makeKeyAndOrderFront(let id):
            hosts[id]?.makeKeyAndOrderFront()
        case .releaseKeyboardFocusOnKeyPanels:
            releaseKeyboardFocus()
        case .publishPanelState(let id, let state):
            hosts[id]?.store.state = state
        case .setVisibleSilhouetteRect(let id, let rect):
            hosts[id]?.setSilhouetteRect(rect)
        case .setPanelLevel(let id, let level):
            hosts[id]?.setLevel(level)
        case .setCollectionBehavior(let rawValue):
            collectionBehavior = rawValue
            hosts.values.forEach { $0.setCollectionBehavior(rawValue: rawValue) }
        case .orderOutAllPanels:
            isWindowPickerYieldActive = true
            hosts.values.forEach { $0.orderOut() }
        case .orderFrontHiddenPanels:
            isWindowPickerYieldActive = false
            hosts.values.filter { !$0.isVisible }.forEach { $0.orderFront() }
        case .handFocusToTutorialWindow, .postVisibleSurfaces, .requestCoalescedHoverTick, .postFullscreenHostDisplayChanged,
             .probeOverlayWindows, .warmHoverOpen, .publishHoverDwell, .clearHoverDwell:
            onUnhandled(command)
        }
    }

    /// `helpiiBringNotchToFront`, unless the picker yield holds.
    public func bringToFront() {
        guard !isWindowPickerYieldActive else { return }
        hosts.values.forEach { $0.orderFront() }
    }

    /// Mark all refusing, release each key panel, then clear.
    private func releaseKeyboardFocus() {
        let keyHosts = hosts.values.filter(\.isKey)
        guard !keyHosts.isEmpty else { return }
        hosts.values.forEach { $0.isRefusingKey = true }
        keyHosts.forEach { focusRelease.release(from: $0) }
        hosts.values.forEach { $0.isRefusingKey = false }
    }

    public func tearDown() {
        hosts.values.forEach { $0.orderOut() }
        hosts = [:]
    }
}
