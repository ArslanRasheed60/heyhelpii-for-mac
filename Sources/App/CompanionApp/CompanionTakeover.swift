import HelpiiModel
import CoreGraphics
import DrawingHost
import Foundation
import AppCore
import SystemContext
import TakeoverKit
import VoiceKit

extension CompanionFeature: TakeOverHost {
    public func stopVoiceOutput() {
        mouth.interrupt(reason: "take-over")
        state.beginTurn()
    }

    public func stopSpeech() { mouth.interrupt(reason: "take-over speech") }

    public var audioPlaybackBeganCount: Int { mouth.playbackBeganCount }

    public func clearScreenDrawingForDrive() { canvas.clear(fade: false) }

    public func cancelDrawingAndPointing() {
        canvas.cancelStream()
        guidance.clear()
    }

    /// If the person starts something meanwhile, it waits as a note for their turn.
    public func sendBrainAppMessage(_ text: String) {
        let running = [turnTask, driveTurnTask].compactMap { $0 }
        stopVoiceOutput()
        let generation = state.turnGeneration
        startScreenCapture(highResolution: false)
        turnTask = Task { [weak self] in
            for task in running { await task.value }
            guard let self else { return }
            guard self.state.isCurrent(turn: generation) else {
                self.pendingNotes.append(ContextNote(prefix: "[App]", body: text))
                return
            }
            var request = CompanionTurnRequest(words: text, threadKey: self.currentThreadKey, isTyped: false)
            request.isAppMessage = true
            await self.performTurn(request)
        }
    }

    public func runDriveTurn(instruction: String, capture: DriveScreenCapture) async {
        state.isTakeOverActive = true
        // The drive's instruction is a new brain turn, so the turn that asked ends first and saves before the drive
        // loads the conversation, as every other new turn does here (`runAppTurn`).
        if let asking = endTurnForDrive() { await asking.value }
        guard !Task.isCancelled, takeOver.isDriving else { return }
        var request = CompanionTurnRequest(words: instruction, threadKey: currentThreadKey, isTyped: false)
        request.drive = capture
        request.isAppMessage = true
        // Its own task, so a message after the drive can wait for this turn to save. Cancelling the drive's loop still ends it.
        let task = Task<Void, Never> { [weak self] in await self?.performTurn(request) }
        driveTurnTask = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    public func restoreCompanionAfterDrive() {
        state.isTakeOverActive = false
        setIdle()
    }

    /// Ends the turn that is still running when a drive starts: its request, program, narration and speech stop, so
    /// nothing it would still say (such as "click Go ahead and I'll drive", written before the card was answered) is
    /// heard during the drive. Returns the turn so the drive can wait for it to save: each turn loads and saves the
    /// whole conversation, and two at once lose each other's messages. No "cut off" note: the person answered the card,
    /// they did not interrupt. A turn whose own start call began the drive has already stopped asking
    /// (`ToolRunResult.endsTurn`); its last words ("Sure, I'll open it") are the drive's lead-in, so they play out and
    /// the drive only waits for it to save.
    func endTurnForDrive() -> Task<Void, Never>? {
        let asking = turnTask
        let starter = voiceExtras.driveStartedByTurn
        voiceExtras.driveStartedByTurn = nil
        if let starter, starter == state.turnGeneration { return asking }
        voiceExtras.finalReplyTask?.cancel()
        turnTask?.cancel()
        turnTask = nil
        canvas.cancelStream()
        driver.cancelProgram()
        if mouth.isResponseInFlight || mouth.hasPendingLine || mouth.outstandingBufferCount > 0 { mouth.interrupt(reason: "drive started") }
        return asking
    }

    /// A start or offer in this turn began a drive.
    func noteDriveStartedByTurn(_ generation: Int) {
        if takeOver.isDriving { voiceExtras.driveStartedByTurn = generation }
    }

    /// Settings' "Ask before driving".
    public var asksBeforeDriving: Bool {
        environment.defaults.object(forKey: SharedPreferenceKey.asksBeforeDriving) as? Bool ?? SharedPreferenceKey.asksBeforeDrivingDefault
    }

    /// A drive's reply text as it streams, kept until its tool runs.
    func noteDriveText(_ delta: String) {
        voiceExtras.drivePendingText += delta
    }

    /// Program text is left to the narrator; the turn's last reply is spoken by the turn's end. The audio baseline is
    /// kept only for a `desktop_action`, the one tool that waits for the line.
    func speakPendingDriveLine(beforeTool toolName: String) {
        let text = voiceExtras.drivePendingText
        voiceExtras.drivePendingText = ""
        voiceExtras.driveAudioBaseline = nil
        guard takeOver.isDriving, let line = DriveNarration.spokenProse(from: text) else { return }
        DrawingFlowLog.logger.notice("[take-over] line: \(line.count) characters before \(toolName, privacy: .public)")
        if toolName == VoiceTools.desktopAction.name { voiceExtras.driveAudioBaseline = mouth.playbackBeganCount }
        say(line)
        takeOver.noteNarratedLine(line)
        takeOver.noteProgramSpoke()
    }

    /// Job steps are Work's (`MacStepCoordinator.adoptPendingStep`); `jobStepAdopter` is its interface.
    public func approvedJobStep(matching goal: String) -> JobDriveAdoption? { jobStepAdopter?(goal) ?? macSteps.adoptPendingStep(matching: goal) }
}

/// The screens of a drive, on the shared capture service.
@MainActor final class CompanionDriveScreens: DriveScreenProviding {
    private weak var owner: CompanionFeature?
    init(owner: CompanionFeature) { self.owner = owner }

    func captureAllScreens() async -> [DriveScreenCapture] {
        guard let owner else { return [] }
        let captures = await owner.capture.captureAllOrEmpty(highResolution: true)
        return captures.enumerated().map { index, capture in
            DriveScreenCapture(
                displayID: UInt32(index), frame: capture.displayFrame, pixelSize: CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels),
                isPrimary: capture.isCursorScreen, imageData: capture.imageData)
        }
    }

    func captureZoom(region: CGRect, of capture: DriveScreenCapture) async throws -> Data {
        guard let owner else { throw CancellationError() }
        return try await owner.capture.captureRegion(displayFrame: capture.frame, region: region, maxPixelLongEdge: CaptureGeometry.zoomMaxLongEdge).data
    }

    var mouseLocation: CGPoint { owner?.system.mouseLocation() ?? .zero }
    var primaryScreenHeight: CGFloat? { owner?.system.primaryScreenHeight() }
    func workScreen(targetBundleID: String?) -> DriveScreen? { owner?.system.driveScreen(targetBundleID) }
    var fallbackScreen: DriveScreen? { owner?.system.fallbackDriveScreen() }
}

/// `CompatibilityHost`: what compatibility modes read and do. Steps of other surfaces go to the shell through `perform`.
@MainActor public final class CompanionCompatibilityHost: CompatibilityHost {
    private let owner: CompanionFeature  // Strong: CompatibilityModes' timers can outlive a torn-down composition; the app's lives for the process.
    /// Surfaces' owned steps and readings. Nil means the surface is absent, so the step is skipped.
    public var surfaceHost: (any CompatibilitySurfaceHost)?
    private var storedOverlayVisible = true

    init(owner: CompanionFeature) { self.owner = owner }

    public var isOverlayVisible: Bool {
        get { surfaceHost?.isOverlayVisible ?? storedOverlayVisible }
        set {
            storedOverlayVisible = newValue
            surfaceHost?.isOverlayVisible = newValue
        }
    }
    public var overlayHasWindows: Bool { surfaceHost?.overlayHasWindows ?? false }
    public var hasAccessibilityPermission: Bool { owner.lastAccessibilityGranted }
    public var isOnboarded: Bool { owner.environment.defaults.bool(forKey: SharedPreferenceKey.onboardingCompleted) }
    public var allPermissionsGranted: Bool { surfaceHost?.allPermissionsGranted ?? false }
    public var isHelpiiCursorEnabled: Bool { owner.environment.defaults.object(forKey: SharedPreferenceKey.cursorEnabled) as? Bool ?? true }
    public var isShowInScreenRecordingsEnabled: Bool {
        owner.environment.defaults.object(forKey: SharedPreferenceKey.showInScreenRecordings) as? Bool ?? SharedPreferenceKey.showInScreenRecordingsDefault
    }

    public func perform(_ step: CompatibilityTeardownStep) {
        switch step {
        case .clearSpatialGuidance:
            owner.clearGuidance(reason: CompatibilityTeardownStep.spatialGuidanceClearReason)
        case .clearStreamCursorBubble:
            owner.state.showsCursorBubble = false
            owner.state.cursorBubbleText = ""
        default:
            surfaceHost?.perform(step)
        }
    }

    public func stopInputMonitors() { owner.shortcuts.stop() }
    public func startInputMonitors() { owner.refreshPermissions(accessibilityGranted: owner.lastAccessibilityGranted) }
    public func showOverlayOnAllScreens() { surfaceHost?.showOverlayOnAllScreens() }
    public func restoreHandoff() {}  // Dormant, not wired.
    public func reapplyCapturePolicyToAllWindows() { owner.environment.capture.policy.reapplyToAllWindows() }
    public func setCapturePolicyGlobal(_ showInRecordings: Bool) { owner.environment.capture.setShowInRecordings(showInRecordings) }
    public func startWindowPickerWatch() { surfaceHost?.startWindowPickerWatch() }
    public func noteDrawingStaleWatch() { owner.system.noteScreenshotShortcut(owner.staleSystem) }

    public var showOnboardingVideo: Bool { surfaceHost?.showOnboardingVideo ?? false }
    public var hasIntroVideoPlayer: Bool { surfaceHost?.hasIntroVideoPlayer ?? false }
    public var isIntroVideoPlayingOrWaiting: Bool { surfaceHost?.isIntroVideoPlayingOrWaiting ?? false }
    public func pauseIntroVideo() { surfaceHost?.pauseIntroVideo() }
    public func playIntroVideo() { surfaceHost?.playIntroVideo() }
    public func tearDownIntroVideo() { surfaceHost?.tearDownIntroVideo() }
}

/// The compatibility steps and readings Surfaces owns (overlay, notch, intro video). New interface, reported.
@MainActor public protocol CompatibilitySurfaceHost: AnyObject {
    var isOverlayVisible: Bool { get set }
    var overlayHasWindows: Bool { get }
    var allPermissionsGranted: Bool { get }
    var showOnboardingVideo: Bool { get }
    var hasIntroVideoPlayer: Bool { get }
    var isIntroVideoPlayingOrWaiting: Bool { get }
    func perform(_ step: CompatibilityTeardownStep)
    func showOverlayOnAllScreens()
    func startWindowPickerWatch()
    func pauseIntroVideo()
    func playIntroVideo()
    func tearDownIntroVideo()
}
