import AppKit
import ApplicationServices
import SystemContext
import AVFoundation
import HelpiiSound
import CoreGraphics
import CursorLayers
import CursorMotionKit
import EdgeDeckKit
import NotchCore
import NotchUI
import OnboardingKit
import AppCore
import ScreenCaptureKit
import Speech
import SwiftUI

/// Sounds this feature plays. The live one goes to HelpiiSound; a test records.
@MainActor
public protocol SurfaceSoundPlaying: AnyObject {
    func play(_ chime: Chime, volume: Float)
    /// Entry B: the lead-in rule of the unprimed chimes.
    func playThroughB(_ chime: Chime, volume: Float)
    func warm(_ chime: Chime)
    func prepareDrawingSounds()
    func playGelPop()
    /// A named drawing clip outside the drawing stream: tour cards, drive ticks.
    func playClip(named name: String, volume: Float)
}

public extension SurfaceSoundPlaying {
    func playThroughB(_ chime: Chime, volume: Float) { play(chime, volume: volume) }
    func playClip(named name: String, volume: Float) {}
}

@MainActor
public final class LiveSurfaceSound: SurfaceSoundPlaying {
    public init() {}

    public func play(_ chime: Chime, volume: Float) { ChimePlayer.shared.playThroughA(chime, volume: volume) }
    public func playThroughB(_ chime: Chime, volume: Float) { ChimePlayer.shared.playThroughB(chime, volume: volume) }
    public func warm(_ chime: Chime) { ChimePlayer.shared.prepare(chime) }
    public func prepareDrawingSounds() { DrawingSoundPlayer.shared.preload() }
    /// The catalog's edge shelf cue is the package's `gel-pop` entry at 0.03 s, 0.2.
    public func playGelPop() { DrawingSoundPlayer.shared.play(.edgeShelfCardOpening, owner: DrawingSoundOwner(rawValue: 0xED6E)) }
    public func playClip(named name: String, volume: Float) {
        DrawingSoundPlayer.shared.schedule([.event(DrawingSoundEventItem(soundID: name, beginTime: HostSoundClock().now, gain: volume))], owner: DrawingSoundOwner(rawValue: 0x70CA))
    }
}

/// The onboarding intro video's player. The live one is AVPlayer; only built when the video shows.
@MainActor
public protocol OnboardingVideoPlaying: AnyObject {
    var onEnded: (() -> Void)? { get set }
    var remainingSeconds: Double { get }
    var view: AnyView { get }
    func play(url: URL)
    func stop()
    func pause()
    func resume()
    var isPlaying: Bool { get }
    /// Ends with `stop()`.
    func observe(times: [Double], handler: @escaping @MainActor (Double) -> Void)
}

public extension OnboardingVideoPlaying {
    func pause() {}
    func resume() {}
    var isPlaying: Bool { false }
    func observe(times: [Double], handler: @escaping @MainActor (Double) -> Void) {}
}

@MainActor
public final class LiveOnboardingVideoPlayer: OnboardingVideoPlaying {
    public var onEnded: (() -> Void)?
    private var player: AVPlayer?
    private var observer: NSObjectProtocol?
    private var boundaryObservers: [Any] = []

    public init() {}

    public var remainingSeconds: Double {
        guard let item = player?.currentItem else { return 0 }
        let left = item.duration.seconds - item.currentTime().seconds
        return left.isFinite ? max(0, left) : 0
    }

    public var view: AnyView { AnyView(OnboardingVideoLayerView(player: player)) }

    public func play(url: URL) {
        stop()
        let item = AVPlayerItem(url: url)
        let next = AVPlayer(playerItem: item)
        player = next
        observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEnded?() }
        }
        next.play()
    }

    public func pause() { player?.pause() }
    public func resume() { player?.play() }
    public var isPlaying: Bool { (player?.rate ?? 0) != 0 }

    public func observe(times: [Double], handler: @escaping @MainActor (Double) -> Void) {
        guard let player else { return }
        for time in times {
            let at = NSValue(time: CMTime(seconds: time, preferredTimescale: 600))
            boundaryObservers.append(player.addBoundaryTimeObserver(forTimes: [at], queue: .main) {
                MainActor.assumeIsolated { handler(time) }
            })
        }
    }

    public func stop() {
        for observer in boundaryObservers { player?.removeTimeObserver(observer) }
        boundaryObservers = []
        player?.pause()
        player = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}

private struct OnboardingVideoLayerView: NSViewRepresentable {
    var player: AVPlayer?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) { (nsView.layer as? AVPlayerLayer)?.player = player }
}

/// Reads and requests the four permissions. Reads never prompt. A request runs only from the user's click on a card.
@MainActor
public protocol PermissionServicing: AnyObject {
    func isGranted(_ kind: PermissionKind) -> Bool
    func request(_ kind: PermissionKind) -> PermissionRequestTransition
    /// The person answered no; reading it never prompts. Prompting then settles to denied.
    func isDenied(_ kind: PermissionKind) -> Bool
    /// The test screenshot behind Grant Access. Only from the card's click.
    func probeScreenContent() async -> Bool
}

public extension PermissionServicing {
    func isDenied(_ kind: PermissionKind) -> Bool { false }
    func probeScreenContent() async -> Bool { true }
}

@MainActor
public final class LivePermissionService: PermissionServicing {
    public static let screenContentVerifiedKey = "heyhelpii.screenContentVerified"
    private let defaults: UserDefaults
    private var alerted: Set<PermissionKind> = []

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility: AXIsProcessTrusted()
        case .screenRecording: CGPreflightScreenCaptureAccess()
        case .screenContent: CGPreflightScreenCaptureAccess() && defaults.bool(forKey: Self.screenContentVerifiedKey)
        }
    }

    public func isDenied(_ kind: PermissionKind) -> Bool {
        guard kind == .microphone else { return false }
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        return status == .denied || status == .restricted
    }

    /// A system alert shows once; after that, or after a denial, the row opens the pane.
    public func request(_ kind: PermissionKind) -> PermissionRequestTransition {
        if isGranted(kind) { return .alreadyGranted }
        if isDenied(kind) || alerted.contains(kind) {
            if let url = kind.settingsURL.flatMap(URL.init(string:)) { NSWorkspace.shared.open(url) }
            return .openedSystemSettings
        }
        alerted.insert(kind)
        switch kind {
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined { SFSpeechRecognizer.requestAuthorization { _ in } }
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .screenRecording:
            CGRequestScreenCaptureAccess()
        case .screenContent:
            break
        }
        return .promptedBySystem
    }

    public func probeScreenContent() async -> Bool {
        do {
            let content = try await SCShareableContent.current
            guard let display = content.displays.first else { return false }
            let configuration = SCStreamConfiguration()
            configuration.width = 64
            configuration.height = 64
            _ = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration)
            defaults.set(true, forKey: Self.screenContentVerifiedKey)
            return true
        } catch {
            return false
        }
    }
}

/// `PointerEventSystem` over NSEvent. Monitors install only when the source's first subscriber arrives.
public final class LivePointerEventSystem: PointerEventSystem {
    public weak var source: PointerEventSource?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    public init() {}

    public var mouseLocation: CGPoint { NSEvent.mouseLocation }
    public var pressedMouseButtons: Int { NSEvent.pressedMouseButtons }
    public var isApplicationActive: Bool { NSApp?.isActive ?? false }

    public func installMonitors(mask: UInt64) {
        removeMonitors()
        let events = NSEvent.EventTypeMask(rawValue: mask)
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.source?.globalMonitorReceived(eventTypeRawValue: event.type.rawValue)
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.source?.localMonitorReceived(eventTypeRawValue: event.type.rawValue)
            return event
        }) { monitors.append(local) }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.source?.menuDidBeginTracking()
        })
        observers.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.source?.menuDidEndTracking()
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.source?.applicationDidBecomeActive()
        })
    }

    public func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }
}

/// Reads AX only when already trusted, so it never prompts. Untrusted reads as not fullscreen (CursorMotionKit).
enum AccessibilityFullscreenProbe {
    static func snapshot() -> FullscreenProbeSnapshot {
        let trusted = AXIsProcessTrusted()
        let frontmost = NSWorkspace.shared.frontmostApplication
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let bounds = ids.map(CGDisplayBounds)
        guard trusted, let frontmost else {
            return FullscreenProbeSnapshot(isProcessTrusted: trusted, frontmostApplication: nil, window: nil, displayBounds: bounds)
        }
        return FullscreenProbeSnapshot(
            isProcessTrusted: true,
            frontmostApplication: .init(
                isThisProcess: frontmost.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                bundleIdentifier: frontmost.bundleIdentifier),
            window: window(pid: frontmost.processIdentifier), displayBounds: bounds)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    /// `NSScreen.screens` in order, each by `NSScreenNumber` with its `CGDisplayBounds`.
    @MainActor
    static func hostDisplays() -> [FullscreenProbeSnapshot.HostDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            return FullscreenProbeSnapshot.HostDisplay(identifier: number, bounds: CGDisplayBounds(number))
        }
    }

    /// AX calls wait at most 0.25 s on the app and on its window, so a hung app cannot stall the probe.
    static let messagingTimeout: Float = 0.25

    private static func window(pid: pid_t) -> FullscreenProbeSnapshot.Window? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        guard let found = attribute(app, "AXFocusedWindow") ?? attribute(app, "AXMainWindow"),
            CFGetTypeID(found) == AXUIElementGetTypeID()
        else { return nil }
        let window = found as! AXUIElement  // Checked by the type id above.
        AXUIElementSetMessagingTimeout(window, messagingTimeout)
        var position = CGPoint.zero
        var size = CGSize.zero
        var hasPosition = false
        var hasSize = false
        if let raw = attribute(window, "AXPosition"), CFGetTypeID(raw) == AXValueGetTypeID() {
            hasPosition = AXValueGetValue(raw as! AXValue, .cgPoint, &position)
        }
        if let raw = attribute(window, "AXSize"), CFGetTypeID(raw) == AXValueGetTypeID() {
            hasSize = AXValueGetValue(raw as! AXValue, .cgSize, &size)
        }
        return FullscreenProbeSnapshot.Window(
            isFullScreen: (attribute(window, "AXFullScreen") as? NSNumber)?.boolValue,
            position: hasPosition ? position : nil, size: hasSize ? size : nil,
            hasCloseButton: attribute(window, "AXCloseButton") != nil,
            hasMinimizeButton: attribute(window, "AXMinimizeButton") != nil)
    }
}

public final class LiveSystemCursorEnvironment: SystemCursorEnvironment {
    public init() {}

    public var mouseLocation: CGPoint { NSEvent.mouseLocation }

    public func probeFrontmostWindowFullscreen(completion: @escaping (Bool) -> Void) {
        let box = UncheckedCompletion(completion)
        DispatchQueue.global(qos: .utility).async {
            let result = AccessibilityFullscreenProbe.snapshot().isFrontmostWindowFullscreen
            DispatchQueue.main.async { box.value(result) }
        }
    }

    public func systemCursorIsVisible() -> Bool? { SystemCursorSymbol.isVisible() }
}

private struct UncheckedCompletion: @unchecked Sendable {
    let value: (Bool) -> Void
    init(_ value: @escaping (Bool) -> Void) { self.value = value }
}

/// Everything real behind the composition: windows, monitors, clocks and devices. `live()` builds values only; nothing
/// opens or installs until `SurfacesFeature.start()`. Tests fill it with fakes, so no window or monitor exists.
@MainActor
public struct SurfacesPlatform {
    public var scheduler: any CursorScheduling
    public var now: () -> Date
    public var mouseLocation: () -> CGPoint
    public var pressedMouseButtons: () -> Int
    public var reduceMotion: () -> Bool
    public var cursorDisplays: () -> [CursorDisplay]
    public var notchScreens: () -> NotchScreenSet
    public var notchSymbolScreen: (NotchDisplayIdentifier?) -> NSScreen?
    public var measuring: any NotchTextMeasuring
    public var pointerSystem: any PointerEventSystem
    public var cursorEnvironment: any SystemCursorEnvironment
    public var sound: any SurfaceSoundPlaying
    public var permissions: any PermissionServicing
    public var makeVideoPlayer: () -> any OnboardingVideoPlaying
    /// Nil uses `NSHostingView`; a test passes plain views so nothing renders.
    public var overlayHosting: ((AnyView) -> NSView)?
    public var makeOverlayEntry: (CursorDisplay, CursorOverlayController, OverlayWindowLifecycle, @escaping CaptureRegistryHook) -> any OverlayWindowEntry
    public var makeDetachedPanel: (@escaping CaptureRegistryHook) -> any DetachedClickPanelHosting
    public var makeNotchHost: (NotchDisplayIdentifier, CGRect, UInt, (NotchPanelViewStore) -> AnyView, @escaping (NotchPanelHost) -> Void) -> any NotchPanelHosting
    public var notchFocusRelease: (any NotchFocusReleasing)?
    public var fullscreenHostProbe: () -> NotchDisplayIdentifier?
    public var overlayWindowProbe: () -> [NotchSystemOverlayWindow]
    /// Runs the real hover timers and event monitors. Off for tests, which drive ticks by hand.
    public var runsLiveDrivers: Bool
    /// For the primary screen and own pid. Tests stay false; the live one reads CGWindowList and AX.
    public var dockedStripCoverageProbe: (NotchScreenDescription, Int32) -> Bool = { _, _ in false }
    /// The Mission Control probe. Live: `liveDockChildIdentifiers`. Nil means unknown, so a watch ends after 0.75 s.
    public var dockChildIdentifiers: () -> [String?]? = { nil }
    /// One read of the capture UI. Live: the on-screen window list against the display bounds. No Screen Recording
    /// prompt.
    public var captureUIState: () -> CaptureUIState = { CaptureUIState() }
    public var stageManagerEnabled: () -> Bool = { false }
    public var settingsWindows: () -> [PermissionGuideTracker.Window] = { [] }
    /// Audio inputs for the mic check. Listing them never prompts.
    public var microphones: () -> [(id: String, name: String)] = { [] }
    /// Other windows above the tour panel, for `TourWindowVisibility`. Nil is unknown.
    public var tourWindowsAbove: (NSWindow) -> [TourWindowVisibility.Other]? = { _ in nil }
    /// Mouse-down monitors for the tour; the returned closure removes them. No monitor in a test.
    public var mouseDownMonitor: (@escaping @MainActor (CGPoint) -> Void) -> () -> Void = { _ in {} }
    public var isSystemSettingsFrontmost: () -> Bool = { true }
    public var makePermissionGuidePanel: (@escaping (NSWindow) -> Void) -> any PermissionGuidePanelHosting = { LivePermissionGuidePanel(capture: $0) }
    public var makeTourPanels: (CaptureRegistry) -> any TourPanelHosting = { capture in
        LiveTourPanels(capture: { capture.excludeFromOwnCapture($0) }) { job in
            // `HelpiiTourJob`: title, pitch and identity.
            var content = HelpiiArcCardContent(railKey: job.key, title: job.title, state: .suggested)
            content.summary = job.pitch
            content.helpiiSlug = job.helpiiSlug
            return content
        }
    }

    public typealias CaptureRegistryHook = (NSWindow) -> Void

    public init(
        scheduler: any CursorScheduling, now: @escaping () -> Date, mouseLocation: @escaping () -> CGPoint,
        pressedMouseButtons: @escaping () -> Int, reduceMotion: @escaping () -> Bool, cursorDisplays: @escaping () -> [CursorDisplay],
        notchScreens: @escaping () -> NotchScreenSet, notchSymbolScreen: @escaping (NotchDisplayIdentifier?) -> NSScreen?,
        measuring: any NotchTextMeasuring, pointerSystem: any PointerEventSystem, cursorEnvironment: any SystemCursorEnvironment,
        sound: any SurfaceSoundPlaying, permissions: any PermissionServicing, makeVideoPlayer: @escaping () -> any OnboardingVideoPlaying,
        overlayHosting: ((AnyView) -> NSView)?,
        makeOverlayEntry: @escaping (CursorDisplay, CursorOverlayController, OverlayWindowLifecycle, @escaping CaptureRegistryHook) -> any OverlayWindowEntry,
        makeDetachedPanel: @escaping (@escaping CaptureRegistryHook) -> any DetachedClickPanelHosting,
        makeNotchHost: @escaping (NotchDisplayIdentifier, CGRect, UInt, (NotchPanelViewStore) -> AnyView, @escaping (NotchPanelHost) -> Void) -> any NotchPanelHosting,
        notchFocusRelease: (any NotchFocusReleasing)?, fullscreenHostProbe: @escaping () -> NotchDisplayIdentifier?,
        overlayWindowProbe: @escaping () -> [NotchSystemOverlayWindow], runsLiveDrivers: Bool
    ) {
        self.scheduler = scheduler
        self.now = now
        self.mouseLocation = mouseLocation
        self.pressedMouseButtons = pressedMouseButtons
        self.reduceMotion = reduceMotion
        self.cursorDisplays = cursorDisplays
        self.notchScreens = notchScreens
        self.notchSymbolScreen = notchSymbolScreen
        self.measuring = measuring
        self.pointerSystem = pointerSystem
        self.cursorEnvironment = cursorEnvironment
        self.sound = sound
        self.permissions = permissions
        self.makeVideoPlayer = makeVideoPlayer
        self.overlayHosting = overlayHosting
        self.makeOverlayEntry = makeOverlayEntry
        self.makeDetachedPanel = makeDetachedPanel
        self.makeNotchHost = makeNotchHost
        self.notchFocusRelease = notchFocusRelease
        self.fullscreenHostProbe = fullscreenHostProbe
        self.overlayWindowProbe = overlayWindowProbe
        self.runsLiveDrivers = runsLiveDrivers
    }

    public static func live() -> SurfacesPlatform {
        var platform = SurfacesPlatform(
            scheduler: RunLoopCursorScheduler(), now: { Date() }, mouseLocation: { NSEvent.mouseLocation },
            pressedMouseButtons: { NSEvent.pressedMouseButtons },
            reduceMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
            cursorDisplays: { NSScreen.screens.map(CursorDisplay.init(screen:)) },
            notchScreens: {
                let screens = NSScreen.screens.compactMap(NotchScreenDescription.init(screen:))
                let main = NSScreen.main.flatMap(NotchScreenDescription.init(screen:))?.displayIdentifier
                return NotchScreenSet(screens: screens, mainDisplayIdentifier: main)
            },
            notchSymbolScreen: { id in
                NSScreen.screens.first { NotchScreenDescription(screen: $0)?.displayIdentifier == id } ?? NSScreen.main
            },
            measuring: NotchAppKitTextMeasuring(), pointerSystem: LivePointerEventSystem(),
            cursorEnvironment: LiveSystemCursorEnvironment(), sound: LiveSurfaceSound(), permissions: LivePermissionService(),
            makeVideoPlayer: { LiveOnboardingVideoPlayer() }, overlayHosting: nil,
            makeOverlayEntry: { display, controller, lifecycle, register in
                AppKitOverlayWindowEntry(display: display, controller: controller, lifecycle: lifecycle, onRegister: register)
            },
            makeDetachedPanel: { AppKitDetachedClickPanel(onRegister: $0) },
            makeNotchHost: { _, envelope, behavior, root, configure in
                let host = NotchPanelHost(envelope: envelope, collectionBehaviorRawValue: behavior, store: NotchPanelViewStore(), root: root)
                configure(host)
                return host
            },
            notchFocusRelease: nil,
            fullscreenHostProbe: {
                // Every 0.75 s from the hover tick.
                AccessibilityFullscreenProbe.snapshot().fullscreenHostDisplay(among: AccessibilityFullscreenProbe.hostDisplays())
            },
            overlayWindowProbe: { SurfacesCGWindowList.overlayWindows() },
            runsLiveDrivers: true)
        platform.dockChildIdentifiers = liveDockChildIdentifiers
        platform.captureUIState = { CaptureUIAnalyzer.read(windows: LiveWindowList.onScreen(), displays: LiveWindowList.activeDisplayBounds()).state }
        platform.dockedStripCoverageProbe = { SurfacesDockedStripProbe.covers(primary: $0, ownPID: $1) }
        platform.stageManagerEnabled = stageManagerGloballyEnabled
        platform.settingsWindows = PermissionGuideTracker.liveWindows
        platform.microphones = {
            AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices.map { ($0.uniqueID, $0.localizedName) }
        }
        platform.tourWindowsAbove = { panel in
            guard let list = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements], CGWindowID(panel.windowNumber)) as? [[String: Any]] else { return nil }
            let own = ProcessInfo.processInfo.processIdentifier
            let height = NSScreen.screens.first?.frame.height ?? 0
            return list.compactMap { entry in
                guard (entry[kCGWindowOwnerPID as String] as? pid_t) != own, let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                    let rect = CGRect(dictionaryRepresentation: bounds)
                else { return nil }
                return TourWindowVisibility.Other(
                    frame: CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height), alpha: entry[kCGWindowAlpha as String] as? Double ?? 1,
                    layer: entry[kCGWindowLayer as String] as? Int ?? 0)
            }
        }
        platform.mouseDownMonitor = { handler in
            let global = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { _ in MainActor.assumeIsolated { handler(NSEvent.mouseLocation) } }
            let local = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                MainActor.assumeIsolated { handler(NSEvent.mouseLocation) }
                return event
            }
            return {
                if let global { NSEvent.removeMonitor(global) }
                if let local { NSEvent.removeMonitor(local) }
            }
        }
        platform.isSystemSettingsFrontmost = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == PermissionGuideTiming.systemSettingsBundleID }
        return platform
    }
}

/// Reads AX only; nothing prompts.
enum SurfacesDockedStripProbe {
    static func covers(primary: NotchScreenDescription, ownPID: Int32) -> Bool {
        let strip = NotchDockedStripCoverage.stripRange(primaryScreen: primary)
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { info -> NotchDockedStripCoverage.StatusWindow? in
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds), let layer = info[kCGWindowLayer as String] as? Int
            else { return nil }
            return NotchDockedStripCoverage.StatusWindow(layer: layer, bounds: frame)
        }
        let firstHeight = NSScreen.screens.first?.frame.height ?? primary.frame.height
        if NotchDockedStripCoverage.statusWindowCoversStrip(
            windows, statusLevel: Int(CGWindowLevelForKey(.statusWindow)), statusBarThickness: NSStatusBar.system.thickness,
            screenTopInCGCoordinates: firstHeight - primary.frame.maxY, screenFrame: primary.frame, strip: strip)
        {
            return true
        }
        let front = NSWorkspace.shared.frontmostApplication
        return NotchDockedStripCoverage.frontmostMenuCoversStrip(
            frontmostPID: front?.processIdentifier, ownPID: ownPID, frontmostBundleID: front?.bundleIdentifier,
            menuBarItemFrames: front.flatMap { menuBarItemFrames(pid: $0.processIdentifier) }, strip: strip)
    }

    private static func menuBarItemFrames(pid: pid_t) -> [CGRect]? {
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let bar = attribute(AXUIElementCreateApplication(pid), kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
            let children = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement]
        else { return nil }
        var frames: [CGRect] = []
        for child in children {
            var position = CGPoint.zero
            var size = CGSize.zero
            guard let p = attribute(child, kAXPositionAttribute), let s = attribute(child, kAXSizeAttribute),
                AXValueGetValue(p as! AXValue, .cgPoint, &position), AXValueGetValue(s as! AXValue, .cgSize, &size)
            else { return nil }
            frames.append(CGRect(origin: position, size: size))
        }
        return frames
    }
}

/// `CGWindowListCopyWindowInfo` for `NotchSystemOverlayFilter`. No Screen Recording prompt: only bounds, layer and owner are read.
enum SurfacesCGWindowList {
    static func overlayWindows() -> [NotchSystemOverlayWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return list.compactMap { info in
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds),
                let level = info[kCGWindowLayer as String] as? Int,
                let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            else { return nil }
            // Window list bounds have a top-left origin; `NotchSystemOverlayWindow.frame` is in AppKit coordinates.
            let appKitFrame = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
            return NotchSystemOverlayWindow(
                frame: appKitFrame, level: level, ownerPID: pid,
                ownerBundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                windowNumber: info[kCGWindowNumber as String] as? Int)
        }
    }
}
