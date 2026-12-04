import AppKit
import HelpiiModel
import Foundation
import InkNotesKit
import JobsKit
import LessonsKit
import AppCore
import ProactiveKit
import ProactiveKitPlatform
import SettingsKit
import SwiftUI
import ViewersKit

// New features this feature asks for. Each is reported to the shell stage, which connects them to Companion.

/// One agent turn for a job or a Helpii.
public struct JobTurnRequest: Equatable, Sendable {
    public var jobID: String?
    public var helpiiSlug: String?
    public var threadKey: String
    public var turnID: String
    public var title: String
    /// The user-role text of this turn, already routed and wrapped.
    public var prompt: String
    /// Standing context for this turn only, in order. Sections the ledger says the thread already has are left out.
    public var systemAdditions: [String]
    /// The folder file tools are confined to.
    public var workspace: URL
    public var attachments: [URL]
    /// A routine's scheduled run, which picks its own lane and is exempt from some quiet rules.
    public var isRoutineRun = false
    /// The per-turn note, after the user message, so the system prompt stays byte-stable.
    public var turnNote: String?
    public var goal: String?
    /// What the person asked this turn, as the chat shows it (a Helpii's work piece keeps it).
    public var visibleAsk: String?

    public init(
        jobID: String?, helpiiSlug: String?, threadKey: String, turnID: String, title: String, prompt: String,
        systemAdditions: [String], workspace: URL, attachments: [URL]
    ) {
        self.jobID = jobID
        self.helpiiSlug = helpiiSlug
        self.threadKey = threadKey
        self.turnID = turnID
        self.title = title
        self.prompt = prompt
        self.systemAdditions = systemAdditions
        self.workspace = workspace
        self.attachments = attachments
    }
}

/// One step of the plan a job shows (`update_plan`'s `{step, status}`; the app's `turn/plan/updated`).
public struct JobPlanStep: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable { case pending, inProgress = "in_progress", completed }
    public var text: String
    public var status: Status

    public init(text: String, status: Status) {
        self.text = text
        self.status = status
    }
}

public enum JobTurnEvent: Equatable, Sendable {
    case commentary(String)
    /// Reply text as it streams. The Home thread's live turn draws it.
    case textDelta(String)
    case thinking(String)
    case tool(name: String, argument: String?)
    case plan([JobPlanStep])
    /// A note tool's JSON input so far. `InkBridge` applies it to the saved text, then `InkLiveNoteFiles.streamed`.
    case noteStreamed(tool: String, arguments: String)
    /// What a `web_search` returned in this turn.
    case searchResults([WebSearchHit])
    /// The launch reached this stage (`JobLaunchStage`); its label is the status line until the work itself speaks.
    case launchStage(JobLaunchStage)
    /// Files the turn created, changed or deleted, as it found them.
    case fileDiffs([JobFileDiffItem])
    /// An `exec` program's batch so far; the live line shows it, replaced in place.
    case programBatch(HelpiiProgramBatch)
}

public struct JobTurnUsage: Equatable, Sendable {
    public var model: String
    public var usage: AnthropicUsage

    public init(model: String, usage: AnthropicUsage) {
        self.model = model
        self.usage = usage
    }
}

public enum JobTurnOutcome: Equatable, Sendable {
    case finished(text: String, usage: JobTurnUsage?)
    case failed(message: String)
    case cancelled
}

/// Implemented by Companion: the own-key turn loop. While `runTurn` is awaited, the runner is the only writer of the
/// conversation file and updates `thread` only. Work appends display messages before and after. It honours task cancellation.
/// It runs tools through `TurnHooks.execute`, which tries `WorkInterface.execute` for Work's tools.
@MainActor
public protocol JobTurnRunning: AnyObject {
    func runTurn(_ request: JobTurnRequest, events: @escaping @MainActor (JobTurnEvent) -> Void) async -> JobTurnOutcome
    /// Messages API has no steer: insert at the next tool boundary. False when no turn can take it.
    func steer(threadKey: String, text: String) -> Bool
}

/// Implemented by Companion over ShortcutsKitUI (the spine's note on shortcut rows).
@MainActor
public protocol WorkShortcutRows: AnyObject {
    func row(for slot: ShortcutPageSlot) -> AnyView
    func resetShortcuts()
    func pageDisappeared()
    var routineCaps: AnyView { get }
    /// The talk chip's label on the Home composer.
    var talkKeyLabel: String? { get }
}

/// Implemented by Companion, which owns VoiceKit and DictationKit. Work has no dependency on either.
@MainActor
public protocol WorkSettingsCatalogs: AnyObject {
    var voiceLanguages: [SettingsLanguage] { get }
    var voiceSections: [VoiceTileSection] { get }
    func refreshVoiceSections() async
    var dictationLanguages: [SettingsLanguage] { get }
    var models: [DeveloperModelChoice] { get }
    /// The Voice page's search over a provider's library. Nil where there is none.
    var voiceFinder: (any VoiceFinderServices)? { get }
}

public extension WorkSettingsCatalogs {
    func refreshVoiceSections() async {}
    var voiceFinder: (any VoiceFinderServices)? { nil }
}

/// Implemented by Companion's drawing stack: the parts of the canvas LessonsKit needs beyond `CompanionInterface`.
@MainActor
public protocol WorkLessonCanvases: AnyObject {
    var saveCanvas: any LessonSaveCanvas { get }
    var offerCanvas: any LessonOfferCanvas { get }
    var answerHost: any LessonAnswerHost { get }
}

/// Late-bound like `FeatureRegistry`, read when acting. Nil means not ready. Weak: the shell owns the implementors.
@MainActor
public final class WorkLateBindings {
    public weak var turns: (any JobTurnRunning)?
    public weak var shortcuts: (any WorkShortcutRows)?
    public weak var catalogs: (any WorkSettingsCatalogs)?
    public weak var lessonCanvases: (any WorkLessonCanvases)?
    /// The full voice lane. Without it only `speakExactLine` works, through `CompanionInterface.speak`.
    public weak var voice: (any ProactiveVoiceLane)?
    /// Companion owns the service.
    public var launchesAtLogin: () -> Bool = { false }
    public var setLaunchesAtLogin: (Bool) -> Void = { _ in }
    /// Folds the notch if it is on a peek. The shell connects it.
    public var collapseNotchPeek: () -> Void = {}
    /// Settings › Developer › "Start a fresh session". Companion owns the voice session.
    public var startFreshVoiceSession: () -> Void = {}

    public init() {}
}

/// Everything here that touches the system. `.live` builds nothing that prompts: no probe until the Agents page opens,
/// no monitor. Tests pass fakes.
@MainActor
public struct WorkPlatform {
    public var openURL: (URL) -> Void
    /// `NSWorkspace.open`'s answer, for `open_artifact`'s `opened`. Nil: `openURL`, taken as opened.
    public var openURLReporting: ((URL) -> Bool)?
    func openReporting(_ url: URL) -> Bool {
        guard let openURLReporting else {
            openURL(url)
            return true
        }
        return openURLReporting(url)
    }
    /// Nil when the script failed. Tests keep the default: nothing runs.
    public var runAppleScript: @Sendable ([String]) async -> String? = { _ in nil }
    public var revealFile: (String) -> Void
    public var pickFiles: (@escaping ([String]) -> Void) -> Void
    public var presentHomeWindow: ((_ key: String?, _ fallback: () -> Void) -> Void)?
    /// What a bug report's state adds about this Mac. Reads only, nothing that prompts.
    public var diagnosticFacts: () -> [String: String] = { [:] }
    public var isRegularActivationPolicy: () -> Bool
    public var setRegularActivationPolicy: (Bool) -> Void
    public var terminate: () -> Void
    public var presentLocalErase: (LocalEraseFlowModel) -> Void
    public var chooseFolder: (AgentFolderPanelConfiguration) async -> String?
    public var startWelcomeTour: () -> Void
    public var permissionProbe: any AgentPermissionProbing
    public var diagnostics: any DiagnosticsEnvironment
    public var frontmostBrowser: any FrontmostBrowserReading
    public var inkScheduler: any InkTimerScheduling
    public var idle: any ProactiveIdleTimeProviding
    public var frontmost: any FrontmostAppContextProviding
    public var calendar: any UpcomingCalendarProviding
    public var network: any RoutineNetworkStatusProviding
    public var display: any RoutineDisplayStateProviding
    public var keepAwake: any RoutineKeepAwakeControlling
    public var sweepRunner: any ProactiveSweepModelRunning
    public var greeting: any MorningGreetingPresenting
    public var appFacts: () -> ProactiveAppSnapshot
    public var startNetworkObserver: () -> Void
    public var chimes: any WorkChimes
    public var appVersion: (short: String, build: String)
    /// `Contents/Resources/Skills` in the app (scripts/build-app.sh). Nil in tests that don't seed.
    public var bundledSkillsFolder: URL?
    /// Builds and fronts a panel. Nil means nothing is shown: tests stay windowless.
    public var presentPanels: WorkPanelPresenting?
    /// Plain download of a remote image in a document. Nil keeps the text fallback.
    public var remoteImageLoader: (any MarkdownRemoteImageLoading)?

    public init(
        openURL: @escaping (URL) -> Void, revealFile: @escaping (String) -> Void, pickFiles: @escaping (@escaping ([String]) -> Void) -> Void,
        presentHomeWindow: ((_ key: String?, _ fallback: () -> Void) -> Void)? = nil,
        isRegularActivationPolicy: @escaping () -> Bool, setRegularActivationPolicy: @escaping (Bool) -> Void, terminate: @escaping () -> Void,
        presentLocalErase: @escaping (LocalEraseFlowModel) -> Void, chooseFolder: @escaping (AgentFolderPanelConfiguration) async -> String?,
        startWelcomeTour: @escaping () -> Void,
        permissionProbe: any AgentPermissionProbing, diagnostics: any DiagnosticsEnvironment, frontmostBrowser: any FrontmostBrowserReading,
        inkScheduler: any InkTimerScheduling, idle: any ProactiveIdleTimeProviding, frontmost: any FrontmostAppContextProviding,
        calendar: any UpcomingCalendarProviding, network: any RoutineNetworkStatusProviding, display: any RoutineDisplayStateProviding,
        keepAwake: any RoutineKeepAwakeControlling, sweepRunner: any ProactiveSweepModelRunning, greeting: any MorningGreetingPresenting,
        appFacts: @escaping () -> ProactiveAppSnapshot,
        startNetworkObserver: @escaping () -> Void = {}, chimes: any WorkChimes, appVersion: (short: String, build: String),
        bundledSkillsFolder: URL? = nil, presentPanels: WorkPanelPresenting? = nil, remoteImageLoader: (any MarkdownRemoteImageLoading)? = nil
    ) {
        self.bundledSkillsFolder = bundledSkillsFolder
        self.presentPanels = presentPanels
        self.remoteImageLoader = remoteImageLoader
        self.openURL = openURL
        self.revealFile = revealFile
        self.pickFiles = pickFiles
        self.presentHomeWindow = presentHomeWindow
        self.isRegularActivationPolicy = isRegularActivationPolicy
        self.setRegularActivationPolicy = setRegularActivationPolicy
        self.terminate = terminate
        self.presentLocalErase = presentLocalErase
        self.chooseFolder = chooseFolder
        self.startWelcomeTour = startWelcomeTour
        self.permissionProbe = permissionProbe
        self.diagnostics = diagnostics
        self.frontmostBrowser = frontmostBrowser
        self.inkScheduler = inkScheduler
        self.idle = idle
        self.frontmost = frontmost
        self.calendar = calendar
        self.network = network
        self.display = display
        self.keepAwake = keepAwake
        self.sweepRunner = sweepRunner
        self.greeting = greeting
        self.appFacts = appFacts
        self.startNetworkObserver = startNetworkObserver
        self.chimes = chimes
        self.appVersion = appVersion
    }
}

/// Sounds this feature asks for, so tests stay silent. The live one calls `ChimePlayer.shared`.
@MainActor
public protocol WorkChimes: AnyObject {
    func play(_ chime: ProactiveChime, volume: Double)
    func playSkill(up: Bool)
    /// Job sounds, by HelpiiSound's trigger table (`agentDone` 0.70, `agentClose` 0.35, `agentLaunch` 0.55, `agentNeedsYou` 0.80).
    func playJob(_ cue: WorkJobChime)
    func playTextSend()
}

public extension WorkChimes {
    func playJob(_ cue: WorkJobChime) {}
    func playTextSend() {}
}

/// For tests and machines with nothing to read: watchers see no URL and steps continue through the I'm done button.
public struct NoFrontmostBrowser: FrontmostBrowserReading {
    public init() {}
    public func frontmostBrowserURL() -> String? { nil }
}

extension WorkPlatform {
    /// `isHelpiiDockIconEnabled`, absent means on. Calls the setter only when the policy differs.
    public func applyDockPolicy(defaults: UserDefaults) {
        let enabled = defaults.object(forKey: SharedPreferenceKey.dockIcon) as? Bool ?? true
        if isRegularActivationPolicy() != enabled { setRegularActivationPolicy(enabled) }
    }
}
