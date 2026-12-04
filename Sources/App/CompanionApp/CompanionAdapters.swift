import DeepgramKit
import ElevenLabsKit
import FishAudioKit
import HostedVoicesKit
import HelpiiSound
import CoreGraphics
import DictationKit
import DrawingHost
import Foundation
import SettingsKit
import SystemContext
import TakeoverKit
import VoiceKit

/// DictationKit and TakeoverKit cue protocols onto the one chime player.
@MainActor final class ChimeBridge: DictationChimePlaying, TakeOverChimePlaying {
    let chimes: any CompanionChimePlaying
    init(chimes: any CompanionChimePlaying) { self.chimes = chimes }

    static func trigger(for event: DictationChimeEvent) -> ChimeTrigger {
        switch event {
        case .sessionStartCue: .dictationSessionStarted
        case .handsFreeLocked: .dictationKeyPressed
        case .transcribing: .dictationTranscribing
        case .cancelled: .dictationStoppedFromEscape
        case .delivered: .dictationTranscriptDelivered
        case .learnedWord: .unknownTextReceive
        }
    }

    nonisolated func play(_ event: DictationChimeEvent) {
        MainActor.assumeIsolated { chimes.play(Self.trigger(for: event)) }
    }

    nonisolated func microphoneDidStartRunning() {
        MainActor.assumeIsolated { chimes.microphoneDidStartRunning() }
    }

    /// TakeoverKit names the chime and the volume. Picked by the trigger with that chime nearest in meaning.
    static func trigger(for chime: TakeOverChime) -> ChimeTrigger {
        switch chime {
        case .agentDone: .takeOverFinished
        case .agentClose: .takeOverEnded
        case .agentLaunch: .takeOverBegan
        case .agentNeedsYou: .takeOverOverlay
        }
    }

    func play(_ chime: TakeOverChime, volume: Float) {
        chimes.play(Self.trigger(for: chime))
    }
}

/// The mouth as `DrawingNarrator` polls it.
@MainActor final class MouthNarrationVoice: NarrationVoice {
    let mouth: VoiceMouth
    private var spoken = 0

    init(mouth: VoiceMouth) { self.mouth = mouth }

    var arrivedCount: Int { mouth.audioArrivedCount }
    var beganCount: Int { mouth.playbackBeganCount }
    var completedResponseCount: Int { mouth.completedResponseCount }
    var pendingCount: Int { (mouth.isResponseInFlight ? 1 : 0) + (mouth.hasPendingLine ? 1 : 0) }
    var lastCompletedAudioSeconds: Double? { mouth.lastCompletedResponseAudioSeconds > 0 ? mouth.lastCompletedResponseAudioSeconds : nil }
    func completedAudioSeconds(response: Int) -> Double? { mouth.completedResponseAudioSecondsByNumber[response] }
    var drainingCount: Int { mouth.outstandingBufferCount + pendingCount }
    var clientID: Int? { mouth.clientGeneration }
    var activityMark: Double? { mouth.lastSynthesisEventAt }
    func reopenMouth() { mouth.reopen() }
    /// Arms the cut at the next playback began.
    var onCut: (() -> Void)?
    var onSpeak: ((String) -> Void)?
    func speak(_ text: String) {
        spoken += 1
        onSpeak?(text)
        mouth.speakVerbatim(text)
    }
    /// The line in progress finishes. Only the queued line goes, and one that would start after it is cut.
    func cut() {
        mouth.discardQueuedLine()
        onCut?()
    }
}

/// Canvas surfaces go to whoever owns the button panels and card handles. `DrawingCanvas` holds this weakly-typed strong ref.
@MainActor final class CanvasSurfacesBridge: CanvasSurfaces {
    weak var effects: (any CompanionSurfaceEffects)? { didSet { surfaces?.effects = effects } }
    weak var surfaces: CompanionCanvasSurfaces? { didSet { surfaces?.effects = effects } }
    func tearDownSurfaces() { surfaces?.tearDownSurfaces() }
    func cleanUpForNewTurn() { surfaces?.cleanUpForNewTurn() }
    func reevaluateCardHandles(allowed: Bool) { surfaces?.reevaluateCardHandles(allowed: allowed) }
}

/// SettingsKit's voice page over VoicePreviewStore and system voices.
@MainActor public final class CompanionVoiceSettings: VoiceSettingsServices {
    static let previewVolume: Float = 0.95
    static let previewText = "Hi, this is how I sound."

    private let store: VoicePreviewStore
    private let player: any VoicePreviewPlaying
    private var request = 0
    private var onPreviewFailed: (@MainActor (String) -> Void)?
    private var language: String { Locale.current.language.languageCode?.identifier ?? "en" }

    init(store: VoicePreviewStore, player: any VoicePreviewPlaying) {
        self.store = store
        self.player = player
    }

    public func previewVoice(id: String, speed: Double) {
        request += 1
        let current = request
        player.stop()
        Task { [store, language, player] in
            do {
                let url = try await store.preview(voiceID: id, language: language, text: Self.previewText)
                guard current == self.request else { return }
                player.play(url: url, volume: Self.previewVolume, rate: speed)
            } catch {
                // A newer request or a stop has taken over: only the sample still wanted reports its failure.
                guard current == self.request else { return }
                self.onPreviewFailed?(id)
            }
        }
    }

    public func setPreviewRate(_ rate: Double) { player.setRate(rate) }

    public func observePreviewFailure(_ update: @escaping @MainActor (String) -> Void) { onPreviewFailed = update }

    public func observePreviewLoading(_ update: @escaping @MainActor (Set<String>) -> Void) {
        store.onLoadingKeysChanged = { [weak store] _ in update(store?.loadingVoiceIDs ?? []) }
    }

    public func stopPreview() {
        request += 1
        player.stop()
    }

    public func prefetchPreviews(for voiceIDs: [String]) {
        // Not the Deepgram or Fish rows: requests for a page visit, when a tap fetches the one it needs.
        store.prefetch(voiceIDs.filter { !DeepgramAPI.isDeepgramVoice($0) && !FishAudioAPI.isFishVoice($0) && !ElevenLabsAPI.isElevenLabsVoice($0) && HostedVoices.voice(id: $0) == nil }.map { (voiceID: $0, language: language, text: Self.previewText) })
    }
}

/// SettingsKit's microphone page. Selection stays in VoiceKit's key.
@MainActor public final class CompanionMicrophoneSettings: MicrophoneSettingsServices {
    private let preferences: VoicePreferences
    private let devices: () -> [MicrophoneDevice]
    private let onSelectionChange: () -> Void
    private let test: MicrophoneTestController?
    private var observation: Task<Void, Never>?

    init(preferences: VoicePreferences, devices: @escaping () -> [MicrophoneDevice], test: MicrophoneTestController?, onSelectionChange: @escaping () -> Void) {
        self.preferences = preferences
        self.devices = devices
        self.test = test
        self.onSelectionChange = onSelectionChange
    }

    public func deviceOptions() -> [SettingsKit.MicrophoneDeviceOption] {
        MicrophoneSelection.options(selectedID: preferences.selectedMicrophoneID, devices: devices())
            .map { SettingsKit.MicrophoneDeviceOption(id: $0.id, displayName: $0.displayName, subtitle: $0.subtitle, isSystemDefault: $0.isSystemDefault, isAvailable: $0.isAvailable) }
    }

    public func selectionDidChange(to id: String) {
        onSelectionChange()
        NotificationCenter.default.post(name: MicrophoneSelection.didChangeNotification, object: id)
    }

    public func startTest(deviceID: String, update: @escaping @MainActor (MicrophoneTestStatus, Double) -> Void) {
        guard let test else {
            update(.failedToStart, 0)
            return
        }
        observation?.cancel()
        test.start()
        observation = Task { [weak test] in
            while !Task.isCancelled, let test {
                update(MicrophoneTestStatus(rawValue: test.statusText) ?? .listening, Double(test.inputLevel))
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
    }

    public func stopTest() {
        observation?.cancel()
        observation = nil
        test?.stop()
    }
}
