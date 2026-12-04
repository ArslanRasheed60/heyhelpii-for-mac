import Foundation
import CoreGraphics
import Testing
@testable import SystemContext

@Suite struct QuietRuleTests {
    @Test func rawStrings() {
        #expect(CallPresenceReason.cameraInUse.rawValue == "camera_in_use")
        #expect(CallPresenceReason.microphoneInUseByAnotherApp.rawValue == "microphone_in_use_by_another_app")
        #expect(CallPresenceReason.meetingWindowOnScreen.rawValue == "meeting_window_on_screen")
        #expect(QuietContextReason.onCall(.cameraInUse).logValue == "call_camera_in_use")
        #expect(QuietContextReason.doNotDisturb.logValue == "do_not_disturb")
        #expect(FocusModeReason.manuallyEnabled("a").description == "manual a")
        #expect(FocusModeReason.scheduled("a").description == "scheduled a")
        #expect(FocusModeReason.shownInMenuBar("a").description == "menu bar a")
    }

    @Test func callBeatsFocusAndOnlyDefaultDNDCounts() {
        let dnd = FocusModeReason.shownInMenuBar("com.apple.donotdisturb.mode.default")
        #expect(QuietRules.reason(call: .cameraInUse, focus: dnd) == .onCall(.cameraInUse))
        #expect(QuietRules.reason(call: nil, focus: dnd) == .doNotDisturb)
        #expect(QuietRules.reason(call: nil, focus: .manuallyEnabled("com.apple.focus.work")) == nil)
        #expect(QuietRules.reason(call: nil, focus: nil) == nil)
    }

    @Test func jobFinishedCueRule() {
        #expect(!QuietRules.suppressesJobFinishedCue(reason: nil, isScheduledRoutineRun: true))
        #expect(!QuietRules.suppressesJobFinishedCue(reason: .doNotDisturb, isScheduledRoutineRun: false))
        #expect(QuietRules.suppressesJobFinishedCue(reason: .doNotDisturb, isScheduledRoutineRun: true))
        #expect(QuietRules.suppressesJobFinishedCue(reason: .onCall(.cameraInUse), isScheduledRoutineRun: false))
        #expect(QuietRules.suppressesJobFinishBubble(reason: nil, isScheduledRoutineRun: false, textAnnouncementsEnabled: false))
        #expect(!QuietRules.suppressesJobFinishBubble(reason: .doNotDisturb, isScheduledRoutineRun: false, textAnnouncementsEnabled: true))
    }

    @Test func bubbleAndChimeRules() {
        #expect(QuietRules.suppressesAnnouncementBubble(reason: nil, textAnnouncementsEnabled: false))
        #expect(QuietRules.suppressesAnnouncementBubble(reason: .doNotDisturb, textAnnouncementsEnabled: true))
        #expect(!QuietRules.suppressesAnnouncementBubble(reason: nil, textAnnouncementsEnabled: true))
        #expect(QuietRules.suppressesSkillReadyChime(reason: .doNotDisturb))
        #expect(!QuietRules.suppressesSkillReadyChime(reason: nil))
    }

    @Test func announcementKeysDefaultTrue() {
        let defaults = tempDefaults()
        let prefs = AnnouncementPreferences(defaults: defaults)
        #expect(prefs.voiceEnabled && prefs.textEnabled)
        defaults.set(false, forKey: "HelpiiAgentCursorTextAnnouncementsEnabled")
        #expect(!prefs.textEnabled && prefs.voiceEnabled)
    }
}

@Suite struct CallPresenceTests {
    func detector(_ p: FakeCallProbes) -> CallPresenceDetector { CallPresenceDetector(probes: p) }

    @Test func orderCameraMicrophoneWindow() {
        let window = WindowListEntry(name: "Zoom Meeting")
        #expect(detector(.init(camera: true, microphone: true, windows: [window])).detect(ignoreMicrophone: false, faceTimePIDs: []) == .cameraInUse)
        #expect(detector(.init(microphone: true, windows: [window])).detect(ignoreMicrophone: false, faceTimePIDs: []) == .microphoneInUseByAnotherApp)
        #expect(detector(.init(microphone: true, windows: [window])).detect(ignoreMicrophone: true, faceTimePIDs: []) == .meetingWindowOnScreen)
        #expect(detector(.init(microphone: true, windows: [])).detect(ignoreMicrophone: true, faceTimePIDs: []) == nil)
        #expect(detector(.init(windows: nil)).detect(ignoreMicrophone: false, faceTimePIDs: []) == nil)
    }

    /// Any other holder, or holders that can't be read, still is.
    @Test func recordingAppsAndThisAppAreNotACall() {
        func reason(_ holders: [MicrophoneHolder]?) -> CallPresenceReason? {
            detector(.init(microphone: true, windows: [], holders: holders)).detect(ignoreMicrophone: false, faceTimePIDs: [])
        }
        let garageBand = MicrophoneHolder(bundleIdentifier: "com.apple.garageband10", pid: 10)
        let own = MicrophoneHolder(bundleIdentifier: "com.devfamz.helpii", pid: 11)
        let zoom = MicrophoneHolder(bundleIdentifier: "us.zoom.xos", pid: 12)
        #expect(reason([garageBand]) == nil)
        #expect(reason([garageBand, own]) == nil)
        #expect(reason([garageBand, zoom]) == .microphoneInUseByAnotherApp)
        #expect(reason([MicrophoneHolder(bundleIdentifier: nil, pid: 14)]) == .microphoneInUseByAnotherApp)
        #expect(reason(nil) == .microphoneInUseByAnotherApp)
        #expect(reason([]) == .microphoneInUseByAnotherApp)
        #expect(RecordingApps.bundleIdentifiers.count == 13)
        #expect(MicrophoneHolder(bundleIdentifier: nil, pid: 7).label == "pid 7")
    }

    @Test func obsAndAudacityAreRecordingAppsByTheChangelog() {
        func reason(_ holders: [MicrophoneHolder]) -> CallPresenceReason? {
            detector(.init(microphone: true, windows: [], holders: holders)).detect(ignoreMicrophone: false, faceTimePIDs: [])
        }
        #expect(reason([MicrophoneHolder(bundleIdentifier: "com.obsproject.obs-studio", pid: 20)]) == nil)
        #expect(reason([MicrophoneHolder(bundleIdentifier: "org.audacityteam.audacity", pid: 21)]) == nil)
        #expect(reason([MicrophoneHolder(bundleIdentifier: "com.obsproject.obs-studio", pid: 20), MicrophoneHolder(bundleIdentifier: "us.zoom.xos", pid: 22)]) == .microphoneInUseByAnotherApp)
    }

    @Test func theMicrophoneHoldersAreLoggedWithThe113Lines() {
        let lines = LockedLines()
        let probes = FakeCallProbes(microphone: true, windows: [], holders: [MicrophoneHolder(bundleIdentifier: "com.apple.QuickTimePlayerX", pid: 30)])
        _ = CallPresenceDetector(probes: probes, log: { category, message in lines.append("\(category): \(message)") }).detect(ignoreMicrophone: false, faceTimePIDs: [])
        #expect(lines.all == ["CallPresence: Microphone in use only by recorders or HeyHelpii: com.apple.QuickTimePlayerX"])
        #expect(CallPresenceDetector.holdersLine([MicrophoneHolder(bundleIdentifier: "us.zoom.xos", pid: 1), MicrophoneHolder(bundleIdentifier: nil, pid: 2)])
            == "Microphone held by: us.zoom.xos, pid 2")
    }

    @Test func ownMicrophoneUse() {
        #expect(!OwnMicrophoneUse(isVoiceStateIdle: true, isAlwaysOnVoiceModeEnabled: false, isDictationSessionActive: false).ignoresMicrophone)
        #expect(OwnMicrophoneUse(isVoiceStateIdle: false, isAlwaysOnVoiceModeEnabled: false, isDictationSessionActive: false).ignoresMicrophone)
        #expect(OwnMicrophoneUse(isVoiceStateIdle: true, isAlwaysOnVoiceModeEnabled: true, isDictationSessionActive: false).ignoresMicrophone)
        #expect(OwnMicrophoneUse(isVoiceStateIdle: true, isAlwaysOnVoiceModeEnabled: false, isDictationSessionActive: true).ignoresMicrophone)
    }

    @Test(arguments: ["Zoom Meeting", "ZOOM WEBINAR now", "Meet \u{2013} abc-defg", "Standup - Google Meet"])
    func titlePatternsMatch(title: String) {
        #expect(MeetingWindowRule.matches(.init(name: title), faceTimePIDs: []))
    }

    @Test(arguments: ["Meet - abc", "Microsoft Teams", "Webex", "zoom", ""])
    func otherTitlesDoNot(title: String) {
        #expect(!MeetingWindowRule.matches(.init(name: title), faceTimePIDs: []))
    }

    @Test func windowGates() {
        #expect(!MeetingWindowRule.matches(.init(alpha: 0.01, name: "zoom meeting"), faceTimePIDs: []))
        #expect(MeetingWindowRule.matches(.init(alpha: 0.02, name: "zoom meeting"), faceTimePIDs: []))
        #expect(!MeetingWindowRule.matches(.init(layer: 3, name: "zoom meeting"), faceTimePIDs: []))
        #expect(MeetingWindowRule.matches(.init(name: "zoom meeting"), faceTimePIDs: []), "absent alpha and layer read 1.0 and 0")
        #expect(MeetingWindowRule.matches(.init(ownerPID: 42), faceTimePIDs: [42]), "any normal FaceTime window counts")
        #expect(!MeetingWindowRule.matches(.init(layer: 25, ownerPID: 42), faceTimePIDs: [42]))
    }

    @Test func windowInfoParsing() {
        let info: [String: Any] = [kCGWindowAlpha as String: 0.5, kCGWindowLayer as String: 3,
                                   kCGWindowOwnerPID as String: Int32(7), kCGWindowOwnerName as String: "x",
                                   kCGWindowName as String: "y",
                                   kCGWindowBounds as String: ["X": 1, "Y": 2, "Width": 3, "Height": 4]]
        let entry = WindowListEntry(windowInfo: info)
        #expect(entry == WindowListEntry(alpha: 0.5, layer: 3, ownerPID: 7, ownerName: "x", name: "y", bounds: CGRect(x: 1, y: 2, width: 3, height: 4)))
        #expect(WindowListEntry(windowInfo: [:]) == WindowListEntry())
    }
}

@Suite struct FocusParserTests {
    @Test func assertionFirstRecordWins() {
        let root: [String: Any] = ["data": [
            ["storeAssertionRecords": "bad"],
            ["storeAssertionRecords": []],
            ["storeAssertionRecords": [["assertionDetails": ["assertionDetailsModeIdentifier": "first"]],
                                       ["assertionDetails": ["assertionDetailsModeIdentifier": "second"]]]],
            ["storeAssertionRecords": [["assertionDetails": ["assertionDetailsModeIdentifier": "later"]]]],
        ] as [[String: Any]]]
        #expect(FocusStoreParser.assertedMode(in: root) == "first")
    }

    @Test func assertionMissingIdentifierIsUnknownMode() {
        let root: [String: Any] = ["data": [["storeAssertionRecords": [["x": 1]]]]]
        #expect(FocusStoreParser.assertedMode(in: root) == "unknown-focus-mode")
        #expect(FocusStoreParser.assertedMode(in: [:]) == nil)
        #expect(FocusStoreParser.assertedMode(in: ["data": [[String: Any]]()]) == nil)
    }

    func period(_ sh: Int, _ sm: Int, _ eh: Int, _ em: Int, days: [Int]? = nil) -> [String: Any] {
        var p: [String: Any] = ["startTime": ["hour": sh, "minute": sm], "endTime": ["hour": eh, "minute": em]]
        if let days { p["weekdays"] = days }
        return p
    }

    @Test func sameDayPeriodIsHalfOpen() {
        let p = period(9, 0, 17, 0)
        #expect(FocusStoreParser.periodMatches(p, nowMinutes: 540, weekday: 2))
        #expect(FocusStoreParser.periodMatches(p, nowMinutes: 1019, weekday: 2))
        #expect(!FocusStoreParser.periodMatches(p, nowMinutes: 1020, weekday: 2))
        #expect(!FocusStoreParser.periodMatches(p, nowMinutes: 539, weekday: 2))
    }

    @Test func startEqualEndNeverMatches() {
        #expect(!FocusStoreParser.periodMatches(period(9, 0, 9, 0), nowMinutes: 540, weekday: 2))
    }

    @Test func overnightTailBelongsToYesterday() {
        let p = period(22, 0, 7, 0, days: [2]) // Monday night
        #expect(FocusStoreParser.periodMatches(p, nowMinutes: 23 * 60, weekday: 2))
        #expect(FocusStoreParser.periodMatches(p, nowMinutes: 60, weekday: 3), "Tuesday 01:00 is Monday's tail")
        #expect(!FocusStoreParser.periodMatches(p, nowMinutes: 60, weekday: 2), "Monday 01:00 belongs to Sunday")
        #expect(!FocusStoreParser.periodMatches(p, nowMinutes: 8 * 60, weekday: 3))
    }

    @Test func sundayTailWrapsToSaturday() {
        let p = period(22, 0, 7, 0, days: [7])
        #expect(FocusStoreParser.periodMatches(p, nowMinutes: 60, weekday: 1))
    }

    @Test func emptyWeekdaysMatchEveryDayAndBadTimesFail() {
        #expect(FocusStoreParser.periodMatches(period(9, 0, 10, 0, days: []), nowMinutes: 570, weekday: 5))
        #expect(!FocusStoreParser.periodMatches(["startTime": ["hour": 9], "endTime": ["hour": 10, "minute": 0]], nowMinutes: 570, weekday: 5))
    }

    func configuration(enabled: Any?, cls: String = "DNDModeConfigurationScheduleTrigger") -> [String: Any] {
        var trigger: [String: Any] = ["class": cls, "timePeriods": [period(9, 0, 17, 0)]]
        if let enabled { trigger["enabledSetting"] = enabled }
        return ["data": [["modeConfigurations": ["mode.a": ["triggers": ["triggers": [trigger]]]]]]]
    }

    @Test func scheduleRequiresClassAndEnabledTwo() {
        #expect(FocusStoreParser.scheduledMode(in: configuration(enabled: 2), hour: 10, minute: 0, weekday: 2) == "mode.a")
        #expect(FocusStoreParser.scheduledMode(in: configuration(enabled: 1), hour: 10, minute: 0, weekday: 2) == nil, "only 2 passes")
        #expect(FocusStoreParser.scheduledMode(in: configuration(enabled: nil), hour: 10, minute: 0, weekday: 2) == nil)
        #expect(FocusStoreParser.scheduledMode(in: configuration(enabled: 2, cls: "Other"), hour: 10, minute: 0, weekday: 2) == nil)
        #expect(FocusStoreParser.scheduledMode(in: configuration(enabled: 2), hour: 18, minute: 0, weekday: 2) == nil)
    }
}

private struct Node: MenuBarNode {
    var identifier: String?
    var children: [MenuBarNode] = []
    var textAttributes: [String?] = []
}

private struct FakeControlCenter: ControlCenterFocusReading {
    var roots: [MenuBarNode]?
    var localizedDefaultModeName = "Nicht stören"
    func menuBarRoots() -> [MenuBarNode]? { roots }
}

@Suite struct FocusResolutionTests {
    let date = Date(timeIntervalSince1970: 1_000_000)
    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }

    func assertions(_ id: String) -> [String: Any] {
        ["data": [["storeAssertionRecords": [["assertionDetails": ["assertionDetailsModeIdentifier": id]]]]]]
    }

    @Test func manualBeatsSchedule() {
        let detector = FocusModeDetector(store: FakeFocusStore(assertions: assertions("x")), controlCenter: nil, calendar: calendar)
        #expect(detector.resolve(at: date) == .manuallyEnabled("x"))
    }

    @Test func readableEmptyStoreSkipsFallback() {
        let cc = FakeControlCenter(roots: [Node(identifier: "focusmode", textAttributes: ["Do Not Disturb"])])
        let detector = FocusModeDetector(store: FakeFocusStore(assertions: ["data": []], readable: true), controlCenter: cc, calendar: calendar)
        #expect(detector.resolve(at: date) == nil)
    }

    @Test func unreadableStoreUsesFallback() {
        let cc = FakeControlCenter(roots: [Node(identifier: "com.apple.menuextra.FocusModes", textAttributes: ["Nicht stören", nil, ""])])
        let detector = FocusModeDetector(store: FakeFocusStore(readable: false), controlCenter: cc, calendar: calendar)
        #expect(detector.resolve(at: date) == .shownInMenuBar("com.apple.donotdisturb.mode.default"))
    }

    @Test func fallbackOtherTextAndNoTrust() {
        let cc = FakeControlCenter(roots: [Node(identifier: "focusmode", textAttributes: ["Work", "On"])])
        let detector = FocusModeDetector(store: FakeFocusStore(readable: false), controlCenter: cc, calendar: calendar)
        #expect(detector.resolve(at: date) == .shownInMenuBar("menu-bar:Work | On"))
        let untrusted = FocusModeDetector(store: FakeFocusStore(readable: false), controlCenter: FakeControlCenter(roots: nil), calendar: calendar)
        #expect(untrusted.resolve(at: date) == nil)
    }

    @Test func logIfChangedOnlyOnChange() {
        final class Sink: @unchecked Sendable { var lines: [String] = [] }
        let sink = Sink()
        let cc = FakeControlCenter(roots: [])
        let detector = FocusModeDetector(store: FakeFocusStore(readable: false), controlCenter: cc, calendar: calendar, log: { _, m in sink.lines.append(m) })
        _ = detector.resolve(at: date)
        _ = detector.resolve(at: date)
        #expect(sink.lines == ["Focus store unreadable. Menu bar Focus item reads: <menu bar has no Focus item>"])
    }

    @Test func searchDepthLimit() {
        func chain(_ depth: Int) -> MenuBarNode {
            depth == 0 ? Node(identifier: "focusmode") : Node(identifier: "x", children: [chain(depth - 1)])
        }
        #expect(ControlCenterFocusFallback.findFocusItem(roots: [chain(3)]) != nil, "depth 3 is searched")
        #expect(ControlCenterFocusFallback.findFocusItem(roots: [chain(4)]) == nil, "depth 4 is not")
    }

    @Test func searchBudgetIsSharedAcrossRoots() {
        let filler = Node(identifier: "x", children: Array(repeating: Node(identifier: "y") as MenuBarNode, count: 79))
        #expect(ControlCenterFocusFallback.findFocusItem(roots: [filler, Node(identifier: "FOCUSMODE")]) == nil, "80 nodes spent")
        let smaller = Node(identifier: "x", children: Array(repeating: Node(identifier: "y") as MenuBarNode, count: 78))
        #expect(ControlCenterFocusFallback.findFocusItem(roots: [smaller, Node(identifier: "FOCUSMODE")]) != nil)
    }

    @Test func fileStoreReadsUnderHome() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let store = FileFocusStore(homeDirectory: home)
        #expect(!store.isAssertionsFileReadable)
        #expect(store.readAssertions() == nil)
        let dir = home.appendingPathComponent("Library/DoNotDisturb/DB")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"data":[]}"#.utf8).write(to: dir.appendingPathComponent("Assertions.json"))
        try Data("[1]".utf8).write(to: dir.appendingPathComponent("ModeConfigurations.json"))
        #expect(store.isAssertionsFileReadable)
        #expect(store.readAssertions() != nil)
        #expect(store.readModeConfigurations() == nil, "must be a dictionary")
    }
}

@MainActor
@Suite struct QuietMonitorTests {
    final class Recorder { var ended = 0 }

    func make(camera: Bool = false, idle: Double = 1, clock: ManualClock, recorder: Recorder = Recorder(),
              probes: FakeCallProbes? = nil, keyboard: Double? = nil) -> QuietContextMonitor {
        QuietContextMonitor(
            call: CallPresenceDetector(probes: probes ?? FakeCallProbes(camera: camera)),
            focus: FocusModeDetector(store: FakeFocusStore(), controlCenter: nil),
            idle: FakeIdle(ages: [idle]),
            clock: clock,
            environment: .init(ownMicrophoneUse: { .init(isVoiceStateIdle: true, isAlwaysOnVoiceModeEnabled: false, isDictationSessionActive: false) },
                               faceTimePIDs: { [] }, keyboardActivityAge: { keyboard }, onQuietEnded: { recorder.ended += 1 }))
    }

    @Test func idleMinimumIncludesKeyboard() {
        #expect(IdleSeconds.compute(pointerAges: [300, 200], keyboardAge: 5) == 5)
        #expect(IdleSeconds.compute(pointerAges: [300, 200], keyboardAge: nil) == 200)
    }

    @Test func evaluatesAtOnceAndSleepsTwentySeconds() async {
        let clock = ManualClock(auto: true)
        clock.sleepLimit = 2
        let monitor = make(camera: true, clock: clock)
        monitor.start()
        await monitor.task?.value
        #expect(monitor.lastObservedQuietContextReason == .onCall(.cameraInUse))
        #expect(monitor.isQuiet)
        #expect(clock.sleeps == [20, 20])
    }

    @Test func idleOverLimitSkipsAndKeepsReason() async {
        let clock = ManualClock(auto: true)
        clock.sleepLimit = 1
        let monitor = make(camera: true, idle: 120.5, clock: clock)
        monitor.start()
        await monitor.task?.value
        #expect(monitor.lastObservedQuietContextReason == nil, "evaluation skipped")
        let atLimit = make(camera: true, idle: 120, clock: { let c = ManualClock(auto: true); c.sleepLimit = 1; return c }())
        atLimit.start()
        await atLimit.task?.value
        #expect(atLimit.isQuiet, "exactly 120 is not over")
    }

    @Test func keyboardActivityDefeatsIdleSkip() async {
        let clock = ManualClock(auto: true)
        clock.sleepLimit = 1
        let monitor = make(camera: true, idle: 500, clock: clock, keyboard: 3)
        monitor.start()
        await monitor.task?.value
        #expect(monitor.isQuiet)
    }

    @Test func onlyLeavingQuietRecomputesNotch() async {
        let clock = ManualClock(auto: true)
        let recorder = Recorder()
        let monitor = make(clock: clock, recorder: recorder)
        await monitor.evaluate()
        #expect(recorder.ended == 0, "nil to nil is no change")
        let quiet = make(camera: true, clock: clock, recorder: recorder)
        await quiet.evaluate()
        #expect(recorder.ended == 0)
    }

    @Test func stopClearsReason() async {
        let clock = ManualClock(auto: true)
        let monitor = make(camera: true, clock: clock)
        await monitor.evaluate()
        monitor.stop()
        #expect(monitor.lastObservedQuietContextReason == nil)
        #expect(monitor.task == nil)
    }

    @Test func enteringQuietFiresTheBeganHook() async {
        final class Probes: CallPresenceProbing, @unchecked Sendable {
            func isCameraRunningSomewhere() -> Bool { true }
            func isInputDeviceRunningSomewhere() -> Bool { false }
            func onScreenWindows() -> [WindowListEntry]? { [] }
        }
        var began = 0
        let monitor = QuietContextMonitor(
            call: CallPresenceDetector(probes: Probes()), focus: FocusModeDetector(store: FakeFocusStore(), controlCenter: nil),
            idle: FakeIdle(ages: [1]), clock: ManualClock(auto: true),
            environment: .init(ownMicrophoneUse: { .init(isVoiceStateIdle: true, isAlwaysOnVoiceModeEnabled: false, isDictationSessionActive: false) },
                               faceTimePIDs: { [] }, keyboardActivityAge: { nil }, onQuietEnded: {}, onQuietBegan: { began += 1 }))
        await monitor.evaluate()
        await monitor.evaluate()
        #expect(began == 1)
    }

    @Test func leavingQuietFiresOnce() async {
        final class Probes: CallPresenceProbing, @unchecked Sendable {
            var camera = true
            func isCameraRunningSomewhere() -> Bool { camera }
            func isInputDeviceRunningSomewhere() -> Bool { false }
            func onScreenWindows() -> [WindowListEntry]? { [] }
        }
        let probes = Probes()
        let recorder = Recorder()
        let monitor = QuietContextMonitor(
            call: CallPresenceDetector(probes: probes), focus: FocusModeDetector(store: FakeFocusStore(), controlCenter: nil),
            idle: FakeIdle(ages: [1]), clock: ManualClock(auto: true),
            environment: .init(ownMicrophoneUse: { .init(isVoiceStateIdle: true, isAlwaysOnVoiceModeEnabled: false, isDictationSessionActive: false) },
                               faceTimePIDs: { [] }, keyboardActivityAge: { nil }, onQuietEnded: { recorder.ended += 1 }))
        await monitor.evaluate()
        probes.camera = false
        await monitor.evaluate()
        await monitor.evaluate()
        #expect(recorder.ended == 1)
    }
}
