import HelpiiModel
import Foundation
import JobsKit
import AppCore
import ProactiveKit
import SettingsKit

/// A job sound, by what happened. `ChimeTrigger` holds the volumes.
public enum WorkJobChime: Equatable, Sendable {
    case launched, finished, artifactOpened, stopped, needsYou, failed
    /// A running job agreed to a steer with a thumbs-up.
    case steerTapback
}

enum JobCopyWorking { static let line = JobCopy.workingOnIt }

public struct WorkFinishFacts: Equatable, Sendable {
    public var outcome: HelpiiJob.Outcome
    public var taskNeedsUser: Bool
    public var summary: String?
    public var artifacts: [String]
    public var compatibilityMode: Bool
    public var quiet: Bool
    public var tutorial: Bool
    public var voiceAnnouncements: Bool
    public var textAnnouncements: Bool
    public var isRoutineRun: Bool
    public var isJob = false

    public init(outcome: HelpiiJob.Outcome, taskNeedsUser: Bool, summary: String?, artifacts: [String], compatibilityMode: Bool, quiet: Bool, tutorial: Bool, voiceAnnouncements: Bool, textAnnouncements: Bool, isRoutineRun: Bool) {
        self.outcome = outcome
        self.taskNeedsUser = taskNeedsUser
        self.summary = summary
        self.artifacts = artifacts
        self.compatibilityMode = compatibilityMode
        self.quiet = quiet
        self.tutorial = tutorial
        self.voiceAnnouncements = voiceAnnouncements
        self.textAnnouncements = textAnnouncements
        self.isRoutineRun = isRoutineRun
    }
}

public struct WorkFinishPlan: Equatable, Sendable {
    public enum Open: Equatable, Sendable { case none, open(String), holdForTutorial(String) }
    public var chime: WorkJobChime?
    public var open: Open = .none
    public var speaks = false
    public var bubble = false
    public var spokenText: String?
}

public enum WorkFinishPolicy {
    /// `Job "<title>" (job_id: <id>)`, `Helpii "<name>" (helpii_slug: <slug>)`, else the name quoted.
    public static func noteSubject(jobID: String?, title: String?, helpiiSlug: String?, name: String?) -> String {
        if let jobID { return "Job \"\(nonBlank(title) ?? nonBlank(name) ?? "Your job")\" (job_id: \(jobID))" }
        if let helpiiSlug { return "Helpii \"\(nonBlank(name) ?? helpiiSlug)\" (helpii_slug: \(helpiiSlug))" }
        return "\"\(nonBlank(name) ?? "A task")\""
    }

    /// With none of them: the summary on one line, at most 400 characters.
    public static func finishedNote(subject: String, answer: JobsKit.HelpiiAnswer?, report: String?, files: [String], summary: String?) -> String {
        var lines: [String] = []
        if let facts = answer?.hostJSON() { lines.append("The facts for their card: \(facts)") }
        if let text = nonBlank(report) {
            let cut = text.count > reportLimit ? String(text.prefix(reportLimit)) + "\u{2026} (cut here; helpii_memory has the rest)" : text
            lines.append("Its full report, which they can open from the chat:\n<report>\n\(cut)\n</report>")
        }
        if !files.isEmpty { lines.append("Files it made: \(files.prefix(6).joined(separator: ", "))") }
        if !lines.isEmpty { return "[App] \(subject) finished. \(lines.joined(separator: "\n"))" }
        let line = String((summary ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces).prefix(400))
        return line.isEmpty ? "[App] \(subject) finished." : "[App] \(subject) finished: \(line)"
    }

    static let reportLimit = 6000

    private static func nonBlank(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// Quiet stops voice and bubble; sounds of the finished work are the job card's.
    public static func plan(_ facts: WorkFinishFacts) -> WorkFinishPlan {
        var plan = WorkFinishPlan()
        switch facts.outcome {
        case .stopped: plan.chime = .stopped
        case .failed: plan.chime = .failed
        case .done: plan.chime = facts.taskNeedsUser ? .needsYou : .finished
        default: break
        }
        guard facts.outcome == .done else { return plan }
        if !facts.isJob, let first = facts.artifacts.first, !facts.taskNeedsUser {
            plan.open = facts.tutorial ? .holdForTutorial(first) : .open(first)
            if !facts.tutorial { plan.chime = .artifactOpened }
        }
        let text = facts.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !facts.compatibilityMode, !facts.taskNeedsUser, !text.isEmpty, !facts.quiet else { return plan }
        plan.spokenText = text
        plan.speaks = facts.voiceAnnouncements
        plan.bubble = !plan.speaks && facts.textAnnouncements
        return plan
    }

    /// Same meaning as.
    public static func openedInstruction(didOpen: Bool) -> String {
        var line = "A background job just finished. Say so in one brief, warm sentence. Do not call tools or draw."
        if didOpen {
            line += " Its result is already open on their screen: say that, and drop any offer to open it. Do not read file paths aloud."
        }
        return line
    }

    public static func silentNote(name: String, slug: String?, failed: Bool, task: String) -> String {
        let who = slug.map { "\"\(name)\" (helpii_slug: \($0))" } ?? "\"\(name)\""
        let retry = slug == nil ? "start it again with sessions_spawn" : "send that Helpii the same task with sessions_send"
        return "[Agent progress] Background context only; don't reply to it. \(who) \(failed ? "FAILED" : "was INTERRUPTED (stopped before finishing)"). Its task was: \(task). Use this if they ask what happened. If they ask to retry or try again, \(retry) in their words."
    }
}

/// A finished job, for whoever owns the voice. The Companion's cue path waits for a free voice, follows quiet and is cancelled by a press.
public struct WorkFinishedAnnouncement: Equatable, Sendable {
    public var jobID: String
    public var name: String
    public var text: String
    public var didOpen: Bool
    public var isRoutineRun: Bool
    public var hasMoreQueuedWork: Bool
}

/// One chat hand-off event: a job or Helpii started a turn, or came back from one.
public struct WorkHandOffEvent: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable { case finished, failed, stopped, needsYou }
    public var jobID: String?
    public var helpiiSlug: String?
    public var title: String
    public var threadID: String
    public var taskTitle: String?
    public var isRoutineRun: Bool
    /// nil for a start.
    public var outcome: Outcome?
    public var reply: String?
    public var fullReply: String?
    public var artifacts: [String]
    public var followUps: [String]
    /// The sites the turn read (`sitesReadThisTurn`), for the chat's chip.
    public var sitesRead: [String] = []
}

/// Runs the plan after a job's turn ends. Voice waits for the mouth to be free: poll 0.12 s, settle 1.5 s, cap 180 s.
@MainActor
public final class WorkJobFinisher {
    public static let voicePoll: TimeInterval = 0.12
    public static let voiceSettle: TimeInterval = 1.5
    public static let voiceCap: TimeInterval = 180
    /// The wait passed before an announcement's bubble.
    public static let bubbleSeconds: TimeInterval = 6

    private unowned let work: WorkFeature
    private var opened: Set<UUID> = []
    private var heldForTutorial: [(path: String, thread: String?, key: String)] = []
    var sleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    var now: () -> Date = Date.init
    public private(set) var lastPlan: WorkFinishPlan?
    /// Set by the shell. When set, voice and bubble belong to it: exactly one path speaks. Without it this type speaks by itself.
    public var announce: ((WorkFinishedAnnouncement) -> Void)?
    /// Set by the shell: the text thread's hand-off store records each start and return.
    public var handOff: ((WorkHandOffEvent) -> Void)?

    init(work: WorkFeature) { self.work = work }

    private func flag(_ key: String) -> Bool {
        work.environment.defaults.object(forKey: key) == nil ? true : work.environment.defaults.bool(forKey: key)
    }

    func turnBegan(_ request: JobTurnRequest) {
        work.platform.chimes.playJob(.launched)
        let job = request.jobID.flatMap { work.jobs.store.book.job(id: $0) }
        handOff?(WorkHandOffEvent(jobID: request.jobID, helpiiSlug: request.helpiiSlug, title: job?.displayName ?? request.title, threadID: request.threadKey,
                                  taskTitle: job?.prompt, isRoutineRun: request.isRoutineRun, outcome: nil, reply: nil, fullReply: nil, artifacts: [], followUps: []))
    }

    func turnEnded(_ request: JobTurnRequest, task: JobTaskSnapshot, outcome: HelpiiJob.Outcome) {
        guard let key = request.jobID.map({ "job:\($0)" }) ?? request.helpiiSlug.map({ "helpii:\($0)" }) else { return }
        let job = request.jobID.flatMap { work.jobs.store.book.job(id: $0) }
        let name = job?.displayName ?? request.title
        let snapshot = work.proactive.adapters.snapshot
        let state = work.environment.companionState
        var facts = WorkFinishFacts(
            outcome: outcome,
            taskNeedsUser: task.pendingComputerUseRequest != nil || task.requiresExtraEffortApproval || task.pendingUserStep != nil,
            summary: task.finalSummary, artifacts: task.userFacingArtifactPaths,
            compatibilityMode: state.isCompatibilityModeActive, quiet: state.isQuiet, tutorial: snapshot.onboardingTutorialEngaged,
            voiceAnnouncements: flag(SettingsKey.agentVoiceAnnouncements), textAnnouncements: flag(SettingsKey.agentCursorTextAnnouncements),
            isRoutineRun: request.isRoutineRun
        )
        facts.isJob = request.jobID != nil
        let plan = WorkFinishPolicy.plan(facts)
        lastPlan = plan
        let handOffOutcome: WorkHandOffEvent.Outcome = switch outcome {
        case .done, .working: facts.taskNeedsUser ? .needsYou : .finished
        case .failed: .failed
        case .stopped: .stopped
        }
        let full = (task.finalResponseMarkdown ?? task.finalSummary ?? task.failureSummary)?.trimmingCharacters(in: .whitespacesAndNewlines)
        handOff?(WorkHandOffEvent(jobID: request.jobID, helpiiSlug: request.helpiiSlug, title: name, threadID: request.threadKey, taskTitle: job?.prompt,
                                  isRoutineRun: request.isRoutineRun, outcome: handOffOutcome,
                                  reply: (task.finalSummary ?? task.failureSummary)?.trimmingCharacters(in: .whitespacesAndNewlines),
                                  fullReply: full?.isEmpty == false ? full : nil, artifacts: task.userFacingArtifactPaths, followUps: task.suggestedNextActions,
                                  sitesRead: task.sitesReadThisTurn))
        if let chime = plan.chime { work.platform.chimes.playJob(chime) }
        // A Helpii's finished turn leaves a piece of work on its shelf (a job with no Helpii leaves none).
        if outcome == .done, let slug = request.helpiiSlug, let piece = HelpiiWorkPiece.finishedTurn(
            slug: slug, threadID: request.threadKey, turnID: request.turnID, ask: request.visibleAsk ?? request.prompt,
            reply: task.finalResponseMarkdown ?? "", completedName: nil, finalSummary: task.finalSummary,
            artifactPaths: task.userFacingArtifactPaths, isRoutineRun: request.isRoutineRun, finishedAt: Date())
        {
            try? work.jobs.workPieces.save(piece)
        }
        if outcome != .done {
            work.late.voice?.addAppNote(WorkFinishPolicy.silentNote(name: name, slug: request.helpiiSlug, failed: outcome == .failed, task: job?.prompt ?? request.prompt))
            return
        }
        // The voice lane knows what came back, with the facts to build its card from, so a later "what did it find?" or
        // show_result has them.
        let subject = WorkFinishPolicy.noteSubject(jobID: request.jobID, title: job?.title, helpiiSlug: request.helpiiSlug, name: name)
        work.late.voice?.addAppNote(WorkFinishPolicy.finishedNote(
            subject: subject, answer: task.finalAnswer, report: task.finalResponseMarkdown, files: task.userFacingArtifactPaths, summary: task.finalSummary))
        var didOpen = false
        switch plan.open {
        case .open(let path):
            if opened.insert(task.taskID).inserted {
                work.home.autoOpenDocument(path: path, threadID: request.threadKey, key: key)
                didOpen = true
            }
        case .holdForTutorial(let path):
            if opened.insert(task.taskID).inserted {
                heldForTutorial.append((path, request.threadKey, key))
            }
        case .none:
            break
        }
        if let announce {
            let reply = task.finalSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !reply.isEmpty, !facts.taskNeedsUser else { return }
            let queued = request.jobID.map { work.jobs.hasQueuedFollowUps(jobID: $0) } ?? false
            announce(WorkFinishedAnnouncement(jobID: request.jobID ?? key, name: name, text: reply, didOpen: didOpen, isRoutineRun: request.isRoutineRun, hasMoreQueuedWork: queued))
            return
        }
        guard let text = plan.spokenText else { return }
        if plan.speaks {
            Task { [weak self] in await self?.speakWhenFree(text: text, didOpen: didOpen, name: name) }
        } else if plan.bubble {
            work.showNotice?(text, Self.bubbleSeconds)
        }
    }

    /// The tutorial ended: what it held opens now (`auto_open HELD for tutorial`).
    public func releaseHeldArtifacts() {
        let held = heldForTutorial
        heldForTutorial = []
        for item in held { work.home.autoOpenDocument(path: item.path, threadID: item.thread, key: item.key) }
    }

    private func speakWhenFree(text: String, didOpen: Bool, name: String) async {
        let state = work.environment.companionState
        var waited: TimeInterval = 0
        while waited < Self.voiceCap {
            if state.voiceState == .idle {
                await sleep(Self.voiceSettle)
                waited += Self.voiceSettle
                if state.voiceState == .idle { break }
            } else {
                await sleep(Self.voicePoll)
                waited += Self.voicePoll
            }
        }
        guard !state.isQuiet, !state.isCompatibilityModeActive else { return }
        let input = "Completed task result: \(text)"
        if let voice = work.late.voice {
            voice.narrateMorningInvitation(instruction: WorkFinishPolicy.openedInstruction(didOpen: didOpen), inputJSON: input, voiceLaneNote: "[helpii update] \(name) finished: \(text)")
        } else {
            work.environment.features.companion?.speak(text)
        }
    }
}
