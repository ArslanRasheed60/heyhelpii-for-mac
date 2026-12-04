import AppKit
import SwiftUI

public enum DocumentAnimatedImageSupport {
    /// Any bitmap rep with more than one frame.
    public static func isAnimated(_ image: NSImage) -> Bool {
        image.representations.contains { representation in
            guard let bitmap = representation as? NSBitmapImageRep else { return false }
            return ((bitmap.value(forProperty: .frameCount) as? Int) ?? 0) > 1
        }
    }

    /// The playback policy as a pure rule.
    public static func shouldAnimate(
        playbackAllowed: Bool,
        hasImage: Bool,
        windowIsVisible: Bool,
        windowOcclusionVisible: Bool,
        isHiddenOrHasHiddenAncestor: Bool,
        visibleRectIsEmpty: Bool
    ) -> Bool {
        playbackAllowed && hasImage && windowIsVisible && windowOcclusionVisible
            && !isHiddenOrHasHiddenAncestor && !visibleRectIsEmpty
    }
}

/// Plays a multi-frame bitmap only while it can actually be seen. Clicks fall through to the text view.
public final class DocumentAnimatedImageView: NSImageView {
    public var sourceImage: NSImage? {
        didSet {
            image = sourceImage
            refreshPlayback()
        }
    }

    public var playbackAllowed = true {
        didSet { refreshPlayback() }
    }

    private var windowObservers: [NSObjectProtocol] = []
    private weak var observedClipView: NSClipView?
    private var clipObserver: NSObjectProtocol?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        animates = false
        isEditable = false
        allowsCutCopyPaste = false
        imageFrameStyle = .none
        imageScaling = .scaleProportionallyUpOrDown
        imageAlignment = .alignCenter
    }

    required init?(coder: NSCoder) { fatalError("not coded") }

    deinit {
        removeWindowObservers()
        removeClipObserver()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeWindow()
        observeClipView()
        refreshPlayback()
    }

    public override func layout() {
        super.layout()
        refreshPlayback()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        refreshPlayback()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        refreshPlayback()
    }

    func refreshPlayback() {
        let target = DocumentAnimatedImageSupport.shouldAnimate(
            playbackAllowed: playbackAllowed,
            hasImage: image != nil,
            windowIsVisible: window?.isVisible ?? false,
            windowOcclusionVisible: window?.occlusionState.contains(.visible) ?? false,
            isHiddenOrHasHiddenAncestor: isHiddenOrHasHiddenAncestor,
            visibleRectIsEmpty: visibleRect.isEmpty
        )
        if animates != target { animates = target }
    }

    private func observeWindow() {
        removeWindowObservers()
        guard let window else { return }
        let names: [NSNotification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ]
        windowObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.refreshPlayback()
            }
        }
    }

    private func observeClipView() {
        let clip = enclosingScrollView?.contentView
        guard clip !== observedClipView else { return }
        removeClipObserver()
        observedClipView = clip
        guard let clip else { return }
        clip.postsBoundsChangedNotifications = true
        clipObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clip,
            queue: .main
        ) { [weak self] _ in
            self?.refreshPlayback()
        }
    }

    private func removeWindowObservers() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
    }

    private func removeClipObserver() {
        if let clipObserver { NotificationCenter.default.removeObserver(clipObserver) }
        clipObserver = nil
    }
}

/// The image preview's animated branch.
public struct DocumentAnimatedImagePreview: NSViewRepresentable {
    public var image: NSImage

    public init(image: NSImage) { self.image = image }

    public func makeNSView(context: Context) -> DocumentAnimatedImageView {
        let view = DocumentAnimatedImageView(frame: .zero)
        view.sourceImage = image
        return view
    }

    public func updateNSView(_ view: DocumentAnimatedImageView, context: Context) {
        if view.sourceImage !== image { view.sourceImage = image }
    }
}
