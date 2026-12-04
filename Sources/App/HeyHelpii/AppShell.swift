import AppKit
import ApplicationServices
import HelpiiDesign
import HelpiiModel
import Combine
import CompanionApp
import SurfacesApp
import WorkApp
import CursorMotionKit
import EdgeDeckKit
import ElevenLabsKit
import FishAudioKit
import Foundation
import JobsKit
import NotchCore
import NotchUI
import AppCore
import ProactiveKit
import ProactiveKitPlatform
import SettingsKit
import SystemContext
import TakeoverKit

/// The morning greeting goes through the cursor's bubble. Late-bound, since Work is built before Surfaces is connected:
/// the overlay windows are made first when they are not up, then the text streams with a 5 s hold after it and the 0.3
/// s fade.
@MainActor
final class ShellMorningGreeting: MorningGreetingPresenting {
    weak var surfaces: SurfacesFeature?

    func ensureOverlayWindows() { surfaces?.cursor.showOverlayIfHidden() }

    func streamGreeting(text: String, holdSeconds: Double) {
        surfaces?.cursor.showBubble(text, hold: holdSeconds, fadeOut: 0.3)
    }
}

/// Builds the three features on one environment, connects every interface, and runs launch in order. Building opens nothing: `launch()` is what
/// starts windows, monitors and timers.
@MainActor
final class AppShell {
    let environment: AppContext
    let access: ModelAccess
    let companion: CompanionFeature
    let surfaces: SurfacesFeature
    let work: WorkFeature
    /// Owns the three features and runs their life cycle.
    let container: AppContainer
    let jobRunner: ShellJobTurnRunner

    // The shell owns implementors; the features hold them weakly.
    private let shortcutRows: ShellShortcutRows
    private let catalogs: ShellSettingsCatalogs
    private let lessonCanvases: ShellLessonCanvases
    private let voiceLane: ShellVoiceLane
    /// The note paper's photos.
    private var inkImages: ShellInkImages?
    private let penSource: ShellPenSource
    private let surfaceEffects: ShellSurfaceEffects
    private let content: ShellSurfaceContent
    private let onboardingBackend: ShellOnboardingBackend
    private var subscriptions: Set<AnyCancellable> = []
    var companionExtras: [AnyObject] = []
    private var permissionPoll: Timer?
    private(set) var modelDiscovery: Task<Void, Never>?
    /// Stores are loaded, so a link has something to open.
    private(set) var isLaunched = false
    private var surfaceLinks: SurfacesShellLinks?
    private(set) var connections: ShellConnections?
    private var screenObserver: NSObjectProtocol?
    private var commandApprovalObserver: NSObjectProtocol?
    /// The drive demo's input hold. Starts no tap until a drive begins; tests replace it first.
    var inputHoldDriver: any InputHoldTapDriving = CGEventInputHoldTap()
    /// Reads AX trust. Never prompts.
    var accessibilityGranted: () -> Bool = { AXIsProcessTrusted() }

    convenience init(environment: AppContext, access: ModelAccess, companionSystem: CompanionSystem, surfacesPlatform: SurfacesPlatform, workPlatform: WorkPlatform, greeting: ShellMorningGreeting?) {
        self.init(
            environment: environment, access: access, companion: CompanionFeature(environment: environment, system: companionSystem),
            surfaces: SurfacesFeature(environment: environment, platform: surfacesPlatform), work: WorkFeature(environment: environment, platform: workPlatform), greeting: greeting)
    }

    init(environment: AppContext, access: ModelAccess, companion: CompanionFeature, surfaces: SurfacesFeature, work: WorkFeature, greeting: ShellMorningGreeting?) {
        self.environment = environment
        self.access = access
        self.companion = companion
        self.surfaces = surfaces
        self.work = work
        let container = AppContainer(context: environment)
        container.add(companion)
        container.add(surfaces)
        container.add(work)
        self.container = container
        greeting?.surfaces = surfaces

        jobRunner = ShellJobTurnRunner(environment: environment, access: access, companion: companion)
        shortcutRows = ShellShortcutRows(companion: companion)
        catalogs = ShellSettingsCatalogs()
        lessonCanvases = ShellLessonCanvases(companion: companion)
        voiceLane = ShellVoiceLane(companion: companion, access: access)
        voiceLane.narrationWillSpeak = { [weak surfaces] in surfaces?.notch.morningNarrationBegan() }
        penSource = ShellPenSource(surfaces: surfaces)
        surfaceEffects = ShellSurfaceEffects(surfaces: surfaces, work: work, state: environment.companionState)
        content = ShellSurfaceContent(companion: companion, work: work)
        onboardingBackend = ShellOnboardingBackend(companion: companion, work: work, access: access)
        connect()
    }

    /// Every cross-feature interface. Weak references, read when acting.
    private func connect() {
        if let keys = companion.photoKeys {
            work.settings.photoKey = PhotoKeyControl(hasKey: { keys.hasKey }, save: { try keys.save($0) }, remove: { try keys.remove() })
        }
        let ring = environment.keys.ring
        work.settings.saveVoiceKey = { [weak companion] provider, raw, name in
            switch provider {
            case .deepgram: if let store = companion?.deepgramKeys { return try store.save(raw, name: name) }
            case .fishAudio: if let store = companion?.fishAudioKeys { return try store.save(raw, name: name) }
            case .gemini: if let store = companion?.geminiVoiceKeys { return try store.save(raw, name: name) }
            case .openai: if let store = companion?.openAIVoiceKeys { return try store.save(raw, name: name) }
            case .elevenLabs: if let store = companion?.elevenLabsKeys { return try store.save(raw, name: name) }
            case .anthropic, .custom: break
            }
            try ring.add(raw, name: name, to: provider)
        }
        let defaults = environment.defaults
        // Fish Audio's speech model (the free one unless a paid one is picked), and its library search.
        work.settings.voiceSpeechModels = (
            choices: { provider in
                switch provider {
                case .fishAudio: FishAudioAPI.modelChoices.map { DeveloperModelChoice(id: $0.id, label: $0.label) }
                case .elevenLabs: ElevenLabsAPI.modelChoices.map { DeveloperModelChoice(id: $0.id, label: $0.label) }
                default: []
                }
            },
            chosen: { provider in
                switch provider {
                case .fishAudio: FishAudioAPI.chosenModel(defaults: defaults)
                case .elevenLabs: ElevenLabsAPI.chosenModel(defaults: defaults)
                default: nil
                }
            },
            pick: { id, provider in
                if provider == .fishAudio, FishAudioAPI.modelChoices.contains(where: { $0.id == id }) { defaults.set(id, forKey: FishAudioAPI.modelDefaultsKey) }
                if provider == .elevenLabs, ElevenLabsAPI.modelChoices.contains(where: { $0.id == id }) { defaults.set(id, forKey: ElevenLabsAPI.modelDefaultsKey) }
            })
        // A Fish Audio key is checked when saved; a key any of these providers refused shows on the voices card.
        work.settings.voiceKeyChecks = (
            refused: { [weak companion] provider in
                switch provider {
                case .fishAudio: companion?.fishAudioKeys?.isRejected ?? false
                case .elevenLabs: companion?.elevenLabsKeys?.isRejected ?? false
                case .deepgram: companion?.deepgramKeys?.isRejected ?? false
                default: false
                }
            },
            checked: { [weak companion] provider in
                if provider == .fishAudio { await companion?.fishAudioKeys?.keyChecked() }
            })
        catalogs.fishKey = { [weak companion] in companion?.fishAudioKeys?.key() }
        catalogs.fishKeyRevision = { ring.activeEntry(.fishAudio)?.revision }
        catalogs.elevenLabsKey = { [weak companion] in companion?.elevenLabsKeys?.key() }
        work.settings.adoptVoiceProvider = { [weak companion] provider in
            switch provider {
            case .deepgram: companion?.deepgramKeys?.adoptAsSpeakingProvider()
            case .fishAudio: companion?.fishAudioKeys?.adoptAsSpeakingProvider()
            case .gemini: companion?.geminiVoiceKeys?.adoptAsSpeakingProvider()
            case .openai: companion?.openAIVoiceKeys?.adoptAsSpeakingProvider()
            case .elevenLabs: companion?.elevenLabsKeys?.adoptAsSpeakingProvider()
            case .anthropic, .custom: break
            }
        }
        // Nothing picked on the voices card yet: start it on the provider of the voice already speaking.
        if ring.voiceProvider == nil,
            let speaking = ShellSettingsCatalogs.provider(ofVoice: environment.defaults.string(forKey: SharedPreferenceKey.selectedVoice)),
            ring.hasActiveKey(speaking)
        {
            ring.voiceProvider = speaking
        }
        catalogs.activeVoiceProvider = { ring.voiceProvider }
        work.settings.discoverModels = { [access] key in try await access.models(key: key) }
        // The tiny test requests behind the Model and Voice rows' status lines: the lanes' own client, and the voice
        // kits' own speak requests.
        work.settings.checkModel = { [access] key, model in try await access.client.checkModel(id: model, key: key) }
        let voiceChecks = companion.voiceChecks()
        work.settings.voiceCheck = { voiceID in voiceChecks.job(voiceID: voiceID) }
        // A new provider or key: lists made for the old one go, and the connected state that follows asks again.
        work.settings.onModelKeysChanged = { [weak self] in
            self?.modelDiscovery?.cancel()
            self?.catalogs.models = []
        }
        environment.features.work = work
        environment.features.companion = companion
        environment.features.surfaces = surfaces

        work.late.turns = jobRunner
        work.late.shortcuts = shortcutRows
        work.late.catalogs = catalogs
        work.late.lessonCanvases = lessonCanvases
        work.late.voice = voiceLane

        companion.surfaceEffects = surfaceEffects
        companion.penSource = penSource
        companion.compatibilityHost.surfaceHost = ShellCompatibilitySurfaces(surfaces: surfaces)
        companionExtras = connectCompanionExtras()

        surfaces.content = content
        surfaces.onboarding.backend = onboardingBackend
        surfaceLinks = SurfacesShellLinks(surfaces: surfaces, companion: companion, work: work)
        connections = ShellConnections(shell: self, surfaceEffects: surfaceEffects, backend: onboardingBackend, lessonCanvases: lessonCanvases)

        companion.shellHooks.modelsDiscovered = { [access] models, fingerprint in access.adopt(models, keyFingerprint: fingerprint) }
        jobRunner.ownTools = { [work] in work.ownLaneTools(for: $0) }
        jobRunner.readOnlyRoots = { [work] in work.jobReadOnlyRoots }
        jobRunner.approveNextSegment = { [weak work] in await work?.jobs.approveNextSegment($0) ?? true }
        inkImages = ShellInkImages(companion: companion)
        work.ink.images = inkImages
        work.home.openDocumentInNotch = { [weak surfaces] path, threadID in surfaces?.notch.openDocument(path: path, threadID: threadID) ?? false }
        // `NotchAgentPeekFileIndex` reads the files the Helpiis' replies brought back from the chat's hand-off rows.
        work.shelf.helpiiReplyArtifacts = { [weak surfaces] slug in
            (surfaces?.notch.handOffs.entries ?? []).filter { $0.kind == .cameBack && $0.helpiiSlug == slug }.compactMap(\.artifactEntries)
        }
        // The shelf's warm-up: the index is refreshed shortly after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak work] in work?.shelf.fileIndex.refresh() }
        work.home.foldNotchIfAgentPeek = { [weak surfaces] in
            guard let notch = surfaces?.notch, notch.shell.presenter.presentation.isAgentPeek else { return }
            notch.mutatePresenter { presenter, now in presenter.collapse(now: now) }
        }
        work.showNotice = { [weak surfaces] text, seconds in surfaces?.showNotice(SurfaceNotice(text: text, duration: seconds)) }
        work.settings.onProviderKeyChanged = { [weak self] connected in self?.providerKeyChanged(connected: connected) }

        // The take-over's card and drive surface are drawn by the notch; it needs only the ids.
        companion.driveNotch.$consent
            .combineLatest(companion.driveNotch.$drivingToken)
            .sink { [weak surfaces] consent, driving in
                guard let notch = surfaces?.notch else { return }
                notch.ownInputs.driveConsentID = consent?.id
                notch.ownInputs.driveConsentSizing = consent.map(AppShell.consentSizing) ?? .none
                notch.ownInputs.isDriving = driving != nil
            }
            .store(in: &subscriptions)

        // Jobs into the deck and the notch's running marks.
        work.jobs.$tasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.jobsChanged() } }
            .store(in: &subscriptions)
        work.jobs.$helpiiTasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.jobsChanged() } }
            .store(in: &subscriptions)
        // A plan or step line changes a card with no task change.
        work.ink.steps.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.surfaces.edge.membershipChanged() } }
            .store(in: &subscriptions)
    }

    /// Helpiis and jobs both count as running, and either can raise the alert glyph.
    private func jobsChanged() {
        surfaces.edge.membershipChanged()
        let jobs = work.jobs.store.visibleJobs.map { (job: $0, phase: JobRail.phase(job: $0, task: work.jobs.tasks[$0.id])) }
        let helpiis = work.jobs.roster.identities.compactMap { identity in
            work.jobs.helpiiTasks[identity.slug].map { (identity: identity, phase: JobRail.phase(task: $0)) }
        }
        let running = jobs.filter { [.working, .queued].contains($0.phase) }.map {
            NotchLeadingTask(seed: $0.job.id, title: $0.job.displayName)
        } + helpiis.filter { [.working, .queued].contains($0.phase) }.map {
            NotchLeadingTask(seed: $0.identity.slug, title: $0.identity.name)
        }
        let attention: NotchRestingMark.AlertPhase
        if jobs.contains(where: { $0.phase == .needsYou }) || helpiis.contains(where: { $0.phase == .needsYou }) {
            attention = .needsYou
        } else if jobs.contains(where: { $0.phase == .failed && !$0.job.isSeen }) {
            attention = .failed
        } else {
            attention = running.isEmpty ? .idle : .working
        }
        surfaces.notch.setRunningTasks(running, attentionPhase: attention)
        // A working agent keeps the voice session warm.
        companion.voiceAgentBusyChanged(!running.isEmpty)
        // The Home greeting's status line: every Helpii and job in the dock, counted by phase. A finished one still
        // counts as working while its spoken report is being presented.
        let counts = HomeStatusCount.counts(
            helpiis: helpiis.map { HomeStatusCount.Entry(phase: $0.phase) }, jobs: jobs.map { HomeStatusCount.Entry(phase: $0.phase) })
        surfaces.notch.setHomeCounts(working: counts.working, needsYou: counts.needsYou)
        work.home.refresh()
    }

    /// Hooks and stores, no window. The shell's first step.
    func prepare() async {
        environment.assets.registerDrawingFontsForProcess()
        // The cursor's saved shape and size, and its closer place by the pointer.
        CursorAppearanceStore.load(from: environment.defaults)
        HelpiiGlass.shared.configure(defaults: environment.defaults)  // Glass on a Mac that has it, unless switched off.
        FollowOffsetStore.load(from: environment.defaults)
        LaneEffortOverrides.load(from: environment.defaults)  // The Models page's efforts, for lanes built without an environment.
        // Absent means visible. The windows made from here on start under the saved setting.
        environment.capture.setShowInRecordings(environment.defaults.object(forKey: SharedPreferenceKey.showInScreenRecordings) as? Bool ?? SharedPreferenceKey.showInScreenRecordingsDefault)
        await container.prepareAll()
    }

    /// "Ask before commands" in Settings: on (the default), a command or outside tool action waits for a yes on the
    /// approval card; off, it runs with no card. Followed live, so the switch takes effect at once.
    func followCommandApprovalSetting() {
        let defaults = environment.defaults
        let approvals = environment.approvals
        let apply = { approvals.allowsEverything = !Self.asksBeforeCommands(defaults) }
        apply()
        commandApprovalObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { _ in
            MainActor.assumeIsolated { apply() }
        }
    }

    static func asksBeforeCommands(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: SharedPreferenceKey.asksBeforeCommands) as? Bool ?? SharedPreferenceKey.asksBeforeCommandsDefault
    }

    /// The real launch. Asks for no permission by itself.
    func launch() async {
        await prepare()
        isLaunched = true
        followCommandApprovalSetting()
        // Prompts for nothing.
        BackgroundCursorControl.shared.ensureEnabled()
        work.platform.applyDockPolicy(defaults: environment.defaults)  // In `CM.start`.
        await container.start(companion)
        // Overlays now come and go with the launch gate, so each new one joins the flight router.
        surfaces.cursor.onOverlayCreated = { [weak self] in self?.connectGuidedFlights() }
        await container.start(surfaces)
        connectGuidedFlights()
        // Guidance clears and flights re-route when displays change. Runs after Surfaces' own screen rebuild, queued
        // behind it.
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.displaysChanged() } }
        }
        await container.start(work)
        let ring = environment.keys.ring
        JobLaneWarmup.start(hasKey: ring.isConfigured(KeyRingProvider(ring.llmProvider)), provider: ring.llmProvider, customEndpoint: ring.customEndpoint, ping: CompanionVoiceWarmHosts.livePing)
        refreshPermissions()
        permissionPoll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
    }

    /// Taps start here once Accessibility is granted.
    func refreshPermissions() {
        companion.refreshPermissions(accessibilityGranted: accessibilityGranted())
        companion.permissionPollTick()
    }

    /// Fires in the same session as a key is saved or removed: the intro records the connection without changing its
    /// page, and the notch leaves signedOut. Nothing reads the Keychain at launch.
    func providerKeyChanged(connected: Bool) {
        if surfaces.onboarding.isConnected != connected { surfaces.onboarding.markProviderConnected(connected) }
        guard connected else {
            catalogs.models = []
            return
        }
        guard catalogs.models.isEmpty else { return }
        modelDiscovery = Task { await discoverModelsForSettings() }
    }

    /// Developer settings list what the key can reach. Only after the key is known, so this never asks the Keychain on its own.
    private func discoverModelsForSettings() async {
        guard let key = try? access.key(), let models = try? await access.models(key: key) else { return }
        catalogs.models = models.map { DeveloperModelChoice(id: $0.id, label: $0.displayName) }
        work.settings.refreshLateCatalogs()
    }

    func displaysChanged() {
        companion.displayConfigurationChanged()
        connectGuidedFlights()
    }

    func stop() async {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        if let commandApprovalObserver { NotificationCenter.default.removeObserver(commandApprovalObserver) }
        commandApprovalObserver = nil
        permissionPoll?.invalidate()
        permissionPoll = nil
        await container.stopAll()
    }

    func open(url: URL) -> Bool {
        guard HomeBridge.isBareURL(url) else { return work.home.handle(url: url) }
        surfaces.showNotice(SurfaceNotice(text: HomeBridge.bareURLGreeting, duration: 4))
        surfaces.notch.showPanelNotification(now: Date())
        return true
    }

    func handleReopen(activeFor: TimeInterval = 0) {
        if surfaces.onboarding.handleReopen() { return }
        if work.home.handleReopen(activeFor: activeFor) { return }
        if surfaces.onboarding.flags.hasCompletedOnboarding { surfaces.notch.showPanelNotification(now: Date()) }
    }
}

extension AppShell {
    /// The consent card's words as its size rule reads them: the goal only when the card shows it.
    static func consentSizing(_ consent: DriveNotchState.Consent) -> NotchDriveConsentSizing {
        NotchDriveConsentSizing(
            line: consent.line, goal: consent.showsGoal ? ConsentGoalText.display(consent.goal) : nil, note: consent.note,
            hasAlways: consent.alwaysTitle != nil)
    }

    /// The real machine. Building this value opens nothing.
    static func live() -> AppShell {
        let environment = AppContext.live()
        let access = ModelAccess(transport: URLSessionModelTransport(), keys: environment.keys, defaults: environment.defaults)
        let greeting = ShellMorningGreeting()
        let lateSurfaces = LateSurfaces()
        let resources = Bundle.main.resourceURL
        let platform = WorkPlatform.live(
            sweepRunner: WorkSweepRunner(runner: access.runner, resolve: { configuration in
                let key = try access.key()
                return (key, try await access.model(for: configuration, key: key))
            }), greeting: greeting,
            appFacts: { lateSurfaces.facts(environment: environment) },
            idle: SystemIdleTimeProvider(),
            startWelcomeTour: { lateSurfaces.shell?.surfaces.onboarding.replay() },
            bundledSkillsFolder: resources?.appendingPathComponent("Skills", isDirectory: true))
        let shell = AppShell(
            environment: environment, access: access, companionSystem: .live(environment: environment), surfacesPlatform: .live(), workPlatform: platform, greeting: greeting)
        lateSurfaces.shell = shell
        return shell
    }
}

/// Facts for ProactiveKit, read when it asks. `isSignedIn` means the key's status is known connected: the Keychain
/// isn't read for this.
@MainActor
private final class LateSurfaces {
    weak var shell: AppShell?

    func facts(environment: AppContext) -> ProactiveAppSnapshot {
        guard let shell else {
            return ProactiveAppSnapshot(
                isSignedIn: false, userID: nil, firstName: nil, accessibilityGranted: false, onboardingComplete: false, corePermissionsGranted: false, compatibilityMode: false,
                onboardingTutorialEngaged: false, onboardingIntroActive: false, onboardingVideoActive: false, secureCommerceMode: false, screenCaptureMode: false,
                screenContentProbeActive: false, notchExpanded: false, textResponseInProgress: false, textInputActive: false, voiceIdle: true, voiceBubbleShowing: false, notchFree: false,
                callPresenceReason: nil, focusModeIsDoNotDisturb: false, quietContext: false)
        }
        let state = environment.companionState
        let presenter = shell.surfaces.notch.shell.presenter
        let permissions = shell.surfaces.platform.permissions
        return ProactiveAppSnapshot(
            isSignedIn: shell.surfaces.onboarding.isConnected, userID: "local", firstName: NSFullUserName().split(separator: " ").first.map(String.init),
            accessibilityGranted: shell.accessibilityGranted(), onboardingComplete: environment.defaults.bool(forKey: SharedPreferenceKey.onboardingCompleted),
            corePermissionsGranted: permissions.isGranted(.microphone) && permissions.isGranted(.screenRecording),
            compatibilityMode: state.isCompatibilityModeActive, onboardingTutorialEngaged: shell.surfaces.onboarding.tourWindowPresented(), onboardingIntroActive: shell.surfaces.onboarding.sequence.isIntroSequenceActive,
            onboardingVideoActive: shell.surfaces.cursor.content.isOnboardingVideoShown, secureCommerceMode: state.isSecureCommerceCompatibilityModeActive,
            screenCaptureMode: state.isSystemCaptureCompatibilityModeActive, screenContentProbeActive: false, notchExpanded: presenter.presentation != .idle,
            textResponseInProgress: state.isTextResponseInProgress, textInputActive: presenter.isTextInputActive, voiceIdle: state.voiceState == .idle,
            voiceBubbleShowing: state.showsCursorBubble, notchFree: presenter.presentation == .idle, callPresenceReason: shell.companion.quiet?.lastObservedCallPresenceReason.flatMap { MorningCallPresenceReason(rawValue: $0.rawValue) },
            focusModeIsDoNotDisturb: shell.companion.quiet?.lastObservedFocusModeReason?.modeIdentifier == FocusModeReason.doNotDisturbIdentifier, quietContext: state.isQuiet)
    }
}
