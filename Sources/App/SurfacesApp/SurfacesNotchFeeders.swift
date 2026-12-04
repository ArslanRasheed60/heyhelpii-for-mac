import AppKit
import ApplicationServices
import SystemContext
import CursorLayers
import CursorMotionKit
import NotchChatUI
import NotchCore
import AppCore
import EdgeDeckKit
import PortraitsKit
import SwiftUI

/// Buttons of notices whose owner lives in another feature. Connected by the shell; defaults do nothing and the surface clears itself.
@MainActor
public struct SurfacesNoticeActions {
    public var removeLearnedWord: (String) -> Void = { _ in }
    public var dismissMeeting: () -> Void = {}
    /// The controller's tap, returning the URL to open.
    public var joinMeeting: () -> URL? = { nil }
    public var dismissSpotifyTip: () -> Void = {}
    public var activateLearning: () -> Void = {}
    public var dismissLearning: () -> Void = {}
    public var morningPrimary: () -> Void = {}
    public var morningSecondary: () -> Void = {}
    public var morningShown: () -> Void = {}
    public var prepareMorning: () -> Void = {}
    public var restoreOutputVolume: () -> Void = {}
    public var pinnedSkillFace: (Int) -> AnyView? = { _ in nil }
    public var openUpdate: (String) -> Void = { _ in }
    /// The update card's file preview: open that file.
    public var updateOpenPreview: (_ railKey: String, _ path: String) -> Void = { _, _ in }
    /// The update card's ready button: open what the work made.
    public var updateOpenReady: (_ railKey: String) -> Void = { _ in }
    /// An answer button on the update card's request row.
    public var updateRequest: (_ railKey: String, _ request: HelpiiCardFooterRequest, _ title: String) -> Void = { _, _, _ in }
    public var updateButton: (String) -> Void = { _ in }
    public var holdKeysLabel: () -> String = { "Control + Option" }
    public var firstName: () -> String? = { nil }
    public var thumbnail: (String) -> NSImage? = { _ in nil }

    public init() {}

    public static let documentAccessTitle = "This document is off-limits to HeyHelpii"
    public static let documentAccessDontShowKey = "helpii.documentAccess.noticeSuppressed.v1"
    public static let documentAccessShowCountKey = "helpii.documentAccess.noticeShowCount.v1"
    public static let filesAndFoldersSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
}

/// The folder a denied document lives in, in the notice's subtitle.
public enum SurfacesDocumentAccess {
    /// The first home folder, in this order, the path starts with.
    public static func folderName(path: String, home: String = NSHomeDirectory()) -> String? {
        let folders = [("/Documents/", "Documents"), ("/Downloads/", "Downloads"), ("/Desktop/", "Desktop"), ("/Library/Mobile Documents/", "iCloud Drive")]
        return folders.first { path.hasPrefix(home + $0.0) }?.1
    }

    public static func subtitle(path: String, home: String = NSHomeDirectory()) -> String {
        folderName(path: path, home: home).map { "Let HeyHelpii into your \($0) folder" } ?? "Let HeyHelpii into this file's folder"
    }
}

extension NotchCoordinator {
    /// False when suppressed; true while one already shows (nothing counted); otherwise counts the showing, with "Don't
    /// show again" from the second on, and true. The turn leaves the refusal out of the model's notes on false.
    @discardableResult
    public func presentDocumentAccessDenied(filePath: String) -> Bool {
        let defaults = environment.defaults
        guard !defaults.bool(forKey: SurfacesNoticeActions.documentAccessDontShowKey) else { return false }
        guard ownInputs.documentNotice == nil else { return true }
        let count = defaults.integer(forKey: SurfacesNoticeActions.documentAccessShowCountKey) + 1
        defaults.set(count, forKey: SurfacesNoticeActions.documentAccessShowCountKey)
        ownInputs.documentNotice = NotchDocumentAccessNotice(subtitle: SurfacesDocumentAccess.subtitle(path: filePath), showsDontShowAgain: count > 1)
        return true
    }

    /// Keeps NotchUI's published meeting action and link in step with the notice.
    func syncNoticeImages() {
        if notices.meetingActionKind != ownInputs.meetingActionKind { notices.meetingActionKind = ownInputs.meetingActionKind }
        if notices.meetingURLString != ownInputs.meetingURLString { notices.meetingURLString = ownInputs.meetingURLString }
    }

    // MARK: Update queue

    /// Any job transition that the shell reports. Queues behind a showing card, per `HelpiiNotchUpdates`.
    public func presentUpdate(_ card: NotchUpdateCard) {
        let now = platform.now()
        updateCards[card.railKey] = card
        updates.present(HelpiiNotchUpdateSummary(railKey: card.railKey, kind: card.kind), now: now)
        syncUpdateTimer()
        refresh()
    }

    /// By the deck's red button.
    public func dismissUpdate(railKey: String) {
        updates.removeWaiting(railKey: railKey)
        if updates.current?.railKey == railKey { dismissCurrentUpdate() }
    }

    public func dismissCurrentUpdate() {
        let now = platform.now()
        updates.dismissCurrent(now: now)
        syncUpdateTimer()
        refresh()
        // The next card arrives after a hop to main.
        _ = platform.scheduler.after(0) { [weak self] in self?.advanceUpdates() }
    }

    func advanceUpdates() {
        updates.advance(now: platform.now())
        syncUpdateTimer()
        refresh()
    }

    private func syncUpdateTimer() {
        guard updates.hasTimer else {
            updateTick?.cancel()
            updateTick = nil
            return
        }
        guard updateTick == nil else { return }
        updateTick = platform.scheduler.every(HelpiiNotchUpdates.tickInterval) { [weak self] in self?.tickUpdates() }
    }

    func tickUpdates() {
        let now = platform.now()
        if case .helpiiUpdate? = shell.presenter.presentation.liveEvent { updates.isShowing = true } else { updates.isShowing = false }
        // The countdown waits while the pointer is over the notch (the presenter's hover, not the card's own).
        updates.isHovered = notchHoverProbe?() ?? shell.presenter.hoveredOverNotch
        switch updates.tick(now: now) {
        case .autoClosed:
            syncUpdateTimer()
            refresh()
            _ = platform.scheduler.after(0) { [weak self] in self?.advanceUpdates() }
        case .published:
            objectWillChange.send()
        case .none:
            break
        }
    }

    /// The update card's buttons: each opens its thing and puts the card away. Full report dismisses first, then opens
    /// the reply in the notch (the shell marks the job seen and falls back to its window).
    func updateCardActions(railKey: String, card: NotchUpdateCard) -> NotchUpdateCardActions {
        var actions = NotchUpdateCardActions()
        actions.openPreview = { [weak self] in
            guard let self, let path = card.previewPaths.first else { return }
            self.noticeActions.updateOpenPreview(railKey, path)
            self.dismissCurrentUpdate()
        }
        actions.openReady = { [weak self] in
            self?.noticeActions.updateOpenReady(railKey)
            self?.dismissCurrentUpdate()
        }
        actions.fullReport = { [weak self] in
            self?.dismissCurrentUpdate()
            self?.noticeActions.openUpdate(railKey)
        }
        actions.request = { [weak self] request, title in self?.noticeActions.updateRequest(railKey, request, title) }
        actions.dismiss = { [weak self] in self?.dismissCurrentUpdate() }
        return actions
    }

    func updateCardView(railKey: String, top: CGFloat) -> AnyView? {
        guard let card = updateCards[railKey] else { return nil }
        let block = NotchUpdateCardSizing(kind: card.kind, bodyText: card.sizingBodyText, hasPreview: !card.previewPaths.isEmpty).block(measuring: platform.measuring)
        let actions = updateCardActions(railKey: railKey, card: card)
        return AnyView(
            HelpiiNotchUpdateSurfaceView(
                card: card, top: top, remaining: updates.remaining, blockHeight: block,
                thumbnail: { [weak self] in self?.noticeActions.thumbnail($0) }, actions: actions))
    }

    // MARK: Peek

    func defaultPeekHome() -> AnyView {
        let now = platform.now()
        let hour = Calendar.current.component(.hour, from: now)
        return AnyView(
            SurfacesPeekHomeView(
                title: SurfacesHomeGreeting.title(hour: hour, firstName: noticeActions.firstName()),
                subtitle: SurfacesHomeGreeting.subtitle(
                    working: peek.homeWorkingCount, needsYou: peek.homeNeedsYouCount, holdKeys: noticeActions.holdKeysLabel())))
    }
}

/// The Dock's child identifiers, the Mission Control probe. Nil when Accessibility is unavailable or a read fails.
/// Reads never prompt.
public func liveDockChildIdentifiers() -> [String?]? {
    guard AXIsProcessTrusted(), let dock = NSRunningApplication.runningApplications(withBundleIdentifier: HelpiiMissionControlWatch.dockBundleIdentifier).first else { return nil }
    let element = AXUIElementCreateApplication(dock.processIdentifier)
    AXUIElementSetMessagingTimeout(element, Float(HelpiiMissionControlWatch.axTimeout))
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success, let children = value as? [AXUIElement] else { return nil }
    return dockIdentifiers(from: children.map { child -> DockChildIdentifierRead in
        var identifier: CFTypeRef?
        switch AXUIElementCopyAttributeValue(child, kAXIdentifierAttribute as CFString, &identifier) {
        case .success: return (identifier as? String).map(DockChildIdentifierRead.identifier) ?? .failure
        case .noValue, .attributeUnsupported: return .ignored
        default: return .failure
        }
    })
}

/// No value and unsupported are skipped; any other failure reads unknown, unless `mc` was seen.
func dockIdentifiers(from reads: [DockChildIdentifierRead]) -> [String?]? {
    switch MissionControlClassifier.classify(reads) {
    case .unknown: return nil
    case .open, .closed:
        return reads.map { if case .identifier(let name) = $0 { name } else { nil } }
    }
}

extension SurfacesFeature {
    /// An own window that loses visibility starts one watch. Installed by `start()` on the live platform.
    func observeOcclusionForMissionControl() {
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow, !window.occlusionState.contains(.visible) else { return }
            MainActor.assumeIsolated { self?.beginMissionControlWatch() }
        }
    }

    public func beginMissionControlWatch() {
        guard missionWatch == nil else { return }
        missionWatch = HelpiiMissionControlWatchRun(watch: HelpiiMissionControlWatch(startedAt: platform.now()), task: platform.scheduler.every(HelpiiMissionControlWatch.pollInterval) { [weak self] in
            self?.pollMissionControl()
        })
    }

    func pollMissionControl() {
        guard var run = missionWatch else { return }
        let state = HelpiiMissionControlWatch.probeState(dockChildIdentifiers: platform.dockChildIdentifiers())
        let result = run.watch.observe(state, now: platform.now())
        if result.yieldOn { setPickerYield(.missionControl, active: true) }
        if case .stop = result.step {
            run.task.cancel()
            missionWatch = nil
            setPickerYield(.missionControl, active: false)
        } else {
            missionWatch = run
        }
    }
}

struct HelpiiMissionControlWatchRun {
    var watch: HelpiiMissionControlWatch
    var task: any CursorScheduledTask
}
