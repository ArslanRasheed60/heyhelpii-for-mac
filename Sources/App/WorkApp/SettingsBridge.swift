import AVFoundation
import AppKit
import HelpiiDesign
import HelpiiModel
import CursorLayers
import CursorMotionKit
import Combine
import Foundation
import JobsKit
import LessonsKit
import AppCore
import ProactiveKit
import SettingsKit
import SwiftUI

/// Late forwarding: services belong to Companion and Surfaces, read when a row acts. Nil means not ready, and the row does nothing.
@MainActor
final class LateVoiceServices: VoiceSettingsServices {
    let features: FeatureRegistry
    private var loadingObserver: (@MainActor (Set<String>) -> Void)?
    private var failureObserver: (@MainActor (String) -> Void)?
    private var observersHandedOver = false

    init(features: FeatureRegistry) { self.features = features }

    func previewVoice(id: String, speed: Double) {
        handOverObservers()
        features.companion?.voiceSettingsServices.previewVoice(id: id, speed: speed)
    }
    func setPreviewRate(_ rate: Double) { features.companion?.voiceSettingsServices.setPreviewRate(rate) }
    func stopPreview() { features.companion?.voiceSettingsServices.stopPreview() }
    func prefetchPreviews(for voiceIDs: [String]) {
        handOverObservers()
        features.companion?.voiceSettingsServices.prefetchPreviews(for: voiceIDs)
    }

    func observePreviewLoading(_ update: @escaping @MainActor (Set<String>) -> Void) {
        loadingObserver = update
        observersHandedOver = false
    }

    func observePreviewFailure(_ update: @escaping @MainActor (String) -> Void) {
        failureObserver = update
        observersHandedOver = false
    }

    /// The page's observers go to the Companion's services the first time a sample is asked for. The page's model can
    /// be made before the Companion is there, and until a sample is asked for there is nothing to report.
    private func handOverObservers() {
        guard !observersHandedOver, let services = features.companion?.voiceSettingsServices else { return }
        observersHandedOver = true
        if let loadingObserver { services.observePreviewLoading(loadingObserver) }
        if let failureObserver { services.observePreviewFailure(failureObserver) }
    }
}

@MainActor
final class LateMicrophoneServices: MicrophoneSettingsServices {
    let features: FeatureRegistry
    init(features: FeatureRegistry) { self.features = features }
    func deviceOptions() -> [MicrophoneDeviceOption] { features.companion?.microphoneSettingsServices.deviceOptions() ?? [] }
    func selectionDidChange(to id: String) { features.companion?.microphoneSettingsServices.selectionDidChange(to: id) }
    func startTest(deviceID: String, update: @escaping @MainActor (MicrophoneTestStatus, Double) -> Void) {
        features.companion?.microphoneSettingsServices.startTest(deviceID: deviceID, update: update)
    }
    func stopTest() { features.companion?.microphoneSettingsServices.stopTest() }
}

@MainActor
final class LateCursorServices: CursorSettingsServices {
    let features: FeatureRegistry
    let defaults: UserDefaults
    init(features: FeatureRegistry, defaults: UserDefaults) {
        self.features = features
        self.defaults = defaults
    }
    var isCursorDocked: Bool { features.surfaces?.cursorSettingsServices.isCursorDocked ?? defaults.bool(forKey: SharedPreferenceKey.cursorDocked) }
    func setCursorDocked(_ docked: Bool) { features.surfaces?.cursorSettingsServices.setCursorDocked(docked) }
    func cursorColorDidChange(hex: String) { features.surfaces?.cursorSettingsServices.cursorColorDidChange(hex: hex) }
}

@MainActor
final class GeneralServices: GeneralSettingsServices {
    let platform: WorkPlatform
    let capture: CaptureRegistry
    let reporter: LocalBugReporter
    weak var late: WorkLateBindings?
    var launchesAtLogin: Bool { late?.launchesAtLogin() ?? false }
    func setLaunchesAtLogin(_ enabled: Bool) { late?.setLaunchesAtLogin(enabled) }
    var canReplayWelcomeTour: Bool { true }

    init(platform: WorkPlatform, capture: CaptureRegistry, reporter: LocalBugReporter) {
        self.platform = platform
        self.capture = capture
        self.reporter = reporter
    }

    var isRegularActivationPolicy: Bool { platform.isRegularActivationPolicy() }
    func setRegularActivationPolicy(_ regular: Bool) { platform.setRegularActivationPolicy(regular) }
    func updateWindowSharing(showInScreenRecordings: Bool) { capture.setShowInRecordings(showInScreenRecordings) }
    func startWelcomeTourReplay() { platform.startWelcomeTour() }

    /// The non-sensitive part of `AppStateSnapshot`. No plan, last transcript or error text. Set by the bridge.
    var stateFacts: () -> [String: String] = { [:] }

    /// Reveals the folder.
    func saveBugReport() {
        let version = platform.appVersion
        var state = stateFacts()
        state["version"] = version.short
        state["build"] = version.build
        let folder = try? reporter.save(reportID: "helpii-" + UUID().uuidString.lowercased(), state: state)
        if let folder { platform.revealFile(folder.path) }
        late?.collapseNotchPeek()
    }
}

@MainActor
final class AccountServices: AccountSettingsServices {
    let environment: AppContext
    let platform: WorkPlatform
    let jobs: JobsLane
    lazy var openSetup: () -> Void = { [weak environment = environment] in environment?.features.work?.openSettings(section: .apiKeys) }
    var removeKey: () -> Void
    var keySaved: () -> Void = {}
    /// The last model key went. `SettingsBridge` resets the frontmost-app tips here, as signing out did.
    var keysGone: () -> Void = {}
    let makeEraser: (_ keyRemoved: @escaping () -> Void) -> LocalErasing

    init(environment: AppContext, platform: WorkPlatform, jobs: JobsLane, makeEraser: @escaping (_ keyRemoved: @escaping () -> Void) -> LocalErasing) {
        self.environment = environment
        self.platform = platform
        self.jobs = jobs
        self.makeEraser = makeEraser
        let keys = environment.keys
        removeKey = { try? keys.delete() }  // The tips' `resetAll()` is added by `SettingsBridge`.
    }

    /// Read only when the Settings models are made or refreshed, which is the page opening. Never at launch (features).
    /// A read that fails, such as a cancelled prompt, says nothing about the key, so it reports nothing.
    var isProviderReady: Bool {
        let ready: Bool
        do {
            ready = try environment.keys.currentKey() != nil
        } catch { return false }
        keyObserved(ready)
        return ready
    }

    /// Whether a usable key exists, as soon as anyone learns it. The shell turns this into the connected state and model discovery.
    var onProviderKeyChanged: ((_ connected: Bool) -> Void)?

    /// Deferred: models read `isProviderReady` while a page is being built.
    private func keyObserved(_ connected: Bool) {
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onProviderKeyChanged?(connected) } }
    }

    /// A pasted line break must not reach the `x-api-key` header. Keychain only; the text is never kept or logged.
    func saveAPIKey(_ raw: String) -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, (try? environment.keys.save(key)) != nil else { return false }
        keySaved()
        onProviderKeyChanged?(true)
        return true
    }
    var displayName: String { NSFullUserName() }

    func usageLines() -> [AccountUsageLine] {
        let chats = environment.conversations.all()
        return AccountUsage.lines(
            jobs: jobs.store.jobs.count, jobRuns: AccountUsage.runCount(jobs.store.jobs.map { $0.runs?.count }),
            helpiis: jobs.roster.stored.createdHelpiis.count, chats: chats.count, messages: chats.reduce(0) { $0 + $1.messages.count })
    }

    func openProviderSetup() { openSetup() }
    /// Removes the model provider's key, which disconnects it.
    func removeAPIKey() {
        removeKey()
        let ring = environment.keys.ring
        let connected = ring.isConfigured(KeyRingProvider(ring.llmProvider))
        if !connected { keysGone() }
        onProviderKeyChanged?(connected)
    }
    func presentLocalErase() {
        platform.presentLocalErase(LocalEraseFlowModel(eraser: makeEraser { [weak self] in self?.keyObserved(false) }))
    }
    func quit() { platform.terminate() }

    func factoryReset() {
        let eraser = makeEraser { [weak self] in self?.keyObserved(false) }
        environment.features.companion?.interrupt()
        for id in jobs.store.jobs.filter({ $0.outcome == .working }).map(\.id) { jobs.stop(jobID: id) }
        environment.approvals.declineAll()
        Task { @MainActor [environment] in
            try? await eraser.eraseEverything()  // Keys and agents' files (to the Trash) the way Erase all local data does.
            let bundle = Bundle.main.bundleIdentifier
            FactoryReset.eraseSupportAndDefaults(support: environment.paths.support, defaults: environment.defaults, bundle: bundle)
            if let bundle { FactoryReset.resetPermissions(bundleIdentifier: bundle) }
            FactoryReset.relaunch(bundlePath: Bundle.main.bundlePath, waitingFor: ProcessInfo.processInfo.processIdentifier)
            // Anything written in the meantime goes too.
            DispatchQueue.main.asyncAfter(deadline: .now() + FactoryReset.exitDelay) {
                FactoryReset.eraseSupportAndDefaults(support: environment.paths.support, defaults: environment.defaults, bundle: bundle)
                exit(0)
            }
        }
    }
}

/// `/usr/bin/tccutil reset All <bundle>`: macOS forgets every permission it gave this app.
enum FactoryReset {
    static func arguments(bundleIdentifier: String) -> [String] { ["reset", "All", bundleIdentifier] }

    static func resetPermissions(bundleIdentifier: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = arguments(bundleIdentifier: bundleIdentifier)
        try? process.run()
        process.waitUntilExit()
    }

    static let exitDelay: TimeInterval = 0.25

    /// A second copy opens once this one is gone, so its single-instance check doesn't close it (seen live: a fixed `sleep 1` lost that race).
    static func relaunchArguments(bundlePath: String, waitingFor pid: Int32) -> [String] {
        ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open -n \"$0\"", bundlePath, String(pid)]
    }

    static func relaunch(bundlePath: String, waitingFor pid: Int32) {
        guard bundlePath.hasSuffix(".app") else { return }  // Never from a test runner.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = relaunchArguments(bundlePath: bundlePath, waitingFor: pid)
        try? process.run()
    }

    /// The whole support folder and the defaults domain. Only a folder named as the app's own support folder is removed, so a wrong path
    /// can never take anything else.
    @discardableResult
    static func eraseSupportAndDefaults(support: URL, defaults: UserDefaults, bundle: String?) -> Bool {
        var removedFolder = false
        if support.lastPathComponent == AppPaths.supportFolderName, FileManager.default.fileExists(atPath: support.path) {
            removedFolder = (try? FileManager.default.removeItem(at: support)) != nil
        }
        if let bundle {
            defaults.removePersistentDomain(forName: bundle)
            defaults.synchronize()
        }
        return removedFolder
    }
}

@MainActor
final class AgentServices: AgentsSettingsServices {
    let platform: WorkPlatform
    init(platform: WorkPlatform) { self.platform = platform }
    func chooseFolder(_ configuration: AgentFolderPanelConfiguration) async -> String? { await platform.chooseFolder(configuration) }
    func agentFolderDidChange(to path: String?) {}  // `JobRootResolver.configuredPath` reads the same key.
    func open(_ url: URL) { platform.openURL(url) }
}

@MainActor
final class RoutineServices: RoutinesSettingsServices {
    let routines: HelpiiRoutinesController
    init(routines: HelpiiRoutinesController) { self.routines = routines }
    func runNow(_ id: UUID) { _ = routines.launch(id: id.uuidString, trigger: .manual) }
    func delete(_ id: UUID) { routines.delete(id: id.uuidString) }
    func setPaused(_ paused: Bool, id: UUID) { routines.setPaused(id: id.uuidString, paused) }
    /// Set by Work to the Suggestions page's `open`.
    var onOpenSuggestions: () -> Void = {}
    func openSuggestions() { onOpenSuggestions() }
    /// Set by Work to the presenter of the first waiting suggestion.
    var presenter: () -> AnyView? = { nil }
    func suggestionsPresenter() -> AnyView? { presenter() }
}

/// The Settings surface: models, services and slots of every page. SettingsKit "What the app supplies".
@MainActor
public final class SettingsBridge {
    /// The shell fills it from the Companion's key store; with none, the row stays away.
    public var photoKey: PhotoKeyControl?
    public var saveVoiceKey: ((KeyRingProvider, _ raw: String, _ name: String) throws -> Void)? {
        get { voiceKeys.save }
        set { voiceKeys.save = newValue }
    }
    /// The Companion moves the speaking voice to it.
    public var adoptVoiceProvider: (KeyRingProvider) -> Void {
        get { voiceKeys.adopt }
        set { voiceKeys.adopt = newValue }
    }
    /// A voice provider's speech models (Fish Audio's free and paid ones), from the shell.
    public var voiceSpeechModels: (choices: (KeyRingProvider) -> [DeveloperModelChoice], chosen: (KeyRingProvider) -> String?, pick: (String, KeyRingProvider) -> Void) {
        get { (voiceKeys.speechModelChoices, voiceKeys.chosenSpeechModel, voiceKeys.pickSpeechModel) }
        set {
            voiceKeys.speechModelChoices = newValue.choices
            voiceKeys.chosenSpeechModel = newValue.chosen
            voiceKeys.pickSpeechModel = newValue.pick
        }
    }
    /// Whether a voice provider refused the key in use, and a wait for the check a save started; from the shell.
    public var voiceKeyChecks: (refused: (KeyRingProvider) -> Bool, checked: @MainActor (KeyRingProvider) async -> Void) {
        get { (voiceKeys.keyRefused, voiceKeys.keyChecked) }
        set {
            voiceKeys.keyRefused = newValue.refused
            voiceKeys.keyChecked = newValue.checked
        }
    }
    public var discoverModels: (APIKey) async throws -> [ModelInfo] {
        get { modelKeys.discoverModels }
        set { modelKeys.discoverModels = newValue }
    }
    /// The model card's tiny test request, through the shell's client.
    public var checkModel: (APIKey, String) async throws -> ModelCheckReply {
        get { modelKeys.modelCheck }
        set { modelKeys.modelCheck = newValue }
    }
    /// The tiny spoken test of a voice, from the shell. Nil for a voice that needs none (the Mac's own) or has no key.
    public var voiceCheck: (_ voiceID: String) -> KeyCheckJob? = { _ in nil }
    /// The shell drops lists made for the old key.
    public var onModelKeysChanged: (() -> Void)?
    let modelKeys: ModelKeyRingServices
    let voiceKeys: VoiceKeyRingServices
    let modelsPage: ModelsPageServices
    public private(set) lazy var modelKeyCard = KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: modelKeys)
    public private(set) lazy var voiceKeyCard = KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: voiceKeys)
    public private(set) lazy var modelsModel = ModelsSettingsModel(services: modelsPage)
    public private(set) lazy var models: SettingsPageModels = makeModels()
    public let store: UserDefaultsSettingsStore
    public let eraseTargets: LocalEraseTargets

    let account: AccountServices
    private let environment: AppContext
    private let platform: WorkPlatform
    private let late: WorkLateBindings
    private let proactive: ProactiveBridge
    let general: GeneralServices
    private let agents: AgentServices
    let routines: RoutineServices
    private let voice: LateVoiceServices
    private let microphone: LateMicrophoneServices
    private let cursor: LateCursorServices
    private let footer: String
    private var cancellables: Set<AnyCancellable> = []

    init(environment: AppContext, platform: WorkPlatform, late: WorkLateBindings, jobs: JobsLane, proactive: ProactiveBridge) {
        self.environment = environment
        self.platform = platform
        self.late = late
        self.proactive = proactive
        store = UserDefaultsSettingsStore(defaults: environment.defaults)
        let paths = environment.paths
        let targets = LocalEraseTargets(
            workFolders: [paths.projects],
            dataPaths: [paths.conversations, paths.jobDocuments, paths.lessons, paths.skillsRoot, paths.handOffRoot, paths.inkRoot, paths.avatars, paths.attachments, paths.proactiveResearchFile],
            defaultsKeys: [SettingsKey.cursorColorHex, SettingsKey.dockIcon, SettingsKey.agentFolder, ProactiveKeys.routines]
        )
        eraseTargets = targets
        let settingsStore = store
        let keys = environment.keys
        account = AccountServices(environment: environment, platform: platform, jobs: jobs, makeEraser: { keyRemoved in
            LocalDataEraser(targets: targets, store: settingsStore, removeCredentials: {
                for provider in KeyRingProvider.allCases { try keys.ring.removeAll(provider) }
                keyRemoved()
            })
        })
        let reporter = LocalBugReporter(environment: platform.diagnostics, subsystem: "com.devfamz.helpii", directory: paths.support.appendingPathComponent("BugReports", isDirectory: true))
        let appTipsReset = proactive.coordinator.appTips
        var stoppedByKeyRemoval = false
        account.removeKey = { try? keys.delete() }
        account.keysGone = { appTipsReset.resetAll(); stoppedByKeyRemoval = true }
        // A monitor reset by removing the key resumes with a new key.
        account.keySaved = {
            guard stoppedByKeyRemoval else { return }
            stoppedByKeyRemoval = false
            appTipsReset.start()
        }
        modelKeys = ModelKeyRingServices(ring: keys.ring, defaults: environment.defaults)
        voiceKeys = VoiceKeyRingServices(ring: keys.ring)
        modelsPage = ModelsPageServices(keys: modelKeys)
        modelsPage.openKeys = { [weak environment] in environment?.features.work?.openSettings(section: .apiKeys) }
        lastConnected = keys.ring.isConfigured(KeyRingProvider(keys.ring.llmProvider))
        general = GeneralServices(platform: platform, capture: environment.capture, reporter: reporter)
        general.late = late
        let companionState = environment.companionState
        let conversations = environment.conversations
        general.stateFacts = { [platform, weak jobs] in
            var facts = platform.diagnosticFacts()
            facts["voiceStateDescription"] = String(describing: companionState.voiceState)
            facts["activeAgentTaskCount"] = String(jobs?.tasks.count ?? 0)
            facts["runningAgentTaskCount"] = String(jobs?.tasks.values.filter { !$0.lifecycle.isTerminal }.count ?? 0)
            facts["savedAgentThreadCount"] = String(conversations.all().count)
            return facts
        }
        agents = AgentServices(platform: platform)
        routines = RoutineServices(routines: proactive.coordinator.routines)
        voice = LateVoiceServices(features: environment.features)
        microphone = LateMicrophoneServices(features: environment.features)
        cursor = LateCursorServices(features: environment.features, defaults: environment.defaults)
        footer = SettingsSidebar.footerText(appName: WorkFeature.appName, shortVersion: platform.appVersion.short, build: platform.appVersion.build)
        modelKeys.changed = { [weak self] in self?.keysChanged() }
        voiceKeys.changed = { [weak self] in self?.keysChanged() }
    }

    private var lastConnected: Bool

    /// Either card changed a ring. OpenAI and Gemini keys are shared, so both cards and the connected state follow.
    func keysChanged() {
        let connected = modelKeys.isConnected
        if connected != lastConnected { connected ? account.keySaved() : account.keysGone() }
        lastConnected = connected
        onModelKeysChanged?()
        account.onProviderKeyChanged?(connected)
        modelKeyCard.refresh()
        voiceKeyCard.refresh()
        models.account.refresh()
        // A key saved or its provider picked moves the speaking voice; its check follows.
        models.voice.keysChanged()
    }

    /// The check of the speaking voice, for the provider picked on the voices card only. Its answer may mark the key
    /// refused or clear that mark, which the voices card then shows.
    func voiceCheckJob(voiceID: String) -> KeyCheckJob? {
        guard var job = voiceCheck(voiceID), job.provider == voiceKeys.selectedProviderID else { return nil }
        let run = job.run
        job.run = { [weak self] in
            let result = await run()
            self?.voiceKeyCard.refresh()
            return result
        }
        return job
    }

    private func makeModels() -> SettingsPageModels {
        let catalogs = late.catalogs
        let developer = DeveloperTools(
            startFreshSession: { [weak late] in late?.startFreshVoiceSession() },
            refreshUpcomingMeetings: { [weak proactive, platform] in
                Task { @MainActor [weak proactive] in
                    await platform.calendar.requestAccessIfNeeded()
                    proactive?.coordinator.meetings.refresh(force: true)
                }
            },
            factoryReset: { [weak account] in account?.factoryReset() },
            conversationThread: { [environment] in environment.conversations.selectedID()?.uuidString },
            efforts: Effort.allCases.map(\.rawValue)
        )
        let developerModel = DeveloperSettingsModel(store: store, models: catalogs?.models ?? [], tools: developer)
        let microphoneModel = MicrophoneSettingsModel(store: store, services: microphone)
        // Reading them asks for nothing.
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak microphoneModel] _ in microphoneModel?.refreshDevices() }
                .store(in: &cancellables)
        }
        let voiceModel = VoiceSettingsModel(store: store, services: voice, languages: catalogs?.voiceLanguages ?? [], sections: catalogs?.voiceSections ?? [])
        voice.observePreviewLoading { [weak voiceModel] ids in voiceModel?.previewLoadingIDs = ids }
        voice.observePreviewFailure { [weak voiceModel] id in voiceModel?.previewFailedID = id }
        voiceModel.currentSections = { [weak catalogs] in catalogs?.voiceSections ?? [] }
        voiceModel.refreshSections = { [weak catalogs] in await catalogs?.refreshVoiceSections() }
        voiceModel.finder = catalogs?.voiceFinder
        voiceModel.voiceCheckJob = { [weak self] id in self?.voiceCheckJob(voiceID: id) }
        voiceKeyCard.voiceCheck = voiceModel.voiceCheck
        return SettingsPageModels(
            account: AccountSettingsModel(services: account),
            general: GeneralSettingsModel(store: store, services: general, footerText: footer),
            voice: voiceModel,
            microphone: microphoneModel,
            dictation: DictationPageModel(store: store, languages: catalogs?.dictationLanguages ?? []),
            cursor: CursorSettingsModel(store: store, services: cursor),
            agents: AgentsSettingsModel(store: store, services: agents, inspector: AgentPermissionInspector(probe: platform.permissionProbe)),
            developer: developerModel
        )
    }

    /// Saving, removing or finding the key. The shell connects this.
    public var onProviderKeyChanged: ((_ connected: Bool) -> Void)? {
        get { account.onProviderKeyChanged }
        set { account.onProviderKeyChanged = newValue }
    }

    public var developerVisible: Bool { DeveloperSectionGate.isVisible(store: store) }

    /// Rows, from `HelpiiRoutinesController`. `hasRunInProgress` drives `isRunning`.
    public func routineItems(now: Date = Date(), calendar: Calendar = .current) -> [RoutineSettingsItem] {
        proactive.coordinator.routines.routines.compactMap { routine in
            guard let id = UUID(uuidString: routine.id) else { return nil }
            let row = RoutineRowViewModel(routine: routine, isRunning: routine.hasRunInProgress)
            return RoutineSettingsItem(
                id: id, title: routine.title, meta: row.detailLine(now: now, calendar: calendar),
                metaTone: routine.lastRunFailed ? .failed : .normal, taskPrompt: routine.taskPrompt, isPaused: routine.isPaused,
                isRunning: row.isRunning, sortDate: routine.nextRunAt
            )
        }
    }

    public func slots() -> SettingsPageSlots {
        let shortcuts = late.shortcuts
        return SettingsPageSlots(
            shortcutRow: { shortcuts?.row(for: $0) ?? AnyView(EmptyView()) },
            resetShortcuts: { shortcuts?.resetShortcuts() },
            shortcutsPageDisappeared: { shortcuts?.pageDisappeared() },
            routineShortcutCaps: shortcuts?.routineCaps ?? AnyView(EmptyView()),
            routines: routineItems(),
            routineServices: routines,
            cursorGlyph: { AnyView(CursorSwatchGlyph(choice: $0)) },
            agentsExtraContent: AnyView(EmptyView()),
            // Every key on one page: the model first, then voices, then photos.
            apiKeysContent: AnyView(VStack(alignment: .leading, spacing: 24) {
                KeyRingCard(model: modelKeyCard)
                KeyRingCard(model: voiceKeyCard)
                if let photoKey { PhotoKeyCard(control: photoKey) }
            }),
            modelsContent: AnyView(ModelsCard(model: modelsModel)),
            cursorLookContent: AnyView(CursorLookCard(defaults: environment.defaults))
        )
    }

    /// Catalogs fill in after launch (models need the key). A page build takes what's there now.
    public func refreshLateCatalogs() {
        guard let catalogs = late.catalogs else { return }
        if models.developer.models != catalogs.models { models.developer.models = catalogs.models }
    }

    public func page(selection: Binding<SettingsSection>) -> some View {
        refreshLateCatalogs()
        return pageBody(selection: selection)
    }

    static let windowSidebarLeadingInset: CGFloat = 12
    static let windowFooterBottomInset: CGFloat = 12
    static let windowSidebarWidth: CGFloat = 224
    static var windowSurfaceMetrics: HomeSpaceSurfaceMetrics { .metrics(for: CGSize(width: 900, height: 640)) }

    private func pageBody(selection: Binding<SettingsSection>) -> some View {
        HomeSpaceSettingsPage(
            selection: selection, developerVisible: developerVisible, footerText: footer, models: models, slots: slots(),
            sidebarLeadingInset: Self.windowSidebarLeadingInset, footerBottomInset: Self.windowFooterBottomInset, sidebarWidthOverride: Self.windowSidebarWidth
        )
    }
}

/// The row sizes and rotates it.
struct CursorSwatchGlyph: View {
    let choice: CursorColorChoice
    @ObservedObject private var look = CursorAppearanceModel.shared

    var body: some View {
        CursorTriangleShape(appearance: look.appearance).fill(Color(hex: choice.hex))
    }
}

/// What the photo key row needs. The secret stays in the Keychain, behind these closures.
@MainActor public struct PhotoKeyControl {
    public var hasKey: () -> Bool
    public var save: (String) throws -> Void
    public var remove: () throws -> Void

    public init(hasKey: @escaping () -> Bool, save: @escaping (String) throws -> Void, remove: @escaping () throws -> Void) {
        self.hasKey = hasKey
        self.save = save
        self.remove = remove
    }
}

/// Without a key `photo` stays out of the prompt. The key never appears after saving and is never logged.
struct PhotoKeyCard: View {
    struct Copy {
        var title: String
        var detail: String
        var placeholder: String

        static let photos = Copy(
            title: "Photo search key", detail: "A Pexels key lets drawings show photos. Without one, drawings skip photos. Keys stay in your Mac's Keychain.",
            placeholder: "Pexels API key")
    }

    let control: PhotoKeyControl
    var copy: Copy = .photos
    @ViewState private var text = ""
    @ViewState private var failed = false
    @ViewState private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(copy.title).font(.system(size: 13, weight: .semibold))
                HomeSpaceSettingsInfoButton(copy.detail, topic: copy.title)
            }
            HStack {
                SecureField(saved ? "Key saved" : copy.placeholder, text: $text)
                Button("Save") {
                    failed = (try? control.save(text)) == nil
                    guard !failed else { return }
                    text = ""
                    saved = control.hasKey()
                }
                if saved {
                    Button("Remove") {
                        failed = (try? control.remove()) == nil
                        saved = control.hasKey()
                    }
                }
            }
            if failed {
                Text("That key couldn't be saved. Try again.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .onAppear { saved = control.hasKey() }
    }
}

/// There is no setting that turns it off, so this states it.
/// The Account page's Usage rows, counted from this Mac's own data. Runs and messages are counted too, so the rows move
/// as the app is used.
enum AccountUsage {
    /// A job saved before runs were kept still ran once.
    static func runCount(_ runsPerJob: [Int?]) -> Int { runsPerJob.reduce(0) { $0 + max($1 ?? 0, 1) } }

    static func lines(jobs: Int, jobRuns: Int, helpiis: Int, chats: Int, messages: Int) -> [AccountUsageLine] {
        [
            AccountUsageLine(label: "Jobs", value: number(jobs)),
            AccountUsageLine(label: "Job runs", value: number(jobRuns)),
            AccountUsageLine(label: "Helpiis", value: number(helpiis)),
            AccountUsageLine(label: "Chats", value: number(chats)),
            AccountUsageLine(label: "Messages", value: number(messages)),
        ]
    }

    static func number(_ value: Int) -> String { value.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US"))) }
}
