import AppKit
import HelpiiModel
import Combine
import SkillsKit
import Foundation
import InkNotesKit
import JobsKit
import LessonsKit
import AppCore
import ProactiveKit
import SettingsKit
import SwiftUI
import SystemContext
@testable import WorkApp

/// Turn loop stand-in: records requests, and answers from a script or waits until cancelled.
@MainActor
final class FakeTurnRunner: JobTurnRunning {
    enum Script { case reply(String), fail(String), hangUntilCancelled }
    var script: [Script] = []
    var fallback = Script.reply("Done.\n<SUMMARY>All done.</SUMMARY>")
    var requests: [JobTurnRequest] = []
    var steers: [String] = []
    var steerAccepts = true
    var events: [JobTurnEvent] = []
    var usage: JobTurnUsage?

    func runTurn(_ request: JobTurnRequest, events: @escaping @MainActor (JobTurnEvent) -> Void) async -> JobTurnOutcome {
        requests.append(request)
        for event in self.events { events(event) }
        let next = script.isEmpty ? fallback : script.removeFirst()
        switch next {
        case .reply(let text): return .finished(text: text, usage: usage)
        case .fail(let message): return .failed(message: message)
        case .hangUntilCancelled:
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000) }
            return .cancelled
        }
    }

    func steer(threadKey: String, text: String) -> Bool {
        steers.append(text)
        return steerAccepts
    }
}

final class ManualTimer: InkRepeatingTimer { func invalidate() {} }
struct ManualScheduler: InkTimerScheduling {
    func schedule(every interval: TimeInterval, action: @escaping @Sendable () -> Void) -> any InkRepeatingTimer { ManualTimer() }
}

struct NoProbe: AgentPermissionProbing {
    func dataStatus(id: String) async -> AgentPermissionStatus { .unknown }
    func automationStatus(bundleID: String) async -> AgentPermissionStatus { .unknown }
}

final class RecordingDiagnostics: DiagnosticsEnvironment, @unchecked Sendable {
    var written: [URL: String] = [:]
    func runLogShow(arguments: [String]) throws -> String { "log line" }
    func write(_ contents: String, to url: URL) throws { written[url] = contents }
    func createDirectory(_ url: URL) throws {}
}

@MainActor final class FakeIdle: ProactiveIdleTimeProviding { func secondsSinceLastInput() -> TimeInterval { 0 } }
@MainActor final class FakeFrontmost: FrontmostAppContextProviding {
    func currentContext(readBrowserPage: Bool) -> FrontmostAppContext { FrontmostAppContext(bundleIdentifier: nil) }
}
final class NoCalendar: UpcomingCalendarProviding, @unchecked Sendable {
    /// In call order.
    var calls: [String] = []
    func fetchUpcomingEvents(now: Date) async throws -> UpcomingCalendarFetchResult {
        calls.append("fetch")
        return UpcomingCalendarFetchResult(connected: false, events: [])
    }
    func requestAccessIfNeeded() async { calls.append("ask") }
}
@MainActor final class FakeNetwork: RoutineNetworkStatusProviding { var isOnline: Bool? = true }
@MainActor final class FakeDisplay: RoutineDisplayStateProviding { var isMainDisplayAsleep = false }
@MainActor final class FakeAwake: RoutineKeepAwakeControlling {
    var isOnACPower = false
    func setKeepAwake(_ active: Bool) {}
}
struct NoSweep: ProactiveSweepModelRunning {
    func runSweep(systemPrompt: String, requestJSON: String, researchOnly: Bool) async throws -> String { "{}" }
}
@MainActor final class NoGreeting: MorningGreetingPresenting {
    func ensureOverlayWindows() {}
    func streamGreeting(text: String, holdSeconds: Double) {}
}
@MainActor final class RecordingChimes: WorkChimes {
    var skills: [Bool] = []
    var jobs: [WorkJobChime] = []
    var textSends = 0
    func playJob(_ cue: WorkJobChime) { jobs.append(cue) }
    func playTextSend() { textSends += 1 }
    func play(_ chime: ProactiveChime, volume: Double) {}
    func playSkill(up: Bool) { skills.append(up) }
}
struct NoWorkspace: LessonWorkspace {
    func recycle(_ url: URL) async throws {}
    func reveal(_ url: URL) {}
    func open(_ url: URL) {}
}

/// Records panels. No window opens.
@MainActor final class RecordingPanels: WorkPanelPresenting {
    var presented: [WorkPanelSpec] = []
    var open: Set<String> = []
    func present(_ spec: WorkPanelSpec, content: AnyView) {
        presented.append(spec)
        open.insert(spec.id)
    }
    func close(id: String) { open.remove(id) }
    func isPresented(id: String) -> Bool { open.contains(id) }
}

@MainActor final class RecordingVoice: ProactiveVoiceLane {
    var notes: [String] = []
    var spoken: [String] = []
    var narrated: [(instruction: String, input: String, note: String)] = []
    var adjustments: [UUID] = []
    func addAppNote(_ text: String) { notes.append(text) }
    func speakExactLine(_ line: String) { spoken.append(line) }
    var suppressesSpokenAcknowledgement: Bool { true }
    func beginAdjustmentTurn(cardID: UUID, note: String) { adjustments.append(cardID) }
    func endAdjustmentTurn(cardID: UUID) {}
    func playMorningPaper(voiceText: String, noteJSON: String) -> Bool { false }
    func narrateMorningInvitation(instruction: String, inputJSON: String, voiceLaneNote: String) { narrated.append((instruction, inputJSON, voiceLaneNote)) }
}

@MainActor
final class WorkHarness {
    let root: URL
    let suite: String
    let defaults: UserDefaults
    let secrets = InMemoryKeyRingSecretStore()
    let environment: AppContext
    let work: WorkFeature
    let runner = FakeTurnRunner()
    let chimes = RecordingChimes()
    let diagnostics = RecordingDiagnostics()
    let panels = RecordingPanels()
    var opened: [URL] = []
    var revealed: [String] = []
    var presented: [String?] = []
    var terminated = false
    var dockPolicySets: [Bool] = []
    var erasePresented = 0
    let clock: Box<Date>

    final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    init(now: Date = Date(), holdWindow: Bool = false, sharedEnvironment: AppContext? = nil, bundledSkills: URL? = nil, sweepRunner: (any ProactiveSweepModelRunning)? = nil, appFactsTutorial: Bool = false) {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = TestSuites.take()
        defaults = UserDefaults(suiteName: suite)!
        environment = sharedEnvironment ?? AppContext(
            paths: AppPaths(support: root), defaults: defaults, assets: BundledAssets(roots: []),
            keys: CachedAPIKeyProvider(ring: APIKeyRing(defaults: defaults, secrets: secrets)), capture: CaptureRegistry(policy: WindowCapturePolicy { [] })
        )
        let clock = Box(now)
        self.clock = clock
        var box: WorkHarness?
        let chimes = chimes
        let diagnostics = diagnostics
        let platform = WorkPlatform(
            openURL: { box?.opened.append($0) }, revealFile: { box?.revealed.append($0) }, pickFiles: { $0(["/tmp/picked.txt"]) },
            presentHomeWindow: { key, _ in box?.presented.append(key) },
            isRegularActivationPolicy: { false }, setRegularActivationPolicy: { box?.dockPolicySets.append($0) }, terminate: { box?.terminated = true },
            presentLocalErase: { _ in box?.erasePresented += 1 }, chooseFolder: { _ in nil }, startWelcomeTour: {},
            permissionProbe: NoProbe(), diagnostics: diagnostics,
            frontmostBrowser: NoFrontmostBrowser(), inkScheduler: ManualScheduler(), idle: FakeIdle(), frontmost: FakeFrontmost(),
            calendar: NoCalendar(), network: FakeNetwork(), display: FakeDisplay(), keepAwake: FakeAwake(), sweepRunner: sweepRunner ?? NoSweep(), greeting: NoGreeting(),
            appFacts: {
                var facts = ProactiveAppSnapshot()
                facts.onboardingTutorialEngaged = appFactsTutorial
                return facts
            },
            chimes: chimes, appVersion: ("1.0", "1"), bundledSkillsFolder: bundledSkills, presentPanels: panels
        )
        let jobEnvironment = JobEnvironment(now: { clock.value })
        work = WorkFeature(
            environment: environment, platform: platform, lessonWorkspace: NoWorkspace(), jobEnvironment: jobEnvironment,
            launchSleep: holdWindow ? { _ in try await Task.sleep(nanoseconds: 30_000_000_000) } : { _ in }, proactiveStore: defaults
        )
        work.late.turns = runner
        environment.features.work = work
        box = self
    }

    func cleanUp() {
        work.jobs.workFolder.flush()
        TestSuites.giveBack(suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// Runs main-actor work until `condition` holds.
    func wait(_ what: String = "", until condition: () -> Bool) async -> Bool {
        for _ in 0..<1500 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        return condition()
    }

    func finishedJob(_ id: String) async -> HelpiiJob? {
        _ = await wait { !work.jobs.running.values.isEmpty == false && work.jobs.store.book.job(id: id)?.outcome != .working }
        return work.jobs.store.book.job(id: id)
    }
}

extension StreamedToolCall {
    init(_ name: String, _ input: JSONValue) { self.init(id: UUID().uuidString, name: name, input: input) }
}
