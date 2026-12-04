import HelpiiDesign
import AppKit
import HelpiiSound
import Combine
import CursorLayers
import CursorMotionKit
import Foundation
import NotchChatUI
import NotchCore
import NotchUI
import AppCore
import os
import SettingsKit
import SwiftUI
import SystemContext

/// `HelpiiNotchTabsEnvironment` over the file system and the hand-off store.
struct SurfacesTabsEnvironment: HelpiiNotchTabsEnvironment {
    let entryExists: @Sendable (String) -> Bool

    func documentExists(atPath path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    func replyEntryExists(_ entryID: String) -> Bool { entryExists(entryID) }
}

/// Feeds the listening bars from `CompanionState.audioLevel`.
@MainActor
final class CompanionAudioLevel: NotchAudioLevelSource {
    private let state: CompanionState
    init(state: CompanionState) { self.state = state }
    nonisolated var currentAudioPowerLevel: Double { MainActor.assumeIsolated { state.audioLevel } }
    nonisolated var audioPowerLevelPublisher: AnyPublisher<Double, Never> { MainActor.assumeIsolated { state.$audioLevel.eraseToAnyPublisher() } }
}

/// Notch inputs Surfaces owns or receives directly. Everything else in the snapshot comes from `CompanionState` and defaults.
public struct NotchOwnInputs: Equatable {
    public var microphoneNotice: MicrophoneTroubleNotice?
    public var clipboardNoticeTitle: String?
    public var mutedVoiceReplyNoticeTitle: String?
    /// The rest of `MutedSpeakerVoiceReplyNotice { title, subtitle, actionTitle }`; each new notice gets a new serial,
    /// so its 10 s start again.
    public var mutedVoiceReplyNoticeSubtitle = ""
    public var mutedVoiceReplyNoticeActionTitle = ""
    public var mutedVoiceReplyNoticeSerial = 0
    public var documentNotice: NotchDocumentAccessNotice?
    public var learnedDictationWord: String?
    public var helpiiUpdate: HelpiiNotchUpdateSummary?
    public var meetingCountdown: NotchMeetingCountdown?
    public var driveConsentID: UUID?
    public var isDriving = false
    public var customStatusLabel: String?
    public var mainWindowShowsChat = false
    public var hasSidecarLearningSuggestion = false
    public var isSpotifyVoiceTipActive = false
    public var activeSkillCount = 0
    public var hasMorningSuggestionsNotice = false
    public var isMorningNoticeNarrating = false
    public var hasActiveMorningNotice = false
    public var isVoiceOverlayShowing = false
    public var driveConsentSizing = NotchDriveConsentSizing.none
    public var learningPrompt: NotchLearningPrompt?
    public var morningCard: NotchMorningCard?
    public var meetingPrimaryURL: URL?
    public var meetingActionKind: NotchMeetingActionKind?
    public var meetingURLString: String?
    public var powerUpPulse = 0
    public var powerUpDirection = IntroSkillPingDirection.up
    public var introPingGlow: CGFloat = 0

    public init() {}
}

/// Notch panels, one per display, and everything they read.
@MainActor
public final class NotchCoordinator: ObservableObject {
    private var lastLoggedPresentation = ""
    public internal(set) var shell: NotchShell
    public let root = NotchRootModel()
    public let activity = NotchActivityModel()
    /// The voice pill's inputs, mirrored after every presenter change for the notch and arc copies (`NotchVoicePill`).
    public let voicePillFeed = NotchVoicePillFeed()
    public let notices = NotchNoticeModel()
    public let manager: NotchPanelManager
    public let peek = NotchPeekModel()
    public let sizeStore: NotchChatSizeStore
    public let handOffs: HeyHelpiiChatHandOffs
    /// Tool summaries of the loaded messages, by message id.
    var actionSummaries: [String: String] = [:]
    public let takeoverComposer: NotchTextComposerModel
    public let followUpComposer: NotchTextComposerModel
    public let chatComposer: NotchChatComposerModel
    /// The full reply's own composer, a follow-up to that reply.
    public let fullReplyComposer: NotchChatComposerModel
    /// With no hand-off found it isn't shown.
    public let documentComposer: NotchChatComposerModel
    public let chatView: NotchChatViewModel
    public let responseModel: NotchTextResponseModel
    public let chatServices: SurfacesChatServices
    public let composerHost: SurfacesComposerHost
    public var ownInputs = NotchOwnInputs() { didSet { if ownInputs != oldValue { refresh() } } }
    /// The status label's "Reading your document…" turn, with the label it replaced.
    private var documentStatus = NotchActivityStatusLabel()

    /// The open document's text is being waited for (true), or the wait ended (false).
    public func readingDocument(_ reading: Bool) {
        documentStatus.setToolLabel(ownInputs.customStatusLabel)
        if reading { documentStatus.beginReadingDocument() } else { documentStatus.endReadingDocument() }
        ownInputs.customStatusLabel = documentStatus.label
    }
    @Published public private(set) var hoverDwell: (startedAt: Date, duration: TimeInterval)?
    /// Called for the cursor's dwell ring and the edge deck's frames.
    public var onHoverDwell: (((startedAt: Date, duration: TimeInterval)?) -> Void)?
    public var onVisibleSurfaces: (([NotchDisplayIdentifier: CGRect]) -> Void)?
    public var onPresentationChanged: ((NotchPresentation) -> Void)?
    public var onFullscreenHostChanged: ((NotchDisplayIdentifier?) -> Void)?
    public var onFoldedForEdge: ((String) -> Void)?
    public var handFocusToTutorial: () -> Void = {}
    /// The shared `HelpiiPointerEventSource`. Live only.
    var pointerEvents: (any NotchPointerEventSource)?
    /// Gives a size only with the shelf visible and holding cards.
    var isHomeFrontCardVisible: () -> Bool = { false }
    private var homeFrontCardSize: CGSize?
    public var onTextInputPresented: (Bool) -> Void = { _ in }
    public var onTextInputPresentedForCursor: (Bool) -> Void = { _ in }
    public var onTutorialComposerClosed: () -> Void = {}
    public var onboardingSnapshot: (inout NotchCompanionSnapshot) -> Void = { _ in }
    public var content: () -> SurfacesContentProviding? = { nil }
    /// Buttons of notices whose state another feature owns. The shell connects them; the default is to clear the notice.
    public var noticeActions = SurfacesNoticeActions()
    public var updates = HelpiiNotchUpdates()
    var updateTick: (any CursorScheduledTask)?
    var updateCards: [String: NotchUpdateCard] = [:]
    public var onboardingCard: (NotchExternalSurfaces.Context) -> AnyView = { _ in AnyView(EmptyView()) }
    public var tutorialInvite: (Bool, CGFloat) -> AnyView = { _, _ in AnyView(EmptyView()) }
    public private(set) lazy var actions = makeActions()
    public private(set) lazy var external = makeExternalSurfaces()

    let environment: AppContext
    let platform: SurfacesPlatform
    private let state: CompanionState
    private var driver: NotchHoverTickDriver?
    private var subscriptions: Set<AnyCancellable> = []
    private var timerWork: Timer?
    private var tabSyncGuard = false
    private var requestedTick = false
    private var lastVoice: NotchVoiceState = .idle
    private var lastRunningCount = 0
    private let levelSource: CompanionAudioLevel

    init(environment: AppContext, platform: SurfacesPlatform) {
        self.environment = environment
        self.platform = platform
        state = environment.companionState
        sizeStore = NotchChatSizeStore(defaults: environment.defaults)
        let persistence = HandOffFilePersistence(root: environment.paths.handOffRoot)
        let handOffs = HeyHelpiiChatHandOffs(persistence: persistence)
        handOffs.setAccount("local")  // An empty account has no file.
        self.handOffs = handOffs
        let entries = EntryLookup(handOffs: handOffs)
        shell = NotchShell(
            presenter: NotchPresenter(tabsEnvironment: SurfacesTabsEnvironment(entryExists: { entries.exists($0) })),
            measuring: platform.measuring, ownPID: ProcessInfo.processInfo.processIdentifier)
        let scheduler = NotchChatMainScheduler()
        composerHost = SurfacesComposerHost(features: environment.features, sound: platform.sound)
        chatServices = SurfacesChatServices(environment: environment, handOffs: handOffs, sound: platform.sound)
        takeoverComposer = NotchTextComposerModel(context: .notchTakeover, host: composerHost, scheduler: scheduler)
        followUpComposer = NotchTextComposerModel(context: .textResponseFollowUp, host: composerHost, scheduler: scheduler)
        chatComposer = NotchChatComposerModel(services: chatServices, scheduler: scheduler)
        fullReplyComposer = NotchChatComposerModel(services: chatServices, scheduler: scheduler)
        documentComposer = NotchChatComposerModel(services: chatServices, scheduler: scheduler)
        chatView = NotchChatViewModel(handOffs: handOffs, composer: chatComposer, services: chatServices, liveWork: nil)
        responseModel = NotchTextResponseModel(scheduler: scheduler)
        levelSource = CompanionAudioLevel(state: environment.companionState)
        activity.audioLevel = levelSource
        let capture = environment.capture
        let makeHostPlatform = platform.makeNotchHost
        var rootBuilder: (NotchDisplayIdentifier) -> (NotchPanelViewStore) -> AnyView = { _ in { _ in AnyView(EmptyView()) } }
        var configure: (NotchPanelHost) -> Void = { _ in }
        manager = NotchPanelManager(focusRelease: platform.notchFocusRelease) { id, envelope, behavior in
            makeHostPlatform(id, envelope, behavior, rootBuilder(id)) { configure($0) }
        }
        rootBuilder = { [weak self] id in
            { store in
                guard let self else { return AnyView(EmptyView()) }
                let hw = self.hardwareInset(id)
                return AnyView(
                    NotchRootView(
                        panel: store, root: self.root, activity: self.activity, notices: self.notices,
                        actions: self.actions, external: self.external, hardwareNotchTopInset: hw
                    ))
            }
        }
        configure = { [weak self] host in
            capture.register(host.panel, notchRole: .ambientChrome)
            host.contentView.shouldAcceptFileDrops = { self != nil }
            host.contentView.onFileDragHoverChanged = { [weak self] hovering in
                guard let self else { return }
                let now = self.platform.now()
                if hovering { self.shell.presenter.fileDragEntered(now: now) } else { self.shell.presenter.fileDragEnded(now: now) }
                self.drain(now: now)
            }
            host.contentView.onFileDragSessionEnded = { [weak self] in
                guard let self else { return }
                let now = self.platform.now()
                self.shell.presenter.fileDragEnded(now: now)
                self.drain(now: now)
            }
            host.contentView.onFileURLsDropped = { [weak self] urls in
                guard let self else { return }
                let now = self.platform.now()
                self.shell.presenter.filesDropped(urls, now: now)
                self.drain(now: now)
                self.routeDroppedFiles()
            }
        }
        manager.onUnhandled = { [weak self] in self?.handleUnhandled($0) }
        chatServices.notch = self
        composerHost.notch = self
        wireChatView()
        wireTabs()
        observeState()
    }

    private func hardwareInset(_ id: NotchDisplayIdentifier) -> CGFloat {
        shell.environment.screens.screen(for: id)?.safeAreaTop ?? 0
    }

    // MARK: Observation

    private func observeState() {
        // Everything but `audioLevel`, which feeds the bars directly and arrives many times a second.
        Publishers.MergeMany(
            state.$voiceState.map { _ in () }.eraseToAnyPublisher(),
            state.$isTextResponseInProgress.map { _ in () }.eraseToAnyPublisher(),
            state.$textResponseStreamingText.map { _ in () }.eraseToAnyPublisher(),
            state.$textResponseHasFinishedStreaming.map { _ in () }.eraseToAnyPublisher(),
            state.$isTakeOverActive.map { _ in () }.eraseToAnyPublisher(),
            state.$conversationRevision.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        .store(in: &subscriptions)
        handOffs.$entries
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.chatView.objectWillChange.send()
                    self?.syncFollowUpComposers()
                }
            }
            .store(in: &subscriptions)
        // `NotchChatSizeStore.$isResizing`, deduplicated, holds the notch open.
        sizeStore.$isResizing
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] resizing in MainActor.assumeIsolated { self?.chatResizingChanged(resizing) } }
            .store(in: &subscriptions)
        // A width or height change, after the first, is applied on the next main turn.
        sizeStore.$widthDelta.combineLatest(sizeStore.$heightDelta)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.chatSizeChanged() } }
            .store(in: &subscriptions)
        // `helpiiTopArcFrontCardSizeChanged`: apply if peek. The refresh re-applies only when the measurement changed.
        NotificationCenter.default.publisher(for: Notification.Name(NotchNotificationName.topArcFrontCardSizeChanged))
            .sink { [weak self] note in
                guard let size = note.userInfo?["size"] as? CGSize else { return }
                MainActor.assumeIsolated { self?.frontCardSizeChanged(size) }
            }
            .store(in: &subscriptions)
    }

    func frontCardSizeChanged(_ size: CGSize) {
        homeFrontCardSize = size
        refresh()
    }

    /// The presenter's `isNotchChatBeingResized` holds the peek, and the root drops its size animation while it lasts.
    func chatResizingChanged(_ resizing: Bool) {
        root.isChatBeingResized = resizing
        mutatePresenter { $0.setChatBeingResized(resizing, now: $1) }
    }

    /// With the chat tab selected and the agent peek showing, the new size is applied at once, during the drag too.
    func chatSizeChanged() {
        let now = platform.now()
        refreshEnvironment()
        guard shell.presenter.tabs.selected == .chat, shell.presenter.presentation.isAgentPeek else { return }
        reapplyIfSizingChanged(now: now)
        drain(now: now)
    }

    private func wireChatView() {
        chatView.openFullReply = { [weak self] entry in
            guard let self else { return }
            let now = self.platform.now()
            self.shell.presenter.openFullReply(entryID: entry.id, source: nil, now: now)
            self.drain(now: now)
        }
        chatComposer.isReadAloudOn = { [defaults = environment.defaults] in defaults.bool(forKey: NotchPreferencesKey.libraryModeEnabled.rawValue) }
        // The peek's copy of the tabs follows, so a tab switch from the view can't write an older draft back.
        chatComposer.saveDraft = { [weak self] draft in
            guard let self else { return }
            self.shell.presenter.tabs.composerDraftText = draft.text
            self.shell.presenter.tabs.composerDraftAttachmentURLs = draft.attachments
            self.mirrorTabs()
        }
        chatComposer.loadDraft = { [weak self] in
            guard let tabs = self?.shell.presenter.tabs else { return nil }
            return NotchComposerDraft(text: tabs.composerDraftText, attachments: tabs.composerDraftAttachmentURLs)
        }
        chatComposer.hasDraftChanged = { [weak self] hasDraft in self?.shell.presenter.notchChatComposerHasDraft = hasDraft }
        chatComposer.clearPendingFocusRequest = { [weak self] in
            guard self?.shell.presenter.tabs.hasPendingComposerFocusRequest == true else { return }
            self?.mutatePresenter { presenter, _ in presenter.tabs.clearPendingComposerFocusRequest() }
        }
        for composer in [chatComposer, fullReplyComposer, documentComposer] {
            composer.isChatSessionOpen = { [weak self] in self?.shell.presenter.isNotchChatSessionOpen ?? false }
            composer.focusDidChange = { [weak self] focused in self?.composerFocusChanged(focused) }
        }
        responseModel.onDismiss = { [weak self] reason in self?.dismissResponse(reason: reason) }
        // The reply goes to the conversation history, then the state clears with no countdown. The companion already
        // saved it to the conversation the chat reads, so the chat reloads; no hand-off row.
        responseModel.onMoveToHistory = { [weak self] _ in
            self?.dismissResponse(reason: "moved_to_history")
            self?.chatLoadKey = nil
            self?.loadChatMessages()
        }
    }

    /// The presenter owns tabs; the peek's model mirrors them. Writes from the view go back to the presenter.
    private func wireTabs() {
        peek.$tabs
            .dropFirst()
            .sink { [weak self] tabs in
                guard let self, !self.tabSyncGuard else { return }
                self.tabSyncGuard = true
                self.shell.presenter.tabs = tabs
                self.tabSyncGuard = false
                let now = self.platform.now()
                self.refreshEnvironment()
                self.reapplyIfSizingChanged(now: now)
                self.drain(now: now)
                // Seen live: switching to the chat tab showed only hand-offs; the messages loaded on the next unrelated refresh.
                self.loadChatMessages()
            }
            .store(in: &subscriptions)
        peek.telemetry = { _, _ in }
    }

    private func mirrorTabs() {
        guard !tabSyncGuard, peek.tabs != shell.presenter.tabs else { return }
        tabSyncGuard = true
        peek.tabs = shell.presenter.tabs
        chatView.focusedEntryID = shell.presenter.tabs.chatFocusEntryID
        tabSyncGuard = false
        loadChatMessages()  // A peek that reopens on its remembered chat tab loads the chat too.
    }

    /// `_composerFocusRequestID` and `hasPendingComposerFocusRequest` reach the chat's composer, which watches the id.
    private func mirrorComposerFocusRequest() {
        let tabs = shell.presenter.tabs
        let request = NotchComposerFocusRequest(id: tabs.composerFocusRequestID, isPending: tabs.hasPendingComposerFocusRequest)
        if chatComposer.focusRequest != request { chatComposer.focusRequest = request }
    }

    private func composerFocusChanged(_ focused: Bool) {
        let keepsHold = focused || !environment.approvals.pending.isEmpty || settingsKeyHold.isKey
        mutatePresenter { presenter, now in
            presenter.notchChatComposerIsFocused = focused
            presenter.setAgentPeekHeldOpen(keepsHold, now: now)
        }
    }

    private struct DocumentEntryKey: Equatable {
        var path: String
        var threadID: String?
        var entryCount: Int
        var lastEntryID: String?
    }

    private var documentEntryKey: DocumentEntryKey?

    func syncFollowUpComposers() {
        let tabs = shell.presenter.tabs
        let reply = tabs.expandedReplyEntryID.flatMap { handOffs.entry(id: $0) }
        if fullReplyComposer.followUpEntry != reply { fullReplyComposer.setFollowUpEntry(reply) }
        guard let path = tabs.documentPath else {
            documentEntryKey = nil
            if documentComposer.followUpEntry != nil { documentComposer.setFollowUpEntry(nil) }
            return
        }
        let key = DocumentEntryKey(path: path, threadID: tabs.documentThreadID, entryCount: handOffs.entries.count, lastEntryID: handOffs.entries.last?.id)
        guard key != documentEntryKey else { return }
        documentEntryKey = key
        let entry = handOffs.documentEntry(forPath: path, threadID: tabs.documentThreadID)
        if documentComposer.followUpEntry != entry { documentComposer.setFollowUpEntry(entry) }
    }

    // MARK: World

    /// `NotchCompanionSnapshot` from CompanionState, defaults and this feature's own inputs. Then `recompute`.
    public func refresh() {
        let now = platform.now()
        refreshEnvironment()
        var world = shell.presenter.world
        fill(&world)
        onboardingSnapshot(&world)
        world.isApprovalWaiting = !environment.approvals.pending.isEmpty
        // Onboarded, not in the intro sequence, and not in the tour.
        world.isRestingMarkAllowed = world.hasCompletedOnboarding && !world.isOnboardingIntroSequenceActive && world.tutorialPhase.runningStep == nil
        let textResponseChanged = world.notchTextResponseInProgress != shell.presenter.world.notchTextResponseInProgress
        shell.presenter.world = world
        let voice = Self.voice(state.voiceState)
        if voice != lastVoice {
            lastVoice = voice
            // The typed route keeps voice idle, so its label stays.
            var status = NotchActivityStatusLabel()
            status.setToolLabel(ownInputs.customStatusLabel)
            status.voiceStateChanged(to: voice)
            if status.label != ownInputs.customStatusLabel { ownInputs.customStatusLabel = status.label }
            // It ends with the voice turn that speaks it, or with the notice.
            if voice == .idle, ownInputs.isMorningNoticeNarrating { ownInputs.isMorningNoticeNarrating = false }
            shell.presenter.voiceStateChanged(to: voice, now: now)
        }
        shell.presenter.recompute(now: now)
        mapModels(now: now)
        reapplyIfSizingChanged(now: now)
        drain(now: now)
        if textResponseChanged { requestHoverTick() }
    }

    /// Set when a morning notice's greeting starts speaking.
    public func morningNarrationBegan() {
        if ownInputs.hasMorningSuggestionsNotice { ownInputs.isMorningNoticeNarrating = true }
    }

    private var lastSizing: NotchSizingInputs?
    private var lastHomeMeasurement: NotchHomePanelMeasurement?

    private func reapplyIfSizingChanged(now: Date) {
        let sizing = shell.presenter.sizingInputs(base: shell.environment.sizingInputs)
        guard sizing != lastSizing || shell.environment.homePanelMeasurement != lastHomeMeasurement else { return }
        lastSizing = sizing
        lastHomeMeasurement = shell.environment.homePanelMeasurement
        shell.applyCurrent(now: now)
    }

    /// Work's running tasks, for the strip, the resting mark and sizing. Not on `WorkInterface`; the shell forwards them.
    /// The Home greeting's status line: how many Helpiis and jobs are working, and how many need the person.
    public func setHomeCounts(working: Int, needsYou: Int) {
        if peek.homeWorkingCount != working { peek.homeWorkingCount = working }
        if peek.homeNeedsYouCount != needsYou { peek.homeNeedsYouCount = needsYou }
    }

    public func setRunningTasks(_ tasks: [NotchLeadingTask], attentionPhase: NotchRestingMark.AlertPhase = .idle) {
        activity.runningTasks = tasks
        activity.runningCountChanged()
        activity.workingCount = tasks.count
        activity.alertPhase = attentionPhase
        activity.runningTaskPredicateMatches = !tasks.isEmpty
        // The chat's live work rows stand for running work.
        let keys = Set(tasks.flatMap { ["job:\($0.seed)", "helpii:\($0.seed)"] })
        if chatView.activeAgentTargetKeys != keys { chatView.activeAgentTargetKeys = keys }
        rosterPortraits = nil
        updateLeadingTaskTint()
        mutatePresenter { $0.runningTaskCountChanged(tasks.count, now: $1) }
        refresh()
    }

    /// Tests stand in for the pointer over the notch; nil reads the presenter.
    var notchHoverProbe: (() -> Bool)?
    var rosterPortraits: SurfacesRosterPortraits?

    /// The leading task's colour tints the thinking dots and the glow. It is the body colour of the task's roster
    /// appearance, the look its face is drawn with. The task is the first, or the rotation's one in the multi-agent
    /// event. With no task there is none.
    func updateLeadingTaskTint() {
        let tasks = activity.runningTasks
        guard !tasks.isEmpty else {
            if root.leadingTaskTint != nil { root.leadingTaskTint = nil }
            return
        }
        var isMulti = false
        if case .liveEvent(.agentMultiActivity) = shell.presenter.presentation { isMulti = true }
        let task = tasks[isMulti ? activity.leadingTaskIndex : 0]
        let roster = rosterPortraits ?? SurfacesRosterPortraits(documents: environment.jobDocuments)
        rosterPortraits = roster
        let tint = roster.bodyTint(seed: task.seed)
        if root.leadingTaskTint != tint { root.leadingTaskTint = tint }
    }

    public var cursorSnapshot: (inout NotchCompanionSnapshot) -> Void = { _ in }

    private func fill(_ world: inout NotchCompanionSnapshot) {
        syncNoticeImages()
        world.notchTextResponseInProgress = state.isTextResponseInProgress
        // Reads the chat history: a message under 90 s old with no reply after it.
        world.isChatHistoryBusy = state.isTextResponseInProgress
        world.notchTextResponseStreamingText = state.textResponseStreamingText
        world.notchTextResponseHasFinishedStreaming = state.textResponseHasFinishedStreaming
        world.hasModalWindow = NSApp?.modalWindow != nil
        world.notchActivityCustomStatusLabel = ownInputs.customStatusLabel
        world.mainWindowShowsChat = ownInputs.mainWindowShowsChat
        world.driveConsentID = ownInputs.driveConsentID
        world.isDriving = ownInputs.isDriving || state.isTakeOverActive
        world.mutedVoiceReplyNoticeTitle = ownInputs.mutedVoiceReplyNoticeTitle
        world.microphoneNotice = ownInputs.microphoneNotice
        world.clipboardNoticeTitle = ownInputs.clipboardNoticeTitle
        world.helpiiUpdate = updates.current ?? ownInputs.helpiiUpdate
        world.meetingCountdown = ownInputs.meetingCountdown
        world.documentNotice = ownInputs.documentNotice
        world.learnedDictationWord = ownInputs.learnedDictationWord
        world.isSpotifyVoiceTipActive = ownInputs.isSpotifyVoiceTipActive
        world.hasSidecarLearningSuggestion = ownInputs.hasSidecarLearningSuggestion
        world.hasMorningSuggestionsNotice = ownInputs.hasMorningSuggestionsNotice
        world.isMorningNoticeNarrating = ownInputs.isMorningNoticeNarrating
        world.hasActiveMorningNotice = ownInputs.hasActiveMorningNotice
        world.isVoiceOverlayShowing = ownInputs.isVoiceOverlayShowing
        world.activeSkillCount = ownInputs.activeSkillCount
        world.skillPinnedStateEnabled = environment.defaults.bool(forKey: NotchPreferencesKey.skillPinnedNotchStateEnabled.rawValue)
        cursorSnapshot(&world)
    }

    private func refreshEnvironment() {
        var env = shell.environment
        env.screens = platform.notchScreens()
        env.mouseLocation = platform.mouseLocation()
        env.streamMode = environment.defaults.bool(forKey: NotchPreferencesKey.streamMode.rawValue)
        env.anyNotchPanelIsKey = manager.anyPanelIsKey
        var inputs = env.sizingInputs
        inputs.showAgentLabels = NotchPreferences(lookup: { [defaults = environment.defaults] in defaults.bool(forKey: $0) }).showAgentLabels
        inputs.hasVisibleRunningTask = !activity.runningTasks.isEmpty
        inputs.peek.chatWidthDelta = sizeStore.widthDelta
        inputs.peek.chatHeightDelta = sizeStore.heightDelta
        // The size table's live inputs.
        inputs.hasMorningPaperToday = ownInputs.morningCard?.hasPaperToday ?? false
        inputs.driveConsent = ownInputs.driveConsentSizing
        inputs.updateCard = (updates.current?.railKey).flatMap { updateCards[$0] }.map {
            NotchUpdateCardSizing(kind: $0.kind, bodyText: $0.sizingBodyText, hasPreview: !$0.previewPaths.isEmpty)
        }
        inputs.peek.expandedReply = expandedReplySizing()
        env.sizingInputs = inputs
        env.homePanelMeasurement = homeMeasurement(screens: env.screens)
        shell.environment = env
    }

    /// Chat tab, an open reply, a known height. The entry's full reply or reply text decides wide.
    private func expandedReplySizing() -> NotchExpandedReplySizing? {
        let tabs = shell.presenter.tabs
        guard tabs.selected == .chat, let id = tabs.expandedReplyEntryID, let height = tabs.fullReplyContentHeight else { return nil }
        let entry = handOffs.entry(id: id)
        return NotchExpandedReplySizing(contentHeight: height, text: entry?.fullReply ?? entry?.replyText)
    }

    /// On the shelf controller's own screen. That screen is the deck's notch screen (`EdgeDeckHost.notchScreen`).
    private func homeMeasurement(screens: NotchScreenSet) -> NotchHomePanelMeasurement? {
        guard let size = homeFrontCardSize, size != .zero, isHomeFrontCardVisible(),
            let display = shell.windows.activeExpansionDisplayIdentifier ?? screens.mainDisplayIdentifier ?? screens.screens.first?.displayIdentifier
        else { return nil }
        return NotchHomePanelMeasurement(display: display, size: size)
    }

    private func mapModels(now: Date) {
        root.isChatBeingResized = sizeStore.isResizing
        root.isSignedIn = shell.presenter.world.isAuthenticated
        root.isOnboardingIntroSequenceActive = shell.presenter.world.isOnboardingIntroSequenceActive
        root.introHomeWelcomeActive = shell.presenter.introHomeWelcomeActive
        root.isTutorialTextModeStep = shell.presenter.world.tutorialPhase == .running(.textMode)
        // The tour composer's close button starts its 3 second ring from this.
        root.tutorialComposerCountdownArmedAt = shell.presenter.world.tutorialComposerCountdownArmedAt
        activity.overlayCursorColorChoice = OverlayCursorColorChoice.matching(
            hex: environment.defaults.string(forKey: SharedPreferenceKey.cursorColorHex)).rawValue
        responseModel.text = state.textResponseStreamingText
        // `startedDuringOnboardingTour`: latched while the reply lasts.
        if !state.isTextResponseInProgress {
            responseModel.startedDuringOnboardingTour = false
        } else if shell.presenter.world.isTutorialActive {
            responseModel.startedDuringOnboardingTour = true
        }
        responseModel.tutorialLocked = shell.presenter.world.isTutorialStepLocked
        responseModel.isChatSessionOpen = shell.presenter.isNotchChatSessionOpen
        responseModel.isNotchHovered = shell.presenter.hoveredOverNotch
        if state.textResponseHasFinishedStreaming, !responseModel.hasFinishedStreaming {
            responseModel.streamingFinished()
        } else if !state.textResponseHasFinishedStreaming, responseModel.hasFinishedStreaming {
            // The reply was dismissed or a new one began. A finished reply keeps its countdown across refreshes.
            responseModel.clear()
            responseModel.text = state.textResponseStreamingText
        }
        chatView.live = NotchLiveReply.resolve(
            streamingText: state.isTextResponseInProgress && !state.textResponseHasFinishedStreaming ? state.textResponseStreamingText : nil,
            thinkingStatus: state.voiceState == .processing ? ownInputs.customStatusLabel : nil, now: now)
        // The plate names the voice hold shortcut (`Hold <shortcut lowercased> to talk`), not a fixed key.
        let holdKeys = noticeActions.holdKeysLabel()
        for composer in [chatComposer, fullReplyComposer, documentComposer] {
            let plate = Self.plate(state.voiceState)
            if composer.voiceState != plate { composer.voiceState = plate }
            if !holdKeys.isEmpty, composer.shortcutName != holdKeys { composer.shortcutName = holdKeys }
            if composer.isDropTargeting != shell.presenter.isFileDropTargetingNotch { composer.isDropTargeting = shell.presenter.isFileDropTargetingNotch }
        }
        // `_isAlwaysOnVoiceModeEnabled` turns `Listening` into `Always on`.
        let alwaysOn = environment.features.companion?.isAlwaysOnVoiceModeEnabled ?? false
        if activity.isAlwaysOnVoiceModeEnabled != alwaysOn { activity.isAlwaysOnVoiceModeEnabled = alwaysOn }
        takeoverComposer.isFileDropTargeting = shell.presenter.isFileDropTargetingNotch
        takeoverComposer.tutorialLocked = shell.presenter.world.isTutorialStepLocked
        loadChatMessages()
    }

    private struct ChatLoadKey: Equatable {
        var conversation: UUID
        var isOpen: Bool
        var voice: CompanionVoiceState
        var inProgress: Bool
        /// A save by the voice lane: what was just sent shows at once.
        var revision: Int
    }

    private var chatLoadKey: ChatLoadKey?

    /// Selected conversation's display messages. Read-only: Work and Companion write the store. Decodes only when the chat is
    /// open and a turn moved, not per streamed token.
    private func loadChatMessages() {
        let isOpen = shell.presenter.presentation.isAgentPeek && shell.presenter.tabs.selected == .chat
        guard isOpen, let id = environment.conversations.selectedID() else {
            chatLoadKey = nil
            return
        }
        let key = ChatLoadKey(conversation: id, isOpen: isOpen, voice: state.voiceState, inProgress: state.isTextResponseInProgress, revision: state.conversationRevision)
        guard key != chatLoadKey, let record = try? environment.conversations.load(id) else { return }
        chatLoadKey = key
        actionSummaries = Dictionary(record.messages.compactMap { m in m.actionSummary.map { (m.id.uuidString, $0) } }, uniquingKeysWith: { a, _ in a })
        chatView.messages = record.messages.compactMap(Self.chatMessage).map { message in
            // A Helpii or job named only by key gets its current name.
            guard message.sentToAgentName == nil, let key = message.sentToAgentTargetKey else { return message }
            var named = message
            let probe = HeyHelpiiChatHandOff(kind: .started, jobID: key.hasPrefix("job:") ? String(key.dropFirst(4)) : nil,
                                             helpiiSlug: key.hasPrefix("helpii:") ? String(key.dropFirst(7)) : nil, title: "", createdAt: message.createdAt)
            named.sentToAgentName = chatView.liveWork?.displayName(for: probe) ?? HeyHelpiiChatHandOffs.defaultAgentName
            return named
        }
        chatView.hasMoreOnServer = false  // Everything is local, so no server pages exist.
    }

    static func chatMessage(_ message: ConversationMessage) -> HeyHelpiiConversationMessage? {
        let role: HeyHelpiiConversationMessage.Role
        switch message.role {
        case .user: role = .user
        case .assistant: role = .assistant
        case .tool, .system: return nil
        }
        // An assistant message is shown without pointing tags or a trailing action note. A consent message the person
        // sent shows as its short label.
        let content = role == .assistant ? ChatHistoryDisplay.text(message.text) : ConsentReplyLabel.shown(message.text)
        return HeyHelpiiConversationMessage(
            id: message.id.uuidString, role: role, content: content, createdAt: message.date,
            attachmentPaths: message.attachments.isEmpty ? nil : message.attachments.map(\.path),
            sentToAgentName: message.sentToAgentName, sentToAgentTargetKey: message.sentToAgentKey)
    }

    static func voice(_ state: CompanionVoiceState) -> NotchVoiceState {
        switch state {
        case .idle: .idle
        case .listening: .listening
        case .processing: .processing
        case .responding: .responding
        }
    }

    static func plate(_ state: CompanionVoiceState) -> NotchVoicePlate.VoiceState {
        switch state {
        case .idle: .idle
        case .listening: .listening
        case .processing: .thinking
        case .responding: .speaking
        }
    }

    // MARK: Commands

    /// Runs after every presenter or shell call: performs each command, in order.
    public func drain(now: Date) {
        let commands = shell.takeCommands(now: now)
        for command in commands {
            switch command {
            case .window(let window):
                manager.perform(window)
            case .presenter(let effect):
                perform(effect, now: now)
            }
        }
        mirrorTabs()
        mirrorComposerFocusRequest()
        syncFollowUpComposers()
        armTimer()
        logPresentationChange()
        syncVoicePill()
    }

    private func syncVoicePill() {
        let presenter = shell.presenter
        voicePillFeed.update(
            phase: presenter.voicePillPhase, isAgentPeek: presenter.presentation.isAgentPeek, isHeldOpenByArc: presenter.isNotchHeldOpenByArc)
    }

    /// The voice pill for one place: `.notch` inside the agent peek, `.arc` at the top of the job deck's panel.
    public func voicePillView(_ placement: NotchVoicePill.Placement) -> AnyView {
        AnyView(NotchVoicePill(placement: placement, feed: voicePillFeed, model: activity, leadingTaskTint: root.leadingTaskTint, external: external))
    }

    private static let flowLog = Logger(subsystem: "com.devfamz.helpii", category: "TourFlow")

    private func logPresentationChange() {
        let presenter = shell.presenter
        let line = "\(presenter.presentation) tab=\(presenter.tabs.selected) hovered=\(presenter.hoveredOverNotch) suppress=\(presenter.suppressHoverExpandUntilNotchReentry) held=\(presenter.isNotchHeldOpenForPresentation),\(presenter.isNotchHeldOpenByArc),\(presenter.isNotchAgentPeekHeldOpen),\(presenter.isNotchAgentPeekOpenRequested),\(presenter.isNotchDocumentOpen),\(presenter.isChatTabSessionOpen)"
        guard line != lastLoggedPresentation else { return }
        lastLoggedPresentation = line
        Self.flowLog.notice("notch \(line, privacy: .public)")
    }

    private func perform(_ effect: NotchPresenterEffect, now: Date) {
        switch effect {
        case .presentationChanged(let from, let to):
            root.presentation = to
            if !activity.runningTasks.isEmpty { updateLeadingTaskTint() }  // The multi-agent event picks the rotation's task.
            if from.isAgentPeek != to.isAgentPeek {
                to.isAgentPeek ? peek.noteOpened(now: now) : peek.noteClosed(now: now)
                updateApprovalVisibility()
                if !to.isAgentPeek, !environment.approvals.pending.isEmpty {
                    DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.holdPeekForApprovals() } }
                }
                loadChatMessages()
            }
            onPresentationChanged?(to)
        case .hoverHaptic(let pattern, let time):
            NSHapticFeedbackManager.defaultPerformer.perform(
                NSHapticFeedbackManager.FeedbackPattern(rawValue: pattern) ?? .generic,
                performanceTime: NSHapticFeedbackManager.PerformanceTime(rawValue: UInt(max(0, time))) ?? .default)
        case .playTextOpenChime(let volume):
            platform.sound.play(.textOpen, volume: Float(volume))
        case .startMutedVoiceReplyNoticeTimer:
            startMutedReplyCountdown()
        case .startMicrophoneNoticeTimer:
            scheduleNotice(.microphone, for: ownInputs.microphoneNotice, NotchNotices.microphoneLifetime) { $0.microphoneNotice = nil }
        case .startClipboardNoticeTimer:
            scheduleNotice(.clipboard, for: ownInputs.clipboardNoticeTitle, NotchNotices.clipboardLifetime) { $0.clipboardNoticeTitle = nil }
        case .morningSuggestionsShown:
            noticeActions.morningShown()
        case .prepareMorningSuggestions:
            noticeActions.prepareMorning()
        case .setTextResponseHoverSuspended(let hovered):
            responseModel.isHoverSuspended = hovered
        case .voicePillPhaseChanged:
            objectWillChange.send()
        case .chatSessionOpened, .chatSessionClosed:
            break  // Session analytics: dropped.
        case .answerFoldedToCaptions:
            environment.features.companion?.foldTypedAnswerToCaptions()
        case .dismissTextResponse:
            dismissResponse(reason: "presenter")
        case .fileDragOpenedSurface:
            manager.bringToFront()
        case .markTextComposerDismissFromSubmit:
            break  // Consumed below: `composerDidSubmit` closes without a second dismiss.
        case .focusResponseFollowUpComposer:
            followUpComposer.isFocused = true
        case .textInputPresentedChanged(let presented):
            onTextInputPresented(presented)
            onTextInputPresentedForCursor(presented)
        case .edgePanelNotchFolded(let reason):
            onFoldedForEdge?(reason)
        }
    }

    private func handleUnhandled(_ command: NotchWindowCommand) {
        switch command {
        case .handFocusToTutorialWindow:
            handFocusToTutorial()
        case .postVisibleSurfaces(let surfaces):
            onVisibleSurfaces?(surfaces)
        case .requestCoalescedHoverTick:
            requestHoverTick()
        case .postFullscreenHostDisplayChanged:
            onFullscreenHostChanged?(shell.windows.cachedFullscreenHostDisplayIdentifier)
        case .probeOverlayWindows:
            let found = Self.overlayCandidates(platform.overlayWindowProbe(), ownPID: shell.ownPID, screens: shell.environment.screens.screens)
            shell.overlayProbeFinished(windows: found)
            drain(now: platform.now())
        case .warmHoverOpen:
            platform.sound.warm(.textOpen)
        case .publishHoverDwell(let startedAt, let duration):
            hoverDwell = (startedAt, duration)
            onHoverDwell?(hoverDwell)
        case .clearHoverDwell:
            hoverDwell = nil
            onHoverDwell?(nil)
        default:
            break
        }
    }

    /// An ordinary app window is not an overlay, so it never lowers the notch.
    static func overlayCandidates(_ windows: [NotchSystemOverlayWindow], ownPID: Int32, screens: [NotchScreenDescription]) -> [NotchSystemOverlayWindow] {
        let topBands = screens.map(NotchSystemOverlayFilter.topBand(for:))
        return windows.filter { NotchSystemOverlayFilter.accepts($0, ownPID: ownPID, topBands: topBands) }
    }

    private func requestHoverTick() {
        guard driver != nil, !requestedTick else { return }
        requestedTick = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.requestedTick = false
                self?.driver?.runTick()
            }
        }
    }

    enum NoticeTimerKind: Hashable { case microphone, clipboard }
    private var noticeTimers: [NoticeTimerKind: (notice: AnyHashable?, task: any CursorScheduledTask)] = [:]

    /// The timer starts in the resolver's result branch only if none exists, so a recompute never restarts it.
    private func scheduleNotice<Notice: Hashable>(
        _ kind: NoticeTimerKind, for notice: Notice?, _ duration: TimeInterval, clear: @escaping (inout NotchOwnInputs) -> Void
    ) {
        let identity = notice.map(AnyHashable.init)
        if let running = noticeTimers[kind], running.notice == identity { return }
        noticeTimers[kind]?.task.cancel()
        noticeTimers[kind] = (identity, platform.scheduler.after(duration) { [weak self] in
            guard let self else { return }
            self.noticeTimers[kind] = nil
            clear(&self.ownInputs)
        })
    }

    private var mutedReply: NotchMutedReplyCountdown?
    private var mutedReplyTick: (any CursorScheduledTask)?
    private var mutedReplySerial: Int?

    /// 10 s in 0.1 s steps, none taken while the pointer is over the notch; at zero the notice goes. A recompute of the
    /// same notice leaves the running countdown alone.
    private func startMutedReplyCountdown() {
        let serial = ownInputs.mutedVoiceReplyNoticeSerial
        if mutedReply != nil, mutedReplySerial == serial { return }
        mutedReplySerial = serial
        mutedReply = NotchMutedReplyCountdown()
        notices.mutedReplyRemainingSeconds = mutedReply?.remaining
        mutedReplyTick?.cancel()
        mutedReplyTick = platform.scheduler.every(NotchMutedReplyCountdown.step) { [weak self] in
            guard let self else { return }
            guard self.ownInputs.mutedVoiceReplyNoticeTitle != nil, self.ownInputs.mutedVoiceReplyNoticeSerial == self.mutedReplySerial else {
                self.stopMutedReplyCountdown()
                return
            }
            let finished = self.mutedReply?.tick(isHovered: self.shell.presenter.hoveredOverNotch) ?? true
            self.notices.mutedReplyRemainingSeconds = self.mutedReply?.remaining
            if finished {
                self.stopMutedReplyCountdown()
                self.ownInputs.mutedVoiceReplyNoticeTitle = nil
            }
        }
    }

    private func stopMutedReplyCountdown() {
        mutedReplyTick?.cancel()
        mutedReplyTick = nil
        mutedReply = nil
        mutedReplySerial = nil
        notices.mutedReplyRemainingSeconds = nil
    }

    private func armTimer() {
        timerWork?.invalidate()
        timerWork = nil
        guard platform.runsLiveDrivers, let deadline = shell.nextTimerDeadline else { return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fireTimers() }
        }
        RunLoop.main.add(timer, forMode: .common)
        timerWork = timer
    }

    public func fireTimers() {
        let now = platform.now()
        shell.fireDueTimers(now: now)
        drain(now: now)
    }

    // MARK: Hover

    /// One shell tick. Returns the scheduler's plan for the real timers.
    @discardableResult
    public func hoverTick() -> NotchHoverTickScheduler.Plan {
        let now = platform.now()
        refreshEnvironment()
        let buttons = platform.pressedMouseButtons()
        let probe = platform.fullscreenHostProbe
        shell.hoverTick(now: now, pressedMouseButtons: buttons, currentPanelFrames: manager.currentPanelFrames, probeFullscreenHost: probe)
        let plan = shell.rescheduleHoverTicks(pressedMouseButtons: buttons, now: now)
        drain(now: now)
        return plan
    }

    public func start() {
        startPresentingApprovals()
        let now = platform.now()
        refresh()
        shell.reconcile(currentPanelFrames: manager.currentPanelFrames, now: now)
        drain(now: now)
        probeDockedStripCoverage()
        guard platform.runsLiveDrivers else { return }
        let driver = NotchHoverTickDriver(pointer: pointerEvents, tick: { [unowned self] in self.hoverTick() }, deadlineFired: {})
        self.driver = driver
        driver.start()
        observeSystem()
    }

    public func stop() {
        stopPresentingApprovals()
        driver?.stop()
        driver = nil
        timerWork?.invalidate()
        systemObservers.forEach { $0.0.removeObserver($0.1) }
        systemObservers = []
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let localInputMonitor { NSEvent.removeMonitor(localInputMonitor) }
        localInputMonitor = nil
        coverageReprobes.forEach { $0.cancel() }
        coverageReprobes = []
        manager.tearDown()
    }

    private var systemObservers: [(NotificationCenter, NSObjectProtocol)] = []
    private var clickMonitor: Any?
    private var localInputMonitor: Any?
    private var coverageReprobes: [any CursorScheduledTask] = []

    /// A local click or key ends an overlay engagement, as does a press.
    public func localInputEvent() {
        let now = platform.now()
        shell.overlay.localInputEvent(now: now)
        drain(now: now)
    }

    /// Only a change re-applies.
    func probeDockedStripCoverage() {
        let screens = platform.notchScreens()
        guard let primary = screens.screens.first else { return }
        let covered = platform.dockedStripCoverageProbe(primary, shell.ownPID)
        guard covered != shell.presenter.dockedStripWouldCoverFrontmostAppMenuItems else { return }
        let now = platform.now()
        shell.presenter.dockedStripWouldCoverFrontmostAppMenuItems = covered
        shell.applyCurrent(now: now)
        drain(now: now)
    }

    /// On activation, after 1.5, 4, 9 and 15 s.
    func scheduleDockedStripReprobes() {
        coverageReprobes.forEach { $0.cancel() }
        coverageReprobes = NotchDockedStripCoverage.reprobeDelays.map { delay in
            platform.scheduler.after(delay) { [weak self] in self?.probeDockedStripCoverage() }
        }
    }

    /// The Combine subscriptions and notifications of.
    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        systemObservers.append((workspace, workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            let bundle = app?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = self.platform.now()
                self.shell.applicationActivated(pid: pid, bundleID: bundle, now: now, probeFullscreenHost: self.platform.fullscreenHostProbe)
                self.drain(now: now)
                self.scheduleDockedStripReprobes()
            }
        }))
        systemObservers.append((workspace, workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = self.platform.now()
                self.shell.activeSpaceChanged(now: now, probeFullscreenHost: self.platform.fullscreenHostProbe)
                self.drain(now: now)
            }
        }))
        let center = NotificationCenter.default
        systemObservers.append((center, center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = self.platform.now()
                self.refreshEnvironment()
                self.shell.reconcile(currentPanelFrames: self.manager.currentPanelFrames, now: now)
                self.drain(now: now)
            }
        }))
        // A local monitor needs no permission and sees only this app's events.
        localInputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.localInputEvent() }
            return event
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = self.platform.now()
                self.shell.outsideMouseDown(at: self.platform.mouseLocation(), now: now)
                self.drain(now: now)
            }
        }
    }

    // MARK: Picker yield

    /// `HelpiiSystemWindowPickerYield`. Called by the watch owner.
    public func setPickerYield(_ reason: HelpiiSystemWindowPickerYield.Reason, active: Bool) {
        guard shell.pickerYield.set(reason, active: active) else { return }
        shell.pickerYieldChanged()
        drain(now: platform.now())
    }

    public var isYieldingToPicker: Bool { shell.pickerYield.isAny }

    /// Nil before a panel is laid out.
    var expandSourceRect: CGRect? {
        shell.windows.instances.values.map(\.lastAppliedFrame).first { !$0.isNull && !$0.isEmpty }
    }

    // MARK: Operations from surfaces

    public func showPanelNotification(now: Date) {
        shell.showPanelNotification(now: now)
        manager.bringToFront()
        drain(now: now)
    }

    /// The viewer check and the choice between window and notch run in the router (`HomeBridge.routeDocument`) before
    /// this is called.
    @discardableResult
    /// A job or Helpii started a turn (outcome nil) or came back from one. A later start of the same work is a
    /// follow-up, stamped "sent". `sitesRead`: hosts the work read this turn, shown by the returned row's sites chip.
    /// Work's turn has to collect them; until it does, none arrive.
    public func recordWork(jobID: String?, helpiiSlug: String?, title: String, threadID: String, taskTitle: String?, isRoutineRun: Bool,
                           outcome: String?, reply: String?, fullReply: String?, artifacts: [String], followUps: [String], sitesRead: [String] = []) {
        guard let outcome else {
            let key = jobID.map { "job:\($0)" } ?? helpiiSlug.map { "helpii:\($0)" }
            let isFollowUp = key != nil && handOffs.entries.contains { $0.workKey == key }
            handOffs.recordStarted(jobID: jobID, helpiiSlug: helpiiSlug, title: title, isFollowUp: isFollowUp, threadID: threadID,
                                   taskTitle: taskTitle, isRoutineRun: isRoutineRun ? true : nil)
            return
        }
        handOffs.recordCameBack(jobID: jobID, helpiiSlug: helpiiSlug, title: title, outcome: HeyHelpiiChatHandOff.Outcome(rawValue: outcome) ?? .finished,
                                reply: reply?.isEmpty == false ? reply : nil, fullReply: fullReply, artifactEntries: artifacts.isEmpty ? nil : artifacts,
                                threadID: threadID, followUps: followUps.isEmpty ? nil : followUps,
                                sitesRead: HandOffRowRules.addingSitesRead(sitesRead).nilIfEmpty, isRoutineRun: isRoutineRun ? true : nil, taskTitle: taskTitle)
    }

    /// Past work for the one-time fill of the text thread: a start and, when it ended, a return.
    public struct PastWork: Sendable {
        public var jobID: String?, helpiiSlug: String?, title: String, threadID: String?, taskTitle: String?
        public var startedAt: Date, finishedAt: Date?, outcome: String?, reply: String?
        public init(jobID: String?, helpiiSlug: String?, title: String, threadID: String?, taskTitle: String?, startedAt: Date, finishedAt: Date?, outcome: String?, reply: String?) {
            self.jobID = jobID; self.helpiiSlug = helpiiSlug; self.title = title; self.threadID = threadID; self.taskTitle = taskTitle
            self.startedAt = startedAt; self.finishedAt = finishedAt; self.outcome = outcome; self.reply = reply
        }
    }

    public func backfillWork(_ past: [PastWork]) {
        var made: [HeyHelpiiChatHandOff] = []
        for work in past {
            let title = HandOffTruncation.title(work.title)
            made.append(.init(kind: .started, jobID: work.jobID, helpiiSlug: work.helpiiSlug, title: title, createdAt: work.startedAt, threadID: work.threadID, taskTitle: work.taskTitle))
            if let finished = work.finishedAt, let outcome = work.outcome.flatMap(HeyHelpiiChatHandOff.Outcome.init(rawValue:)) {
                made.append(.init(kind: .cameBack, jobID: work.jobID, helpiiSlug: work.helpiiSlug, title: title, createdAt: finished, outcome: outcome,
                                  replyText: work.reply.map(HandOffTruncation.reply), threadID: work.threadID, taskTitle: work.taskTitle))
            }
        }
        handOffs.backfill(made)
    }

    /// Agent hand-offs for the window's main thread, oldest first. Text and drawing entries stay in the notch.
    public func workHandOffs() -> [(id: String, date: Date, workKey: String?, name: String, stamp: String?, isWorking: Bool, task: String?, reply: String?)] {
        handOffs.entries.filter { $0.kind == .started || $0.kind == .cameBack }.map { entry in
            let stamp = HandOffStamp.resolve(entry)
            return (entry.id, entry.createdAt, entry.workKey, chatView.liveWork?.displayName(for: entry) ?? entry.title, stamp?.word,
                    stamp?.status == .working && handOffs.isNewestEntryForItsWork(entry), entry.taskTitle, entry.replyText)
        }
    }

    public var handOffsChanged: AnyPublisher<Void, Never> { handOffs.$entries.map { _ in () }.eraseToAnyPublisher() }

    /// A saved drawing joins the text thread as a poster row.
    public func recordDrawing(title: String, lessonID: String) { handOffs.recordDrawing(title: title, lessonID: lessonID) }

    /// Work still running when the app quit came back failed.
    public func recordInterrupted(jobID: String?, helpiiSlug: String?, title: String, threadID: String?) {
        handOffs.recordInterrupted(jobID: jobID, helpiiSlug: helpiiSlug, title: title, threadID: threadID)
    }

    public func openDocument(path: String, threadID: String?) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        mutatePresenter { $0.openDocument(path: standardized, threadID: threadID, now: $1) }
        return true
    }

    private var introSkillPingSettleTask: (any CursorScheduledTask)?
    private var introSkillPingHideTask: (any CursorScheduledTask)?

    /// The status part of the turn's `ScreenDrawingStreamState`, fed through.
    public private(set) var toolStatusStream = NotchToolStatusStreamState()

    public func resetToolStatusStream() {
        toolStatusStream = NotchToolStatusStreamState()
    }

    /// One status from the turn: `tool:<name>` and `tool_done:<name>` around a voice tool, `searching` while the model
    /// runs a web search. `tool:` and `tool_done:` only keep the running tool: the tool's own label comes from the
    /// dispatcher, which also reads its input. Not built: the voice lane's switch back to processing when a search
    /// starts after the spoken reply began.
    public func toolStreamStatus(_ status: String) {
        toolStatusStream.apply(status: status)
        guard !status.hasPrefix("tool:"), !status.hasPrefix("tool_done:") else { return }
        let label = toolStatusStream.label
        let world = shell.presenter.world
        if world.notchTextResponseInProgress {
            guard NotchToolStatusStream.textLaneAllowsLabel(
                isStopped: false, collectionIsEmpty: true, responseInProgress: true,
                streamingTextIsEmpty: world.notchTextResponseStreamingText.isEmpty)
            else { return }
        } else {
            guard let decision = NotchToolStatusStream.voiceLane(
                voiceState: Self.voice(state.voiceState), sessionBlocks: false, currentLabel: ownInputs.customStatusLabel, label: label),
                decision.writesLabel
            else { return }
        }
        ownInputs.customStatusLabel = label
    }

    /// A skill switched on or off: the ping shows under the notch and grows or shrinks a step, settles back after 0.85
    /// s, and leaves 5 s after the last switch. HeyHelpii runs it wherever a skill is switched.
    public func playIntroSkillPing(added: Bool) {
        introSkillPingHideTask?.cancel()
        introSkillPingSettleTask?.cancel()
        mutatePresenter { presenter, _ in presenter.playIntroSkillPing(added: added) }
        introSkillPingSettleTask = platform.scheduler.after(IntroSkillPingMotion.settleDelaySeconds) { [weak self] in
            self?.mutatePresenter { presenter, _ in presenter.settleIntroSkillPing() }
        }
        introSkillPingHideTask = platform.scheduler.after(IntroSkillPingMotion.hideDelaySeconds) { [weak self] in
            self?.introSkillPingSettleTask?.cancel()
            self?.mutatePresenter { presenter, _ in presenter.endIntroSkillPing() }
        }
    }

    /// A card's open: when the job came back with a reply, its full report opens in the notch; false when there is no
    /// such row.
    @discardableResult
    public func showJobReport(jobID: String, source: HelpiiNotchFullReplyOpenSource) -> Bool {
        guard let entry = handOffs.entries.last(where: { $0.jobID == jobID && $0.kind == .cameBack && ($0.replyText?.isEmpty == false || $0.fullReply?.isEmpty == false) }) else { return false }
        mutatePresenter { presenter, now in presenter.openFullReply(entryID: entry.id, source: source, now: now) }
        mirrorTabs()
        return true
    }

    /// Whether a job's final reply is there to open as a full report: the update card's "Full report" shows only then.
    public func hasJobReport(jobID: String) -> Bool {
        handOffs.entries.contains { $0.jobID == jobID && $0.kind == .cameBack && ($0.replyText?.isEmpty == false || $0.fullReply?.isEmpty == false) }
    }

    /// Show the Chat tab focused on the job's newest row and ask the notch to open. The chat scrolls to the row and
    /// lights it briefly.
    @discardableResult
    public func showJobInChat(jobID: String) -> Bool {
        guard let entry = handOffs.entries.last(where: { $0.jobID == jobID }) else { return false }
        mutatePresenter { presenter, now in
            presenter.tabs.show(.chat, chatFocusEntryID: entry.id)
            presenter.requestPeekOpen(now: now)
        }
        mirrorTabs()
        return true
    }

    /// The typed answer's picture row (`NotchTextResponseGalleryStrip`); a tap opens the full picture. A new answer empties it.
    public func showTypedAnswerImages(_ images: [(thumbnail: URL, full: URL)]) {
        responseModel.galleryImages = images.map { NotchImageSearchResult(thumbnailURL: $0.thumbnail, sourceURL: nil, fullURL: $0.full) }
    }

    public func mutatePresenter(_ change: (inout NotchPresenter, Date) -> Void) {
        let now = platform.now()
        let before = (shell.presenter.presentation, shell.presenter.hoveredOverNotch)
        change(&shell.presenter, now)
        // The expanded reply's id and height, and the tab, are size inputs that live in the presenter.
        refreshEnvironment()
        reapplyIfSizingChanged(now: now)
        drain(now: now)
        // `presenter.objectWillChange` ticks the hover scheduler. Here for the fields the tick reads.
        if before != (shell.presenter.presentation, shell.presenter.hoveredOverNotch) { requestHoverTick() }
    }

    public func dismissResponse(reason: String) {
        environment.features.companion?.dismissTypedResponse()
        responseModel.clear()
        state.isTextResponseInProgress = false
        state.textResponseStreamingText = ""
        state.textResponseHasFinishedStreaming = false
    }

    private func routeDroppedFiles() {
        let urls = shell.presenter.pendingDroppedAttachmentURLs
        guard !urls.isEmpty else { return }
        shell.presenter.pendingDroppedAttachmentURLs = []
        if shell.presenter.isTextInputActive {
            takeoverComposer.addAttachments(urls)
        } else if shell.presenter.presentation == .textResponse {
            followUpComposer.addAttachments(urls)
        } else {
            chatComposer.addAttachments(urls)
        }
    }

    // MARK: Settings tab

    private(set) lazy var settingsKeyHold = NotchSettingsKeyHold { [weak self] in self?.settingsKeyChanged($0) }

    /// `tabs.settingsSection`: the page and the tabs keep one value.
    var settingsSectionBinding: Binding<Int> {
        Binding(
            get: { [weak self] in self?.shell.presenter.tabs.settingsSectionIndex ?? 0 },
            set: { [weak self] value in
                guard let self, self.shell.presenter.tabs.settingsSectionIndex != value else { return }  // Writes only when different.
                self.shell.presenter.tabs.settingsSectionIndex = value
            })
    }

    private func settingsKeyChanged(_ isKey: Bool) {
        let waiting = !environment.approvals.pending.isEmpty
        mutatePresenter { $0.setAgentPeekHeldOpen(waiting || isKey, now: $1) }
    }

    // MARK: Approval card

    public private(set) lazy var approvalCard = ApprovalCardModel(center: environment.approvals)
    private var approvalObserver: AnyCancellable?
    private var holdsPeekForApproval = false

    func updateApprovalVisibility() { approvalCard.setVisible(shell.presenter.presentation.isAgentPeek) }

    /// A reply stands aside (`isApprovalWaiting`), since its turn may be the one waiting. Collapsing clears the hold,
    /// so leaving the peek with a request waiting holds again. Hops first: both can fire inside a presenter transition.
    func startPresentingApprovals() {
        environment.approvals.attachPresenter()
        approvalObserver = environment.approvals.$pending
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.holdPeekForApprovals() } }
    }

    func stopPresentingApprovals() {
        approvalObserver = nil
        environment.approvals.detachPresenter()
    }

    func holdPeekForApprovals() {
        let waiting = !environment.approvals.pending.isEmpty
        guard waiting || holdsPeekForApproval else { return }
        holdsPeekForApproval = waiting
        if waiting { manager.bringToFront() }
        let settingsIsKey = settingsKeyHold.isKey
        mutatePresenter {
            $0.world.isApprovalWaiting = waiting
            $0.setAgentPeekHeldOpen(waiting || settingsIsKey, now: $1)
        }
    }

    private final class EntryLookup: @unchecked Sendable {
        private let handOffs: HeyHelpiiChatHandOffs
        init(handOffs: HeyHelpiiChatHandOffs) { self.handOffs = handOffs }
        func exists(_ id: String) -> Bool { MainActor.assumeIsolated { handOffs.entry(id: id) != nil } }
    }
}

/// `NotchTextComposerHost`: submit, dismiss and presenter counts.
@MainActor
public final class SurfacesComposerHost: NotchTextComposerHost {
    weak var notch: NotchCoordinator?
    private let features: FeatureRegistry
    private let sound: any SurfaceSoundPlaying
    public private(set) var isAwaitingExplicitAgentFollowUp = false
    /// The tour's `composerSendRequested`: false holds the send during a locked step.
    public var sendGate: () -> Bool = { true }

    init(features: FeatureRegistry, sound: any SurfaceSoundPlaying) {
        self.features = features
        self.sound = sound
    }

    public func submitText(_ text: String, attachments: [URL], context: NotchTextComposerContext) {
        guard sendGate() else { return }
        // The send chime is the companion's submit; not played here too.
        features.companion?.submitText(text, attachments: attachments, threadKey: nil)
        isAwaitingExplicitAgentFollowUp = false
    }

    public func markAwaitingExplicitAgentFollowUp() { isAwaitingExplicitAgentFollowUp = true }

    public func dismissComposer(reason: String, context: NotchTextComposerContext) {
        switch context {
        case .notchTakeover: notch?.mutatePresenter { $0.closeTextInput(now: $1) }
        case .textResponseFollowUp: notch?.dismissResponse(reason: reason)
        }
    }

    public func composerDidSubmit(context: NotchTextComposerContext) {
        if context == .notchTakeover { notch?.mutatePresenter { $0.closeTextInput(now: $1) } }
    }

    public func setExtraLineCount(_ count: Int, context: NotchTextComposerContext) {
        notch?.mutatePresenter { presenter, _ in
            switch context {
            case .notchTakeover: presenter.textInputExtraLineCount = count
            case .textResponseFollowUp: presenter.textResponseFollowUpExtraLineCount = count
            }
        }
        notch?.refresh()
    }

    public func setAttachmentCount(_ count: Int, context: NotchTextComposerContext) {
        notch?.mutatePresenter { presenter, _ in
            switch context {
            case .notchTakeover: presenter.textInputAttachmentCount = count
            case .textResponseFollowUp: presenter.textResponseFollowUpAttachmentCount = count
            }
        }
        notch?.refresh()
    }

    public func setComposerSuspended(_ suspended: Bool) { notch?.responseModel.isComposerSuspended = suspended }
}

/// `NotchChatServices`: chat submit, follow-up routing, opening. All side effects of chat surfaces.
@MainActor
public final class SurfacesChatServices: NotchChatServices {
    weak var notch: NotchCoordinator?
    private let environment: AppContext
    private let handOffs: HeyHelpiiChatHandOffs
    private let sound: any SurfaceSoundPlaying

    init(environment: AppContext, handOffs: HeyHelpiiChatHandOffs, sound: any SurfaceSoundPlaying) {
        self.environment = environment
        self.handOffs = handOffs
        self.sound = sound
    }

    public func openChatSessionIfNeeded(via: NotchChatUI.NotchChatSessionOpenVia) {
        guard let notch, !notch.shell.presenter.isNotchChatSessionOpen else { return }
        let mapped = NotchCore.NotchChatSessionOpenVia(rawValueFromChat: via)
        notch.mutatePresenter { $0.openChatSession(via: mapped, now: $1) }
    }

    public func submitChat(text: String, attachments: [URL]) {
        // The companion's submit plays the send chime.
        notch?.mutatePresenter { $0.noteMessageSent(now: $1) }
        environment.features.companion?.submitText(text, attachments: attachments, threadKey: environment.conversations.selectedID()?.uuidString)
    }

    public func submitFollowUp(entry: HeyHelpiiChatHandOff, text: String, attachments: [URL], note: String) {
        if let jobID = entry.jobID {
            sound.playThroughB(.textSend, volume: 0.70)
            environment.features.work?.followUp(jobID: jobID, text: text)
        } else {
            environment.features.companion?.submitText(text, attachments: attachments, threadKey: entry.threadID)
        }
    }

    public func loadEarlierPage() { notch?.chatView.earlierPageFinished(hasMore: false) }  // All local.
    public func retryLoadingConversation() { notch?.chatView.loadState = .loaded }
    public func openAgent(for entry: HeyHelpiiChatHandOff) { environment.features.work?.openHomeWindow(key: entry.workKey) }
    public func open(url: URL) { NSWorkspace.shared.open(url) }
    /// A file goes to the router. A link, folder, web page or missing file folds the notch and, on the next turn of the
    /// main queue, opens in its own app, if it can.
    public func openDocument(path: String, threadID: String?) {
        if environment.features.work?.routeDocument(path: path, key: nil, threadID: threadID) == true { return }
        if environment.features.work == nil, notch?.openDocument(path: path, threadID: threadID) == true { return }
        notch?.mutatePresenter { presenter, now in presenter.collapse(now: now) }
        DispatchQueue.main.async { [weak self] in
            let lower = path.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                if let url = URL(string: path) { self?.open(url: url) }
                return
            }
            guard FileManager.default.fileExists(atPath: path) else { return }
            self?.open(url: URL(fileURLWithPath: path))
        }
    }
    public func revealInFinder(url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    public func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Passes the first notch rect that lies on a screen, which starts the opening flight.
    public func expandToWindow(from: String, key: String?) {
        environment.telemetry.record(action: "expand_to_window", properties: ["from": from])
        environment.features.work?.openHomeWindow(key: key, sourceRect: notch?.expandSourceRect)
    }
    /// Window keys are only main, settings, helpii and job (home-window), so this goes to LessonsBridge's replay.
    public func replayDrawing(lessonID: String, onWhiteBoard: Bool) { environment.features.work?.replayDrawing(lessonID: lessonID, onWhiteBoard: onWhiteBoard) }
    public func removeHandOff(_ entry: HeyHelpiiChatHandOff) { handOffs.remove(id: entry.id) }
    public func followUps(for entry: HeyHelpiiChatHandOff) -> [String] { handOffs.followUps(for: entry) }
    public func actionSummary(for message: HeyHelpiiConversationMessage) -> String? { notch?.actionSummaries[message.id] }
    public func telemetry(_ event: String, _ properties: [String: String]) {}
}

extension NotchCore.NotchChatSessionOpenVia {
    init(rawValueFromChat via: NotchChatUI.NotchChatSessionOpenVia) {
        switch via {
        case .doubleControl: self = .doubleControl
        case .composerClick: self = .composerClick
        case .chatTab: self = .chatTab
        case .fileDrag: self = .fileDrag
        case .fileDrop: self = .fileDrop
        case .send: self = .send
        }
    }
}

private extension Array {
    var nilIfEmpty: Self? { isEmpty ? nil : self }
}
