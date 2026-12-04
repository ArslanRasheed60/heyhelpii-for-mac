import HelpiiDesign
import HelpiiModel
import Combine
import EdgeDeckKit
import Foundation
import HomeWindowKit
import InkNotesKit
import InkNotesUI
import JobsKit
import LessonsKit
import NotchChatUI
import AppCore
import PortraitsKit
import ProactiveKit
import ProactiveKitPlatform
import SettingsKit
import SkillsKit
import SwiftUI

/// The Work feature: jobs, routing, the roster, proactive, Home, Settings, viewers, portraits, ink, lessons and skills.
/// Building it opens nothing: no window, no Keychain read, no timer that prompts. `start()` is the launch step.
@MainActor
public final class WorkFeature: WorkInterface {
    public static let appName = "HeyHelpii"
    /// Where `~/.agents/skills` and `~/.claude/skills` are looked for; nil is the real home folder (tests set it).
    public var userHomeOverride: URL?
    public let environment: AppContext
    /// `show_result`'s per-turn tallies (`OneBrainJobReports`).
    var showResultTally = ShowResultTally()
    public let late: WorkLateBindings
    public internal(set) var platform: WorkPlatform
    public let jobs: JobsLane
    public let skillsBridge: SkillsBridge
    public let ink: InkBridge
    public let proactive: ProactiveBridge
    public let lessons: LessonsBridge
    public let portraits: PortraitsBridge
    public let home: HomeBridge
    public let settings: SettingsBridge
    public let shelf: ShelfWork
    public let notch: NotchWork

    var skillResearchSlugs: [String: String] = [:]
    /// Job to slug, kept after the job ends so the create form's poll can find the skill.
    var skillCreations: [String: String] = [:]
    /// A short bubble. The shell connects it to Surfaces.
    public var showNotice: ((_ text: String, _ seconds: TimeInterval) -> Void)?
    public private(set) lazy var finisher = WorkJobFinisher(work: self)
    public let suggestionsPage: WorkSuggestionsModel
    public let skillsPanels: WorkSkillsPanels
    public let skillSeeding: WorkSkillSeeding
    private var adjustmentVoiceWatch: AnyCancellable?
    private var lifecycle: WorkspaceLifecycleObserver?

    public init(environment: AppContext, platform: WorkPlatform, late lateBindings: WorkLateBindings? = nil, lessonWorkspace: (any LessonWorkspace)? = nil, jobEnvironment: JobEnvironment = .live, proactiveClock: any ProactiveClock = SystemProactiveClock(), launchSleep: (@Sendable (TimeInterval) async throws -> Void)? = nil, proactiveStore: (any ProactiveKeyValueStore)? = nil) {
        self.environment = environment
        self.platform = platform
        let late = lateBindings ?? WorkLateBindings()
        self.late = late
        let jobs: JobsLane
        if let launchSleep {
            jobs = JobsLane(environment: environment, late: late, frontmostBrowser: platform.frontmostBrowser, jobEnvironment: jobEnvironment, launchSleep: launchSleep)
        } else {
            jobs = JobsLane(environment: environment, late: late, frontmostBrowser: platform.frontmostBrowser, jobEnvironment: jobEnvironment)
        }
        self.jobs = jobs
        let skillsBridge = SkillsBridge(paths: environment.paths, defaults: environment.defaults)
        self.skillsBridge = skillsBridge
        ink = InkBridge(root: environment.paths.inkRoot, scheduler: platform.inkScheduler)
        let adapters = ProactiveAdapters(jobs: jobs, platform: platform, environment: environment, late: late)
        proactive = ProactiveBridge(adapters: adapters, environment: environment, platform: platform, clock: proactiveClock, store: proactiveStore ?? environment.defaults)
        lessons = lessonWorkspace.map { LessonsBridge(environment: environment, late: late, workspace: $0) } ?? LessonsBridge(environment: environment, late: late)
        portraits = PortraitsBridge(environment: environment, roster: jobs.roster)
        home = HomeBridge(environment: environment, platform: platform, late: late, jobs: jobs)
        settings = SettingsBridge(environment: environment, platform: platform, late: late, jobs: jobs, proactive: proactive)
        shelf = ShelfWork(jobs: jobs)
        shelf.offeredCardIDs = { [weak proactive] in Set(proactive?.coordinator.suggestions.cards.map(\.id) ?? []) }
        notch = NotchWork(jobs: jobs, ink: ink, lessons: lessons)
        notch.paper = { [weak home] key in home?.paperStocks.stock(forKey: key) ?? .cream }
        let roster = jobs.roster
        let snapshot = adapters
        suggestionsPage = WorkSuggestionsModel(
            suggestions: proactive.coordinator.suggestions, helpiiName: { roster.identity(slug: $0)?.name }, compatibilityMode: { snapshot.snapshot.compatibilityMode }
        )
        let panels = platform.presentPanels
        skillSeeding = WorkSkillSeeding(bundled: platform.bundledSkillsFolder, skillsRoot: environment.paths.skillsRoot)
        var research: ((String) async -> String?)?
        var finished: ((String) async -> String?)?
        skillsPanels = WorkSkillsPanels(model: WorkSkillsModel(manager: skillsBridge.skills), presenter: { panels }, startResearch: { await research?($0) }, finishedSkill: { await finished?($0) })
        wire(adapters: adapters)
        research = { [weak self] in await self?.startSkillResearch(topic: $0) }
        finished = { [weak self] in await self?.finishedSkill(jobID: $0) }
    }

    private func wire(adapters: ProactiveAdapters) {
        suggestionsPage.onOpen = { [weak self] in self?.home.show(key: nil) }
        suggestionsPage.onVisibleTurnNote = { [weak late] in late?.voice?.addAppNote($0) }
        home.suggestionsPage = suggestionsPage
        settings.routines.onOpenSuggestions = { [weak self] in self?.suggestionsPage.open() }
        settings.routines.presenter = { [weak self] in
            // The page model follows the cards (`rebuild` on each change), so the first waiting idea is current here.
            guard let page = self?.suggestionsPage else { return nil }
            guard let card = page.page.cards.first else { return nil }
            return AnyView(WorkSuggestionPresenter(card: card, appearance: page.appearance(card.appearanceKey)))
        }
        var wasListening = false
        suggestionsPage.appearance = { [weak self] key in
            guard let self else { return PortraitRoster.defaultAppearance(forSlug: key) }
            return PortraitRoster.appearance(forSlug: key, in: RosterPortraits(roster: self.jobs.roster.stored))
        }
        adjustmentVoiceWatch = environment.companionState.$voiceState.sink { [weak self] state in
            self?.suggestionsPage.voiceState = state
            let listening = state == .listening
            if wasListening, !listening { DispatchQueue.main.async { self?.suggestionsPage.voiceAnswerEnded() } }
            wasListening = listening
        }
        home.skillsPanels = skillsPanels
        home.openPortraitEditor = { [weak self] in self?.openPortraitEditor(slug: $0) }
        home.ink = ink
        shelf.inkSteps = ink.steps
        ink.routinePausedForJob = { [weak self] id in self?.proactive.coordinator.routines.routines.first { $0.jobID == id }?.isPaused }
        ink.routineLabelForJob = { [weak self] id in
            self?.proactive.coordinator.routines.routines.first { $0.jobID == id }.map { RoutineCadence.label(for: $0, calendar: .current) }
        }
        shelf.nextCheck = { [weak self] id in self?.proactive.coordinator.routines.routines.first { $0.jobID == id }?.nextRunAt }
        shelf.openHomeAction = { [weak self] key in self?.openHomeWindow(key: key) }
        shelf.showJobInNotchChat = { [weak self] id in self?.environment.features.surfaces?.showJobInNotchChat(jobID: id) ?? false }
        shelf.showJobReportInNotch = { [weak self] id in self?.environment.features.surfaces?.showJobReportInNotch(jobID: id) ?? false }

        // Home needs portraits and settings; settings needs nothing back.
        home.settingsPage = { [weak self] binding in
            guard let self else { return AnyView(EmptyView()) }
            // The page fills the card, with metrics from the model's 900 x 640.
            return AnyView(self.settings.page(selection: binding).environment(\.homeSpaceSurfaceMetrics, SettingsBridge.windowSurfaceMetrics))
        }
        home.applyPortraits = { [weak self] root in
            guard let self else { return root }
            return AnyView(self.portraits.apply(to: root))
        }

        // Standing context for a turn.
        jobs.routinesForTurn = { [weak self] jobID, slug in
            let all = self?.proactive.coordinator.routines.routines ?? []
            return all.filter { slug != nil ? $0.helpiiSlug == slug : $0.jobID == jobID }.map {
                RoutineDigest(routineID: $0.id, title: $0.title, schedule: "every \(Int($0.intervalSeconds / 60)) minutes", isPaused: $0.isPaused)
            }
        }
        jobs.standingSkills = { [weak self] in
            guard let self else { return nil }
            // Their own skill folders after the library's (`<their_skills>`).
            let parts = [self.skillsBridge.skills.agentCatalog, self.skillSeeding.bundledCatalog(), UserSkillFolders.block(UserSkillFolders.directories(home: self.userHome))].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
        }
        jobs.onTurnBegan = { [weak self] request in self?.finisher.turnBegan(request) }
        // A job's turn has its plan and no note; a Helpii's writes its live note, with the note tools unless
        // `HelpiiAgentHarnessNoteToolsOff` is set, then with file tools.
        jobs.noteBrief = { [weak self] target, folder, ask, routine in
            guard let self, case .helpii = target else { return nil }
            let writer: InkBrief.NoteWriter = self.environment.defaults.bool(forKey: ModelDefaultsKeys.noteToolsOff) ? .fileTools : .noteTools
            return self.ink.beginTurn(target: target, folder: folder, ask: ask, isRoutineRun: routine, writer: writer)
        }
        jobs.onEvent = { [weak self] request, event in
            self?.ink.handle(event, target: Self.target(request), threadKey: request.threadKey)
        }
        jobs.onTurnEnded = { [weak self] request, task, outcome in
            self?.turnEnded(request, task: task, outcome: outcome)
            self?.finisher.turnEnded(request, task: task, outcome: outcome)
        }

        // The skill library's app-side hooks.
        skillsBridge.appNote = { [weak late] note in late?.voice?.addAppNote(note) }
        skillsBridge.playSkill = { [weak self] up in self?.platform.chimes.playSkill(up: up) }
        // A running job's thumbs-up to a steer is heard, not drawn.
        jobs.tapbacks.onAcknowledged = { [weak self] _, _ in
            self?.platform.chimes.playJob(.steerTapback)
            self?.home.refresh()  // The thumbs-up shows under the message.
        }
        skillsBridge.skills.onOwnSkillCreationFinished = { [weak self] skill, succeeded in self?.ownSkillFinished(skill, succeeded: succeeded) }
        ink.sender.playSound = { [weak self] _ in self?.platform.chimes.playTextSend() }
        shelf.noteFace = { [weak self] content in self?.noteFace(for: content) }

        // The paper.
        ink.sendToThing = { [weak self] noteID, message in self?.sendFromNote(noteID: noteID, message: message) }
        ink.openFile = { [weak self] in self?.home.openFile(path: $0) }
        ink.isRunning = { [weak self] noteID in
            guard let self, noteID.hasPrefix("job:") else { return false }
            return self.jobs.tasks[String(noteID.dropFirst(4))]?.lifecycle == .running
        }
        ink.routineControls = { [weak self] in
            (self?.proactive.coordinator.routines.routines ?? []).map {
                InkRoutineControl(id: $0.id, title: $0.title, intervalMinutes: $0.intervalMinutes, isPaused: $0.isPaused, isPausedAfterFailures: RoutineRowViewModel(routine: $0, isRunning: false).pausedByFailures)
            }
        }
        ink.setRoutinePaused = { [weak self] id, paused in self?.proactive.coordinator.routines.setPaused(id: id, paused) }
        ink.setRoutineInterval = { [weak self] id, minutes in
            self?.proactive.coordinator.routines.updateSchedule(id: id, intervalSeconds: Double(minutes) * 60, scheduledMinuteOfDay: nil, scheduledWeekday: nil, scheduledWeekdays: nil)
        }
        ink.runRoutineNow = { [weak self] id in _ = self?.proactive.coordinator.routines.launch(id: id, trigger: .manual) }
    }

    private static func target(_ request: JobTurnRequest) -> InkNoteTarget {
        request.jobID.map { .job(id: $0) } ?? .helpii(slug: request.helpiiSlug ?? "")
    }

    private func sendFromNote(noteID: String, message: String) {
        if noteID.hasPrefix("job:") {
            jobs.followUp(jobID: String(noteID.dropFirst(4)), text: message)
        } else if noteID.hasPrefix("helpii:") {
            jobs.sendToHelpii(slug: String(noteID.dropFirst(7)), text: message)
        }
    }

    /// The top of the note on an arc card: the card's note once it has one.
    private func noteFace(for content: HelpiiArcCardContent) -> AnyView? {
        let target: InkNoteTarget
        let folder: String
        if let id = content.jobID, let job = jobs.store.book.job(id: id) {
            target = .job(id: id)
            folder = job.folderPath
        } else if let slug = content.helpiiSlug {
            target = .helpii(slug: slug)
            folder = (HelpiiRosterRules.workspacePath(root: jobs.root.root(), slug: slug) as NSString).deletingLastPathComponent
        } else {
            return nil
        }
        return ink.topOfNote(target: target, path: InkNotePaths.notePath(inFolder: folder), isWorking: content.taskIsRunning)
    }

    /// A bubble when the skills panels are closed.
    private func ownSkillFinished(_ skill: PowerUp, succeeded: Bool) {
        guard !skillsPanels.isShowingAnyPanel else { return }
        showNotice?(Self.skillFinishedLine(name: skill.displayName, succeeded: succeeded), 6)
    }

    nonisolated static func skillFinishedLine(name: String, succeeded: Bool) -> String {
        succeeded
            ? "your \(name) skill is ready in the skills panel."
            : "i couldn't finish the \(name) skill. see the skills panel."
    }

    private func turnEnded(_ request: JobTurnRequest, task: JobTaskSnapshot, outcome: HelpiiJob.Outcome) {
        ink.endTurn(target: Self.target(request), threadKey: request.threadKey)
        if let jobID = request.jobID {
            proactive.adapters.turnEnded(jobID: jobID, task: task, outcome: outcome)
            // Saving a draft takes the slug out, so one still here ended without a draft, whatever the outcome.
            if let slug = skillResearchSlugs.removeValue(forKey: jobID) {
                let backend = skillsBridge.skillBackend
                let skills = skillsBridge.skills
                Task {
                    try? await backend.failCreation(slug: slug)
                    await skills.refreshLibrary()
                }
            }
            if let json = task.routineJSON {
                let approvals = environment.approvals
                let proactive = proactive
                let thread = request.threadKey
                // The turn has ended, so this card carries no turn id: it can't be allowed "for this turn".
                Task { _ = await proactive.applyRoutineRequest(json: json, jobID: jobID, threadKey: thread, turnID: nil, approvals: approvals) }
            }
        }
        home.refresh()
    }

    // MARK: Launch, called by the shell and only in order

    /// Hooks only: touches no network and starts no monitor.
    public func prepare() async {
        skillSeeding.seed()
        DocumentPreviewInstaller.install(remoteImages: platform.remoteImageLoader, noteHost: { [weak self] path in
            guard let self else { return nil }
            return self.ink.noteHost(path: path, jobs: self.jobs)
        })
        jobs.afterMigration()
    }

    /// Timers and wake handling.
    public func start() async {
        platform.startNetworkObserver()
        let observer = WorkspaceLifecycleObserver()
        let coordinator = proactive.coordinator
        observer.onWillSleep = { coordinator.handleWillSleep() }
        observer.onDidWake = { coordinator.handleDidWake() }
        observer.onScreensDidWake = { coordinator.handleScreensDidWake() }
        observer.start()
        lifecycle = observer
        coordinator.start()
        await skillsBridge.refreshAtLaunch()
        jobs.nameAllJobsOnce()
    }

    public func shutdown() async {
        lifecycle?.stop()
        lifecycle = nil
        proactive.coordinator.stop()
    }

    // MARK: WorkInterface

    /// Helpiis, then jobs, then routines.
    public var voiceRosterNotes: [ContextNote] {
        var notes: [ContextNote] = []
        if !jobs.roster.identities.isEmpty { notes.append(Self.rosterNote("[Your Helpiis]", helpiisNote())) }
        notes.append(Self.rosterNote("[Your jobs]", yourJobsNote()))
        notes.append(RosterNotes.routines(proactive.coordinator.routines.routines.map {
            RoutineDigest(routineID: $0.id, title: $0.title, schedule: "every \(Int($0.intervalSeconds / 60)) minutes", isPaused: $0.isPaused, owner: jobs.roster.identity(slug: $0.helpiiSlug)?.name)
        }))
        return notes
    }

    private static func rosterNote(_ prefix: String, _ text: String) -> ContextNote {
        ContextNote(prefix: prefix, body: text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) : text)
    }

    public var voiceSkillCatalog: String? { SkillCatalogPrompt.voiceCatalog(skills: skillsBridge.skills.activeSkills) }
    public var edgeShelfWork: any EdgeShelfWork { shelf }
    public var notchLiveWork: any NotchLiveWorkProviding { notch }
    /// A work's note chip for the notch update card (`NotchWork.noteChip`).
    public func noteChip(forRailKey key: String, size: CGFloat) -> NotchHandOffChip? { notch.noteChip(forRailKey: key, size: size) }

    @discardableResult
    public func startJob(_ request: JobStartRequest) async -> String? {
        if let thread = request.threadKey, let existing = jobs.jobID(forThread: thread) {
            jobs.followUp(jobID: existing, text: request.prompt)
            return existing
        }
        return jobs.startJob(request).id
    }

    public func followUp(jobID: String, text: String) { jobs.followUp(jobID: jobID, text: text) }
    public func markSeen(jobID: String) { jobs.store.markSeen(jobID) }
    public func openHomeWindow(key: String?) { home.show(key: key) }
    @discardableResult
    public func routeDocument(path: String, key: String?, threadID: String?) -> Bool { home.routeDocument(path: path, key: key, threadID: threadID) }
    public func refreshAgentFileIndex() { shelf.fileIndex.refresh() }
    public func openHomeWindow(key: String?, sourceRect: CGRect?) { home.show(key: key, sourceRect: sourceRect) }
    @discardableResult
    public func replayDrawing(lessonID: String, onWhiteBoard: Bool) -> Bool { lessons.replay(lessonID: lessonID, onWhiteBoard: onWhiteBoard) }

    public func openPortraitEditor(slug: String) {
        let model = WorkPortraitEditorModel(slug: slug, portraits: portraits)
        let panels = platform.presentPanels
        panels?.present(.portraitEditor, content: AnyView(portraits.apply(to: WorkPortraitEditorView(model: model, close: { panels?.close(id: WorkPanelSpec.portraitEditor.id) }))))
    }
    public func openSettings(section: SettingsSection?) { home.openSettings(section: section) }

    // The first-run setup pages show these very models, so a key saved there is the key Settings shows, and the voice
    // picked there is the voice that speaks.
    public var modelKeyCard: KeyRingCardModel? { settings.modelKeyCard }
    public var voiceKeyCard: KeyRingCardModel? { settings.voiceKeyCard }
    /// Asking for this makes every Settings page model, as opening Settings does, and that looks at the saved model key.
    /// Callers ask when the person reaches a setup page, never while the app is only starting.
    public var voiceSettingsModel: VoiceSettingsModel? { settings.models.voice }
}

/// `EdgeShelfWork` over JobsKit and the roster.
@MainActor
public final class ShelfWork: EdgeShelfWork {
    private let jobs: JobsLane
    var pinned: Set<String> = []
    var openHomeAction: (String?) -> Void = { _ in }
    /// The notch's Chat tab jumps to the job's row; false when it has none.
    var showJobInNotchChat: (String) -> Bool = { _ in false }
    /// The job's full report in the notch; false when it has none.
    var showJobReportInNotch: (String) -> Bool = { _ in false }
    /// The deck's stores, connected by the shell.
    public weak var pins: HelpiiEdgeShelfPins?
    public var closedFromDockAt: () -> [String: Date] = { [:] }
    /// When a Helpii's latest turn began, for the dock's closed-since test.
    private var lastHelpiiActivity: [String: Date] { jobs.helpiiStartedAt }
    var inkSteps: InkLiveSteps?
    /// The note on a card. Empty until the composition connects it.
    var noteFace: (HelpiiArcCardContent) -> AnyView? = { _ in nil }
    var nextCheck: (String) -> Date? = { _ in nil }
    var lane: JobsLane { jobs }

    init(jobs: JobsLane) { self.jobs = jobs }

    public func noteInteraction(key: String) {}
    public func loadHelpii(slug: String) { jobs.roster.ensureWorkspace(slug: slug) }
    public func startRosterStore() {}  // The roster loaded at construction.
    public func refreshNotchFileIndex() { fileIndex.refresh() }

    /// `NotchAgentPeekFileIndex`: the newest files each Helpii made.
    public private(set) lazy var fileIndex = AgentFileIndex(
        sources: { [jobs, weak self] in
            jobs.roster.identities.map { identity in
                let slug = identity.slug
                let folder = (HelpiiRosterRules.workspacePath(root: jobs.root.root(), slug: slug) as NSString).deletingLastPathComponent
                // The Helpii's task files, then the files its replies brought back, newest first.
                let task = Array((jobs.helpiiTasks[slug]?.userFacingArtifactPaths ?? []).reversed())
                let replies = (self?.helpiiReplyArtifacts(slug) ?? []).reversed().flatMap { $0.reversed() }
                return AgentFileIndex.Source(slug: slug, workspaceFolder: folder, madeEntries: task + replies)
            }
        },
        workingDirectory: { [jobs] in jobs.root.root() })

    /// The file lists of a Helpii's replies in the chat, oldest first. Set by the composition.
    public var helpiiReplyArtifacts: (String) -> [[String]] = { _ in [] }
    public func cleanUpComposing(key: String) {}  // Composing state lives in the surface.

    public func markHandled(key: String) {
        guard case .job(let id) = HeyHelpiiWindowKey(rawValue: key) else { return }
        jobs.store.markSeen(id)
    }

    public func stopHelpii(slug: String) { jobs.stopHelpii(slug: slug) }

    public func dismissJob(id: String) {
        // The ✕ the countdown names: during the window it cancels the launch ("Agent cancelled. This won't count toward
        // your quota.").
        if jobs.isLaunching(jobID: id) { jobs.cancelLaunch(jobID: id) }
        jobs.store.markSeen(id)
        jobs.store.dismiss(id)
    }

    /// (`opened_in_chat`): the notch's Chat tab jumps to the job's row. With no row there, its own chat opens in the
    /// window as before.
    public func openJobInChat(id: String) {
        jobs.store.markSeen(id)
        // A job that came back with a reply opens on its report; otherwise its row, else its window chat.
        if showJobReportInNotch(id) || showJobInNotchChat(id) { return }
        openHomeAction("job:\(id)")
    }

    /// "pin a job": the pin chime, then the job is un-dismissed and un-archived.
    public func pinJob(id: String) {
        pins?.playPinChime(pinned: true)
        jobs.store.mutate(id) { job in
            job.isDismissed = false
            job.isArchived = nil
        }
        pinned.insert(id)
    }
    public func openHome() { openHomeAction(nil) }

    /// The suggestion cards now offered.
    var offeredCardIDs: () -> Set<UUID> = { [] }

    public func rebuildItems() -> [DeckItem] {
        let now = jobs.nowForCards()
        let visible = jobs.store.visibleJobs.sorted { $0.createdAt < $1.createdAt }
        let dockJobs = DockOrder.dockJobs(visibleJobs: visible, offeredCardIDs: offeredCardIDs())
        let jobEntries = dockJobs.map { job -> DockOrder.Job in
            let task = jobs.tasks[job.id]
            let phase = JobRail.phase(job: job, task: task)
            return DockOrder.Job(
                id: job.id, title: job.displayName, state: HelpiiLiveNoteState(phase: phase, isSeen: job.isSeen), isOffered: job.isOffered,
                recency: Self.jobRecency(job, phase: phase))
        }
        var input = DockMembership.Input()
        input.pinned = pins?.pinned ?? []
        input.docked = pins?.docked ?? []
        input.recentlyUnpinned = pins?.transitions.recentlyUnpinnedSlugs ?? []
        input.roster = Set(jobs.roster.identities.map(\.slug))
        input.closedFromDockAt = closedFromDockAt()
        input.tasks = jobs.helpiiTasks.map { slug, task in
            DockMembership.Task(slug: slug, isFinished: task.lifecycle.isTerminal, startedAt: lastHelpiiActivity[slug], createdAt: lastHelpiiActivity[slug] ?? now)
        }
        let membership = DockMembership.resolve(input)
        membership.newlyDocked.forEach { pins?.addToDocked($0) }
        let records = Dictionary(jobs.environment.conversations.all().compactMap { record in record.agentSlug.map { ($0, record) } }, uniquingKeysWith: { first, _ in first })
        let agents = membership.slugs.compactMap { slug -> DockOrder.Agent? in
            guard let identity = jobs.roster.identity(slug: slug) else { return nil }
            let task = jobs.helpiiTasks[slug]
            let state = task.map { HelpiiLiveNoteState(phase: JobRail.phase(task: $0), isSeen: false) } ?? .done
            let isActive = task.map { !$0.lifecycle.isTerminal } ?? false
            // An active task's start; a finished one's last change; with no task, the thread's date.
            let date = isActive ? lastHelpiiActivity[slug] : records[slug]?.updatedAt
            return DockOrder.Agent(slug: slug, title: identity.name, state: state, recency: DockRecency(isActive: isActive, date: date ?? .distantPast))
        }
        let pinned = Set(pins?.pinned ?? [])
        let pinnedAgents = (pins?.pinned ?? []).compactMap { slug in agents.first { $0.slug == slug } }
        let otherAgents = agents.filter { !pinned.contains($0.slug) }
        // (pinned + rest).prefix(30).
        let capped = Array((pinnedAgents + otherAgents).prefix(DockOrder.helpiiLimit))
        let pinnedFirst = capped.filter { pinned.contains($0.slug) }.map {
            DeckItem(subject: .helpii(slug: $0.slug), title: $0.title, state: $0.state, isPinned: true)
        }
        let ranked = DockOrder.entries(agents: capped.filter { !pinned.contains($0.slug) }, jobs: jobEntries, pinned: [], transitions: pins?.transitions ?? .init())
            .map { item -> DeckItem in
                guard case .job(let id, _) = item.subject, self.pinned.contains(id) else { return item }
                var marked = item
                marked.isPinned = true
                return marked
            }
        return DockOrder.deck(pinnedFirst + ranked)
    }

    /// A finished job by when it finished.
    static func jobRecency(_ job: HelpiiJob, phase: HelpiiJobRailPhase) -> DockRecency {
        let isActive = phase == .queued || phase == .working || phase == .needsYou
        return DockRecency(isActive: isActive, date: isActive ? (job.runs?.last?.startedAt ?? job.createdAt) : (job.finishedAt ?? job.createdAt))
    }
}

/// `NotchLiveWorkProviding` over ink steps, jobs and lessons.
@MainActor
public final class NotchWork: NotchLiveWorkProviding {
    private let jobs: JobsLane
    private let ink: InkBridge
    private let lessons: LessonsBridge

    init(jobs: JobsLane, ink: InkBridge, lessons: LessonsBridge) {
        self.jobs = jobs
        self.ink = ink
        self.lessons = lessons
    }

    private func thread(forKey key: String) -> String? {
        switch HeyHelpiiWindowKey(rawValue: key) {
        case .job(let id): jobs.store.book.job(id: id)?.threadID
        case .helpii(let slug): jobs.environment.conversations.all().first { $0.agentSlug == slug }?.threadKey
        default: nil
        }
    }

    public func steps(for key: String) -> [NotchLiveWorkStep] {
        guard let thread = thread(forKey: key) else { return [] }
        // Done and current from each step's status.
        let statuses = ink.steps.planStatuses[thread] ?? []
        var steps = (ink.steps.plans[thread] ?? []).enumerated().map { index, text in
            let status = statuses.indices.contains(index) ? statuses[index] : ""
            return NotchLiveWorkStep(text: text, isDone: status == "completed", isCurrent: status == "in_progress")
        }
        if let line = ink.steps.lines[thread] { steps.append(NotchLiveWorkStep(text: line.text, isDone: false, isCurrent: true)) }
        return steps
    }

    public func avatar(for entry: HeyHelpiiChatHandOff) -> Image? { nil }  // Portraits are live views; the notch draws them from the slug through `agentFace`.

    public func displayName(for entry: HeyHelpiiChatHandOff) -> String? {
        if let slug = entry.helpiiSlug { return jobs.roster.identity(slug: slug)?.name }
        return entry.jobID.flatMap { jobs.store.book.job(id: $0)?.displayName }
    }

    public func favicon(forHost host: String) -> Image? { nil }

    /// A work's paper (the key's stock, the one its sidebar row and deck card wear). Set by the composition.
    var paper: (_ key: String) -> ArcPaperStock = { _ in .cream }
    static let tapedChipSize: CGFloat = 20

    /// `NotchHeyHelpiiChatTapedChip`: the row where a work's result came back carries that work's note chip, taped on.
    public func chips(for entry: HeyHelpiiChatHandOff) -> [NotchHandOffChip] {
        guard entry.kind == .cameBack else { return [] }
        let key: String
        let symbol: String
        if let job = entry.jobID {
            key = "job:\(job)"
            symbol = HeyHelpiiWindowSidebarEntry.jobSymbol
        } else if let slug = entry.helpiiSlug {
            key = "helpii:\(slug)"
            symbol = HeyHelpiiWindowSidebarEntry.helpiiSymbol
        } else {
            return []
        }
        let stock = paper(key)
        return [NotchHandOffChip(symbolName: symbol, seed: HeyHelpiiWindowRowMath.seed(forKey: key), size: Self.tapedChipSize,
                                 fill: HelpiiColorValue(hex: stock.fillHex), ink: HelpiiColorValue(hex: stock.inkHex))]
    }
    /// A job's or Helpii's note chip for a rail key (`job:<id>`, `helpii:<slug>`), as the notch update card tapes it
    /// beside the title. Nil for any other key.
    public func noteChip(forRailKey key: String, size: CGFloat) -> NotchHandOffChip? {
        let symbol: String
        if key.hasPrefix("job:") { symbol = HeyHelpiiWindowSidebarEntry.jobSymbol } else if key.hasPrefix("helpii:") { symbol = HeyHelpiiWindowSidebarEntry.helpiiSymbol } else { return nil }
        let stock = paper(key)
        return NotchHandOffChip(
            symbolName: symbol, seed: HeyHelpiiWindowRowMath.seed(forKey: key), size: size, fill: HelpiiColorValue(hex: stock.fillHex), ink: HelpiiColorValue(hex: stock.inkHex))
    }

    public func poster(forLessonID id: String) -> NSImage? { lessons.poster(lessonID: id) }
    public func durationText(forLessonID id: String) -> String? { lessons.durationText(lessonID: id) }

    public func drawingFileURL(forLessonID id: String) -> URL? { lessons.drawingFileURL(lessonID: id) }

    public func drawingScreen(for entry: HeyHelpiiChatHandOff, play: @escaping (Bool) -> Void, remove: @escaping () -> Void) -> AnyView? {
        entry.lessonID.flatMap { lessons.notchDrawingScreen(lessonID: $0, play: play, remove: remove) }
    }

    /// The hand-off header's face: the job's or Helpii's own note chip; nil when neither can be found, so the row draws
    /// its grey tile.
    public func faceChip(for entry: HeyHelpiiChatHandOff, size: CGFloat) -> NotchHandOffChip? {
        if let id = entry.jobID, !id.isEmpty {
            guard jobs.store.book.job(id: id) != nil else { return nil }
            return noteChip(forRailKey: "job:\(id)", size: size)
        }
        if let slug = entry.helpiiSlug, jobs.roster.identity(slug: slug) != nil {
            return noteChip(forRailKey: "helpii:\(slug)", size: size)
        }
        return nil
    }

    /// The pencil's test: the work's card state is working or queued.
    public func isWorking(for entry: HeyHelpiiChatHandOff) -> Bool {
        if let id = entry.jobID, let job = jobs.store.book.job(id: id) {
            return [.working, .queued].contains(JobRail.phase(job: job, task: jobs.tasks[id]))
        }
        if let slug = entry.helpiiSlug, let task = jobs.helpiiTasks[slug] {
            return [.working, .queued].contains(JobRail.phase(task: task))
        }
        return false
    }
}
