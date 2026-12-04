import Foundation

/// Secure commerce and screenshot compatibility modes.
@MainActor
public final class CompatibilityModes {
    public static let exitPollSeconds = 0.18
    public static let minimumSinceStart = 0.75
    public static let minimumSinceSignal = 0.65
    public static let hardTimeoutSeconds = 60.0
    public static let reentryBlockSeconds = 60.0
    public static let entryPollSeconds = 30.0

    public private(set) var isSecureCommerceActive = false
    public private(set) var isSystemCaptureActive = false
    public private(set) var forceExitedDate: Date?
    public private(set) var didObserveToolActivity = false
    public private(set) var mayExitAfterUserInput = false

    public var isAnyActive: Bool { isSecureCommerceActive || isSystemCaptureActive }

    private weak var host: CompatibilityHost?
    private let environment: ScreenshotEnvironment
    private let captureUI: CaptureUIReading
    private let events: WorkspaceEventSource
    private let clock: SystemClock
    private let log: ContextLog

    private var commerceToken: AnyObject?
    private var captureToken: AnyObject?
    private var wasOverlayVisibleBeforeCommerce = false

    private var wasOverlayVisibleBeforeCapture = false
    private var startDate: Date?
    private var lastSignal: Date?
    var exitPoll: Task<Void, Never>?
    var hardTimeout: Task<Void, Never>?
    var entryPoll: Task<Void, Never>?

    private var wasIntroVideoVisible = false
    private var shouldResumeIntroVideo = false
    public private(set) var shouldPreserveIntroVideoDuringOverlayTeardown = false

    public init(host: CompatibilityHost, environment: ScreenshotEnvironment, captureUI: CaptureUIReading,
                events: WorkspaceEventSource, clock: SystemClock, log: @escaping ContextLog = SystemContextLog.none) {
        self.host = host
        self.environment = environment
        self.captureUI = captureUI
        self.events = events
        self.clock = clock
        self.log = log
    }

    // MARK: Lifecycle

    /// `CM.start` order: commerce observer, screenshot observers and entry poll, then the toggle pass.
    public func start() {
        resetCommerce()
        commerceToken = events.addObservers(WorkspaceHandlers(activated: { [weak self] app in
            self?.handleCommerceFrontmost(app)
        }))
        handleCommerceFrontmost(environment.frontmostApplication)

        resetCapture()
        captureToken = events.addObservers(WorkspaceHandlers(
            activated: { [weak self] in self?.toolActivated($0) },
            launched: { [weak self] in self?.toolLaunched($0) },
            terminated: { [weak self] in self?.toolTerminated($0) }))
        startEntryPoll()
        if let host { applyShowInScreenRecordings(host.isShowInScreenRecordingsEnabled) }
    }

    public func stop() {
        resetCommerce()
        resetCapture()
    }

    private func resetCommerce() {
        if let commerceToken { events.removeObservers(commerceToken) }
        commerceToken = nil
        isSecureCommerceActive = false
        wasOverlayVisibleBeforeCommerce = false
    }

    private func resetCapture() {
        if let captureToken { events.removeObservers(captureToken) }
        captureToken = nil
        entryPoll?.cancel(); entryPoll = nil
        exitPoll?.cancel(); exitPoll = nil
        hardTimeout?.cancel(); hardTimeout = nil
        isSystemCaptureActive = false
        startDate = nil
        lastSignal = nil
        forceExitedDate = nil
        didObserveToolActivity = false
        mayExitAfterUserInput = false
        wasOverlayVisibleBeforeCapture = false
        wasIntroVideoVisible = false
        shouldResumeIntroVideo = false
        shouldPreserveIntroVideoDuringOverlayTeardown = false
    }

    // MARK: Secure commerce

    func handleCommerceFrontmost(_ app: RunningAppInfo?) {
        if SecureCommerceMatcher.matches(bundleIdentifier: app?.bundleIdentifier) {
            enterCommerce(bundleID: app?.bundleIdentifier)
        } else {
            leaveCommerce()
        }
    }

    private func enterCommerce(bundleID: String?) {
        guard !isSecureCommerceActive, let host else { return }
        isSecureCommerceActive = true
        wasOverlayVisibleBeforeCommerce = host.isOverlayVisible || host.overlayHasWindows
        tearDown(host)
        host.stopInputMonitors()
        log("Compatibility", "🛒 Secure commerce compatibility mode enabled" + (bundleID.map { " for \($0)" } ?? ""))
    }

    private func leaveCommerce() {
        guard isSecureCommerceActive, let host else { return }
        isSecureCommerceActive = false
        if host.hasAccessibilityPermission { host.startInputMonitors() }
        let restore = wasOverlayVisibleBeforeCommerce && host.isOnboarded && host.allPermissionsGranted
            && host.isHelpiiCursorEnabled && !isSystemCaptureActive
        wasOverlayVisibleBeforeCommerce = false
        if restore {
            host.showOverlayOnAllScreens()
            host.isOverlayVisible = true
        }
        if !isSystemCaptureActive { host.restoreHandoff() }
        log("Compatibility", "🛒 Secure commerce compatibility mode disabled")
    }

    private func tearDown(_ host: CompatibilityHost) {
        for step in CompatibilityTeardownStep.allCases { host.perform(step) }
        host.isOverlayVisible = false
    }

    // MARK: Screenshot triggers

    private func toolActivated(_ app: RunningAppInfo?) {
        guard let app, ScreenshotToolMatcher.isTool(app) else { return }
        host?.startWindowPickerWatch()
        enterCapture(reason: "activated \(app.localizedName ?? "Screenshot")")
    }

    private func toolLaunched(_ app: RunningAppInfo?) {
        guard let app, ScreenshotToolMatcher.isTool(app) else { return }
        host?.startWindowPickerWatch()
        if app.isActive || app.processIdentifier == environment.frontmostProcessIdentifier || isToolWindowPresent() {
            enterCapture(reason: "launched \(app.localizedName ?? "Screenshot")")
        }
    }

    private func toolTerminated(_ app: RunningAppInfo?) {
        guard let app, ScreenshotToolMatcher.isTool(app), isSystemCaptureActive else { return }
        mayExitAfterUserInput = true
        lastSignal = clock.now()
        startExitPoll()
    }

    /// Cmd+Shift+4 or 5, from the Escape tap.
    public func screenshotShortcutPressed() {
        host?.startWindowPickerWatch()
        host?.noteDrawingStaleWatch()
        enterCapture(reason: "screenshot shortcut pressed")
    }

    /// First statement of a voice shortcut press.
    public func voiceShortcutPressed() {
        guard isSystemCaptureActive else { return }
        log("Compatibility", "📸 Screenshot compatibility mode force-exited by hotkey summon (issue #270)")
        forceExitedDate = clock.now()
        leaveCapture(cancelPoll: true)
    }

    /// Show in screen recordings setter and startup pass.
    public func applyShowInScreenRecordings(_ enabled: Bool) {
        host?.setCapturePolicyGlobal(enabled)
        if enabled { leaveCapture(cancelPoll: true) }
    }

    private func startEntryPoll() {
        entryPoll = Task { @MainActor [weak self, clock, captureUI] in
            while !Task.isCancelled {
                let reading = await captureUI.read()
                guard let self else { return }
                if reading.state.isCaptureUIOnScreen { self.host?.startWindowPickerWatch() }
                if !self.isSystemCaptureActive,
                   self.environment.runningApplications().contains(where: ScreenshotToolMatcher.isTool),
                   self.isToolWindowPresent() {
                    self.enterCapture(reason: "detected Screenshot UI")
                }
                try? await clock.sleep(seconds: Self.entryPollSeconds)
            }
        }
    }

    private func isToolWindowPresent() -> Bool {
        guard let windows = environment.onScreenWindows() else { return false }
        return windows.contains { ScreenshotToolMatcher.isToolWindow($0, app: environment.runningApplication(pid:)) }
    }

    // MARK: Screenshot enter

    private func enterCapture(reason: String) {
        guard let host else { return }
        if host.isShowInScreenRecordingsEnabled {
            host.reapplyCapturePolicyToAllWindows()
            log("Compatibility", "📸 Screenshot compatibility mode skipped because Show in Screen Recordings is enabled (\(reason))")
            return
        }
        let now = clock.now()
        lastSignal = now
        if !isSystemCaptureActive, let forceExitedDate,
           now.timeIntervalSince(forceExitedDate) < Self.reentryBlockSeconds {
            return
        }
        if isSystemCaptureActive {
            startExitPoll()
            return
        }
        isSystemCaptureActive = true
        startDate = now
        didObserveToolActivity = isToolWindowPresent()
        mayExitAfterUserInput = false
        wasOverlayVisibleBeforeCapture = host.isOverlayVisible || host.overlayHasWindows
        pauseMedia(host)
        tearDown(host)
        log("Compatibility", "📸 Screenshot compatibility mode enabled (\(reason))")
        startExitPoll()
        startHardTimeout()
    }

    private func pauseMedia(_ host: CompatibilityHost) {
        wasIntroVideoVisible = host.showOnboardingVideo && host.hasIntroVideoPlayer
        guard wasIntroVideoVisible else {
            shouldResumeIntroVideo = false
            shouldPreserveIntroVideoDuringOverlayTeardown = false
            return
        }
        shouldPreserveIntroVideoDuringOverlayTeardown = true
        shouldResumeIntroVideo = host.isIntroVideoPlayingOrWaiting
        host.pauseIntroVideo()
    }

    // MARK: Screenshot exit

    private func startExitPoll() {
        exitPoll?.cancel()
        exitPoll = Task { @MainActor [weak self, clock] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.exitPollPass() { return }
                try? await clock.sleep(seconds: Self.exitPollSeconds)
            }
        }
    }

    /// True once the mode has exited. Reduces to one rule: no tool window, 0.75 s since start, 0.65 s since signal.
    private func exitPollPass() -> Bool {
        let tool = isToolWindowPresent()
        let now = clock.now()
        if tool {
            didObserveToolActivity = true
            lastSignal = now
            mayExitAfterUserInput = false
        }
        let sinceStart = now.timeIntervalSince(startDate ?? now)
        let sinceSignal = now.timeIntervalSince(lastSignal ?? now)
        guard !tool, sinceStart >= Self.minimumSinceStart, sinceSignal >= Self.minimumSinceSignal else { return false }
        leaveCapture(cancelPoll: false)
        return true
    }

    private func startHardTimeout() {
        hardTimeout = Task { @MainActor [weak self, clock] in
            do { try await clock.sleep(seconds: Self.hardTimeoutSeconds) } catch { return }
            guard !Task.isCancelled, let self, self.isSystemCaptureActive else { return }
            self.log("Compatibility", "📸 Screenshot compatibility mode hard-timeout reached — force-exiting so Helpii cannot stay hidden (issue #270)")
            self.forceExitedDate = self.clock.now()
            self.leaveCapture(cancelPoll: true)
        }
    }

    private func leaveCapture(cancelPoll: Bool) {
        guard isSystemCaptureActive, let host else { return }
        if cancelPoll { exitPoll?.cancel() }
        exitPoll = nil
        hardTimeout?.cancel()
        hardTimeout = nil
        isSystemCaptureActive = false
        startDate = nil
        lastSignal = nil
        didObserveToolActivity = false
        mayExitAfterUserInput = false
        if host.hasAccessibilityPermission && !isSecureCommerceActive { host.startInputMonitors() }
        let videoReturn = wasOverlayVisibleBeforeCapture && wasIntroVideoVisible && host.showOnboardingVideo && host.hasIntroVideoPlayer
        let restore = wasOverlayVisibleBeforeCapture && (host.isOnboarded || videoReturn) && host.allPermissionsGranted
            && host.isHelpiiCursorEnabled && !isSecureCommerceActive
        wasOverlayVisibleBeforeCapture = false
        if restore {
            host.showOverlayOnAllScreens()
            host.isOverlayVisible = true
        } else {
            host.isOverlayVisible = false
        }
        resumeMedia(host, restore: restore)
        if !isSecureCommerceActive { host.restoreHandoff() }
        log("Compatibility", "📸 Screenshot compatibility mode disabled")
    }

    private func resumeMedia(_ host: CompatibilityHost, restore: Bool) {
        if wasIntroVideoVisible, host.showOnboardingVideo, host.hasIntroVideoPlayer {
            if restore {
                if shouldResumeIntroVideo { host.playIntroVideo() }
            } else {
                host.tearDownIntroVideo()
            }
        }
        wasIntroVideoVisible = false
        shouldResumeIntroVideo = false
        shouldPreserveIntroVideoDuringOverlayTeardown = false
    }
}
