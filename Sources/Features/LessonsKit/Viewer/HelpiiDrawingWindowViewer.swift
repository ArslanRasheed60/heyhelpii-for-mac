import AppKit
import Combine
import SwiftUI

/// What the window's view observes beyond the player: playback controls lock while a video records.
@MainActor
public final class DrawingWindowState: ObservableObject {
    @Published public internal(set) var isRecording = false

    public init() {}
}

/// The viewer's panel, behind a protocol so its rules can be tested with no windows.
@MainActor
public protocol DrawingViewerPanelHosting: AnyObject {
    var hasPanel: Bool { get }
    func present(frame: CGRect, content: AnyView)
    /// Key-down on this panel only. The handler returns true to consume the event.
    func installKeyMonitor(_ handler: @escaping (UInt16) -> Bool)
    func removeKeyMonitor()
    /// Lets go of the panel, ordering it out now or after a delay.
    func releasePanel(orderOutAfter delay: TimeInterval)
}

/// Everything the download pill needs beyond the player. Defaults are the real services.
public struct DrawingDownloadServices {
    public var makeRecorder: () -> any DrawingVideoRecording
    public var soundtrack: DrawingSoundtrackBuilder
    public var saver: DrawingVideoSaver
    public var reveal: (URL) -> Void

    public init(
        makeRecorder: @escaping () -> any DrawingVideoRecording = { HelpiiDrawingVideoRecorder() },
        soundtrack: DrawingSoundtrackBuilder = DrawingSoundtrackBuilder(renderSounds: DrawingSoundtrackBuilder.clipRenderer()),
        saver: DrawingVideoSaver = DrawingVideoSaver(),
        reveal: @escaping (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    ) {
        self.makeRecorder = makeRecorder
        self.soundtrack = soundtrack
        self.saver = saver
        self.reveal = reveal
    }
}

/// Opens a saved lesson in its floating window, and falls back to full screen when it can't.
@MainActor
public final class HelpiiDrawingWindowViewer {
    public let state = DrawingWindowState()
    public private(set) var player: HelpiiLessonInlinePlayer?

    private let factory: any LessonPlaybackFactory
    private let timers: any LessonTimers
    private let fullScreenPlayer: HelpiiLessonPlayer
    private let screens: any LessonScreenProviding
    private let host: any DrawingViewerPanelHosting
    private let components: LessonChromeComponents
    private let services: DrawingDownloadServices
    private let notifications: NotificationCenter
    private let analytics: LessonAnalytics
    private let log: LessonLog

    public init(
        factory: any LessonPlaybackFactory,
        timers: any LessonTimers = SystemLessonTimers(),
        fullScreenPlayer: HelpiiLessonPlayer,
        screens: any LessonScreenProviding = SystemLessonScreens(),
        host: any DrawingViewerPanelHosting = AppKitDrawingViewerPanelHost(),
        components: LessonChromeComponents,
        services: DrawingDownloadServices = DrawingDownloadServices(),
        notifications: NotificationCenter = .default,
        analytics: @escaping LessonAnalytics = { _ in },
        log: @escaping LessonLog = LessonLogging.system
    ) {
        self.factory = factory
        self.timers = timers
        self.fullScreenPlayer = fullScreenPlayer
        self.screens = screens
        self.host = host
        self.components = components
        self.services = services
        self.notifications = notifications
        self.analytics = analytics
        self.log = log
    }

    public func open(_ stored: StoredHelpiiLesson, on screen: LessonScreen? = nil) {
        guard let target = screen ?? screens.screenContainingMouseOrMain else { return }
        close(animated: false)

        guard let player = HelpiiLessonInlinePlayer(stored: stored, factory: factory, timers: timers, log: log), player.load() else {
            fullScreenPlayer.play(stored, on: target, whiteBoard: false)
            return
        }
        self.player = player

        let download = DrawingDownloadController(
            stored: stored,
            player: player,
            setRecording: { [state] in state.isRecording = $0 },
            makeRecorder: services.makeRecorder,
            soundtrack: services.soundtrack,
            saver: services.saver,
            reveal: services.reveal,
            analytics: analytics,
            log: log
        )
        let view = HelpiiDrawingWindowView(
            stored: stored,
            screenSize: target.frame.size,
            viewer: state,
            player: player,
            download: download,
            components: components,
            close: { [weak self] in self?.close(animated: true) },
            playFullScreen: { [weak self] in self?.playFullScreen(stored, on: target) }
        )
        host.present(frame: target.frame, content: AnyView(view))
        host.installKeyMonitor { [weak self] keyCode in
            self?.handleKey(keyCode) ?? false
        }
        player.play()
        analytics(.drawingWindowOpened)
    }

    /// Only if a panel exists.
    public func close(animated: Bool) {
        guard host.hasPanel else { return }
        host.removeKeyMonitor()
        player?.stop()
        player = nil
        state.isRecording = false
        if animated {
            notifications.post(name: .helpiiDrawingWindowClosing, object: nil)
            host.releasePanel(orderOutAfter: DrawingWindowLayout.exitOrderOutDelay)
        } else {
            host.releasePanel(orderOutAfter: 0)
        }
    }

    public func playFullScreen(_ stored: StoredHelpiiLesson, on screen: LessonScreen?) {
        close(animated: false)
        fullScreenPlayer.play(stored, on: screen, whiteBoard: false)
    }

    func handleKey(_ keyCode: UInt16) -> Bool {
        switch DrawingWindowKey.action(keyCode: keyCode, isRecording: state.isRecording) {
        case .close:
            close(animated: true)
            return true
        case .togglePlayback:
            player?.togglePlayback()
            return true
        case .ignore:
            return true
        case .passThrough:
            return false
        }
    }
}

/// Not exercised by tests, which never open windows.
@MainActor
public final class AppKitDrawingViewerPanelHost: DrawingViewerPanelHosting {
    private var panel: NSPanel?
    private var keyMonitor: Any?

    public nonisolated init() {}

    public var hasPanel: Bool { panel != nil }

    public func present(frame: CGRect, content: AnyView) {
        let panel = LessonKeyablePanel(
            contentRect: frame,
            styleMask: NSWindow.StyleMask(rawValue: LessonPanelStyle.styleMaskRawValue),
            backing: .buffered,
            defer: false
        )
        LessonPanelStyle.viewer.apply(to: panel)

        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel
    }

    public func installKeyMonitor(_ handler: @escaping (UInt16) -> Bool) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === panel else { return event }
            return handler(event.keyCode) ? nil : event
        }
    }

    public func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }

    public func releasePanel(orderOutAfter delay: TimeInterval) {
        guard let panel else { return }
        self.panel = nil
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                panel.orderOut(nil)
            }
        } else {
            panel.orderOut(nil)
        }
    }
}
