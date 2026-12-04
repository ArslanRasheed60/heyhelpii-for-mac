import AppKit
import HelpiiDesign
import HelpiiSound
import Combine
import EdgeDeckKit
import Foundation
import HomeWindowKit
import InkNotesKit
import JobsKit
import AppCore
import PortraitsKit
import SettingsKit
import SwiftUI
import ViewersKit

/// The Home window's data and actions. HomeWindowKit "What the app must supply". Replaces `Application.swift` `popOut`, `RootView.swift`, `ChatView.swift`, `WorkViews.swift` job page.
@MainActor
public final class HomeBridge: HeyHelpiiWindowActions {
    public let model: HeyHelpiiWindowModel
    public let viewModel = HeyHelpiiWindowViewModel()
    public private(set) lazy var controller = HeyHelpiiWindowController(
        model: model, defaults: environment.defaults, analytics: environment.telemetry,
        keyExists: { [weak self] in self?.keyExists($0) ?? false },
        makeRootView: { [weak self] in self?.rootView(controller: $0) ?? AnyView(EmptyView()) }
    )
    public let approvalCard: HomeApprovalCardModel

    /// Filled by the composition, since settings and home depend on each other.
    var settingsPage: ((Binding<SettingsSection>) -> AnyView)?
    var applyPortraits: ((AnyView) -> AnyView)?
    var suggestionsPage: WorkSuggestionsModel?
    var skillsPanels: WorkSkillsPanels?
    var openPortraitEditor: ((String) -> Void)?
    var ink: InkBridge?
    /// One paper per conversation key, the same store the deck's cards read.
    public private(set) lazy var paperStocks = HelpiiPaperStockAssignments(defaults: environment.defaults)

    private let environment: AppContext
    private let platform: WorkPlatform
    private let late: WorkLateBindings
    private let jobs: JobsLane
    private var cancellables: Set<AnyCancellable> = []
    private var settingsObserver: NSObjectProtocol?
    private var settingsStore: UserDefaultsSettingsStore { UserDefaultsSettingsStore(defaults: environment.defaults) }
    /// Debug cost footer, by the reply text a footer's row carries. Only with the Developer section on.
    private var costByReply: [String: String] = [:]
    /// A running turn older than this was cut off by the last quit.
    var launchedAt = Date()

    init(environment: AppContext, platform: WorkPlatform, late: WorkLateBindings, jobs: JobsLane) {
        self.environment = environment
        self.platform = platform
        self.late = late
        self.jobs = jobs
        model = HeyHelpiiWindowModel(defaults: environment.defaults)
        // A refused file opens in its own app.
        let workingDirectory = { [jobs] in jobs.root.root() }
        model.opensInViewer = { path in
            Self.opensInDocumentView(Self.normalizedDocumentPath(path, workingDirectory: workingDirectory()), fileExists: Self.fileExists)
        }
        model.openOutside = { path in Self.openInOwnApp(Self.normalizedDocumentPath(path, workingDirectory: workingDirectory())) }
        approvalCard = HomeApprovalCardModel(approvals: environment.approvals)
        viewModel.account = HeyHelpiiWindowAccount(name: NSFullUserName())
        // NotchCore and others post this by name (`helpiiOpenSettings`). The `helpiiDismissPanel` receiver belongs to the notch.
        settingsObserver = NotificationCenter.default.addObserver(forName: Notification.Name("helpiiOpenSettings"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openSettings(section: nil) }
        }
        jobs.store.$book.sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }.store(in: &cancellables)
        jobs.roster.$stored.sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }.store(in: &cancellables)
        jobs.$tasks.sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }.store(in: &cancellables)
        isWindowInUse = { [weak self] in self?.liveWindowInUse() ?? false }
        isWindowOnScreen = { [weak self] in
            guard let window = self?.controller.window else { return false }
            return window.isVisible && !window.isMiniaturized
        }
        // Reply text arrives per token: the row redraws at most ten times a second.
        jobs.$liveReplies.throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true).sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        environment.companionState.$textResponseStreamingText.throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true).sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        // The voice lane saved: the main chat shows what was just sent, as the running turn.
        environment.companionState.$conversationRevision.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }.store(in: &cancellables)
    }

    // MARK: Published data

    private var shelf: (any EdgeShelfWork)? { environment.features.work?.edgeShelfWork }
    private var pins: HelpiiEdgeShelfPins? { (shelf as? ShelfWork)?.pins }

    /// Everything else that isn't working is Earlier. With no dock (Work not composed), the visible jobs stand in.
    private func dockKeys() -> Set<String> {
        guard let shelf else { return Set(jobs.store.visibleJobs.map { "job:\($0.id)" }) }
        return Set(shelf.rebuildItems().map(\.key))
    }

    private func stock(forKey key: String) -> HelpiiPaperStock {
        HelpiiPaperStock(rawValue: paperStocks.stock(forKey: key).rawValue) ?? .cream
    }

    private func phase(_ job: HelpiiJob) -> HelpiiJobRailPhase { JobRail.phase(job: job, task: jobs.tasks[job.id]) }

    private func state(_ job: HelpiiJob) -> HomeWindowKit.HelpiiStickyHeaderState {
        // The raw values match.
        let edge = EdgeDeckKit.HelpiiStickyHeaderState(job: job, phase: phase(job))
        return HomeWindowKit.HelpiiStickyHeaderState(rawValue: edge.rawValue) ?? .idle
    }

    /// Set by the shell: the main thread's agent hand-offs.
    public var handOffSource: (() -> [HeyHelpiiWindowHandOff])?

    public func refresh() {
        let conversations = environment.conversations
        let allConversations = conversations.all()
        var entries: [HeyHelpiiWindowSidebarEntry] = [.main(state: viewModel.mainThreadIsBusy ? .working : .idle)]
        var threads: [String: HeyHelpiiWindowThreadContent] = [:]
        let recent = dockKeys()

        // Every job has a row; Recents holds the dock's (`dockKeys`), so a dismissed job sits in Earlier.
        for job in jobs.store.jobs.sorted(by: { $0.createdAt < $1.createdAt }) {
            let key = "job:\(job.id)"
            let state = state(job)
            entries.append(HeyHelpiiWindowSidebarEntry(
                key: key, name: job.displayName, state: state,
                recency: HelpiiEdgeDockRecency(isActive: state.belongsInWorking, date: job.lastActive),
                stock: stock(forKey: key), symbolName: HeyHelpiiWindowSidebarEntry.jobSymbol,
                isRoutineMessage: jobs.routineResultJobs.contains(job.id)
            ))
            let record = job.threadID.flatMap { id in allConversations.first { $0.threadKey == id } }
            var files = job.artifactEntries
            let note = InkNotePaths.notePath(inFolder: job.folderPath)
            if FileManager.default.fileExists(atPath: note) { files.append(note) }
            let live = Self.splittingLive(Self.turns(record, artifacts: files), liveText: job.threadID.flatMap { jobs.liveReplies[$0] }, isRunning: job.threadID.map { jobs.isThreadRunning($0) } ?? false || jobs.tasks[job.id]?.lifecycle.isTerminal == false, launchedAt: launchedAt)
            threads[key] = HeyHelpiiWindowThreadContent(
                key: key, title: job.displayName, subtitle: JobRail.subtitle(job: job, phase: phase(job), task: jobs.tasks[job.id]),
                isBusy: job.threadID.map { jobs.isThreadRunning($0) } ?? false, symbolName: HeyHelpiiWindowSidebarEntry.jobSymbol,
                sendTarget: .job(id: job.id, name: job.displayName), turns: live.stored,
                liveTurn: live.turn, liveTurnID: live.id
            )
            threads[key]?.baseDirectoryPath = job.folderPath
            // What kind of work it is, from its first file, else its ask and title.
            threads[key]?.kindSymbolName = Self.kind(of: job).symbolName
            // The thumbs-ups the running turn gave messages it took.
            if let thread = job.threadID { threads[key]?.acknowledgedSteers = jobs.tapbacks.acknowledgedSteers(threadKey: thread) }
            // What the latest turn did to files.
            threads[key]?.fileChanges = (jobs.tasks[job.id]?.fileDiffItems ?? []).map {
                HeyHelpiiWindowFileChange(path: $0.path, label: $0.kind.label, isDeleted: $0.kind == .deleted)
            }
            if let cost = jobs.costFooters[job.id], let reply = live.stored.last?.replyText, DeveloperSectionGate.isVisible(store: settingsStore) { costByReply[reply] = cost }
        }

        for identity in jobs.roster.identities {
            let key = "helpii:\(identity.slug)"
            let record = allConversations.first { $0.agentSlug == identity.slug }
            let busy = record.map { jobs.isThreadRunning($0.threadKey) } ?? false
            entries.append(HeyHelpiiWindowSidebarEntry(
                key: key, name: identity.name, state: busy ? .working : .idle,
                recency: HelpiiEdgeDockRecency(isActive: busy, date: record?.updatedAt ?? .distantPast), stock: stock(forKey: key),
                symbolName: HeyHelpiiWindowSidebarEntry.helpiiSymbol, isPinned: pins?.isPinned(identity.slug) ?? false
            ))
            let live = Self.splittingLive(Self.turns(record, artifacts: []), liveText: record.flatMap { jobs.liveReplies[$0.threadKey] }, isRunning: busy, launchedAt: launchedAt)
            threads[key] = HeyHelpiiWindowThreadContent(
                key: key, title: identity.name, subtitle: identity.roleText, isBusy: busy, symbolName: HeyHelpiiWindowSidebarEntry.helpiiSymbol,
                sendTarget: .helpii(slug: identity.slug, name: identity.name), turns: live.stored, liveTurn: live.turn, liveTurnID: live.id
            )
            if let record { threads[key]?.acknowledgedSteers = jobs.tapbacks.acknowledgedSteers(threadKey: record.threadKey) }
            // The apps this Helpii has used. Its suggested first requests, shown while its chat is empty.
            threads[key]?.firstAsks = HeyHelpiiWindowFirstAsks.visible(identity.suggestedAsks)
            threads[key]?.isPinned = pins?.isPinned(identity.slug) ?? false
        }

        let busyMain = environment.companionState.isTextResponseInProgress
        viewModel.mainThreadIsBusy = busyMain
        let selected = conversations.selectedID().flatMap { id in allConversations.first { $0.id == id } }
        let streaming = environment.companionState.textResponseStreamingText
        let mainLive = Self.splittingLive(Self.turns(selected, artifacts: []), liveText: busyMain && !streaming.isEmpty ? streaming : nil, isRunning: busyMain, launchedAt: launchedAt)
        threads[HeyHelpiiWindowKey.mainRaw] = .main(isBusy: busyMain, turns: mainLive.stored, liveTurn: mainLive.turn, liveTurnID: mainLive.id, handOffs: handOffSource?() ?? [])
        viewModel.entries = entries
        viewModel.threads = threads
        viewModel.recentKeys = recent
        viewModel.talkKeyLabel = late.shortcuts?.talkKeyLabel
    }

    /// The job's kind from its first file (latest reply's first), else from its ask and title.
    static func kind(of job: HelpiiJob) -> HelpiiJobKind {
        HelpiiJobKind.classify(artifact: (job.latestReplyArtifactEntries ?? job.artifactEntries).first, prompt: job.prompt, title: job.title)
    }

    /// The running turn becomes the live row, with the text streamed so far. Its id is stable, so the row isn't rebuilt
    /// per token.
    static func splittingLive(_ turns: [HeyHelpiiWindowTurn], liveText rawLiveText: String?, isRunning: Bool, launchedAt: Date) -> (stored: [HeyHelpiiWindowTurn], turn: HeyHelpiiWindowTurn?, id: UUID?) {
        // A reply still streaming is shown as cleanly as a stored one: no pointing tags.
        let liveText = rawLiveText.map(ChatHistoryDisplay.text)
        guard var last = turns.last, last.ending == .running else { return (turns, nil, nil) }
        if isRunning || liveText?.isEmpty == false {
            if let liveText, !liveText.isEmpty { last.replySegments = [liveText.trimmingCharacters(in: .newlines)] }
            return (Array(turns.dropLast()), last, UUID(uuidString: last.id))
        }
        guard last.date < launchedAt else { return (turns, nil, nil) }
        var stored = turns
        stored[stored.count - 1].ending = .failed
        return (stored, nil, nil)
    }

    /// Display turns. An assistant or system line after a user line belongs to its turn.
    static func turns(_ record: ConversationRecord?, artifacts: [String]) -> [HeyHelpiiWindowTurn] {
        guard let record else { return [] }
        var turns: [HeyHelpiiWindowTurn] = []
        for message in record.messages {
            switch message.role {
            case .user:
                turns.append(HeyHelpiiWindowTurn(
                    id: message.id.uuidString, date: message.date, prompt: message.text, attachedFiles: message.attachments.map(\.path),
                    threadID: record.threadKey, ending: .running
                ))
            case .assistant:
                guard !turns.isEmpty else { continue }
                // Pointing tags and a trailing action note are not shown. A reply that was nothing else adds no text.
                let shown = ChatHistoryDisplay.text(message.text)
                if !shown.isEmpty { turns[turns.count - 1].replySegments.append(shown) }
                turns[turns.count - 1].ending = .finished
                turns[turns.count - 1].finishedAt = message.date
            case .system:
                guard !turns.isEmpty else { continue }
                turns[turns.count - 1].ending = message.isError ? .failed : .stopped
                turns[turns.count - 1].finishedAt = message.date
            case .tool:
                continue
            }
        }
        if !artifacts.isEmpty, !turns.isEmpty { turns[turns.count - 1].files = artifacts }
        return turns
    }

    /// Kept for `WorkCards`, whose card paper the deck's host replaces with the key's paper.
    static func stock(forCloud name: String?) -> HelpiiPaperStock {
        name.flatMap(HelpiiPaperStock.init(rawValue:)) ?? .cream
    }

    /// What the footer shows for a finished reply. Nil unless the Developer section is on.
    public func turnCost(forReply reply: String) -> String? { costByReply[reply] }

    private func keyExists(_ key: String) -> Bool {
        switch HeyHelpiiWindowKey(rawValue: key) {
        case .job(let id): jobs.store.book.job(id: id) != nil
        case .helpii(let slug): jobs.roster.identity(slug: slug) != nil
        case .main, .settings: true
        case nil: false
        }
    }

    // MARK: Showing

    public func show(key: String?, sourceRect: CGRect? = nil) {
        refresh()
        let fallback = { [weak self] in
            guard let self else { return }
            self.controller.onClosed = { [weak self] in self?.windowClosed() }
            self.controller.show(key: key, sourceRect: sourceRect)
        }
        if let presenter = platform.presentHomeWindow { presenter(key, fallback) } else { fallback() }
        // The controller validated its key; with a presenter it never ran. A missing key stays unselected.
        if let key, keyExists(key) { model.select(key) }
    }

    func windowClosed() { platform.applyDockPolicy(defaults: environment.defaults) }

    public func openSettings(section: SettingsSection?) {
        if let section, let mapped = HomeSpaceSettingsSection(rawValue: section.rawValue) { model.settingsSection = mapped }
        show(key: HeyHelpiiWindowKey.settingsRaw)
    }

    public func handleReopen(activeFor: TimeInterval) -> Bool {
        if skillsPanels?.isOpen == true {
            skillsPanels?.open()
            return true
        }
        if activeFor >= 1, controller.window?.isVisible == true {
            controller.close()
            return true
        }
        return false
    }

    /// The shell greets, since the line and the notch are not Work's.
    public nonisolated static func isBareURL(_ url: URL) -> Bool { url.scheme == "heyhelpii" && (url.host ?? "").isEmpty }
    public nonisolated static let bareURLGreeting = "(・ω・)ノ hi, i'm here"

    /// `heyhelpii://settings`. The shell registers the scheme and passes the URL here.
    @discardableResult
    public func handle(url: URL) -> Bool {
        if url.scheme == "heyhelpii", url.host == "skills" {
            skillsPanels?.open()
            return true
        }
        if url.scheme == "heyhelpii", url.host == "skill", url.pathComponents.count > 1 {
            skillsPanels?.open(preselected: url.lastPathComponent)
            return true
        }
        if url.scheme == "heyhelpii", url.host == "portrait", url.pathComponents.count > 1 {
            openPortraitEditor?(url.lastPathComponent)
            return true
        }
        guard url.scheme == "heyhelpii", url.host == "settings" else { return false }
        openSettings(section: nil)
        return true
    }

    private var settingsBinding: Binding<SettingsSection> {
        Binding(
            get: { [weak model] in SettingsSection(rawValue: model?.settingsSection.rawValue ?? "") ?? .account },
            set: { [weak model] in model?.settingsSection = HomeSpaceSettingsSection(rawValue: $0.rawValue) ?? .account }
        )
    }

    func rootView(controller: HeyHelpiiWindowController) -> AnyView {
        let settings = settingsPage
        let binding = settingsBinding
        let content = HeyHelpiiWindowContent(
            model: model, viewModel: viewModel, actions: self, analytics: environment.telemetry,
            close: { [weak controller] in controller?.close() }, miniaturize: { [weak controller] in controller?.miniaturize() },
            toggleFullScreen: { [weak controller] in controller?.toggleFullScreen() },
            settingsContent: { settings?(binding) ?? AnyView(EmptyView()) }
        )
        let suggestions = suggestionsPage
        let talkKey = late.shortcuts?.talkKeyLabel
        let costs = { [weak self] (reply: String) in self?.costByReply[reply] }
        let root = AnyView(ZStack(alignment: .top) {
            content.environment(\.heyHelpiiWindowTurnCost, costs)
            if let suggestions { WorkSuggestionsOverlay(model: suggestions, talkKeyLabel: talkKey) }
            HomeApprovalCard(model: approvalCard)
        })
        return applyPortraits?(root) ?? root
    }

    /// A voice press over an agent's chat in the window.
    public func directVoiceKey() -> String? { controller.directVoiceKey() }

    /// The spoken words as a message to the chat's agent, through the window's send: the bubble shows at once and the
    /// agent gets them as spoken (`voice_direct`).
    public func sendVoice(key: String, transcript: String) -> Bool {
        guard let thread = viewModel.threads[key], key != HeyHelpiiWindowKey.mainRaw,
              let plan = HeyHelpiiWindowSendPlan(rawText: transcript, files: [], target: thread.sendTarget, input: .voice) else { return false }
        let date = Date()
        model.appendPendingSent(HeyHelpiiWindowPendingSent(text: plan.text, files: [], sentAt: date), forKey: key, now: date)
        send(plan, key: key)
        return true
    }

    // MARK: HeyHelpiiWindowActions

    public func send(_ plan: HeyHelpiiWindowSendPlan, key: String) {
        let files = plan.files.map { URL(fileURLWithPath: $0) }
        // Job and Helpii sends chime 0.2 through A.
        if case .companion = plan.target {} else { platform.chimes.playTextSend() }
        switch plan.target {
        case .companion:
            if let note = plan.appNote { late.voice?.addAppNote(note) }
            environment.features.companion?.submitText(plan.text, attachments: files, threadKey: environment.conversations.selectedID()?.uuidString)
        case .helpii(let slug, _):
            if let note = plan.appNote { late.voice?.addAppNote(note) }
            jobs.sendToHelpii(slug: slug, text: plan.text, attachments: files)
        case .job(let id, _):
            if let note = plan.appNote { late.voice?.addAppNote(note) }
            jobs.followUp(jobID: id, text: plan.text, attachments: files)
        }
    }

    public func stopAgent(key: String, target: HeyHelpiiWindowSendPlan.Target) {
        switch target {
        case .companion: break
        case .helpii(let slug, _): jobs.stopHelpii(slug: slug)
        case .job(let id, _): jobs.stop(jobID: id)
        }
    }

    /// The job's first artifact, or a document asked for by name, in the window's document column.
    public func showDocument(path: String, threadID: String?, key: String) {
        show(key: key)
        model.requestOpenDocument(path: path, threadID: threadID)
    }

    /// The notch's document view, when the shell has one to offer. Returns false if it couldn't open it.
    public var openDocumentInNotch: ((_ path: String, _ threadID: String?) -> Bool)?
    /// Visible, not miniaturized, and key, or main in the active app.
    public var isWindowInUse: () -> Bool = { false }

    /// For the finish path: in the window when it's the one in use, otherwise in the notch's document view. Without a
    /// notch host, the window.
    public func autoOpenDocument(path: String, threadID: String?, key: String) {
        if !isWindowInUse(), openDocumentInNotch?(path, threadID) == true { return }
        showDocument(path: path, threadID: threadID, key: key)
    }

    /// The notch folds away when its agent peek is up. Set by the shell.
    public var foldNotchIfAgentPeek: () -> Void = {}

    /// A link stays as it is; `file://` becomes its path; `~` is expanded; a relative path is taken from the agents'
    /// working folder.
    public static func normalizedDocumentPath(_ entry: String, workingDirectory: String) -> String {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return trimmed }
        if lower.hasPrefix("file://"), let url = URL(string: trimmed), url.isFileURL { return url.path }
        if trimmed.hasPrefix("/") { return trimmed }
        if trimmed.hasPrefix("~") { return (trimmed as NSString).expandingTildeInPath }
        return (workingDirectory as NSString).appendingPathComponent(trimmed)
    }

    /// A local file that exists, isn't a folder and isn't a web page.
    public static func opensInDocumentView(_ path: String, fileExists: (String, inout Bool) -> Bool) -> Bool {
        let lower = path.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return false }
        if ["html", "htm", "xhtml"].contains((path as NSString).pathExtension.lowercased()) { return false }
        var isDirectory = false
        return fileExists(path, &isDirectory) && !isDirectory
    }

    /// The window's key for a thread: its job, else the Helpii working in it.
    func windowKey(forThread thread: String) -> String? {
        if let job = jobs.jobID(forThread: thread) { return "job:\(job)" }
        if let slug = jobs.helpiiTasks.first(where: { $0.value.threadID == thread })?.key { return "helpii:\(slug)" }
        return nil
    }

    /// Where a file opens. Only a file that exists and isn't a folder or a web page is handled. With the window on
    /// screen and a key for the file's work, the window takes it (the notch folds away if its peek was up); with the
    /// window in use, the window's document column; otherwise the notch's Document tab. False: not handled, so the
    /// caller opens it in its app.
    @discardableResult
    static func fileExists(_ path: String, _ isDirectory: inout Bool) -> Bool {
        var directory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &directory)
        isDirectory = directory.boolValue
        return exists
    }

    /// A web address in the browser; an existing file in its own app. Nothing for a missing file.
    static func openInOwnApp(_ path: String) {
        let lower = path.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            if let url = URL(string: path) { NSWorkspace.shared.open(url) }
            return
        }
        guard FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    public func routeDocument(path: String, key: String? = nil, threadID: String?) -> Bool {
        let normalized = Self.normalizedDocumentPath(path, workingDirectory: jobs.root.root())
        guard Self.opensInDocumentView(normalized, fileExists: Self.fileExists) else { return false }
        let standardized = URL(fileURLWithPath: normalized).standardizedFileURL.path
        let resolvedKey = key ?? threadID.flatMap(windowKey(forThread:))
        if let resolvedKey, isWindowOnScreen() {
            foldNotchIfAgentPeek()
            show(key: resolvedKey)
            controller.openDocument(path: standardized, threadID: threadID)
            return true
        }
        if isWindowInUse() {
            controller.openDocument(path: standardized, threadID: threadID)
            return true
        }
        if openDocumentInNotch?(standardized, threadID) == true { return true }
        controller.openDocument(path: standardized, threadID: threadID)
        return true
    }

    /// The window is shown and not in the Dock.
    public var isWindowOnScreen: () -> Bool = { false }

    public func openFile(path: String) { platform.openURL(URL(fileURLWithPath: path)) }
    public func revealFile(path: String) { platform.revealFile(path) }
    public func openExternalURL(_ url: URL) { platform.openURL(url) }

    private func liveWindowInUse() -> Bool {
        guard let window = controller.window, window.isVisible, !window.isMiniaturized else { return false }
        return window.isKeyWindow || (NSApp.isActive && window.isMainWindow)
    }

    /// Off the dock means off Recents. The deck handles the request; with no deck running, the same removal goes
    /// straight to the dock's stores (no closed stamp: it lives on the deck).
    public func sidebarAppeared() { jobs.nameUnnamedJobs(limit: JobNaming.sidebarLimit) }

    /// "Change look…" on a Helpii's character, the same editor as `heyhelpii://portrait/<slug>`.
    public func changeLook(slug: String) { openPortraitEditor?(slug) }

    /// It leaves every list built from the active roster; its chat and folder stay, and naming it again in a spawn
    /// brings it back. From Home the dock is closed, so an unpinned Helpii stays docked as the toggle does then.
    public func togglePin(slug: String) {
        pins?.togglePin(slug, isDockOpen: false)
        refresh()
    }

    public func archiveHelpii(slug: String) {
        jobs.roster.archive(slug: slug)
        if model.selectedKey == HeyHelpiiWindowKey.helpii(slug: slug).rawValue { model.select(HeyHelpiiWindowKey.mainRaw) }
        refresh()
    }

    public func moveToEarlier(key: String) {
        let receipt = EdgeShelfRequest.Receipt()
        NotificationCenter.default.post(name: EdgeShelfRequest.moveToEarlier, object: environment.features, userInfo: [EdgeShelfRequest.keyInfo: key, EdgeShelfRequest.receiptInfo: receipt])
        if !receipt.handled, let shelf {
            switch HeyHelpiiWindowKey(rawValue: key) {
            case .job(let id):
                shelf.dismissJob(id: id)
            case .helpii(let slug) where pins?.isPinned(slug) != true:
                shelf.stopHelpii(slug: slug)
                pins?.removeFromDocked(slug)
            default:
                break
            }
        }
        refresh()
    }

    public func openAccount() { openSettings(section: .account) }
    public func pickFiles(completion: @escaping ([String]) -> Void) { platform.pickFiles(completion) }
}

/// The page, over the window's content, when `activePage` would be `.suggestions`.
struct WorkSuggestionsOverlay: View {
    @ObservedObject var model: WorkSuggestionsModel
    var talkKeyLabel: String?

    var body: some View {
        if model.isVisible { WorkSuggestionsPageView(model: model, talkKeyLabel: talkKeyLabel).transition(.opacity) }
    }
}

/// Remote images stay off until the integrator's decision (item 7).
@MainActor
public enum DocumentPreviewInstaller {
    /// It sends nothing but the request for that image). `noteHost`: a job's `note.md` opens as paper.
    public static func install(remoteImages: (any MarkdownRemoteImageLoading)? = nil, noteHost: ((String) -> AnyView?)? = nil) {
        HomeSpaceDocumentPreviewProvider.preview = { path, mayMount in
            if let note = noteHost?(path) { return note }
            return AnyView(ViewersKit.HomeSpaceArtifactPreviewContent(fileURL: URL(fileURLWithPath: path), mayMountDocument: mayMount, remoteImageLoader: remoteImages))
        }
    }
}

/// The Home window's approval card logic. Shows `pending.first` with its exact payload.
@MainActor
public final class HomeApprovalCardModel: ObservableObject {
    @Published public private(set) var current: ApprovalRequest?
    private let approvals: ApprovalCenter
    private var isVisible = false
    private var observer: AnyCancellable?

    init(approvals: ApprovalCenter) {
        self.approvals = approvals
        observer = approvals.$pending.sink { [weak self] in self?.current = $0.first }
    }

    public func appeared() {
        guard !isVisible else { return }
        isVisible = true
        approvals.surfaceAppeared()
    }

    public func disappeared() {
        guard isVisible else { return }
        isVisible = false
        approvals.surfaceDisappeared()
    }

    public func decide(_ decision: ApprovalDecision) {
        guard let current else { return }
        approvals.resolve(current.id, decision)
    }
}

struct HomeApprovalCard: View {
    @ObservedObject var model: HomeApprovalCardModel

    var body: some View {
        Group {
            if let request = model.current {
                VStack(alignment: .leading, spacing: 8) {
                    Text(request.title).font(.system(size: 13, weight: .semibold))
                    if !request.detail.isEmpty { Text(request.detail).font(.system(size: 12)) }
                    ScrollView {
                        Text(request.payload).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                    HStack {
                        Button("Decline") { model.decide(.decline) }
                        Spacer()
                        if request.turnID != nil { Button("Allow for this turn") { model.decide(.allowForTurn) } }
                        Button("Allow once") { model.decide(.allowOnce) }.keyboardShortcut(.defaultAction)
                    }
                }
                .padding(14)
                .frame(maxWidth: 480)
                .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
                .padding(.top, 44)
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .onAppear { model.appeared() }
        .onDisappear { model.disappeared() }
    }
}
