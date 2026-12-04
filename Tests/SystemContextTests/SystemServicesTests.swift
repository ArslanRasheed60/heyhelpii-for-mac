import Foundation
import Testing
@testable import SystemContext

final class FakePermissionReader: PermissionReading {
    var status = PermissionStatus()
    func currentStatus() -> PermissionStatus { status }
}

final class FakePollHost: PermissionPollHost {
    var pollGate = PermissionPollGate(hasCompletedInitialRefresh: true, allPermissionsGranted: true, isOnboarded: true,
                                      isRequestingScreenContent: false, hasPendingSystemPromptHandoff: false, isGuideAssistantStateFour: true)
    var isSecureCommerceActive = false
    var monitors: [Bool] = []
    var changes: [(PermissionStatus, PermissionStatus)] = []
    func setInputMonitors(running: Bool) { monitors.append(running) }
    func permissionsChanged(from previous: PermissionStatus, to current: PermissionStatus) { changes.append((previous, current)) }
}

@MainActor
@Suite struct PermissionPollTests {
    func make(reader: FakePermissionReader = .init(), host: FakePollHost = .init(), defaults: UserDefaults = tempDefaults(),
              clock: ManualClock = .init(auto: false)) -> (PermissionPollController, FakePermissionReader, FakePollHost, ManualClock) {
        (PermissionPollController(reader: reader, store: .init(defaults: defaults), host: host, clock: clock), reader, host, clock)
    }

    @Test func constants() {
        #expect(PermissionPollController.pollSeconds == 1.5)
        #expect(PermissionPollController.settledThrottleSeconds == 30)
    }

    @Test func gateEachConditionForcesPolling() {
        let base = PermissionPollGate(hasCompletedInitialRefresh: true, allPermissionsGranted: true, isOnboarded: true,
                                      isRequestingScreenContent: false, hasPendingSystemPromptHandoff: false, isGuideAssistantStateFour: true)
        #expect(!base.requiresEveryTick)
        var g = base; g.hasCompletedInitialRefresh = false; #expect(g.requiresEveryTick)
        g = base; g.allPermissionsGranted = false; #expect(g.requiresEveryTick)
        g = base; g.isOnboarded = false; #expect(g.requiresEveryTick)
        g = base; g.isRequestingScreenContent = true; #expect(g.requiresEveryTick)
        g = base; g.hasPendingSystemPromptHandoff = true; #expect(g.requiresEveryTick)
        g = base; g.isGuideAssistantStateFour = false; #expect(g.requiresEveryTick)
    }

    @Test func settledThrottle() {
        let (c, _, host, clock) = make()
        defer { withExtendedLifetime(host) {} }
        #expect(c.tick())
        clock.advance(by: 29.9)
        #expect(!c.tick())
        clock.advance(by: 0.1)
        #expect(c.tick(), "30 s is not under 30")
    }

    @Test func unsettledPollsEveryTick() {
        let host = FakePollHost()
        host.pollGate.allPermissionsGranted = false
        let (c, _, _, _) = make(host: host)
        #expect(c.tick() && c.tick() && c.tick())
    }

    @Test func firstRefreshWithoutSnapshotFiresNoTransition() {
        let reader = FakePermissionReader()
        reader.status.accessibility = true
        let (c, _, host, _) = make(reader: reader)
        c.refresh()
        #expect(host.changes.isEmpty)
        reader.status.microphone = true
        c.refresh()
        #expect(host.changes.count == 1)
        #expect(host.changes[0].0.microphone == false && host.changes[0].1.microphone == true)
    }

    @Test func firstRefreshSeedsFromSnapshot() {
        let defaults = tempDefaults()
        PermissionSnapshotStore(defaults: defaults).save(.init(accessibility: true))
        #expect(defaults.bool(forKey: "persistedPermissionSnapshot.hasSnapshot.prod"))
        #expect(defaults.bool(forKey: "persistedPermissionSnapshot.accessibility.prod"))
        let (c, _, host, _) = make(defaults: defaults)
        c.refresh()
        #expect(host.changes.count == 1, "granted last run, revoked now")
        #expect(host.changes[0].0.accessibility && !host.changes[0].1.accessibility)
    }

    @Test func monitorsFollowEveryRefresh() {
        let reader = FakePermissionReader()
        reader.status.accessibility = true
        let host = FakePollHost()
        let (c, _, _, _) = make(reader: reader, host: host)
        c.refresh(); c.refresh()
        host.isSecureCommerceActive = true
        c.refresh()
        host.isSecureCommerceActive = false
        reader.status.accessibility = false
        c.refresh()
        #expect(host.monitors == [true, true, false, false])
    }

    @Test func screenContentKey() {
        let defaults = tempDefaults()
        let store = PermissionSnapshotStore(defaults: defaults)
        #expect(!store.hasScreenContentPermission)
        store.hasScreenContentPermission = true
        #expect(defaults.bool(forKey: "hasScreenContentPermission"))
    }
}

@Suite struct SingleInstanceTests {
    typealias I = SingleInstanceGuard.Instance
    @Test func predicate() {
        func check(_ id: String?, _ list: [I]) -> Bool {
            SingleInstanceGuard.anotherInstanceIsRunning(bundleIdentifier: id, ownPID: 10) { _ in list }
        }
        #expect(!check(nil, [I(processIdentifier: 11, isTerminated: false)]), "no bundle id")
        #expect(!check("a", []))
        #expect(!check("a", [I(processIdentifier: 10, isTerminated: false)]), "self")
        #expect(!check("a", [I(processIdentifier: 11, isTerminated: true)]), "terminated")
        #expect(check("a", [I(processIdentifier: 10, isTerminated: false), I(processIdentifier: 11, isTerminated: false)]))
    }
}

@Suite struct DiagnosticsTextTests {
    @Test func reportID() {
        let id = DiagnosticsReportID.make(uuid: UUID(uuidString: "ABCDEF00-0000-0000-0000-000000000001")!)
        #expect(id == "helpii-abcdef00-0000-0000-0000-000000000001")
    }

    @Test func redactionVectors() {
        #expect(DiagnosticsRedaction.redact("x ACCESS_TOKEN=abc.def y") == "x ACCESS_TOKEN=[redacted] y")
        #expect(DiagnosticsRedaction.redact("refresh_token=a/b+c") == "refresh_token=[redacted]")
        #expect(DiagnosticsRedaction.redact("eyJabcdefghijkl.mno.pqr tail") == "[redacted] tail")
        #expect(DiagnosticsRedaction.redact("eyJshort") == "eyJshort")
        #expect(DiagnosticsRedaction.redact("Bearer  abc-123") == "[redacted]")
        #expect(DiagnosticsRedaction.redact("key sk-ant-0123456789abcdef!") == "key [redacted]!")
        #expect(DiagnosticsRedaction.redact("sk-short") == "sk-short")
    }

    @Test func logCommand() {
        let args = DiagnosticsLogFormat.arguments(subsystem: "dev.x", bundlePath: "/A.app")
        #expect(args.prefix(7) == ["show", "--last", "30m", "--info", "--debug", "--style", "ndjson"])
        #expect(args[7] == "--predicate")
        #expect(args[8] == #"subsystem == "dev.x" OR (process == "HeyHelpii" AND processImagePath BEGINSWITH "/A.app") OR subsystem == "com.apple.coreaudio""#)
    }

    @Test func capKeepsNewestWholeLines() {
        #expect(DiagnosticsLogFormat.capped("abc", limit: 10) == "abc")
        let out = DiagnosticsLogFormat.capped("old1\nold2\nnew1\nnew2", limit: 10)
        #expect(out == DiagnosticsLogFormat.truncationNote + "\nnew1\nnew2")
        #expect(DiagnosticsLogFormat.sizeLimit == 3 * 1024 * 1024)
        #expect(DiagnosticsLogFormat.truncationNote == #"{"_note":"older log lines truncated to keep the most recent 3MB"}"#)
    }

    @Test func levelNames() {
        #expect((0...6).map(DiagnosticsLogFormat.levelName) == ["undefined", "debug", "info", "notice", "error", "fault", "unknown"])
    }

    @Test(arguments: [("/x/AppTranslocation/y/A.app", "translocated"), ("/Applications/A.app", "applications"),
                      ("/Users/u/Applications/A.app", "user_applications"), ("/Users/u/Downloads/A.app", "downloads"),
                      ("/Users/u/Desktop/A.app", "desktop"), ("/Volumes/D/A.app", "mounted_volume"),
                      ("/private/var/folders/a/A.app", "temporary"), ("/var/folders/a/A.app", "temporary"), ("/opt/A.app", "other")])
    func installCategories(path: String, category: String) {
        #expect(InstallLocation.category(bundlePath: path, home: "/Users/u") == category)
    }

    @Test func buildInfo() {
        #expect(BuildInfo.version(shortVersion: " 1.2 ") == "1.2")
        #expect(BuildInfo.version(shortVersion: nil) == "0.0.0")
        #expect(BuildInfo.label(branch: "b", sha: "s") == "b @ s")
        #expect(BuildInfo.label(branch: "b", sha: nil) == "b")
        #expect(BuildInfo.label(branch: nil, sha: "s") == "@s")
        #expect(BuildInfo.label(branch: "", sha: nil) == nil)
    }

    @Test func displayDescription() {
        #expect(DisplayDescription.text(number: 1, pointWidth: 1728, pointHeight: 1117, pixelWidth: 3456, pixelHeight: 2234, scale: 2, isPrimary: true, isBuiltIn: true)
                == "Display 1: 1728x1117 pt, 3456x2234 px, @2x (primary) (built-in)")
    }

    @Test func transports() {
        #expect(AudioTransportName.name(fourCC: 0x626C746E) == "built_in")
        #expect(AudioTransportName.name(fourCC: 0x626C6561) == "bluetooth")
        #expect(AudioTransportName.name(fourCC: 0x75736220) == "usb")
        #expect(AudioTransportName.name(fourCC: nil) == "unknown")
    }

    @Test func body() {
        #expect(BugReportBody.triggeredFrom(screenCount: 0, mouseScreenIndex: 0) == "unknown")
        #expect(BugReportBody.triggeredFrom(screenCount: 2, mouseScreenIndex: nil) == "unknown")
        #expect(BugReportBody.triggeredFrom(screenCount: 2, mouseScreenIndex: 0) == "default screen")
        #expect(BugReportBody.triggeredFrom(screenCount: 2, mouseScreenIndex: 1) == "external screen")
        let text = BugReportBody(version: "1", buildLabel: nil, macOS: "27.0.0", hardwareModel: "Mac1,1", cpuBrand: "M", machine: "arm64",
                                 screenCount: 1, triggeredFrom: "default screen", reportID: "helpii-1").text
        #expect(text == "Hey team,\n\n<describe the bug or the feature you want>\n\n--\n\nApp: HeyHelpii 1\nmacOS: 27.0.0\nMac: Mac1,1, M (arm64)\nNumber of screens: 1\nTriggered from: default screen\nReport ID: helpii-1")
        #expect(!text.contains("Plan:"))
    }

    @Test func recentErrorsRing() {
        let log = RecentErrorLog()
        for i in 0..<30 {
            log.append(date: Date(timeIntervalSince1970: 0), stage: "s\(i)", errorMessage: String(repeating: "x", count: 600), errorDomain: nil, errorCode: 1, userFacingMessage: "m")
        }
        #expect(log.snapshot.count == 25)
        #expect(log.snapshot.first?.stage == "s5")
        #expect(log.snapshot.first?.errorMessage.count == 500)
        log.clear()
        #expect(log.snapshot.isEmpty)
    }
}

struct FakeRunner: DiagnosticsLogRunning {
    var result: LogRunResult
    func run(arguments: [String], timeout: Double) -> LogRunResult {
        #expect(timeout == 20)
        return result
    }
}

struct FakeFallback: FallbackLogReading {
    var list: [FallbackLogEntry]
    func entries(since: Date) -> [FallbackLogEntry] { list.filter { $0.date >= since } }
}

@Suite struct DiagnosticsBundleTests {
    func document(id: String, transcript: String?) -> DiagnosticsDocument {
        DiagnosticsDocument(
            reportIdentifier: id, generatedAt: Date(timeIntervalSince1970: 0),
            app: .init(version: "1", buildLabel: nil),
            system: .init(macOSVersion: "27.0.0", hardwareModel: "m", cpuBrand: nil, architecture: "arm64", physicalMemoryBytes: 1, activeProcessorCount: 1,
                          systemUptimeSeconds: 1, localeIdentifier: "en", timeZoneIdentifier: "GMT", laptopLidClosed: nil,
                          defaultInputTransport: "unknown", defaultOutputTransport: "unknown"),
            runtimeConfig: .init(agentModel: "m", agentReasoningEffort: "e", bundledCodexVersion: nil),
            installLocation: .init(bundlePath: "/Applications/A.app", home: "/Users/u"), displays: [],
            permissions: .init(.init(accessibility: true)),
            appState: .init(voiceState: "idle", lastTranscript: transcript, currentStatusLabel: "token sk-0123456789abcdefgh/x", activeAgentTaskCount: 0, runningAgentTaskCount: 0,
                            savedAgentThreadCount: 0, selectedAgentThreadID: nil, permissionFlowViewState: "x",
                            manualUpdateCheckState: "idle", updateReadyToInstall: false, isCursorDetached: false, lastRecordingStartSource: "x",
                            unreadAgentNotificationCount: 0, inFlightFollowUpCount: 0, transcriptionProvider: "x",
                            selectedMicrophone: "x", activeMicrophone: "x", activeOutputDevice: "x", isAlwaysOnVoiceModeEnabled: false),
            settings: [:], recentErrors: [])
    }

    @Test func stateDocument() throws {
        let text = String(decoding: try document(id: "r", transcript: nil).encodedRedacted(), as: UTF8.self)
        #expect(text.contains("\"schemaVersion\" : 4"))
        #expect(text.contains("\"bundlePath\" : \"/Applications/A.app\""), "no escaped slashes")
        #expect(!text.contains("lastTranscript"), "omitted unless opted in")
        #expect(!text.contains("\"plan\""))
        #expect(text.contains("[redacted]") && !text.contains("sk-0123456789"))
        #expect(text.contains("\"category\" : \"applications\""))
    }

    @Test func settingsSection() {
        let d = tempDefaults()
        d.set(true, forKey: "HelpiiNotchSoundsEnabled")
        d.set(false, forKey: "screenShareDemoModeEnabled")
        d.set("Aria", forKey: "selectedRealtimeVoiceID")
        #expect(DiagnosticsDocument.settingsSection(defaults: d) == ["HelpiiNotchSoundsEnabled": "true", "screenShareDemoModeEnabled": "false", "selectedRealtimeVoiceID": "Aria"])
    }

    @Test func captureResults() {
        let cap = { (r: LogRunResult) in DiagnosticsLogCapture.capture(runner: FakeRunner(result: r), subsystem: "s", bundlePath: "/b") }
        #expect(cap(.timedOut) == nil)
        #expect(cap(.launchFailed(CompanionCaptureError.noDisplay)) == nil)
        #expect(cap(.exited(status: 1, output: Data("x".utf8))) == nil)
        #expect(cap(.exited(status: 0, output: Data())) == nil)
        #expect(cap(.exited(status: 0, output: Data("x".utf8))) == "x")
    }

    @Test func fallbackFiltersAndLimits() {
        let now = Date(timeIntervalSince1970: 100_000)
        var list = (0..<1005).map { FallbackLogEntry(date: now.addingTimeInterval(Double(-$0 - 1) / 10), level: 4, subsystem: "s", category: "c", message: "m\($0)") }.reversed() as [FallbackLogEntry]
        list.insert(FallbackLogEntry(date: now, level: 1, subsystem: "other", category: "c", message: "no"), at: 0)
        list.insert(FallbackLogEntry(date: now.addingTimeInterval(-1801), level: 1, subsystem: "s", category: "c", message: "old"), at: 0)
        let lines = DiagnosticsLogCapture.fallback(reader: FakeFallback(list: list), subsystem: "s", now: now).split(separator: "\n")
        #expect(lines.count == 1000)
        #expect(lines.last!.contains("\"level\":\"error\"") && lines.last!.contains("\"message\":\"m0\""))
        #expect(!lines.contains { $0.contains("\"no\"") || $0.contains("\"old\"") })
    }

    @Test func flowWritesFilesAndRedactsLogs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let flow = BugReportFlow(runner: FakeRunner(result: .exited(status: 0, output: Data("Bearer abc".utf8))), fallback: FakeFallback(list: []),
                                 writer: DiagnosticsBundleWriter(applicationSupport: root), bundlePath: "/b", now: { Date() })
        let out = try flow.run(id: "helpii-1") { document(id: $0, transcript: "hello") }
        #expect(out.directory.path.hasSuffix("Diagnostics/helpii-1"))
        #expect(out.logsFile.lastPathComponent == "helpii-logs-helpii-1.ndjson")
        #expect(out.stateFile.lastPathComponent == "state-helpii-1.json")
        #expect(try String(contentsOf: out.logsFile, encoding: .utf8) == "[redacted]")
        #expect(try String(contentsOf: out.stateFile, encoding: .utf8).contains("\"lastTranscript\" : \"hello\""), "opt-in keeps it")
    }
}

@Suite struct IdlePolicyTests {
    @Test func quietSeconds() {
        #expect(IdleUpdatePolicy.quietSeconds(debugValue: 0) == 300)
        #expect(IdleUpdatePolicy.quietSeconds(debugValue: -1) == 300)
        #expect(IdleUpdatePolicy.quietSeconds(debugValue: 3) == 10)
        #expect(IdleUpdatePolicy.quietSeconds(debugValue: 45) == 45)
        #expect(IdleUpdatePolicy.pollInterval(quiet: 45) == 45)
        #expect(IdleUpdatePolicy.pollInterval(quiet: 900) == 300)
    }

    @Test func decisionTableOrder() {
        var c = IdleUpdateInstallConditions(secondsSinceHeyHelpiiWasLastBusy: 0)
        c.isOnboardingInProgress = true; c.activeAgentTaskCount = 1; c.isVoiceTurnActive = true; c.isRecordingOrDictating = true
        c.isRealtimeVoiceSessionOpen = true; c.isDrivingTheMac = true; c.isNotchAnswerInProgress = true; c.isNotchOpen = true
        c.isShowingSomethingOnScreen = true; c.isOnACall = true; c.isFrontmostAppFullscreen = true
        let order: [(IdleUpdateInstallWaitReason, (inout IdleUpdateInstallConditions) -> Void)] = [
            (.onboardingInProgress, { $0.isOnboardingInProgress = false }), (.agentRunning, { $0.activeAgentTaskCount = 0 }),
            (.voiceTurnActive, { $0.isVoiceTurnActive = false }), (.recordingOrDictating, { $0.isRecordingOrDictating = false }),
            (.voiceSessionOpen, { $0.isRealtimeVoiceSessionOpen = false }), (.drivingTheMac, { $0.isDrivingTheMac = false }),
            (.notchAnswerInProgress, { $0.isNotchAnswerInProgress = false }), (.notchOpen, { $0.isNotchOpen = false }),
            (.showingSomethingOnScreen, { $0.isShowingSomethingOnScreen = false }), (.onACall, { $0.isOnACall = false }),
            (.fullscreenApp, { $0.isFrontmostAppFullscreen = false })]
        for (reason, clear) in order {
            #expect(IdleUpdatePolicy.decide(c, quiet: 300) == .wait(reason))
            clear(&c)
        }
        #expect(IdleUpdatePolicy.decide(c, quiet: 300) == .wait(.recentlyBusy))
        c.secondsSinceHeyHelpiiWasLastBusy = 300
        #expect(IdleUpdatePolicy.decide(c, quiet: 300) == .install, "quiet > seconds is the wait test")
    }

    @Test func rawReasonsAndBusyResets() {
        #expect(IdleUpdateInstallWaitReason.recordingOrDictating.rawValue == "recording_or_dictating")
        #expect(IdleUpdateInstallWaitReason.fullscreenApp.rawValue == "fullscreen_app")
        #expect(IdleUpdateInstallWaitReason.drivingTheMac.resetsBusyClock)
        #expect(!IdleUpdateInstallWaitReason.onACall.resetsBusyClock)
        #expect(!IdleUpdateInstallWaitReason.fullscreenApp.resetsBusyClock)
        #expect(!IdleUpdateInstallWaitReason.recentlyBusy.resetsBusyClock)
    }

    @Test func pendingKeys() {
        let d = tempDefaults()
        let keys = PendingUpdateKeys(defaults: d)
        #expect(keys.consumeOnLaunch(currentVersion: "2") == nil)
        keys.write(from: "1", to: "2", now: Date(timeIntervalSince1970: 5))
        #expect(d.double(forKey: "pendingUpdateInstall.timestamp") == 5)
        #expect(keys.consumeOnLaunch(currentVersion: "2") == .init(from: "1", toRecorded: "2", current: "2"))
        #expect(d.string(forKey: "pendingUpdateInstall.fromVersion") == nil && d.object(forKey: "pendingUpdateInstall.timestamp") == nil)
        keys.write(from: "2", to: "3", now: Date())
        #expect(keys.consumeOnLaunch(currentVersion: "2") == nil, "failed install: no message")
        #expect(d.string(forKey: "pendingUpdateInstall.toVersion") == nil, "keys still removed")
    }

    @Test func rowStates() {
        let row = { (ready: Bool, known: Bool, v: String?, s: ManualUpdateCheckState) in
            UpdateRowModel.make(ready: ready, updateKnown: known, availableVersion: v, state: s, versionText: "version 1 (2)", hasFeed: true)
        }
        #expect(row(true, true, "9", .idle).title == "Update ready to install")
        #expect(row(true, true, "9", .idle).subtitle == "Version 9 is ready. HeyHelpii restarts to install it.")
        #expect(row(true, true, "9", .idle).buttonTitle == "Install & Relaunch")
        #expect(row(false, true, "9", .idle).buttonTitle == "Update app")
        #expect(row(false, true, "9", .idle).subtitle == "Version 9 is available to download.")
        #expect(row(false, false, nil, .checking).buttonTitle == "Checking…")
        #expect(row(false, false, nil, .upToDate).subtitle == "You're up to date. version 1 (2)")
        #expect(row(false, false, nil, .failed).subtitle == "The update check didn't work. Try again shortly.")
        #expect(row(false, false, nil, .idle).subtitle == "You're on version 1 (2).")
        #expect(row(false, false, nil, .foundUpdate).buttonTitle == "Check for updates")
        #expect(UpdateRowModel.versionText(settingsFooter: "HeyHelpii 1.1.2 (69)") == "version 1.1.2 (69)")
    }

    @Test func noFeedNeverClaimsUpToDate() {
        for state in [ManualUpdateCheckState.idle, .upToDate, .failed, .checking] {
            let row = UpdateRowModel.make(ready: false, updateKnown: false, availableVersion: nil, state: state, versionText: "version 1", hasFeed: false)
            #expect(row.subtitle == "You're on version 1.")
            #expect(row.buttonTitle == nil)
        }
    }

    @Test func copy() {
        #expect(UpdateCopy.helpMenuTitle(ready: true) == "Install Update & Relaunch")
        #expect(UpdateCopy.helpMenuTitle(ready: false) == "Check for Updates…")
        #expect(UpdateCopy.upToDateLine(version: "1") == "you're up to date, version 1 is the newest.")
        #expect(UpdateCopy.upToDateLine(version: nil) == "you're up to date.")
    }
}

@MainActor
final class FakeUpdateController: UpdateController {
    var hasFeed = true
    var isSessionInProgress = false
    var opened = 0, probed = 0
    func openStandardUI() { opened += 1 }
    func checkForUpdateInformation() { probed += 1 }
}

@MainActor
final class FakeUpdateHost: UpdateModelHost {
    var isCompatibilityModeActive = false
    var isOverlayVisible = true
    var overlayShows = 0
    var bubbles: [String] = []
    var panels = 0
    var notices: [String] = []
    var isOnboarded = true
    var allPermissionsGranted = true
    var conditions = IdleUpdateInstallConditions(secondsSinceHeyHelpiiWasLastBusy: 0)
    var onConditions: (() -> Void)?
    func showOverlayOnAllScreens() { overlayShows += 1 }
    func showCursorBubble(_ text: String) { bubbles.append(text) }
    func requestShowPanel() { panels += 1 }
    func publishAppUpdatedNotice(version: String) { notices.append(version) }
    func idleInstallConditions() async -> IdleUpdateInstallConditions {
        onConditions?()
        return conditions
    }
}

@MainActor
@Suite struct UpdateModelTests {
    func make(clock: ManualClock = .init(auto: false), defaults: UserDefaults = tempDefaults(), version: String = "1")
        -> (UpdateModel, FakeUpdateController, FakeUpdateHost, ManualClock, UserDefaults) {
        let controller = FakeUpdateController()
        let host = FakeUpdateHost()
        let model = UpdateModel(controller: controller, host: host, defaults: defaults, currentVersion: { version }, clock: clock)
        return (model, controller, host, clock, defaults)
    }

    @Test func noControllerFails() {
        let model = UpdateModel(controller: nil, host: FakeUpdateHost(), defaults: tempDefaults(), currentVersion: { "1" }, clock: ManualClock(auto: false))
        model.startManualCheck()
        #expect(model.state == .failed)
    }

    @Test func probeUpToDateShowsLineThenResetsAfterTen() async {
        let (m, c, h, clock, _) = make()
        h.isOverlayVisible = false
        m.startManualCheck()
        #expect(m.state == .checking && m.isProbeInFlight && c.probed == 1 && c.opened == 0)
        m.updaterDidNotFindUpdate()
        #expect(m.state == .upToDate)
        m.updateInformationCycleFinished(errorCode: nil)
        #expect(!m.isProbeInFlight)
        #expect(h.bubbles == ["you're up to date, version 1 is the newest."])
        #expect(h.overlayShows == 1, "overlay shown first when hidden")
        await eventually { clock.sleeperCount == 1 }
        #expect(clock.sleeps == [10])
        clock.advance(by: 10)
        await eventually { m.state == .idle }
    }

    @Test func probeFailureShowsLineAndPersists() {
        let (m, _, h, _, _) = make()
        m.startManualCheck()
        m.updateInformationCycleFinished(errorCode: 4)
        #expect(m.state == .failed)
        #expect(h.bubbles == ["the update check didn't work. try again shortly."])
        #expect(h.overlayShows == 0)
    }

    @Test func cancelCode1001IsNotFailure() {
        let (m, _, h, _, _) = make()
        m.startManualCheck()
        m.updateInformationCycleFinished(errorCode: 1001)
        #expect(m.state == .checking)
        #expect(h.bubbles.isEmpty, "other states: no line")
    }

    @Test func probeFoundOpensStandardUI() {
        let (m, c, h, _, _) = make()
        m.startManualCheck()
        m.updaterFoundValidUpdate(displayVersion: "2")
        #expect(m.state == .foundUpdate && m.probeFoundUpdate && m.availableVersion == "2" && m.isUpdateKnown)
        m.updateInformationCycleFinished(errorCode: nil)
        #expect(c.opened == 1 && h.bubbles.isEmpty)
    }

    @Test func compatibilityModeSilencesLine() {
        let (m, _, h, _, _) = make()
        h.isCompatibilityModeActive = true
        m.startManualCheck()
        m.updaterDidNotFindUpdate()
        m.updateInformationCycleFinished(errorCode: nil)
        #expect(h.bubbles.isEmpty)
    }

    @Test func eventsOutsideCheckingDoNotChangeState() {
        let (m, _, host, _, _) = make()
        defer { withExtendedLifetime(host) {} }
        m.updaterFoundValidUpdate(displayVersion: "2")
        #expect(m.state == .idle && m.availableVersion == nil)
        m.updaterDidNotFindUpdate()
        #expect(m.state == .idle)
        m.updaterAborted()
        #expect(m.state == .idle)
    }

    @Test func knownUpdateGoesStraightToStandardUI() {
        let (m, c, host, _, _) = make()
        defer { withExtendedLifetime(host) {} }
        m.recordDeferredScheduledUpdate(displayVersion: "2")
        #expect(m.deferredVersion == "2" && m.isUpdateKnown)
        m.startManualCheck()
        #expect(c.opened == 1 && c.probed == 0 && !m.isProbeInFlight)
        m.userAttentionReceivedOrSessionFinished()
        #expect(m.deferredVersion == nil && m.availableVersion == nil)
    }

    @Test func readyKeepsVersionThroughClearReminder() async {
        let (m, _, h, _, d) = make()
        var installed = 0
        m.updateReady(displayVersion: "2") { installed += 1 }
        #expect(m.updateReadyToInstall && h.panels == 1)
        #expect(d.string(forKey: "pendingUpdateInstall.toVersion") == "2")
        m.userAttentionReceivedOrSessionFinished()
        #expect(m.availableVersion == "2", "ready keeps it")
        m.install(surface: "menu_bar_help")
        #expect(installed == 1)
        m.monitorTask?.cancel()
    }

    @Test func installWithoutHandlerDoesNothing() {
        let (m, _, host, _, d) = make()
        defer { withExtendedLifetime(host) {} }
        m.install(surface: "x")
        #expect(d.string(forKey: "pendingUpdateInstall.fromVersion") == nil)
    }

    @Test func idleInstallChecksThenConfirmsAfterFive() async {
        let clock = ManualClock(auto: true)
        let defaults = tempDefaults()
        defaults.set(10.0, forKey: "debugIdleUpdateInstallQuietSeconds")
        clock.sleepLimit = 20
        let (m, _, host, _, _) = make(clock: clock, defaults: defaults)
        defer { withExtendedLifetime(host) {} }
        var installed = 0
        m.updateReady(displayVersion: "2") { installed += 1 }
        await m.monitorTask?.value
        #expect(installed == 1)
        #expect(clock.sleeps == [10, 5], "poll interval, then confirm delay")
    }

    @Test func baseReasonResetsBusyClockButCallDoesNot() async {
        let clock = ManualClock(auto: true)
        clock.sleepLimit = 2
        let defaults = tempDefaults()
        defaults.set(10.0, forKey: "debugIdleUpdateInstallQuietSeconds")
        let (m, _, h, _, _) = make(clock: clock, defaults: defaults)
        h.conditions.isNotchOpen = true
        let start = clock.now()
        m.updateReady(displayVersion: "2") {}
        await m.monitorTask?.value
        #expect(m.lastBusyAt == start.addingTimeInterval(10), "reset by the evaluation")

        let clock2 = ManualClock(auto: true)
        clock2.sleepLimit = 2
        let defaults2 = tempDefaults()
        defaults2.set(10.0, forKey: "debugIdleUpdateInstallQuietSeconds")
        let (m2, _, h2, _, _) = make(clock: clock2, defaults: defaults2)
        h2.conditions.isOnACall = true
        let start2 = clock2.now()
        m2.updateReady(displayVersion: "2") {}
        await m2.monitorTask?.value
        #expect(m2.lastBusyAt == start2, "a call does not reset it")
    }

    @Test func confirmFailureGoesBackToPolling() async {
        let clock = ManualClock(auto: true)
        clock.sleepLimit = 3
        let defaults = tempDefaults()
        defaults.set(10.0, forKey: "debugIdleUpdateInstallQuietSeconds")
        let (m, _, h, _, _) = make(clock: clock, defaults: defaults)
        var evaluations = 0
        h.onConditions = { [unowned h] in
            evaluations += 1
            if evaluations == 2 { h.conditions.isVoiceTurnActive = true }
        }
        var installed = 0
        m.updateReady(displayVersion: "2") { installed += 1 }
        await m.monitorTask?.value
        #expect(installed == 0)
        #expect(clock.sleeps == [10, 5, 10])
    }

    @Test func wakeRestartsImmediately() async {
        let clock = ManualClock(auto: false)
        let defaults = tempDefaults()
        defaults.set(10.0, forKey: "debugIdleUpdateInstallQuietSeconds")
        let (m, _, h, _, _) = make(clock: clock, defaults: defaults)
        h.conditions.isOnACall = true
        var evaluations = 0
        h.onConditions = { evaluations += 1 }
        m.systemDidWake()
        #expect(m.monitorTask == nil, "not armed")
        m.updateReady(displayVersion: "2") {}
        await eventually { clock.sleeperCount == 1 }
        #expect(evaluations == 0, "first pass sleeps")
        m.systemDidWake()
        await eventually { evaluations == 1 }
        m.monitorTask?.cancel()
    }

    @Test func busyChangeResetsClock() async {
        let (m, _, host, clock, _) = make()
        defer { withExtendedLifetime(host) {} }
        m.updateReady(displayVersion: "2") {}
        clock.advance(by: 3)
        m.noteBusyChange()
        #expect(m.lastBusyAt == clock.now())
        m.monitorTask?.cancel()
    }

    @Test func postUpdateNotice() async {
        let d = tempDefaults()
        PendingUpdateKeys(defaults: d).write(from: "1", to: "2", now: Date())
        let (m, _, h, clock, _) = make(defaults: d, version: "2")
        m.runPostUpdateLaunchStep()
        await eventually { clock.sleeperCount == 1 }
        #expect(clock.sleeps == [3])
        clock.advance(by: 3)
        await eventually { h.notices == ["2"] }

        PendingUpdateKeys(defaults: d).write(from: "1", to: "2", now: Date())
        let (gated, _, gh, gclock, _) = make(defaults: d, version: "2")
        gh.isOnboarded = false
        gated.runPostUpdateLaunchStep()
        await eventually { gclock.sleeperCount == 1 }
        gclock.advance(by: 3)
        await gated.noticeTask?.value
        #expect(gh.notices.isEmpty)
    }
}
