import Foundation

/// The updater. Sparkle only after stable signing and only with a feed the user owns.
@MainActor
public protocol UpdateController: AnyObject {
    var hasFeed: Bool { get }
    var isSessionInProgress: Bool { get }
    /// `NSApp.activate`, then the standard check window.
    func openStandardUI()
    func checkForUpdateInformation()
}

/// Default without a feed. The row shows `You're on <version>.` and no button.
@MainActor
public final class NoFeedUpdateController: UpdateController {
    public init() {}
    public var hasFeed: Bool { false }
    public var isSessionInProgress: Bool { false }
    public func openStandardUI() {}
    public func checkForUpdateInformation() {}
}

@MainActor
public protocol UpdateModelHost: AnyObject {
    var isCompatibilityModeActive: Bool { get }
    var isOverlayVisible: Bool { get }
    func showOverlayOnAllScreens()
    /// Cursor bubble line, no speech.
    func showCursorBubble(_ text: String)
    /// `helpiiShowPanel`, asked for when an update becomes ready.
    func requestShowPanel()
    func publishAppUpdatedNotice(version: String)
    var isOnboarded: Bool { get }
    var allPermissionsGranted: Bool { get }
    /// Conditions without `secondsSinceHeyHelpiiWasLastBusy`; the model fills that in.
    func idleInstallConditions() async -> IdleUpdateInstallConditions
}

/// Delegate callbacks map to the `updater…` methods.
@MainActor
public final class UpdateModel {
    public static let upToDateResetSeconds = 10.0
    public static let updatedNoticeDelaySeconds = 3.0
    public static let idleSurface = "idle_auto"

    public private(set) var state = ManualUpdateCheckState.idle
    public private(set) var updateReadyToInstall = false
    public private(set) var availableVersion: String?
    public private(set) var deferredVersion: String?
    public private(set) var isProbeInFlight = false
    public private(set) var probeFoundUpdate = false
    public private(set) var lastLoggedDecision: IdleUpdateInstallDecision?
    public private(set) var lastBusyAt: Date?

    public var isUpdateKnown: Bool { updateReadyToInstall || deferredVersion != nil }

    private let controller: UpdateController?
    private weak var host: UpdateModelHost?
    private let pending: PendingUpdateKeys
    private let defaults: UserDefaults
    private let currentVersion: () -> String
    private let clock: SystemClock
    private let log: ContextLog
    private var installHandler: (() -> Void)?
    private var isMonitorArmed = false
    var resetTask: Task<Void, Never>?
    var monitorTask: Task<Void, Never>?
    var noticeTask: Task<Void, Never>?

    public init(controller: UpdateController?, host: UpdateModelHost, defaults: UserDefaults,
                currentVersion: @escaping () -> String, clock: SystemClock, log: @escaping ContextLog = SystemContextLog.none) {
        self.controller = controller
        self.host = host
        self.defaults = defaults
        pending = PendingUpdateKeys(defaults: defaults)
        self.currentVersion = currentVersion
        self.clock = clock
        self.log = log
    }

    // MARK: Manual

    public func startManualCheck() {
        guard let controller, controller.hasFeed else {
            state = .failed // no-controller branch; the no-feed row hides this state
            return
        }
        resetTask?.cancel()
        state = .checking
        probeFoundUpdate = false
        if controller.isSessionInProgress || isUpdateKnown {
            controller.openStandardUI()
        } else {
            isProbeInFlight = true
            controller.checkForUpdateInformation()
        }
    }

    /// Every effect is inside the `checking` guard.
    public func updaterFoundValidUpdate(displayVersion: String) {
        guard state == .checking else { return }
        if isProbeInFlight { probeFoundUpdate = true }
        state = .foundUpdate
        recordFound(displayVersion)
    }

    public func updaterDidNotFindUpdate() {
        if state == .checking {
            state = .upToDate
            resetTask = Task { @MainActor [weak self, clock] in
                do { try await clock.sleep(seconds: Self.upToDateResetSeconds) } catch { return }
                if self?.state == .upToDate { self?.state = .idle }
            }
        }
        clearReminder()
    }

    public func updaterAborted() {
        if state == .checking { state = .failed }
        clearReminder()
    }

    /// `didFinishUpdateCycle`. `errorCode` 1001 is not a failure. Only check type 2 (update information) calls this.
    public func updateInformationCycleFinished(errorCode: Int?) {
        if let errorCode, errorCode != 1001, state == .checking { state = .failed }
        endProbe()
    }

    /// Scheduled UI not handled and not user initiated: record a deferred reminder.
    public func recordDeferredScheduledUpdate(displayVersion: String) { recordFound(displayVersion) }
    public func userAttentionReceivedOrSessionFinished() { clearReminder() }

    private func recordFound(_ version: String) {
        availableVersion = version
        if !updateReadyToInstall { deferredVersion = version }
    }

    private func clearReminder() {
        deferredVersion = nil
        if !updateReadyToInstall { availableVersion = nil }
    }

    private func endProbe() {
        guard isProbeInFlight else { return }
        isProbeInFlight = false
        if probeFoundUpdate {
            probeFoundUpdate = false
            controller?.openStandardUI()
            return
        }
        guard let host, !host.isCompatibilityModeActive else { return }
        let line: String
        switch state {
        case .upToDate: line = UpdateCopy.upToDateLine(version: currentVersion())
        case .failed: line = UpdateCopy.failedLine
        default: return
        }
        if !host.isOverlayVisible { host.showOverlayOnAllScreens() }
        host.showCursorBubble(line)
    }

    // MARK: Ready and

    public func updateReady(displayVersion: String, install: @escaping () -> Void) {
        availableVersion = displayVersion
        deferredVersion = nil
        updateReadyToInstall = true
        installHandler = install
        pending.write(from: currentVersion(), to: displayVersion, now: clock.now())
        armIdleInstall()
        host?.requestShowPanel()
    }

    public func install(surface: String) {
        guard let installHandler else { return }
        log("IdleUpdateInstall", "update_install_clicked from=\(currentVersion()) to=\(availableVersion ?? "unknown") surface=\(surface)")
        pending.write(from: currentVersion(), to: availableVersion ?? "unknown", now: clock.now())
        installHandler()
    }

    // MARK: After

    /// Early in launch. After 3 s, only if onboarded and all permissions are granted, publishes the update notice.
    public func runPostUpdateLaunchStep() {
        guard let completed = pending.consumeOnLaunch(currentVersion: currentVersion()) else { return }
        log("IdleUpdateInstall", "update_install_completed from=\(completed.from) to=\(completed.current)")
        noticeTask = Task { @MainActor [weak self, clock] in
            do { try await clock.sleep(seconds: Self.updatedNoticeDelaySeconds) } catch { return }
            guard let host = self?.host, host.isOnboarded, host.allPermissionsGranted else { return }
            host.publishAppUpdatedNotice(version: completed.current)
        }
    }

    // MARK: Idle

    private func armIdleInstall() {
        guard !isMonitorArmed else { return }
        isMonitorArmed = true
        lastBusyAt = clock.now()
        lastLoggedDecision = nil
        let quiet = quietSeconds
        log("IdleUpdateInstall", "Idle install scheduled: runs once HeyHelpii has been idle for \(quiet)s")
        startMonitor(immediate: false)
    }

    public var quietSeconds: Double {
        IdleUpdatePolicy.quietSeconds(debugValue: defaults.double(forKey: IdleUpdatePolicy.quietDefaultsKey))
    }

    /// Any change on the busy publishers.
    public func noteBusyChange() {
        if isMonitorArmed { lastBusyAt = clock.now() }
    }

    /// `NSWorkspaceDidWakeNotification`: first evaluation runs at once.
    public func systemDidWake() {
        guard isMonitorArmed, updateReadyToInstall else { return }
        startMonitor(immediate: true)
    }

    private func startMonitor(immediate: Bool) {
        monitorTask?.cancel()
        monitorTask = Task { @MainActor [weak self] in await self?.runMonitor(immediate: immediate) }
    }

    private func runMonitor(immediate: Bool) async {
        let interval = IdleUpdatePolicy.pollInterval(quiet: quietSeconds)
        do {
            if !immediate { try await clock.sleep(seconds: interval) }
            while !Task.isCancelled, updateReadyToInstall {
                if await evaluate(phase: "check") == .install {
                    try await clock.sleep(seconds: IdleUpdatePolicy.confirmDelaySeconds)
                    guard !Task.isCancelled, updateReadyToInstall else { return }
                    if await evaluate(phase: "confirm") == .install {
                        guard !Task.isCancelled, updateReadyToInstall else { return }
                        log("IdleUpdateInstall", "Idle install: starting the install")
                        install(surface: Self.idleSurface)
                        return
                    }
                }
                try await clock.sleep(seconds: interval)
            }
        } catch {
            return // sleep errors end the loop
        }
    }

    private func evaluate(phase: String) async -> IdleUpdateInstallDecision {
        guard let host else { return .wait(.recentlyBusy) }
        let now = clock.now()
        var conditions = await host.idleInstallConditions()
        conditions.secondsSinceHeyHelpiiWasLastBusy = now.timeIntervalSince(lastBusyAt ?? now)
        let decision = IdleUpdatePolicy.decide(conditions, quiet: quietSeconds)
        if case .wait(let reason) = decision, reason.resetsBusyClock { lastBusyAt = now }
        if phase != "check" || decision != lastLoggedDecision {
            log("IdleUpdateInstall", "Idle auto-install \(phase): \(decision.logText) quietFor=\(conditions.secondsSinceHeyHelpiiWasLastBusy)s agents=\(conditions.activeAgentTaskCount) call=\(conditions.isOnACall) fullscreen=\(conditions.isFrontmostAppFullscreen)")
        }
        lastLoggedDecision = decision
        return decision
    }
}
