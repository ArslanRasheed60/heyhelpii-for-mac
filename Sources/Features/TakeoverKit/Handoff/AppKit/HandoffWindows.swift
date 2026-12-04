import AppKit
import ScreenCaptureKit
import SwiftUI

private final class HandoffNonactivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The chip window. Never created by tests.
@MainActor
public final class HandoffIndicatorWindowManager: HandoffIndicatorPresenting {
    private var panel: NSPanel?
    private var hosting: NSHostingView<HandoffIndicatorChipView>?
    private let model = HandoffIndicatorChipModel()
    private let theme: HandoffTheme
    private let applyCapturePolicy: @MainActor (NSWindow) -> Void
    private var pulseResetTask: Task<Void, Never>?

    public init(theme: HandoffTheme = HandoffTheme(), applyCapturePolicy: @escaping @MainActor (NSWindow) -> Void = { $0.sharingType = .none }) {
        self.theme = theme
        self.applyCapturePolicy = applyCapturePolicy
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = HandoffNonactivatingPanel(
            contentRect: CGRect(origin: .zero, size: HandoffLayout.indicatorInitialSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: HandoffLayout.indicatorAndPillWindowLevel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        applyCapturePolicy(panel)
        let hosting = NSHostingView(rootView: HandoffIndicatorChipView(model: model, theme: theme))
        panel.contentView = hosting
        self.panel = panel
        self.hosting = hosting
        return panel
    }

    public func show(anchor: CGRect, appName: String, onDetach: @escaping @MainActor () -> Void) {
        let panel = ensurePanel()
        model.appName = appName
        model.onDetach = onDetach
        hosting?.layoutSubtreeIfNeeded()
        let fitting = hosting?.fittingSize ?? .zero
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.screens.first ?? NSScreen.main
        panel.setFrame(HandoffLayout.indicatorFrame(anchor: anchor, fittingSize: fitting, screen: screen?.frame), display: true)
        panel.orderFrontRegardless()
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    public func pulse() {
        model.isPulsing = true
        pulseResetTask?.cancel()
        pulseResetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.model.isPulsing = false
        }
    }
}

/// The listening pill. Never created by tests.
@MainActor
public final class HandoffVoiceStopWindowManager {
    private var panel: NSPanel?
    private var hosting: NSHostingView<HandoffVoiceStopPillView>?
    private let model = HandoffVoiceStopPillModel()
    private let theme: HandoffTheme
    private let applyCapturePolicy: @MainActor (NSWindow) -> Void

    public var onStopRequested: (@MainActor () -> Void)? {
        didSet { model.onStop = onStopRequested }
    }

    public init(theme: HandoffTheme = HandoffTheme(), applyCapturePolicy: @escaping @MainActor (NSWindow) -> Void = { $0.sharingType = .none }) {
        self.theme = theme
        self.applyCapturePolicy = applyCapturePolicy
    }

    public func show(anchor: CGPoint) {
        if panel == nil {
            let panel = NSPanel(
                contentRect: CGRect(origin: .zero, size: HandoffLayout.voicePillFallbackSize),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: HandoffLayout.indicatorAndPillWindowLevel)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isExcludedFromWindowsMenu = true
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            applyCapturePolicy(panel)
            let hosting = NSHostingView(rootView: HandoffVoiceStopPillView(model: model, theme: theme))
            panel.contentView = hosting
            self.panel = panel
            self.hosting = hosting
        }
        hosting?.layoutSubtreeIfNeeded()
        let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main
        panel?.setFrame(HandoffLayout.voicePillFrame(anchor: anchor, fittingSize: hosting?.fittingSize ?? .zero, screen: screen?.frame), display: true)
        panel?.orderFrontRegardless()
    }

    public func setLevel(_ level: Double) {
        model.level = level
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}

/// One screen's region canvas. Dim with a hole at the selection, a border, a banner, then the action bar.
private final class HandoffRegionSelectCanvasView: NSView, NSWindowDelegate {
    var model = HandoffRegionSelectModel()
    var onFinished: ((CGRect) -> Void)?
    var onCancelled: (() -> Void)?

    private let dim = CAShapeLayer()
    private let border = CAShapeLayer()
    private let banner = CATextLayer()
    private let bannerPill = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        dim.fillRule = .evenOdd
        dim.fillColor = NSColor(calibratedRed: 0.1, green: 0.25, blue: 0.55, alpha: 0.22).cgColor
        border.strokeColor = NSColor(calibratedRed: 0.2, green: 0.54, blue: 1.0, alpha: 1).cgColor
        border.fillColor = nil
        border.lineWidth = 1.5
        border.isHidden = true
        bannerPill.fillColor = NSColor.black.withAlphaComponent(0.72).cgColor
        bannerPill.strokeColor = NSColor.white.withAlphaComponent(0.18).cgColor
        bannerPill.lineWidth = 0.8
        banner.foregroundColor = NSColor.white.cgColor
        banner.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        banner.fontSize = 12
        banner.alignmentMode = .center
        for sublayer in [dim, border, bannerPill, banner] { layer?.addSublayer(sublayer) }
        repaint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func layout() {
        super.layout()
        repaint()
    }

    func repaint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        path.addRect(bounds)
        if let selection = model.selection {
            path.addRect(selection)
            border.path = CGPath(rect: selection, transform: nil)
            border.isHidden = false
        } else {
            border.isHidden = true
        }
        dim.path = path
        dim.frame = bounds
        border.frame = bounds

        let text = model.bannerText
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]
        let size = (text as NSString).size(withAttributes: attributes)
        let pillWidth = size.width + 28
        let pillHeight = size.height + 16
        let pillRect = CGRect(
            x: bounds.midX - pillWidth / 2, y: bounds.maxY - 28 - pillHeight, width: pillWidth, height: pillHeight)
        bannerPill.path = CGPath(roundedRect: pillRect, cornerWidth: pillHeight / 2, cornerHeight: pillHeight / 2, transform: nil)
        banner.string = text
        banner.contentsScale = window?.backingScaleFactor ?? 2
        banner.frame = CGRect(x: pillRect.minX + 14, y: pillRect.minY + 8, width: size.width, height: size.height)
        CATransaction.commit()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: model.usesCrosshairCursor ? .crosshair : .arrow)
    }

    override func mouseDown(with event: NSEvent) {
        model.mouseDown(at: convert(event.locationInWindow, from: nil))
        repaint()
    }

    override func mouseDragged(with event: NSEvent) {
        model.mouseDragged(to: convert(event.locationInWindow, from: nil))
        repaint()
    }

    override func mouseUp(with event: NSEvent) {
        let result = model.mouseUp(at: convert(event.locationInWindow, from: nil))
        window?.invalidateCursorRects(for: self)
        repaint()
        switch result {
        case .ignored:
            break
        case .cancelled, .tooSmall:
            onCancelled?()
        case .captured(let rect):
            onFinished?(rect)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancelled?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == KeyTable.escapeKeyCode {
            onCancelled?()
        } else {
            super.keyDown(with: event)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if !model.isFrozen { onCancelled?() }
    }
}

private final class HandoffRegionSelectPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Region capture through ScreenCaptureKit: one frame of the owning display, cursor hidden, source rect, native pixels.
/// Requires Screen Recording at runtime. Never run by tests.
@MainActor
public enum HandoffRegionCapture {
    private static func error(_ description: String) -> NSError {
        NSError(domain: HandoffCopy.captureErrorDomain, code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }

    public static func capturePNG(appKitRect rect: CGRect) async throws -> Data {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }),
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { throw error(HandoffCopy.noScreenForRect) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else {
            throw error(HandoffCopy.noDisplayForScreen)
        }
        let configuration = SCStreamConfiguration()
        configuration.showsCursor = false
        let scale = screen.backingScaleFactor
        // sourceRect is display-local with a top-left origin.
        configuration.sourceRect = CGRect(
            x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        configuration.width = Int(rect.width * scale)
        configuration.height = Int(rect.height * scale)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw error(HandoffCopy.pngEncodingFailed)
        }
        return png
    }
}

/// The region overlay on every screen. Never shown by tests.
@MainActor
public final class HandoffRegionSelectOverlayManager: HandoffRegionOverlayPresenting {
    private struct Entry {
        var panel: HandoffRegionSelectPanel
        var canvas: HandoffRegionSelectCanvasView
    }

    private var entries: [NSNumber: Entry] = [:]
    private var actionBar: NSHostingView<HandoffPostDragActionBarView>?
    private let theme: HandoffTheme
    private let capture: @MainActor (CGRect) async throws -> Data

    public init(
        theme: HandoffTheme = HandoffTheme(),
        capture: @escaping @MainActor (CGRect) async throws -> Data = { try await HandoffRegionCapture.capturePNG(appKitRect: $0) }
    ) {
        self.theme = theme
        self.capture = capture
    }

    public func show(
        hideQueueOnly: Bool,
        onCaptured: @escaping @MainActor (CGRect, Data, HandoffPostDragAction) -> Void,
        onCancelled: @escaping @MainActor () -> Void
    ) {
        hide()
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let panel = HandoffRegionSelectPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = NSWindow.Level(rawValue: HandoffLayout.regionWindowLevel)
            panel.ignoresMouseEvents = false
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            panel.hasShadow = false
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            let canvas = HandoffRegionSelectCanvasView(frame: CGRect(origin: .zero, size: screen.frame.size))
            panel.contentView = canvas
            panel.delegate = canvas
            canvas.onCancelled = { [weak self] in
                self?.hide()
                onCancelled()
            }
            canvas.onFinished = { [weak self, weak canvas, weak panel] localRect in
                guard let self, let canvas, let panel else { return }
                let globalRect = CGRect(
                    x: localRect.minX + panel.frame.minX, y: localRect.minY + panel.frame.minY,
                    width: localRect.width, height: localRect.height)
                self.finish(
                    canvas: canvas, localRect: localRect, globalRect: globalRect, hideQueueOnly: hideQueueOnly,
                    onCaptured: onCaptured, onCancelled: onCancelled)
            }
            entries[number] = Entry(panel: panel, canvas: canvas)
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(canvas)
        }
    }

    private func finish(
        canvas: HandoffRegionSelectCanvasView, localRect: CGRect, globalRect: CGRect, hideQueueOnly: Bool,
        onCaptured: @escaping @MainActor (CGRect, Data, HandoffPostDragAction) -> Void,
        onCancelled: @escaping @MainActor () -> Void
    ) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let png = try await self.capture(globalRect)
                self.showActionBar(on: canvas, selection: localRect, hideQueueOnly: hideQueueOnly) { action in
                    self.hide()
                    onCaptured(globalRect, png, action)
                } onCancel: {
                    self.hide()
                    onCancelled()
                }
            } catch {
                self.hide()
                onCancelled()
            }
        }
    }

    private func showActionBar(
        on canvas: HandoffRegionSelectCanvasView, selection: CGRect, hideQueueOnly: Bool,
        onAction: @escaping @MainActor (HandoffPostDragAction) -> Void, onCancel: @escaping @MainActor () -> Void
    ) {
        let bar = NSHostingView(rootView: HandoffPostDragActionBarView(hideQueueOnly: hideQueueOnly, theme: theme, onAction: onAction, onCancel: onCancel))
        bar.layoutSubtreeIfNeeded()
        let fitting = bar.fittingSize
        let size = fitting.width > 0 && fitting.height > 0 ? fitting : HandoffLayout.actionBarInitialSize
        bar.frame = CGRect(origin: HandoffLayout.actionBarOrigin(selection: selection, barSize: size, bounds: canvas.bounds), size: size)
        canvas.addSubview(bar)
        actionBar = bar
    }

    public func hide() {
        actionBar?.removeFromSuperview()
        actionBar = nil
        for entry in entries.values {
            entry.panel.delegate = nil
            entry.panel.orderOut(nil)
        }
        entries = [:]
    }
}
