import Combine
import Foundation

/// Local-only monitor of the frontmost app, for the Spotify voice tip and the skill prompt for the app in front.
/// Never sends app or site names anywhere.
@MainActor
public final class FrontmostAppTipsController: ObservableObject {
    @Published public private(set) var activeLearning: ActiveSidecarLearningSuggestion?
    @Published public private(set) var spotifyTipActive = false

    /// Default false matches that reading.
    public var presentsLearningPrompts = false

    private let store: ProactiveKeyValueStore
    private let clock: ProactiveClock
    private let appState: ProactiveAppStateProviding
    private let frontmost: FrontmostAppContextProviding
    private let catalog: LearningSkillCatalogProviding
    private let sound: ProactiveSoundPlaying
    private let events: ProactiveEventSink
    private let learningEntries: [LearningSkillEntry]

    private var lastSampleDate: Date?
    private var lastSuppressionLogDate: Date?
    private var dwellBySkill: [String: TimeInterval] = [:]
    private var spotifyDwell: TimeInterval = 0
    private var monitorTask: Task<Void, Never>?

    public init(
        store: ProactiveKeyValueStore,
        clock: ProactiveClock,
        appState: ProactiveAppStateProviding,
        frontmost: FrontmostAppContextProviding,
        catalog: LearningSkillCatalogProviding,
        sound: ProactiveSoundPlaying,
        events: ProactiveEventSink = SilentProactiveEventSink(),
        learningEntries: [LearningSkillEntry] = LearningSkillRegistry.entries
    ) {
        self.store = store
        self.clock = clock
        self.appState = appState
        self.frontmost = frontmost
        self.catalog = catalog
        self.sound = sound
        self.events = events
        self.learningEntries = learningEntries
    }

    deinit {
        monitorTask?.cancel()
    }

    // MARK: Lifecycle

    public var isMonitoring: Bool { monitorTask != nil }

    public func start(samplePeriod: TimeInterval = ProactiveConstants.defaultMonitorSamplePeriod) {
        guard monitorTask == nil else { return }
        let clock = clock
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.sample()
                do {
                    try await clock.sleep(seconds: samplePeriod)
                } catch {
                    return
                }
            }
        }
    }

    /// `clearingActive` also drops anything on screen.
    public func stop(clearingActive: Bool) {
        monitorTask?.cancel()
        monitorTask = nil
        lastSampleDate = nil
        lastSuppressionLogDate = nil
        dwellBySkill = [:]
        spotifyDwell = 0
        if clearingActive {
            activeLearning = nil
            spotifyTipActive = false
        }
    }

    /// Full reset, sign-out path.
    public func resetAll() {
        for key in [
            ProactiveKeys.sidecarAcknowledgedSkillIDs,
            ProactiveKeys.spotifyVoiceTipAcknowledged,
        ] {
            store.removeObject(forKey: key)
        }
        stop(clearingActive: true)
    }

    // MARK: Sampling

    private func postOnboardingQuiet(now: Date) -> Bool {
        AppTipPolicy.isInPostOnboardingQuiet(
            firstCompletedAt: store.date(ProactiveKeys.onboardingFirstCompletedAt),
            tutorialCompletedAt: store.number(ProactiveKeys.onboardingTutorialCompletedAt),
            now: now
        )
    }

    public func currentSuppressionReason(now: Date) -> AppTipHoldReason? {
        AppTipPolicy.suppressionReason(
            appState.snapshot,
            spotifyTipActive: spotifyTipActive,
            learningSuggestionActive: activeLearning != nil,
            postOnboardingQuiet: postOnboardingQuiet(now: now)
        )
    }

    private func dwellStep(now: Date) -> TimeInterval {
        guard let last = lastSampleDate else { return 0 }
        return min(max(0, now.timeIntervalSince(last)), ProactiveConstants.monitorSampleClamp)
    }

    private var availableLearningEntries: [LearningSkillEntry] {
        guard presentsLearningPrompts else { return learningEntries }
        let available = catalog.availableLearningSkillIDs
        return learningEntries.filter { available.contains($0.skillID) }
    }

    /// Runs on a task; public so the rules can be driven directly.
    public func sample() {
        let now = clock.now
        defer { lastSampleDate = now }

        if let reason = currentSuppressionReason(now: now) {
            logSuppression(reason, now: now)
            return
        }

        let readsBrowser = appState.snapshot.accessibilityGranted
        let context = frontmost.currentContext(readBrowserPage: readsBrowser)

        if !store.flag(ProactiveKeys.spotifyVoiceTipAcknowledged), isSpotify(context) {
            sampleSpotify(now: now)
            return
        }
        if let bundle = context.bundleIdentifier,
           let learning = LearningSkillRegistry.entry(forBundleIdentifier: bundle, among: availableLearningEntries) {
            sampleLearning(learning, bundle: bundle, context: context, now: now)
        }
    }

    private func logSuppression(_ reason: AppTipHoldReason, now: Date) {
        // Throttles this log line; the reason is exposed through `currentSuppressionReason`.
        if let last = lastSuppressionLogDate, now.timeIntervalSince(last) < 60 { return }
        lastSuppressionLogDate = now
        events.record("app_tip_sampling_suppressed", properties: ["reason": reason.rawValue])
    }

    /// The Spotify app, or a known browser on `spotify.com`.
    private func isSpotify(_ context: FrontmostAppContext) -> Bool {
        guard let bundle = context.bundleIdentifier?.lowercased() else { return false }
        if bundle == SpotifyTipSource.bundleIdentifier { return true }
        guard FrontmostBrowserMatcher.browserBundleIdentifiers.contains(bundle), let host = context.browserPage?.host?.lowercased() else {
            return false
        }
        return host == SpotifyTipSource.host || host.hasSuffix("." + SpotifyTipSource.host)
    }

    private func sampleSpotify(now: Date) {
        let step = dwellStep(now: now)
        guard step > 0 else { return }
        spotifyDwell += step
        guard spotifyDwell >= ProactiveConstants.spotifyDwell else { return }
        presentSpotifyTip(now: now)
    }

    /// Recheck suppression, show the tip, chime, acknowledge.
    private func presentSpotifyTip(now: Date) {
        guard currentSuppressionReason(now: now) == nil else { return }
        spotifyTipActive = true
        sound.play(.connectionQuestion, volume: ProactiveConstants.meetingChimeVolume)
        acknowledgeSpotifyTip()
    }

    /// Sets the key and resets the dwell.
    private func acknowledgeSpotifyTip() {
        store.set(true, forKey: ProactiveKeys.spotifyVoiceTipAcknowledged)
        spotifyDwell = 0
    }

    public func dismissSpotifyTip() {
        acknowledgeSpotifyTip()
        spotifyTipActive = false
    }

    private func sampleLearning(_ entry: LearningSkillEntry, bundle: String, context: FrontmostAppContext, now: Date) {
        let step = dwellStep(now: now)
        guard step > 0 else { return }
        let total = (dwellBySkill[entry.skillID] ?? 0) + step
        dwellBySkill[entry.skillID] = total
        guard total >= ProactiveConstants.toolkitDwell,
              !store.strings(ProactiveKeys.sidecarAcknowledgedSkillIDs).contains(entry.skillID) else { return }
        handleLearningCandidate(entry, bundle: bundle, context: context, now: now)
    }

    /// See `presentsLearningPrompts`.
    private func handleLearningCandidate(_ entry: LearningSkillEntry, bundle: String, context: FrontmostAppContext, now: Date) {
        guard currentSuppressionReason(now: now) == nil else { return }
        acknowledgeLearning(skillID: entry.skillID)
        if presentsLearningPrompts {
            activeLearning = ActiveSidecarLearningSuggestion(
                skillID: entry.skillID,
                displayName: entry.displayName,
                bundleIdentifier: bundle,
                sourceApplicationName: context.localizedName
            )
        }
    }

    private func acknowledgeLearning(skillID: String) {
        var acknowledged = store.strings(ProactiveKeys.sidecarAcknowledgedSkillIDs)
        if !acknowledged.contains(skillID) { acknowledged.append(skillID) }
        store.set(acknowledged, forKey: ProactiveKeys.sidecarAcknowledgedSkillIDs)
        dwellBySkill[skillID] = nil
    }

    public func dismissLearning() {
        guard let active = activeLearning else { return }
        acknowledgeLearning(skillID: active.skillID)
        activeLearning = nil
    }

    public func activateLearningSkill() {
        guard let active = activeLearning else { return }
        catalog.activateLearningSkill(active)
        dismissLearning()
    }
}
