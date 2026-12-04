import DeepgramKit
import ElevenLabsKit
import FishAudioKit
import HostedVoicesKit
import AVFoundation
import HelpiiDesign
import HelpiiModel
import CompanionApp
import WorkApp
import DictationKit
import Foundation
import LessonsKit
import AppCore
import ProactiveKit
import SettingsKit
import ShortcutsKit
import ShortcutsKitUI
import SwiftUI
import VoiceKit

/// `WorkShortcutRows` over the Companion's hotkey configuration and recorder.
@MainActor
final class ShellShortcutRows: WorkShortcutRows {
    private let companion: CompanionFeature

    init(companion: CompanionFeature) { self.companion = companion }

    func row(for slot: ShortcutPageSlot) -> AnyView {
        let target: HelpiiShortcutSlot =
            switch slot {
            case .voiceHold: .voiceHold
            case .textTrigger: .textTrigger
            case .dictationHold: .dictationHold
            case .handsFreeDictation: .handsFreeDictation
            }
        return AnyView(
            ShortcutRecorderRow(slot: target, configuration: companion.hotkeyConfiguration, recorder: companion.hotkeyRecorder) { action, title, run in
                HelpiiGelButton(title, appearance: action.usesPrimaryAppearance ? .primaryBlue : .secondaryWhite, action: run)
            })
    }

    func resetShortcuts() { ShortcutSettingsActions.resetToDefaults(configuration: companion.hotkeyConfiguration, recorder: companion.hotkeyRecorder) }
    func pageDisappeared() { ShortcutSettingsActions.pageDisappeared(recorder: companion.hotkeyRecorder) }
    var routineCaps: AnyView { AnyView(KeyCapChipRow(shortcut: companion.hotkeyConfiguration.bindings.voice)) }
    var talkKeyLabel: String? { KeyCapChipLayout(shortcut: companion.hotkeyConfiguration.bindings.voice, rendersDoubleTapAsPair: true).accessibilityLabel }
}

/// `WorkSettingsCatalogs` from VoiceKit, DictationKit and the discovered models.
@MainActor
final class ShellSettingsCatalogs: WorkSettingsCatalogs {
    /// Filled once models are discovered. Empty until then, so Developer shows no invented model.
    var models: [DeveloperModelChoice] = []

    var voiceLanguages: [SettingsLanguage] {
        VoiceLanguageCatalog.all.map { SettingsLanguage(code: $0.code, name: $0.name, subtitle: VoiceLanguageCatalog.nativeName(code: $0.code, englishName: $0.name) ?? "") }
    }

    var dictationLanguages: [SettingsLanguage] {
        DictationLanguageCatalog.pickerOrder.map { SettingsLanguage(code: $0.code, name: $0.displayName, subtitle: $0.nativeName ?? $0.code) }
    }

    func refreshVoiceSections() async {
        // The ElevenLabs account's voices, once per launch, when its key is saved. The key is read only then.
        if UserDefaults.standard.bool(forKey: CompanionElevenLabsKeyStore.presenceKey), let key = elevenLabsKey() {
            await ElevenLabsVoiceCatalog.shared.refresh(key: key)
        }
        await refreshFishVoices()
        guard UserDefaults.standard.bool(forKey: CompanionDeepgramKeyStore.presenceKey) else { return }
        await DeepgramVoiceCatalog.shared.refresh()
    }

    /// Fish Audio's voices, loaded once per launch when its key is saved, and again at once for a key that was just
    /// saved, so the list is there as soon as the key is. The key is read only then. The chosen voice is settled
    /// against the new list by the key store, where the refresh finishes.
    func refreshFishVoices(
        defaults: UserDefaults = .standard, catalog: FishAudioVoiceCatalog? = nil, session: URLSession = .shared, preferredLanguages: [String] = Locale.preferredLanguages
    ) async {
        guard defaults.bool(forKey: CompanionFishAudioKeyStore.presenceKey), let key = fishKey() else { return }
        let revision = fishKeyRevision()
        let language = FishAudioVoiceLoading.languageCode(preferred: preferredLanguages)
        let loaded = await (catalog ?? .shared).refresh(key: key, force: revision != fishListKeyRevision, language: language, session: session)
        if loaded { fishListKeyRevision = revision }
    }

    /// The loaded voices, then any the person added from Fish's library that are not among them, with the library's
    /// search box. Choosing one, or a Deepgram row below, is the switch between providers. Until a list has loaded
    /// and with nothing kept there is no voice to show, and the section says so in place of its tiles.
    static func fishAudioSection(loaded: [FishAudioVoice] = [], kept: [FishAudioVoice] = [], isPaidModel: Bool = false) -> VoiceTileSection {
        let keptOnly = kept.filter { voice in !loaded.contains { $0.id == voice.id } }
        return VoiceTileSection(
            title: "FISH AUDIO VOICES",
            caption: isPaidModel ? "Paid model" : "Free model",
            voices: loaded.map { fishTile($0, isRemovable: false) } + keptOnly.map { fishTile($0, isRemovable: true) },
            emptyNote: "No voices yet. Check the key, or search below.",
            finder: VoiceFinderInfo(
                providerID: KeyRingProvider.fishAudio.rawValue, placeholder: "Search voices, or paste an ID or link",
                notice: "Search by words, or paste a voice's ID or link. Fish Audio's library is made by its users, and many voices imitate real people; use one only where you have the right to."))
    }

    /// The tile's colour follows the voice's gender as the other providers' tiles do: pink for a woman's voice, blue
    /// otherwise.
    static func fishTile(_ voice: FishAudioVoice, isRemovable: Bool) -> VoiceTileOption {
        let color: (Double, Double, Double) = voice.gender == .female ? (0.96, 0.62, 0.7) : (0.36, 0.62, 0.96)
        return VoiceTileOption(id: voice.id, displayName: voice.name, subtitle: voice.subtitle, iconSystemName: "waveform", iconRed: color.0, iconGreen: color.1, iconBlue: color.2, isRemovable: isRemovable)
    }

    // MARK: Voice search

    /// The Fish Audio key, read when its voices are loaded or searched. Set by the shell.
    var fishKey: () -> String? = { nil }
    /// A label that changes each time a Fish Audio key is saved; not a secret. Set by the shell. The key that is
    /// already there when this is set is not one that was just saved.
    var fishKeyRevision: () -> String? = { nil } {
        didSet { fishListKeyRevision = fishKeyRevision() }
    }
    /// The key the loaded list was last asked for with, by its label: another one means a key was just saved.
    private var fishListKeyRevision: String?
    /// The voices the last searches found, so a kept one keeps its published sample.
    var foundFishVoices: [String: FishAudioVoice] = [:]
    var voiceFinder: (any VoiceFinderServices)? { self }
    /// The ElevenLabs key, read when its voices are listed or searched. Set by the shell.
    var elevenLabsKey: () -> String? = { nil }
    var foundElevenLabsVoices: [String: ElevenLabsVoice] = [:]

    /// The account's voices, then any the person found and kept, with the search box.
    static func elevenLabsSection(account: [ElevenLabsVoice], kept: [ElevenLabsVoice]) -> VoiceTileSection {
        let keptOnly = kept.filter { voice in !account.contains { $0.id == voice.id } }
        return VoiceTileSection(
            title: "ELEVENLABS VOICES", caption: "Your account",
            voices: account.map { elevenLabsTile($0, isRemovable: false) } + keptOnly.map { elevenLabsTile($0, isRemovable: true) },
            finder: VoiceFinderInfo(
                providerID: KeyRingProvider.elevenLabs.rawValue, placeholder: "Search voices, or paste an ID",
                notice: "Searches the voices on your ElevenLabs account. A cloned voice may imitate a real person; use it only where you have the right to."))
    }

    static func elevenLabsTile(_ voice: ElevenLabsVoice, isRemovable: Bool) -> VoiceTileOption {
        let color: (Double, Double, Double) = voice.isFemale ? (0.96, 0.62, 0.7) : (0.36, 0.62, 0.96)
        return VoiceTileOption(id: voice.id, displayName: voice.name, subtitle: voice.subtitle, iconSystemName: "waveform", iconRed: color.0, iconGreen: color.1, iconBlue: color.2, isRemovable: isRemovable)
    }

    /// One section per language, English first: `voices` arrives sorted.
    static func deepgramSections(_ voices: [DeepgramVoice]) -> [VoiceTileSection] {
        var order: [String] = []
        var byLanguage: [String: [DeepgramVoice]] = [:]
        for voice in voices {
            if byLanguage[voice.language] == nil { order.append(voice.language) }
            byLanguage[voice.language, default: []].append(voice)
        }
        return order.map { language in
            let group = byLanguage[language] ?? []
            let name = Locale(identifier: "en").localizedString(forLanguageCode: language) ?? language
            return VoiceTileSection(
                title: "\(name.uppercased()) VOICES", caption: "Deepgram",
                voices: group.map { voice in
                    let color = Self.rgb(hex: voice.colorHex) ?? (voice.isFemale ? (0.96, 0.62, 0.7) : (0.36, 0.62, 0.96))
                    return VoiceTileOption(
                        id: voice.id, displayName: voice.name, subtitle: voice.subtitle, iconSystemName: "waveform", iconRed: color.0, iconGreen: color.1, iconBlue: color.2)
                })
        }
    }

    private static func rgb(hex: String) -> (Double, Double, Double)? {
        guard let value = Int(hex.replacingOccurrences(of: "#", with: ""), radix: 16), hex.count >= 6 else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// Nil until one is picked.
    var activeVoiceProvider: () -> KeyRingProvider? = { nil }

    var voiceSections: [VoiceTileSection] {
        Self.voiceSections(
            defaults: .standard, active: activeVoiceProvider(), deepgramVoices: DeepgramVoiceCatalog.shared.voices,
            elevenLabsVoices: (ElevenLabsVoiceCatalog.shared.account, ElevenLabsVoiceCatalog.shared.kept), fishVoices: FishAudioVoiceCatalog.shared.voices)
    }

    /// The Mac's own voices are not offered. With a provider picked on the voices card and keyed, only its voices show;
    /// otherwise every keyed provider's.
    static func voiceSections(
        defaults: UserDefaults, active: KeyRingProvider?, deepgramVoices: [DeepgramVoice], elevenLabsVoices: (account: [ElevenLabsVoice], kept: [ElevenLabsVoice]) = ([], []),
        fishVoices: [FishAudioVoice] = []
    ) -> [VoiceTileSection] {
        let keyed = KeyRingProvider.voiceProviders.filter { defaults.bool(forKey: presenceKey($0)) }
        let shown = active.flatMap { keyed.contains($0) ? [$0] : nil } ?? keyed
        var sections: [VoiceTileSection] = []
        for provider in shown {
            switch provider {
            case .gemini: sections.append(Self.hostedSection(title: "VOICES", caption: "Natural in many languages", voices: HostedVoices.gemini))
            case .openai: sections.append(Self.hostedSection(title: "MORE VOICES", caption: "Best in English", voices: HostedVoices.openAI))
            case .fishAudio:
                sections.append(Self.fishAudioSection(
                    loaded: fishVoices, kept: FishAudioSavedVoices(defaults: defaults).voices, isPaidModel: FishAudioAPI.isPaidModel(FishAudioAPI.chosenModel(defaults: defaults))))
            case .deepgram: sections += Self.deepgramSections(deepgramVoices)
            case .elevenLabs: sections.append(Self.elevenLabsSection(account: elevenLabsVoices.account, kept: elevenLabsVoices.kept))
            case .anthropic, .custom: break
            }
        }
        return sections
    }

    /// Which provider speaks a voice id, so the voices card starts on the voice already in use rather than the first keyed provider.
    static func provider(ofVoice id: String?) -> KeyRingProvider? {
        if FishAudioAPI.isFishVoice(id) { return .fishAudio }
        if ElevenLabsAPI.isElevenLabsVoice(id) { return .elevenLabs }
        if DeepgramAPI.isDeepgramVoice(id) { return .deepgram }
        switch HostedVoices.provider(of: id) {
        case .gemini?: return .gemini
        case .openAI?: return .openai
        case nil: return nil
        }
    }

    static func presenceKey(_ provider: KeyRingProvider) -> String {
        switch provider {
        case .gemini: return CompanionHostedVoiceKeyStore.geminiPresenceKey
        case .openai: return CompanionHostedVoiceKeyStore.openAIPresenceKey
        case .fishAudio: return CompanionFishAudioKeyStore.presenceKey
        case .deepgram: return CompanionDeepgramKeyStore.presenceKey
        case .elevenLabs: return CompanionElevenLabsKeyStore.presenceKey
        case .anthropic, .custom: return "heyhelpii.providerConnected"  // The model key's mark. Not voice providers; never listed.
        }
    }

    static func hostedSection(title: String, caption: String, voices: [HostedVoice]) -> VoiceTileSection {
        VoiceTileSection(title: title, caption: caption, voices: voices.enumerated().map { index, voice in
            let hue = Double(index) / Double(max(1, voices.count))
            let color = NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).usingColorSpace(.sRGB) ?? .systemBlue
            return VoiceTileOption(id: voice.id, displayName: voice.name, subtitle: voice.subtitle, iconSystemName: voice.symbolName,
                                   iconRed: Double(color.redComponent), iconGreen: Double(color.greenComponent), iconBlue: Double(color.blueComponent))
        })
    }
}

/// `WorkLessonCanvases` over the Companion's drawing stack.
@MainActor
final class ShellLessonCanvases: WorkLessonCanvases {
    let canvases: CompanionLessonCanvases

    init(companion: CompanionFeature) { canvases = CompanionLessonCanvases(owner: companion) }

    var saveCanvas: any LessonSaveCanvas { canvases }
    var offerCanvas: any LessonOfferCanvas { canvases }
    var answerHost: any LessonAnswerHost { canvases }
}

/// `ProactiveVoiceLane` on the Companion.
@MainActor
final class ShellVoiceLane: ProactiveVoiceLane {
    /// Holds the notice over other rows while its greeting plays (notch-shell row 12).
    var narrationWillSpeak: () -> Void = {}
    private let companion: CompanionFeature
    private let access: ModelAccess

    init(companion: CompanionFeature, access: ModelAccess) {
        self.companion = companion
        self.access = access
    }

    func addAppNote(_ text: String) { companion.addAppNote(text) }
    func speakExactLine(_ line: String) { companion.speak(line) }
    var suppressesSpokenAcknowledgement: Bool { !companion.isMouthQuiet }
    /// What is being said stops, then the opening turn runs.
    func beginAdjustmentTurn(cardID: UUID, note: String) {
        companion.addAppNote(note)
        companion.addAppNote(SuggestionTexts.adjustmentOpeningNote)
        companion.runAppTurn(words: SuggestionTexts.adjustmentOpeningWords)
    }
    func endAdjustmentTurn(cardID: UUID) {}

    func playMorningPaper(voiceText: String, noteJSON: String) -> Bool {
        guard companion.isMouthQuiet else { return false }
        companion.runAppTurn(words: voiceText)
        return true
    }

    func narrateMorningInvitation(instruction: String, inputJSON: String, voiceLaneNote: String) {
        companion.addAppNote(voiceLaneNote)
        var configuration = LaneBuilder.configuration(for: .morningInvitation)
        configuration.system += "\n\n" + instruction
        let access = access
        Task { [weak self] in
            guard let line = try? await access.oneShot(configuration, user: inputJSON), !line.isEmpty else { return }
            self?.narrationWillSpeak()
            self?.companion.speak(line)
        }
    }
}

/// The Voice page's search. Fish Audio's library is asked with the person's key; a kept voice is a label in defaults.
extension ShellSettingsCatalogs: VoiceFinderServices {
    struct NoKey: Error {}

    func findVoices(provider: String, query: String) async throws -> [VoiceTileOption] {
        switch KeyRingProvider(rawValue: provider) {
        case .fishAudio?:
            guard let key = fishKey() else { throw NoKey() }
            let found = try await FishAudioLibrary.find(query, key: key)
            // Stashed so a kept voice keeps its published sample for a free preview.
            for voice in found { foundFishVoices[voice.id] = voice }
            return found.map { Self.fishTile($0, isRemovable: true) }
        case .elevenLabs?:
            guard let key = elevenLabsKey() else { throw NoKey() }
            let found = try await ElevenLabsLibrary.find(query, key: key)
            for voice in found { foundElevenLabsVoices[voice.id] = voice }
            return found.map { Self.elevenLabsTile($0, isRemovable: true) }
        default:
            return []
        }
    }

    func keepVoice(_ voice: VoiceTileOption, provider: String) {
        switch KeyRingProvider(rawValue: provider) {
        case .fishAudio?:
            FishAudioSavedVoices(defaults: .standard).add(foundFishVoices[voice.id] ?? FishAudioVoice(id: voice.id, name: voice.displayName, subtitle: voice.subtitle))
        case .elevenLabs?:
            ElevenLabsVoiceCatalog.shared.keep(foundElevenLabsVoices[voice.id] ?? ElevenLabsVoice(id: voice.id, name: voice.displayName, subtitle: voice.subtitle))
        default: break
        }
    }

    func removeVoice(id: String, provider: String) {
        switch KeyRingProvider(rawValue: provider) {
        case .fishAudio?: Self.removeFishVoice(id: id, defaults: .standard, loaded: FishAudioVoiceCatalog.shared.voices)
        case .elevenLabs?: ElevenLabsVoiceCatalog.shared.remove(id: id)
        default: break
        }
    }

    /// Takes a voice the person added off their list. The page then moves a speaking voice to the first one left; when
    /// no Fish voice is left, loaded or kept, the choice becomes "the first voice on the loaded list" here, so the
    /// voice just removed does not go on speaking.
    static func removeFishVoice(id: String, defaults: UserDefaults, loaded: [FishAudioVoice]) {
        let kept = FishAudioSavedVoices(defaults: defaults)
        kept.remove(id: id)
        guard defaults.string(forKey: VoiceDefaultsKey.selectedVoice) == id, loaded.isEmpty, kept.voices.isEmpty else { return }
        defaults.set(FishAudioAPI.firstVoice, forKey: VoiceDefaultsKey.selectedVoice)
    }
}
