import AppKit
import HelpiiSound
import Foundation
import LessonsKit
import AppCore
import ServiceManagement
import SystemContext
import VoiceKit

/// The login item: registered on first launch, with a visible setting to turn it off. Live: `SMAppService.mainApp`.
public protocol CompanionLoginItem: AnyObject {
    var isEnabled: Bool { get }
    func register() throws
    func unregister() throws
}

public final class LiveLoginItem: CompanionLoginItem {
    public init() {}
    public var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    public func register() throws { try SMAppService.mainApp.register() }
    public func unregister() throws { try SMAppService.mainApp.unregister() }
}

public enum CompanionLoginItemKeys {
    /// The key only stops it re-registering after the person turned it off.
    public static let didFirstRegister = "heyhelpii.loginItem.didFirstRegister"
}

extension CompanionFeature: PermissionPollHost {
    public var pollGate: PermissionPollGate {
        PermissionPollGate(
            hasCompletedInitialRefresh: permissionPollDidRun, allPermissionsGranted: permissionPoll?.status.allGranted ?? false,
            isOnboarded: environment.defaults.bool(forKey: SharedPreferenceKey.onboardingCompleted), isRequestingScreenContent: isRequestingScreenContent,
            hasPendingSystemPromptHandoff: hasPendingSystemPromptHandoff,
            isGuideAssistantStateFour: true)
    }

    public var isSecureCommerceActive: Bool { compatibility?.isSecureCommerceActive ?? false }

    public func setInputMonitors(running: Bool) {
        refreshPermissions(accessibilityGranted: running)
    }

    public func permissionsChanged(from previous: PermissionStatus, to current: PermissionStatus) {
        notePermissions(current)
    }
}

extension CompanionFeature {
    /// Called from the shell's 1.5 s timer. Reads status only; requesting a permission is the consolidated pass's.
    @discardableResult public func permissionPollTick() -> Bool {
        if permissionPoll == nil, let reader = system.permissionReader {
            permissionPoll = PermissionPollController(reader: reader, store: PermissionSnapshotStore(defaults: environment.defaults), host: self, clock: system.systemClock)
        }
        let ran = permissionPoll?.tick() ?? false
        if let status = permissionPoll?.status { notePermissions(status) }
        return ran
    }

    /// The first settled reading counts too: the controller only reports changes after its baseline.
    func notePermissions(_ status: PermissionStatus) {
        lastAccessibilityGranted = status.accessibility
        let first = !permissionPollDidRun
        permissionPollDidRun = true
        if first || status != lastReportedPermissions { permissionStatusSink?(status) }
        lastReportedPermissions = status
    }

    public var permissionStatus: PermissionStatus? { permissionPoll?.status }

    /// First launch only. Failure is reported, never retried silently.
    func registerLoginItemIfFirstLaunch() {
        guard let item = system.loginItem, !environment.defaults.bool(forKey: CompanionLoginItemKeys.didFirstRegister) else { return }
        environment.defaults.set(true, forKey: CompanionLoginItemKeys.didFirstRegister)
        do { try item.register() } catch { lastLoginItemError = error.localizedDescription }
    }

    public var isLoginItemEnabled: Bool { system.loginItem?.isEnabled ?? false }

    public func setLoginItemEnabled(_ enabled: Bool) throws {
        environment.defaults.set(true, forKey: CompanionLoginItemKeys.didFirstRegister)
        if enabled { try system.loginItem?.register() } else { try system.loginItem?.unregister() }
    }

    /// The version shows without claiming it is current.
    public func makeUpdateModel(host: any UpdateModelHost) -> UpdateModel {
        UpdateModel(
            controller: NoFeedUpdateController(), host: host, defaults: environment.defaults,
            currentVersion: { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }, clock: system.systemClock)
    }

    /// The system picker's yield watch: owned by Surfaces' monitor; Mission Control goes through this.
    public func ownWindowLostVisibility() {
        if missionControl == nil, let probe = system.missionControlProbe, let yield = environment.features.surfaces?.systemPickerYield as? SystemWindowPickerYield {
            missionControl = MissionControlMonitor(probe: probe, yield: yield, clock: system.systemClock)
        }
        missionControl?.ownWindowLostVisibility()
    }
}

extension CompanionFeature {
    /// Held by `clear(fade:printLesson:true)`: the print job `LessonSaveCanvas.setLessonAwaitingPrint` set.
    func printHeldLesson() {
        guard let job = heldPrintJob else { return }
        heldPrintJob = nil
        lessonPrintHandler?(job)
    }

    /// Hands the finished answer to LessonsKit when recording was on.
    func finishLessonRecording(spokenLines: [String]) {
        // With the flags off there is no recorder, and the answer's end still runs: it carries the live `Clear`-only offer (LessonsBridge.answerEnded).
        let recorder = activeLessonRecorder
        activeLessonRecorder = nil
        lessonAnswerEnded?(recorder, spokenLines)
    }

    /// Work's lesson flags decide; Companion captures the voice's lines into this recorder.
    public func beginLessonRecording(_ recorder: HelpiiLessonRecorder) {
        activeLessonRecorder = recorder
        mouth.callbacks.onLessonNarrationAudio = { [weak self, weak recorder] index, data in
            recorder?.lineAudio(index, data: data, playbackRate: self?.mouth.currentPlaybackRate ?? 1)
        }
    }
}
