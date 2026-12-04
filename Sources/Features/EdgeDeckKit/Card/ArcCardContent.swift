import Foundation
import JobsKit
import HelpiiDesign

public struct HelpiiArcPlan: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public var text: String
        public var isDone: Bool
        public var isNow: Bool
        public init(text: String, isDone: Bool, isNow: Bool = false) {
            self.text = text
            self.isDone = isDone
            self.isNow = isNow
        }
    }

    public var steps: [Step]
    public init(steps: [Step]) { self.steps = steps }
    public var doneCount: Int { steps.filter(\.isDone).count }

    /// Completed is done; in progress (`inProgress` or `in_progress`) is now.
    public init(entries: [(step: String, status: String)]) {
        steps = entries.map { Step(text: $0.step, isDone: $0.status == "completed", isNow: $0.status == "inProgress" || $0.status == "in_progress") }
    }

    /// The first step now and not done, else the first not done.
    public var currentIndex: Int? { steps.firstIndex { $0.isNow && !$0.isDone } ?? steps.firstIndex { !$0.isDone } }

    /// The four rows shown, one finished step above the current one.
    public var visibleRange: Range<Int> {
        let anchor = currentIndex ?? steps.count
        let start = max(0, min(anchor - 1, steps.count - 4))
        return start..<min(steps.count, start + 4)
    }

    /// While a done job is finalizing, every step is done and "Finalizing" is now.
    public func finishing() -> HelpiiArcPlan {
        guard !steps.isEmpty else { return self }
        return HelpiiArcPlan(steps: steps.map { Step(text: $0.text, isDone: true) } + [Step(text: "Finalizing", isDone: false, isNow: true)])
    }
}

/// Paper of a card. Every card face sits on `fillHex` in `textInkHex`; `inkHex` is the pen ink, used by the title bar's
/// theme only. Default cream.
public struct ArcCardPaper: Equatable, Sendable {
    public var fillHex: String
    public var inkHex: String
    public var softHex: String
    public var textInkHex: String

    public init(fillHex: String, inkHex: String, softHex: String, textInkHex: String = "#2B2620") {
        self.fillHex = fillHex
        self.inkHex = inkHex
        self.softHex = softHex
        self.textInkHex = textInkHex
    }

    public static let cream = ArcCardPaper(fillHex: "#F3E9CC", inkHex: "#2D5BE3", softHex: "#FBF7EC", textInkHex: "#2B2620")

    /// Values of the card theme.
    public var theme: HelpiiCardTheme {
        HelpiiCardTheme(boardHex: fillHex, washHex: softHex, washAlpha: 0.62, accentDeepHex: inkHex)
    }
}

public struct ArcFile: Equatable, Identifiable, Sendable {
    public var path: String
    public var title: String
    public var isLink: Bool

    public var id: String { path }

    public init(path: String, title: String? = nil, isLink: Bool = false) {
        self.path = path
        self.title = isLink ? (HelpiiLinkName(urlString: path)?.chipTitle ?? "Link") : (title ?? (path as NSString).lastPathComponent)
        self.isLink = isLink
    }
}

public struct HelpiiArcCardContent: Equatable, Sendable {
    public var railKey: String
    public var title: String
    public var state: HelpiiStickyHeaderState
    public var paper: ArcCardPaper = .cream
    public var plan: HelpiiArcPlan?
    public var currentStepLine: String?
    public var summary: String?
    public var files: [ArcFile] = []
    public var threadID: String?
    public var helpiiSlug: String?
    public var jobID: String?
    public var taskIsRunning = false
    public var request: HelpiiCardFooterRequest?
    public var readyOutput: ReadyOutput?
    public var liveLine: String?
    /// The live line's step kind (`search`, `read`, …) for its glyph; nil draws the thinking mark.
    public var liveLineKind: String?
    /// The live line's sites and apps (`HelpiiLiveLine.icons`, `moreIcons`), drawn by `HelpiiLiveLineIconStack`.
    public var liveLineIcons: [ArcLiveLineIcon] = []
    public var liveLineMoreIcons = 0
    public var answer: HelpiiAnswer?
    public var isFinalizing = false
    public var whenLine: String = ""
    /// A resting Helpii's line from its shelf (`HelpiiCardLatest.label`): "Waiting for your answer", "Latest · 2 hours
    /// ago".
    public var latestLabel: String?
    public var isTourPlaceholder = false

    public init(railKey: String, title: String, state: HelpiiStickyHeaderState) {
        self.railKey = railKey
        self.title = title
        self.state = state
    }

    public init(job: HelpiiJob, task: JobTaskSnapshot?, isPinning: Bool = false) {
        let phase = JobRail.phase(job: job, task: task)
        self.init(railKey: "job:\(job.id)", title: job.displayName, state: HelpiiStickyHeaderState(job: job, phase: phase, isPinning: isPinning))
        summary = JobRail.subtitle(job: job, phase: phase, task: task)
        // A job with a task speaks in `HelpiiAppLiveStatus` lines when it needs them or stopped short. The reason stays
        // on the footer.
        if phase == .needsYou || phase == .failed || phase == .stopped, task != nil, job.summary != JobCopy.stoppedByYou {
            let live = HelpiiAppLiveStatus(job: job, task: task)
            if live.phase == .needsYou || live.phase == .failed { summary = live.line }
        }
        threadID = job.threadID
        jobID = job.id
        taskIsRunning = phase == .queued || phase == .working
        answer = job.answer ?? task?.finalAnswer
        let artifacts = job.latestReplyArtifactEntries ?? job.artifactEntries
        files = artifacts.map { ArcFile(path: $0, isLink: $0.lowercased().hasPrefix("http")) }
        if phase == .working || phase == .queued {
            liveLine = JobRail.subtitle(job: job, phase: phase, task: task)
        }
        switch phase {
        case .failed: request = .failed(reason: job.summary)
        case .stopped: request = .stopped(job.summary == JobCopy.stoppedByYou ? .stoppedByYou : (job.summary == ArcCopy.restarted ? .restarted : .cutOff))
        case .needsYou:
            if let step = task?.pendingUserStep ?? job.waitingStep {
                request = .userStep(step: step.step)
            } else if let reason = task?.pendingComputerUseRequest {
                request = .computerUse(reason: reason)
            } else if task?.requiresExtraEffortApproval == true {
                request = .extraUsage
            }
        case .done:
            if answer == nil { request = .ready(ReadyOutput.make(from: files)) }
        case .queued, .working:
            break
        }
    }

    /// Which face a card shows.
    public enum Face: Equatable, Sendable { case pinning, empty, answer, working, summary }

    public var face: Face {
        if state == .pinning { return .pinning }
        if answer != nil { return .answer }
        if plan != nil || liveLine != nil || state == .queued || state == .working { return .working }
        if state == .idle, summary == nil { return .empty }
        return .summary
    }
}

public extension ReadyOutput {
    static func make(from files: [ArcFile]) -> ReadyOutput {
        switch files.count {
        case 0: .nothing
        case 1: files[0].isLink ? .link(url: files[0].path) : .file(path: files[0].path, isDirectory: false)
        default: .files(count: files.count)
        }
    }
}

/// Callbacks a card raises. The app routes them to JobsKit, its turn loop and `NSWorkspace`.
public struct ArcCardActions {
    public var expand: () -> Void = {}
    public var stop: () -> Void = {}
    public var openFile: (ArcFile) -> Void = { _ in }
    public var fullReport: () -> Void = {}
    public var requestButton: (HelpiiCardFooterRequest, String) -> Void = { _, _ in }
    public var startNow: () -> Void = {}
    public var chooseAnswer: (String, String?) -> Void = { _, _ in }
    public var copyDraft: (String) -> Void = { _ in }
    public var openNext: (HelpiiAnswer.Next) -> Void = { _ in }
    public var openDoneLink: (String) -> Void = { _ in }
    public var voiceFollowUp: (Bool) -> Void = { _ in }
    public var holdKeysLabel: String = "" {
        didSet { holdState = .idle(keys: holdKeysLabel) }
    }
    public var holdState: HoldFollowUpState = .idle(keys: "")
    public var nextStep: (ArcNextStep) -> Void = { _ in }
    /// Analytics `edge_window_opened` for a Helpii subject.
    public var liveAppeared: () -> Void = {}
    /// The file stack's cue, `paper-place` at 0.14.
    public var fileCardsArrived: () -> Void = {}

    public init() {}
}

/// One icon of a card's live line, as a value: a site by its host, or an app.
public enum ArcLiveLineIcon: Equatable, Hashable, Sendable {
    case site(host: String)
    case app(toolkit: String, name: String)
}
