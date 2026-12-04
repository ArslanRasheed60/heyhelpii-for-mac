import AppKit
import HelpiiSound
import Combine
import CoreGraphics
import CursorMotionKit
import EdgeDeckKit
import Foundation
import NotchCore
import OnboardingKit
import AppCore
import SwiftUI

// MARK: Stage Manager input

/// `HelpiiUsersFrontApp`: the last regular app other than this one that activated.
@MainActor
public final class HelpiiUsersFrontApp {
    public static let shared = HelpiiUsersFrontApp()
    public private(set) var liveApp: NSRunningApplication?
    private var observer: NSObjectProtocol?

    public init() {}

    public func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let carried = UncheckedApp(app: app)
            MainActor.assumeIsolated { self?.note(carried.app) }
        }
    }

    public func note(_ app: NSRunningApplication?, ownPID: Int32 = ProcessInfo.processInfo.processIdentifier) {
        guard let app, app.processIdentifier != ownPID, app.activationPolicy == .regular else { return }
        liveApp = app
    }

    private struct UncheckedApp: @unchecked Sendable { let app: NSRunningApplication? }
}

/// `com.apple.WindowManager` `GloballyEnabled`.
public func stageManagerGloballyEnabled() -> Bool {
    UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") ?? false
}

extension OnboardingCoordinator {
    /// Companion calls this before a screenshot on the draw step. Returns the wait; the user's app comes forward.
    public func stageManagerHandoffBeforeScreenshot() -> Double? {
        let app = HelpiiUsersFrontApp.shared.liveApp
        let wait = tour.stageManagerHandoff(
            stageManagerEnabled: platformStageManagerEnabled(), appActive: NSApp?.isActive ?? false, knowsLiveUserApp: app?.isTerminated == false)
        if wait != nil { app?.activate() }
        return wait
    }

    /// Tour lock: a tool's result during the locked steps, or nil to run the tool.
    public func toolLockResult() -> String? {
        tour.machine.isTourLocked ? OnboardingTutorialMachine.tourLockedToolResult : nil
    }

    /// The voice lane's state, for the interview page and the turn-end transition.
    func voiceChanged(from old: CompanionVoiceState, to new: CompanionVoiceState) {
        tour.interviewVoiceChanged(Self.interviewVoice(new))
        if new == .idle, old != .idle {
            // A voice turn that left a drawing on screen presented on the draw step, even if the stage loop's deadline
            // never came.
            if tour.machine.runningStep == .drawDemo, drawSnapshot().liveDrawingVisible { tour.drawDidPresent() }
            tour.turnEnded()
        }
    }

    static func interviewVoice(_ state: CompanionVoiceState) -> InterviewPageInputs.Voice {
        switch state {
        case .idle: .idle
        case .listening: .listening
        case .processing: .processing
        case .responding: .responding
        }
    }
}

// MARK: Drive host

/// The mouse and keyboard part of the drive demo. The live one posts `CGEvent`s under the user's visible consent from pressing Continue; tests record.
@MainActor
public protocol SurfacesDriveActing: AnyObject {
    func moveCursor(to point: CGPoint)
    func cursorPosition() -> CGPoint
    func click(at point: CGPoint)
    func typeCharacter(_ character: Character)
}

/// `CGEvent` based. AppKit bottom-left points in, CG top-left out. Tagged by nothing: the demo's window is this app's own.
@MainActor
public final class LiveSurfacesDriveActing: SurfacesDriveActing {
    public init() {}

    private func flip(_ point: CGPoint) -> CGPoint {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: point.x, y: height - point.y)
    }

    public func moveCursor(to point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: flip(point), mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    public func cursorPosition() -> CGPoint { NSEvent.mouseLocation }

    public func click(at point: CGPoint) {
        let location = flip(point)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
    }

    /// No key is posted.
    public func typeCharacter(_ character: Character) {}
}

@MainActor
final class SurfacesDriveHost: OnboardingDriveHost {
    private unowned let notch: NotchCoordinator
    private let sound: any SurfaceSoundPlaying
    private let features: FeatureRegistry
    private let acting: any SurfacesDriveActing
    private let quiet: () -> Bool
    private let audioBegan: () -> Int?
    private let clock: OnboardingClock
    private let overlay: () -> (any SurfacesDriveOverlaying)?

    init(
        notch: NotchCoordinator, sound: any SurfaceSoundPlaying, features: FeatureRegistry, acting: any SurfacesDriveActing, overlay: @escaping () -> (any SurfacesDriveOverlaying)? = { nil },
        quiet: @escaping () -> Bool, audioBegan: @escaping () -> Int? = { nil }, clock: OnboardingClock
    ) {
        self.audioBegan = audioBegan
        self.overlay = overlay
        self.notch = notch
        self.sound = sound
        self.features = features
        self.acting = acting
        self.quiet = quiet
        self.clock = clock
    }

    func beginTakeOverOverlay(status: String) {
        if let overlay = overlay() {
            overlay.begin(status: status)
            return
        }
        notch.ownInputs.isDriving = true
        notch.ownInputs.customStatusLabel = status
    }

    func setTakeOverStatus(_ status: String) {
        if let overlay = overlay() { overlay.update(status: status) } else { notch.ownInputs.customStatusLabel = status }
    }

    func beginInputHold() { overlay()?.beginInputHold() }

    func endTakeOverOverlay() {
        if let overlay = overlay() {
            overlay.end()
            return
        }
        notch.ownInputs.isDriving = false
        notch.ownInputs.customStatusLabel = nil
    }

    func chime(_ chime: OnboardingChime, volume: Float) {
        if let mapped = Chime(rawValue: chime.rawValue) { sound.playThroughB(mapped, volume: volume) }
    }

    func playSound(named name: String, volume: Float) { sound.playClip(named: name, volume: volume) }

    /// Waits for the line's first audio or the limit, not for its end.
    func speak(_ line: String, limit: Double) async {
        let before = audioBegan()
        features.companion?.speak(line)
        guard before != nil else { return }
        var waited = 0.0
        while waited < limit, audioBegan() == before {
            guard (try? await clock.sleep(seconds: 0.05)) != nil else { return }
            waited += 0.05
        }
    }

    func waitForVoiceIdle(limit: Double) async {
        var waited = 0.0
        var idle = 0.0
        while waited < limit, idle < 0.25 {
            idle = quiet() ? idle + 0.05 : 0
            guard (try? await clock.sleep(seconds: 0.05)) != nil else { return }
            waited += 0.05
        }
    }

    func moveCursor(to point: CGPoint) { acting.moveCursor(to: point) }
    func cursorPosition() -> CGPoint { acting.cursorPosition() }
    func click(at point: CGPoint) { acting.click(at: point) }
    func typeCharacter(_ character: Character) { acting.typeCharacter(character) }
    func rect(forTarget id: String) -> CGRect? { OnboardingDriveTargets.shared.rects[id] }
    func event(_ event: OnboardingEvent) {}
}

// MARK: Permission guide

/// Main is the largest. A sheet is another window under 0.42 of that area whose rect, inset by 18%, still meets the
/// main window; with one showing the guide hides.
public enum PermissionGuideTracker {
    public struct Window: Equatable, Sendable {
        public var ownerBundleID: String?
        public var frame: CGRect
        public var layer: Int
        public var pid: Int32
        public var windowID: UInt32
        public init(ownerBundleID: String?, frame: CGRect, layer: Int, pid: Int32 = 0, windowID: UInt32 = 0) {
            self.ownerBundleID = ownerBundleID
            self.frame = frame
            self.layer = layer
            self.pid = pid
            self.windowID = windowID
        }
    }

    /// `PermissionGuideStyle` by kind. Screen content has no guide.
    public enum Style: Equatable, Sendable {
        case dragToAllow, callout
    }

    public static func style(for kind: PermissionKind) -> Style? {
        switch kind {
        case .microphone: .callout
        case .accessibility, .screenRecording: .dragToAllow
        case .screenContent: nil
        }
    }

    public static func panelSize(_ style: Style) -> CGSize {
        style == .callout ? CGSize(width: 430, height: 84) : CGSize(width: 518, height: 112)
    }

    public static func candidates(_ windows: [Window]) -> [Window] {
        windows.filter { $0.ownerBundleID == PermissionGuideTiming.systemSettingsBundleID && $0.layer == 0 && $0.frame.width > 220 && $0.frame.height > 180 }
    }

    private static func area(_ window: Window) -> CGFloat { window.frame.width * window.frame.height }

    public static func best(_ windows: [Window]) -> Window? {
        candidates(windows).max { area($0) < area($1) }
    }

    public static func hasSheet(_ windows: [Window], over main: Window) -> Bool {
        candidates(windows).contains { other in
            guard other != main, area(other) < area(main) * 0.42 else { return false }
            return other.frame.insetBy(dx: other.frame.width * 0.18, dy: other.frame.height * 0.18).intersects(main.frame)
        }
    }

    /// Centered over the content column right of the 170 sidebar, 14 above the window's bottom edge, or at the screen
    /// recording boundary. Kept 12 inside the visible frame.
    public static func panelFrame(settings f: CGRect, visible v: CGRect, style: Style, boundary: PermissionGuideBoundary? = nil) -> CGRect {
        let size = panelSize(style)
        let x = f.minX + 170 + (max(f.width - 170, size.width) - size.width) * 0.5 - 8
        let y = boundary.map { f.maxY - $0.topOffset - size.height } ?? f.minY + 14
        return CGRect(
            x: min(max(x, v.minX + 12), v.maxX - size.width - 12), y: min(max(y, v.minY + 12), v.maxY - size.height - 12), width: size.width, height: size.height)
    }

    /// Real windows, AppKit bottom-left frames. Reading this list never prompts.
    public static func liveWindows() -> [Window] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let height = NSScreen.screens.first?.frame.height ?? 0
        return list.compactMap { entry in
            guard let bounds = entry[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            let pid = entry[kCGWindowOwnerPID as String] as? pid_t ?? 0
            let frame = CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
            return Window(
                ownerBundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, frame: frame, layer: entry[kCGWindowLayer as String] as? Int ?? 0, pid: pid,
                windowID: entry[kCGWindowNumber as String] as? UInt32 ?? 0)
        }
    }
}

/// `PermissionGuidePanel`: level 3, non-opaque, clear, tracked at 0.15 s. Panel creation behind this protocol so a test opens no window.
@MainActor
public protocol PermissionGuidePanelHosting: AnyObject {
    func show(kind: PermissionKind, frame: CGRect, onDragStarted: @escaping () -> Void, onDragCompleted: @escaping () -> Void)
    func move(to frame: CGRect)
    func hide()
}

@MainActor
public final class LivePermissionGuidePanel: PermissionGuidePanelHosting {
    private var panel: NSPanel?
    private let capture: (NSWindow) -> Void

    public init(capture: @escaping (NSWindow) -> Void) { self.capture = capture }

    public func show(kind: PermissionKind, frame: CGRect, onDragStarted: @escaping () -> Void, onDragCompleted: @escaping () -> Void) {
        let panel = panel ?? NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: PermissionGuideTiming.panelLevel)
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        capture(panel)
        panel.contentView = NSHostingView(
            rootView: PermissionGuideStripView(kind: kind, appIcon: NSApp?.applicationIconImage ?? NSImage(), appURL: Bundle.main.bundleURL, onDragStarted: onDragStarted, onDragCompleted: onDragCompleted))
        panel.setFrame(frame, display: true)
        panel.alphaValue = 0.92
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = PermissionGuideTiming.revealDelay; panel.animator().alphaValue = 1 }
        self.panel = panel
    }

    public func move(to frame: CGRect) { panel?.setFrame(frame, display: true) }

    public func hide() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = PermissionGuideTiming.hide; panel.animator().alphaValue = 0 }, completionHandler: { panel.orderOut(nil) })
    }
}

/// Where the guide sits on the Screen Recording pane: `ScreenRecordingGuideBoundary`, offsets from the window's top.
public struct PermissionGuideBoundary: Equatable, Sendable {
    public var topOffset: CGFloat
    public var dropTargetOffset: CGFloat
    public init(topOffset: CGFloat, dropTargetOffset: CGFloat) {
        self.topOffset = topOffset
        self.dropTargetOffset = dropTargetOffset
    }
}

/// SystemContext's tracker and prober, supplied by the shell. Used only for screen recording with the drag style.
@MainActor
public protocol PermissionGuideBoundaryTracking: AnyObject {
    func update(window: PermissionGuideTracker.Window)
    func isAwaitingFirstProbe(window: PermissionGuideTracker.Window) -> Bool
    func boundary(window: PermissionGuideTracker.Window) -> PermissionGuideBoundary?
    func reset()
}

/// Guide, coach and system prompt hand-off of one permission click.
@MainActor
public final class SurfacesPermissionGuide {
    /// `PendingPermissionSystemPromptHandoff`, polled at 0.15 s. Open button after 1 s, expiry after 20 s. Once
    /// Settings is front the pane opens, and 0.4 s after that the guide starts.
    public static let handoffPoll = 0.15
    public static let handoffOpenButtonReveal: TimeInterval = 1
    public static let handoffExpiry: TimeInterval = 20
    public static let handoffRetargetSettle: TimeInterval = 0.4

    private struct Handoff {
        var kind: PermissionKind
        var expiresAt: TimeInterval
        var openButtonRevealAt: TimeInterval
        var retargetedAt: TimeInterval?
    }

    private let host: any PermissionGuidePanelHosting
    private let scheduler: any CursorScheduling
    private let windows: () -> [PermissionGuideTracker.Window]
    private let visibleFrame: () -> CGRect
    private let isSettingsFrontmost: () -> Bool
    private let cursor: CursorCoordinator
    public private(set) var activeKind: PermissionKind?
    public var boundaryTracker: (any PermissionGuideBoundaryTracking)?
    private var handoff: Handoff?
    private var isShown = false
    private var tracking: (any CursorScheduledTask)?
    public var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    public init(
        host: any PermissionGuidePanelHosting, scheduler: any CursorScheduling, cursor: CursorCoordinator, windows: @escaping () -> [PermissionGuideTracker.Window],
        screenFrame: @escaping () -> CGRect, isSettingsFrontmost: @escaping () -> Bool = { true }
    ) {
        self.host = host
        self.scheduler = scheduler
        self.cursor = cursor
        self.windows = windows
        visibleFrame = screenFrame
        self.isSettingsFrontmost = isSettingsFrontmost
    }

    /// The primary button's transition.
    public func transitioned(_ transition: PermissionRequestTransition, kind: PermissionKind) {
        switch transition {
        case .promptedBySystem:
            clear()
            cursor.clearPermissionCoach()
            guard PermissionGuideTracker.style(for: kind) != nil else { return }
            let now = scheduler.now
            handoff = Handoff(kind: kind, expiresAt: now + Self.handoffExpiry, openButtonRevealAt: now + Self.handoffOpenButtonReveal)
            startTimer()
        case .openedSystemSettings:
            guard PermissionGuideTracker.style(for: kind) != nil else { return }
            track(kind)
        case .alreadyGranted, .denied, .waitingForPicker:
            clear()
        }
    }

    /// Settings came forward from the system alert: prompting becomes waitingInSettings.
    public var onSettingsOpened: (PermissionKind) -> Void = { _ in }
    /// The alert closed without Settings (20 s expiry): the row settles into Open.
    public var onHandoffExpired: (PermissionKind) -> Void = { _ in }

    public func granted(_ kind: PermissionKind) {
        if activeKind == kind || handoff?.kind == kind { clear() }
    }

    public var isOpenButtonRevealed: Bool {
        handoff.map { scheduler.now >= $0.openButtonRevealAt } ?? false
    }

    private func track(_ kind: PermissionKind) {
        handoff = nil
        activeKind = kind
        startTimer()
    }

    private func startTimer() {
        tracking?.cancel()
        tracking = scheduler.every(PermissionGuideTiming.trackingInterval) { [weak self] in self?.tick() }
    }

    /// The frontmost Settings window, or nil.
    private func snapshot() -> (main: PermissionGuideTracker.Window, hasSheet: Bool)? {
        guard isSettingsFrontmost() else { return nil }
        let all = windows()
        guard let main = PermissionGuideTracker.best(all) else { return nil }
        return (main, PermissionGuideTracker.hasSheet(all, over: main))
    }

    func tick() {
        if handoff != nil { tickHandoff(); return }
        guard let kind = activeKind, let style = PermissionGuideTracker.style(for: kind) else { return }
        guard let snapshot = snapshot(), !snapshot.hasSheet else {
            boundaryTracker?.reset()
            hideShown()
            return
        }
        let window = snapshot.main
        var boundary: PermissionGuideBoundary?
        if kind == .screenRecording, style == .dragToAllow, let tracker = boundaryTracker {
            tracker.update(window: window)
            if !isShown, tracker.isAwaitingFirstProbe(window: window) { return }
            boundary = tracker.boundary(window: window)
        }
        let panel = PermissionGuideTracker.panelFrame(settings: window.frame, visible: visibleFrame(), style: style, boundary: boundary)
        if isShown {
            host.move(to: panel)
        } else {
            isShown = true
            host.show(kind: kind, frame: panel, onDragStarted: {}, onDragCompleted: {})
            cursor.presentPermissionCoach(.forGuide(kind: kind, style: style, panel: panel, settingsFrame: window.frame, boundary: boundary))
        }
    }

    private func tickHandoff() {
        guard var pending = handoff else { return }
        let now = scheduler.now
        guard now <= pending.expiresAt else {
            clear()
            onHandoffExpired(pending.kind)
            return
        }
        guard snapshot() != nil else { return }
        guard let retargeted = pending.retargetedAt else {
            if let url = pending.kind.settingsURL.flatMap(URL.init(string:)) { openURL(url) }
            pending.retargetedAt = now
            handoff = pending
            return
        }
        if now > retargeted + Self.handoffRetargetSettle {
            onSettingsOpened(pending.kind)
            track(pending.kind)
            tick()
        }
    }

    private func hideShown() {
        guard isShown else { return }
        isShown = false
        host.hide()
        cursor.dismissPermissionCoach()
    }

    public func clear() {
        tracking?.cancel()
        tracking = nil
        activeKind = nil
        handoff = nil
        boundaryTracker?.reset()
        hideShown()
    }

    /// Quit & Reopen. Starts the wait-and-open helper, then the app quits.
    public static func relaunch(pid: Int32 = ProcessInfo.processInfo.processIdentifier, appPath: String = Bundle.main.bundlePath, run: (String, [String]) throws -> Void = { path, arguments in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
    }, quit: () -> Void = { NSApp?.terminate(nil) }) {
        guard (try? run("/bin/sh", PermissionCopy.relaunchArguments(pid: pid, appPath: appPath))) != nil else { return }
        quit()
    }
}

// MARK: Drawn tour: job cards, pills, notch showcase

/// Buttons and Clear share a row 4 apart, centered on the visible frame's middle height. If the row would come within
/// 64 of the screen's width they stack, 4 apart. Sizes are the buttons' own.
public enum TourPillLayout {
    public static let spacing: CGFloat = 4
    public static let rowMargin: CGFloat = 64

    public static func frames(sizes: [CGSize], screen: CGRect, visible: CGRect) -> [CGRect] {
        guard !sizes.isEmpty else { return [] }
        let gaps = CGFloat(sizes.count - 1) * spacing
        let rowWidth = sizes.reduce(0) { $0 + $1.width } + gaps
        let centerFromTop = screen.maxY - visible.midY
        var rects: [CGRect] = []  // Top-left, relative to the screen.
        if screen.width - rowMargin < rowWidth {
            let stackHeight = sizes.reduce(0) { $0 + $1.height } + gaps
            var center = centerFromTop - stackHeight / 2 + sizes[0].height / 2
            for size in sizes {
                rects.append(CGRect(x: screen.width / 2 - size.width / 2, y: center - size.height / 2, width: size.width, height: size.height))
                center += size.height + spacing
            }
        } else {
            var x = screen.width / 2 - rowWidth / 2
            for size in sizes {
                rects.append(CGRect(x: x, y: centerFromTop - size.height / 2, width: size.width, height: size.height))
                x += size.width + spacing
            }
        }
        return rects.map { CGRect(x: screen.minX + $0.minX, y: screen.maxY - $0.maxY, width: $0.width, height: $0.height) }
    }
}

/// Panels of the tour, separated so a test opens no window.
@MainActor
public protocol TourPanelHosting: AnyObject {
    func showCard(key: String, job: TourJob, origin: CGPoint, hostSize: CGSize, reduceMotion: Bool, onClick: @escaping () -> Void)
    func showStarting(key: String)
    func tuckCards(keys: [String])
    func fadeCards(keys: [String])
    func showPills(_ pills: [TourNextQuestion], onTap: @escaping (Int) -> Void, onClear: @escaping () -> Void)
    func hidePills()
    func toast(_ text: String)
}

/// `HelpiiTourJobCards`, pills and showcase as one state machine. JS roles enter through `handle(_:)`.
@MainActor
public final class SurfacesTourDirector {
    public enum Role: Equatable {
        case job(TourJob)
        case tuck
        case asks([TourNextQuestion])
        case notch
        case fade
    }

    public private(set) var deck = TourJobDeck()
    public private(set) var isRunning = false
    public private(set) var showcaseOpen = false
    private let host: any TourPanelHosting
    private let sound: any SurfaceSoundPlaying
    private let scheduler: any CursorScheduling
    private let now: () -> Date
    private let reduceMotion: () -> Bool
    private let visibleFrame: () -> CGRect
    private let cardSize = TopArcLayout.cardSize
    private var pillTimer: (any CursorScheduledTask)?
    private var tuckWork: [any CursorScheduledTask] = []
    private var pendingStarts: [any CursorScheduledTask] = []
    public var startJob: (TourJob) -> Void = { _ in }
    public var moveToSuggestions: ([TourJob]) -> Void = { _ in }
    public var sendPillText: (TourNextQuestion) -> Void = { _ in }
    public var openNotchHome: (Bool) -> Void = { _ in }
    /// 25 while the showcase is up, 999 again at its end.
    public var canvasTourLevel: (Bool) -> Void = { _ in }
    public var fadeDrawing: () -> Void = {}
    public var edgeShowcase: (Bool) -> Void = { _ in }

    public init(
        host: any TourPanelHosting, sound: any SurfaceSoundPlaying, scheduler: any CursorScheduling, now: @escaping () -> Date, reduceMotion: @escaping () -> Bool,
        visibleFrame: @escaping () -> CGRect
    ) {
        self.host = host
        self.sound = sound
        self.scheduler = scheduler
        self.now = now
        self.reduceMotion = reduceMotion
        self.visibleFrame = visibleFrame
    }

    public func begin() {
        deck = TourJobDeck()
        isRunning = true
    }

    /// Roles are refused outside a tour or morning.
    @discardableResult
    public func handle(_ role: Role) -> String? {
        guard isRunning else { return " not run: neither a tour nor a morning is in progress" }
        switch role {
        case .job(let job): place(job)
        case .tuck: tuck()
        case .asks(let pills): showPills(pills)
        case .notch: openShowcase()
        case .fade:
            closeShowcase(reason: "fade_away")
            fadeDrawing()
        }
        return nil
    }

    private func place(_ job: TourJob) {
        let index = deck.place(job)
        let origin = TourCardLayout.origin(index: index, cardSize: cardSize, visibleFrame: visibleFrame())
        host.showCard(
            key: job.key, job: job, origin: origin, hostSize: TourCardLayout.hostedSize(cardSize: cardSize), reduceMotion: reduceMotion(),
            onClick: { [weak self] in self?.clicked(job) })
        if !reduceMotion() { sound.playClip(named: "paper-place", volume: 0.35) }
    }

    func clicked(_ job: TourJob) {
        if isRunning {
            if deck.clickDuringTour(key: job.key, now: now()) { showToast(DrawnTourTiming.cardToast) }
            return
        }
        guard deck.start(key: job.key) else { return }
        sound.play(.textSend, volume: 0.35)
        host.showStarting(key: job.key)
        pendingStarts.append(scheduler.after(TourCardLayout.startDelay) { [weak self] in self?.startJob(job) })
    }

    /// `tourtuck`: tuck the shown cards, keep them for the end, park the unstarted ones.
    private func tuck() {
        tuckShown { [weak self] jobs in
            guard let self else { return }
            self.park(self.deck.tuckedByRole(jobs))
        }
    }

    /// Nothing shown: no sound, no wait.
    private func tuckShown(then done: @escaping ([TourJob]) -> Void) {
        let jobs = deck.takeShownForTuck()
        guard !jobs.isEmpty else { return done([]) }
        sound.playClip(named: "whoosh", volume: DrawnTourTiming.tuckWhooshVolume)
        for (index, job) in jobs.enumerated() {
            let delay = DrawnTourTiming.tuckStagger * Double(index)
            if index == 0 {
                host.tuckCards(keys: [job.key])
            } else {
                tuckWork.append(scheduler.after(delay) { [weak self] in self?.host.tuckCards(keys: [job.key]) })
            }
        }
        let settle = DrawnTourTiming.tuckStagger * Double(jobs.count - 1) + DrawnTourTiming.tuckSettle
        tuckWork.append(scheduler.after(settle) { [weak self] in
            guard let self else { return }
            self.tuckWork = []
            self.sound.play(.textReceive, volume: DrawnTourTiming.tuckChimeVolume)
            done(jobs)
        })
    }

    private func park(_ jobs: [TourJob]) {
        let parked = deck.park(jobs)
        if !parked.isEmpty { moveToSuggestions(parked) }
    }

    /// The toast is the cursor's stream bubble for 2 s, not a panel of its own.
    public var cursorBubble: ((String, TimeInterval) -> Void)?

    /// A click on the notch during the tour, 4 s throttle.
    public func notchClicked() {
        guard isRunning, deck.allowToast(now: now()) else { return }
        showToast(DrawnTourTiming.notchToast)
    }

    private func showToast(_ text: String) {
        if let cursorBubble { cursorBubble(text, DrawnTourTiming.toastDuration) } else { host.toast(text) }
    }

    private func showPills(_ pills: [TourNextQuestion]) {
        host.showPills(
            pills,
            onTap: { [weak self] index in
                guard let self, pills.indices.contains(index) else { return }
                self.sendPillText(pills[index])
                self.clearPills()
            },
            onClear: { [weak self] in self?.clearPills() })
        for index in pills.indices {
            _ = scheduler.after(DrawnTourTiming.pillStagger * Double(index)) { [weak self] in
                self?.sound.playClip(named: "badge-pop", volume: 0.55)
                self?.sound.playClip(named: "sparkle", volume: 0.35)
            }
        }
        pillTimer?.cancel()
        pillTimer = scheduler.after(DrawnTourTiming.pillTimeout) { [weak self] in self?.clearPills() }
    }

    private func clearPills() {
        pillTimer?.cancel()
        pillTimer = nil
        host.hidePills()
    }

    private func openShowcase() {
        guard !showcaseOpen else { return }
        showcaseOpen = true
        canvasTourLevel(true)
        openNotchHome(true)
        edgeShowcase(true)
        sound.play(.textOpen, volume: 0.30)
    }

    private func closeShowcase(reason: String) {
        guard showcaseOpen else { return }
        showcaseOpen = false
        canvasTourLevel(false)
        openNotchHome(false)
        edgeShowcase(false)
    }

    /// The drawn tour's wait loop ended: the showcase closes with reason `tour_end`, then the cards still up are tucked
    /// and everything tucked this tour that was neither started nor parked is parked. `done` runs once that tuck is
    /// over; the loop awaits it before going on. The 125 s park that leaves cards up is the morning brief's, not
    /// the tour's.
    public func end(done: @escaping () -> Void = {}) {
        guard isRunning else { return done() }
        isRunning = false
        closeShowcase(reason: "tour_end")
        clearPills()
        tuckShown { [weak self] jobs in
            guard let self else { return done() }
            self.park(self.deck.tuckedAtTourEnd(jobs))
            self.lastParkedCount = self.deck.finishTourEndPark()
            done()
        }
    }

    /// `cards_parked` `count` of the last tour end. Kept for the log and tests.
    public private(set) var lastParkedCount = 0

    /// `tourjob, tourtuck, tourasks, tournotch, tourfade`. Payload is the mark's JSON.
    public static func role(name: String, json: String?) -> Role? {
        let data = (json ?? "").data(using: .utf8) ?? Data()
        switch name {
        case "tourjob": return (try? JSONDecoder().decode(TourJob.self, from: data)).map(Role.job)
        case "tourtuck": return .tuck
        case "tourasks": return (try? JSONDecoder().decode([TourNextQuestion].self, from: data)).map(Role.asks)
        case "tournotch": return .notch
        case "tourfade": return .fade
        default: return nil
        }
    }
}

/// Level 999 card panels, first-click hosting, spring drop, and `ScreenDrawingActionButton`-shaped pills. No window until a role arrives.
@MainActor
public final class LiveTourPanels: TourPanelHosting {
    private final class FirstClickHosting<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private var cards: [String: NSPanel] = [:]
    private var pillPanels: [NSPanel] = []
    private let capture: (NSWindow) -> Void
    private let screen: () -> NSScreen?
    private let makeContent: (TourJob) -> HelpiiArcCardContent

    public init(capture: @escaping (NSWindow) -> Void, screen: @escaping () -> NSScreen? = { NSScreen.main }, makeContent: @escaping (TourJob) -> HelpiiArcCardContent) {
        self.capture = capture
        self.screen = screen
        self.makeContent = makeContent
    }

    private func panel(frame: CGRect, level: Int) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: level)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        capture(panel)
        return panel
    }

    public func showCard(key: String, job: TourJob, origin: CGPoint, hostSize: CGSize, reduceMotion: Bool, onClick: @escaping () -> Void) {
        let frame = CGRect(origin: CGPoint(x: origin.x - TourCardLayout.hostPadding / 2, y: origin.y - TourCardLayout.hostPadding / 2), size: hostSize)
        let card = panel(frame: frame, level: TourCardLayout.windowLevel)
        var content = makeContent(job)
        content.isTourPlaceholder = true
        let root = Button(action: onClick) {
            HelpiiArcCard(content: content, isLive: false, showsCover: false)
                .scaleEffect(TourCardLayout.cardScale)
                .frame(width: hostSize.width, height: hostSize.height)
        }
        .buttonStyle(.plain)
        card.contentView = FirstClickHosting(rootView: root)
        card.alphaValue = 0
        card.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = TourCardLayout.appearDuration; card.animator().alphaValue = 1 }
        if !reduceMotion, let layer = card.contentView?.layer {
            let drop = CASpringAnimation(keyPath: "transform")
            var from = CATransform3DMakeScale(TourCardLayout.dropFromScale, TourCardLayout.dropFromScale, 1)
            from = CATransform3DTranslate(from, 0, TourCardLayout.dropFromY, 0)
            drop.fromValue = NSValue(caTransform3D: from)
            drop.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            drop.damping = TourCardLayout.dropDamping
            drop.stiffness = TourCardLayout.dropStiffness
            drop.duration = drop.settlingDuration
            layer.add(drop, forKey: "drop")
        }
        cards[key] = card
    }

    public func showStarting(key: String) {
        guard let view = cards[key]?.contentView else { return }
        let pill = NSHostingView(
            rootView: HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(TourCardLayout.startingLabel).font(.system(size: 12.5))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Capsule().fill(.black.opacity(0.78)))
            .foregroundStyle(.white))
        pill.frame = view.bounds
        view.addSubview(pill)
    }

    public func tuckCards(keys: [String]) {
        for key in keys {
            guard let card = cards.removeValue(forKey: key) else { continue }
            let target = card.frame.offsetBy(dx: 60, dy: 60).insetBy(dx: card.frame.width * 0.3, dy: card.frame.height * 0.3)
            NSAnimationContext.runAnimationGroup({
                $0.duration = 0.3
                card.animator().setFrame(target, display: true)
                card.animator().alphaValue = 0
            }, completionHandler: { card.orderOut(nil) })
        }
    }

    public func fadeCards(keys: [String]) {
        for key in keys {
            guard let card = cards.removeValue(forKey: key) else { continue }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; card.animator().alphaValue = 0 }, completionHandler: { card.orderOut(nil) })
        }
    }

    public func showPills(_ pills: [TourNextQuestion], onTap: @escaping (Int) -> Void, onClear: @escaping () -> Void) {
        hidePills()
        guard let screen = screen() else { return }
        var views = pills.enumerated().map { index, pill in FirstClickHosting(rootView: TourPillView(title: pill.text) { onTap(index) }) as NSView }
        views.append(FirstClickHosting(rootView: TourPillView(title: "Clear", action: onClear)))
        let frames = TourPillLayout.frames(sizes: views.map(\.fittingSize), screen: screen.frame, visible: screen.visibleFrame)
        for (view, frame) in zip(views, frames) {
            let panel = panel(frame: frame, level: TourCardLayout.windowLevel)
            panel.contentView = view
            panel.orderFrontRegardless()
            pillPanels.append(panel)
        }
    }

    public func hidePills() {
        pillPanels.forEach { $0.orderOut(nil) }
        pillPanels = []
    }

    /// Toast above the first card, 2 s.
    public func toast(_ text: String) {
        guard let anchor = cards.values.first else { return }
        let toast = panel(frame: CGRect(x: anchor.frame.minX, y: anchor.frame.maxY + 6, width: anchor.frame.width, height: 30), level: TourCardLayout.windowLevel)
        toast.contentView = NSHostingView(rootView: TourPillView(title: text) {})
        toast.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + DrawnTourTiming.toastDuration) { toast.orderOut(nil) }
    }
}

private struct TourPillView: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(.white.opacity(0.96))).foregroundStyle(.black)
        }
        .buttonStyle(.plain)
    }
}
