import HelpiiDesign
import EdgeDeckKit
import Foundation
import HomeWindowKit
import InkNotesKit
import InkNotesUI
import JobsKit
import AppCore
import SwiftUI

extension ShelfWork {
    public func noteFace(for content: HelpiiArcCardContent) -> AnyView? { noteFace(content) }

    /// The deck's card: answer face, plan, live line, files and request. The shell adds `EdgeCardProviding` (Surfaces), which features can't import.
    public func cardContent(for item: DeckItem) -> HelpiiArcCardContent {
        switch item.subject {
        case .job(let id, _):
            guard let job = lane.store.book.job(id: id) else { break }
            return jobCard(job)
        case .helpii(let slug):
            return helpiiCard(slug: slug, title: item.title)
        default:
            break
        }
        return HelpiiArcCardContent(railKey: item.railID, title: item.title, state: .working)
    }

    static func paper(stock: HelpiiPaperStock) -> ArcCardPaper {
        let tones: (ink: String, soft: String, text: String)
        switch stock {
        case .sky: tones = ("#1B3A8C", "#EBF1FD", "#0E1A1F")
        case .butter: tones = ("#5A3A00", "#FCF5E3", "#1C1606")
        case .mint: tones = ("#1D5A33", "#E9F6EC", "#0F2417")
        case .periwinkle: tones = ("#2B3990", "#F0EEFD", "#141A38")
        case .peach: tones = ("#8A3B0F", "#FDEEE5", "#2D190B")
        case .blush: tones = ("#7A1F35", "#FCE9F1", "#2C1418")
        case .kraft: tones = ("#5A3D16", "#F4EEE2", "#2B2114")
        case .cream: tones = ("#2D5BE3", "#FBF7EC", "#2B2620")
        }
        return ArcCardPaper(fillHex: stock.fillHex, inkHex: tones.ink, softHex: tones.soft, textInkHex: tones.text)
    }

    private func paper(_ job: HelpiiJob) -> ArcCardPaper {
        // Fixed tones.
        Self.paper(stock: HomeBridge.stock(forCloud: job.cloudColorName))
    }

    private func jobCard(_ job: HelpiiJob) -> HelpiiArcCardContent {
        let task = lane.tasks[job.id]
        var content = HelpiiArcCardContent(job: job, task: task, isPinning: pinned.contains(job.id))
        content.paper = paper(job)
        if let thread = job.threadID {
            content.plan = plan(thread: thread)
            if let line = inkSteps?.lines[thread]?.text { content.currentStepLine = line }
            // The glyph of the step the line shows.
            if let line = inkSteps?.lines[thread], line.text == content.liveLine {
                content.liveLineKind = line.kind.rawValue
                content.liveLineIcons = liveIcons(line)
                content.liveLineMoreIcons = line.moreIcons
            }
        }
        let phase = JobRail.phase(job: job, task: task)
        if phase == .done, let answer = content.answer {
            content.whenLine = answer.whenLine(checkedAt: job.finishedAt, nextCheckAt: nextCheck(job.id), now: lane.nowForCards())
        }
        if let question = lane.questions.question(jobID: job.id) {
            // `ask_user`: the card says what it waits for; answers go on the Home card.
            content.liveLine = question.question
            content.request = .userStep(step: question.question)
        }
        return content
    }

    /// The job's plan with each step's status; nil when there is none.
    private func plan(thread: String) -> HelpiiArcPlan? {
        guard let steps = inkSteps?.plans[thread], !steps.isEmpty else { return nil }
        let statuses = inkSteps?.planStatuses[thread] ?? []
        return HelpiiArcPlan(entries: steps.enumerated().map { index, text in (text, statuses.indices.contains(index) ? statuses[index] : "pending") })
    }

    /// The card follows the Helpii's task. With none this session it rests.
    private func helpiiCard(slug: String, title: String) -> HelpiiArcCardContent {
        let task = lane.helpiiTasks[slug]
        let phase = task.map(JobRail.phase(task:))
        let state: EdgeDeckKit.HelpiiStickyHeaderState
        switch phase {
        case nil: state = .idle
        case .queued?: state = .queued
        case .working?: state = .working
        case .needsYou?: state = .needsYou
        case .failed?: state = .failed
        case .stopped?: state = .stopped
        case .done?: state = .done
        }
        var content = HelpiiArcCardContent(railKey: "helpii:\(slug)", title: title, state: state)
        content.helpiiSlug = slug
        let thread = lane.environment.conversations.all().first { $0.agentSlug == slug }?.threadKey
        content.threadID = thread
        content.taskIsRunning = thread.map { lane.isThreadRunning($0) } ?? false
        content.summary = task?.finalSummary ?? task?.failureSummary
        content.answer = task?.finalAnswer
        content.files = (task?.userFacingArtifactPaths ?? []).map { ArcFile(path: $0, isLink: $0.lowercased().hasPrefix("http")) }
        // Resting or finished, an open question waits on them; resting with none, the newest piece shows.
        if phase == nil || phase == .done {
            lane.workPieces.load(slug: slug)
            let pieces = lane.workPieces.worksBySlug[slug] ?? []
            if let latest = HelpiiCardLatest.resting(shelf: HelpiiWorkShelf.build(pieces), pieces: pieces, now: lane.nowForCards()),
               latest.kind == .needsYou || phase == nil {
                if latest.kind == .needsYou { content.state = .needsYou }
                content.latestLabel = latest.label
                if !latest.text.isEmpty { content.summary = latest.text }
                if phase == nil { content.files = latest.artifactEntries.map { ArcFile(path: $0, isLink: $0.lowercased().hasPrefix("http")) } }
            }
        }
        if let thread {
            if let line = inkSteps?.lines[thread]?.text { content.currentStepLine = line }
        }
        // A Helpii paused for extra usage asks on its card too.
        if task?.requiresExtraEffortApproval == true { content.request = .extraUsage }
        switch phase {
        case .failed?: content.request = .failed(reason: task?.failureSummary)
        case .stopped?: content.request = .stopped(.stoppedByYou)
        case .done?: if content.answer == nil { content.request = .ready(ReadyOutput.make(from: content.files)) }
        default: break
        }
        if let thread, let question = lane.questions.question(threadKey: thread) {
            content.liveLine = question.question
        } else if let thread, let line = inkSteps?.lines[thread] {
            content.liveLine = line.text
            content.liveLineKind = line.kind.rawValue
            content.liveLineIcons = liveIcons(line)
            content.liveLineMoreIcons = line.moreIcons
        } else if content.taskIsRunning {
            content.liveLine = task?.latestActivityText ?? task?.latestThinkingHeading
        }
        return content
    }

    /// A live line's icons.
    private func liveIcons(_ line: InkLiveLine) -> [ArcLiveLineIcon] {
        line.icons.map { icon in
            switch icon {
            case .site(let host): return .site(host: host)
            case .app(let toolkit, let name): return .app(toolkit: toolkit, name: name)
            }
        }
    }

    /// The card's "Always approve" and "Approve once" both let the paused turn go on; "Always approve" also turns
    /// Settings › Agents › Auto-approve extra usage on (`extra_usage_always_approve`, `extra_usage_approve_once`).
    public func answerExtraUsage(railKey: String, title: String) {
        let threadKey: String?
        if railKey.hasPrefix("job:") {
            threadKey = lane.tasks[String(railKey.dropFirst(4))]?.threadID
        } else if railKey.hasPrefix("helpii:") {
            threadKey = lane.helpiiTasks[String(railKey.dropFirst(7))]?.threadID
        } else {
            threadKey = nil
        }
        guard let threadKey else { return }
        lane.answerExtraUsage(threadKey: threadKey, approve: true, always: title == HelpiiCardFooterRequest.extraUsage.buttons.first?.title)
    }

    /// Card buttons the deck leaves at defaults. Called by Surfaces with the button's title.
    public func performRequest(jobID: String, title: String) {
        // Its answers go on the Home card, and no step is pending to continue.
        if lane.questions.question(jobID: jobID) != nil {
            openHomeAction("job:\(jobID)")
            return
        }
        switch title {
        case "Retry":
            lane.retry(jobID: jobID)
        case "I'm done":
            lane.continueStep(jobID: jobID, via: .button)
        default:
            openHomeAction("job:\(jobID)")
        }
    }

    public func prewarm(item: DeckItem) async {
        if case .helpii(let slug) = item.subject { loadHelpii(slug: slug) }
    }

    public func renderNoteImages(scale: CGFloat) async {}
}

// MARK: The note in Home's document column and the notch's document view

extension InkBridge {
    /// The note's owner, from its file path.
    func noteID(forPath path: String, jobs: JobsLane) -> String? {
        guard (path as NSString).lastPathComponent == InkNotePaths.noteFileName else { return nil }
        let folder = (path as NSString).deletingLastPathComponent
        if let job = jobs.store.jobs.first(where: { ($0.folderPath as NSString).standardizingPath == (folder as NSString).standardizingPath }) { return InkNoteTarget.job(id: job.id).noteID }
        for identity in jobs.roster.identities {
            let agents = HelpiiRosterRules.workspacePath(root: jobs.root.root(), slug: identity.slug)
            if ((agents as NSString).deletingLastPathComponent as NSString).standardizingPath == (folder as NSString).standardizingPath {
                return InkNoteTarget.helpii(slug: identity.slug).noteID
            }
        }
        return nil
    }

    /// The paper for a note file. Loads the file if the store hasn't seen it yet, as after a relaunch.
    public func noteHost(path: String, jobs: JobsLane) -> AnyView? {
        guard let noteID = noteID(forPath: path, jobs: jobs) else { return nil }
        if store.versions(for: noteID).isEmpty, let text = try? String(contentsOfFile: path, encoding: .utf8) {
            _ = store.ingest(noteID: noteID, path: path, text: text)
        }
        var host = WorkNoteHost(bridge: self, noteID: noteID, path: path, jobs: jobs, store: store)
        host.routinePaused = routinePausedForJob
        host.routineLabel = routineLabelForJob
        return AnyView(host)
    }
}

struct WorkNoteHost: View {
    let bridge: InkBridge
    let noteID: String
    let path: String
    @ObservedObject var jobs: JobsLane
    @ObservedObject var store: InkNoteStore

    /// A settled note still lands words the pen hasn't finished, so the clock runs until it's done: a paused clock would hold them back for good.
    static func clockRuns(isWorking: Bool, note: InkLiveNote, now: Date) -> Bool {
        isWorking || InkBridge.noteClock(now) < note.penFreeAt
    }

    private var isWorking: Bool {
        guard noteID.hasPrefix("job:") else { return false }
        return jobs.tasks[String(noteID.dropFirst(4))]?.lifecycle == .running
    }

    /// The job's stamp and sticker.
    private var marks: WorkNoteMarks {
        guard noteID.hasPrefix("job:") else { return WorkNoteMarks() }
        let id = String(noteID.dropFirst(4))
        guard let job = jobs.store.book.job(id: id) else { return WorkNoteMarks() }
        let statuses = job.threadID.flatMap { bridge.steps.planStatuses[$0] } ?? []
        let plan = statuses.isEmpty ? nil : (done: statuses.filter { $0 == "completed" }.count, total: statuses.count)
        return WorkNoteMarks.marks(WorkNoteMarks.phase(job: job, task: jobs.tasks[id], routinePaused: routinePaused(id)), routineLabel: routineLabel(id), plan: plan)
    }

    var routinePaused: (String) -> Bool? = { _ in nil }
    var routineLabel: (String) -> String? = { _ in nil }

    var body: some View {
        ScrollView {
            TimelineView(.animation(paused: !Self.clockRuns(isWorking: isWorking, note: store.liveNote(for: noteID), now: Date()))) { context in
                bridge.noteView(noteID: noteID, notePath: path, isWorking: isWorking, clock: InkBridge.noteClock(context.date), marks: marks)
            }
            .padding(16)
        }
    }
}
