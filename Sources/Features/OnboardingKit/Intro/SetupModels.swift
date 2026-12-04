import Foundation
import SettingsKit

/// The models behind the two first-run setup pages. They are the very objects Settings > API Keys and Voice use, so a
/// key saved here is the key Settings shows, and the voice picked here is the voice that speaks from then on.
@MainActor
public struct OnboardingSetupModels {
    /// Who answers: provider, key, model.
    public var modelKeys: KeyRingCardModel
    /// Who speaks: provider and key.
    public var voiceKeys: KeyRingCardModel
    /// The voices that provider offers, and the one in use.
    public var voices: VoiceSettingsModel

    public init(modelKeys: KeyRingCardModel, voiceKeys: KeyRingCardModel, voices: VoiceSettingsModel) {
        self.modelKeys = modelKeys
        self.voiceKeys = voiceKeys
        self.voices = voices
    }
}

extension KeyRingCardModel {
    /// True when any provider on this card has a key saved, whichever one is picked. Like `saved`, this comes from the
    /// services' record of what is stored, never from the stored secret.
    var hasAnySavedKey: Bool { providers.contains { services.savedKey(provider: $0.id) != nil } }
}

/// What the voice page offers beside Continue while the chosen provider has no key.
enum VoiceSetupSkip: Equatable {
    /// No voice provider has a key, so lines are spoken in the Mac's own voice.
    case macVoice
    /// Another saved key can already speak (an OpenAI or Gemini model key also unlocks that provider's voices), so
    /// skipping keeps that voice. Promising the Mac's voice here would be untrue.
    case savedVoice

    var title: String {
        switch self {
        case .macVoice: return IntroCopy.skipVoice
        case .savedVoice: return IntroCopy.skipVoiceForNow
        }
    }

    /// What the voice page's event names as the provider.
    var eventProvider: String {
        switch self {
        case .macVoice: return SetupCopy.systemVoiceProvider
        case .savedVoice: return SetupCopy.savedVoiceProvider
        }
    }

    /// Why Continue is off, for VoiceOver.
    var hint: String {
        switch self {
        case .macVoice: return SetupCopy.needsVoiceKey
        case .savedVoice: return SetupCopy.needsVoiceKeyOrSkip
        }
    }
}

/// When a setup page lets the person move on.
enum SetupReadiness {
    /// The model page: a provider is connected and, where it lists models, one is chosen. A card that lists none
    /// (`hidden`) asks for nothing more than the connection.
    ///
    /// A key whose provider could not list its models just now (no network, an outage, a key that may chat but not
    /// list) does not hold the person on this page: the key is saved, and the app picks a model itself until one is
    /// chosen in Settings. A provider reached at an address has no such fallback, so there a model's name is still
    /// needed, and it can be typed.
    ///
    /// The tiny test request must come back with a green tick before the page lets the person on.
    static func model(isConnected: Bool, modelsState: KeyRingModelsState, chosenModelID: String?, usesEndpoint: Bool, check: KeyCheckStatus? = nil) -> Bool {
        guard isConnected, !holds(check) else { return false }
        if modelsState == .hidden || chosenModelID != nil { return true }
        return modelsState == .failed && !usesEndpoint
    }

    @MainActor static func model(_ card: KeyRingCardModel) -> Bool {
        model(
            isConnected: card.isConnected, modelsState: card.modelsState, chosenModelID: card.chosenModelID, usesEndpoint: card.usesEndpoint,
            check: card.modelCheck?.status)
    }

    /// The voice page's Continue: on once the chosen provider has its key (no skip is offered), unless the check of
    /// the speaking voice has not come back with a green tick.
    static func voiceContinue(skip: VoiceSetupSkip?, check: KeyCheckStatus?) -> Bool {
        skip == nil && !holds(check)
    }

    /// Once a check has started, Continue waits for its green tick: "Working", or working but rate-limited. Anything
    /// else (still checking, refused, unavailable, no credit, unreachable, unknown) keeps it off; the line says why and
    /// offers Retry where that helps. No check at all (a provider the app cannot test) holds nothing.
    static func holds(_ check: KeyCheckStatus?) -> Bool {
        guard let check else { return false }
        return check != .working && check != .rateLimited
    }

    /// The voice page's skip while the chosen provider has no key. Nil once it has one: Continue is then on, and it
    /// is all there is to press.
    static func voiceSkip(hasSavedKey: Bool, anyVoiceKey: Bool) -> VoiceSetupSkip? {
        if hasSavedKey { return nil }
        return anyVoiceKey ? .savedVoice : .macVoice
    }

    @MainActor static func voiceSkip(_ card: KeyRingCardModel) -> VoiceSetupSkip? {
        voiceSkip(hasSavedKey: card.saved != nil, anyVoiceKey: card.hasAnySavedKey)
    }

    /// The voice page offers the Mac voice tip only on the way to the Mac's own voice, and only while that voice would
    /// be a plain one.
    static func showsMacVoiceTip(skip: VoiceSetupSkip?, hasNaturalVoice: Bool) -> Bool {
        MacVoiceTip.isShown(speaksInMacVoice: skip == .macVoice, hasNaturalVoice: hasNaturalVoice)
    }
}

/// A link under a setup page's key row to where that provider's key is made. It opens in the browser.
struct SetupKeyLink: Equatable {
    var title: String
    var url: URL
    /// More about it, behind an info button beside the link.
    var info: String?

    init(title: String, address: String, info: String? = nil) {
        self.title = title
        // The addresses are fixed text in this file, each one checked by a test.
        url = URL(string: address)!
        self.info = info
    }

    /// Shown while the chosen provider is not yet connected: no key saved, or for one reached at an address, no
    /// address saved.
    static func isShown(isConnected: Bool) -> Bool { !isConnected }
}

/// Wording of the setup pages that Settings does not already supply.
enum SetupCopy {
    /// A few words under a model provider's name, one line on its card. Empty for an id this page does not know. The
    /// provider's longer note is behind the info button beside "Provider".
    static func modelProviderLine(id: String) -> String {
        switch id {
        case "anthropic": return "Claude models"
        case "openai": return "GPT models · voices"
        case "gemini": return "Gemini models · voices"
        case "custom": return "Ollama, LM Studio…"
        default: return ""
        }
    }

    /// A few words under a voice provider's name, one line on its card. Empty for an id this page does not know.
    static func voiceProviderLine(id: String) -> String {
        switch id {
        case "gemini": return "30 voices"
        case "openai": return "10 voices"
        case "fishAudio": return "Women and men; searchable"
        case "elevenLabs": return "Your account's voices"
        case "deepgram": return "Fast, clear"
        default: return ""
        }
    }

    /// The most words a provider's line may have, so it fits one line on its card.
    static let providerLineWordLimit = 4

    /// The small tag beside a model provider's name: Gemini is the free way to start.
    static func modelProviderTag(id: String) -> String? { id == "gemini" ? freeTier : nil }

    /// The small tag beside a voice provider's name: Fish Audio has a free model.
    static func voiceProviderTag(id: String) -> String? { id == "fishAudio" ? freeModel : nil }

    static let freeTier = "Free tier"
    static let freeModel = "Free model"

    /// Where to get a key for a provider, shown under the key row while the chosen provider has none. A provider
    /// reached at an address points to running models locally instead. Nil for an id this page does not know.
    static func keyLink(provider id: String) -> SetupKeyLink? {
        switch id {
        case "gemini": return SetupKeyLink(title: getFreeKey, address: "https://aistudio.google.com/apikey", info: geminiFreeTierInfo)
        case "anthropic": return SetupKeyLink(title: getKey, address: "https://console.anthropic.com/settings/keys")
        case "openai": return SetupKeyLink(title: getKey, address: "https://platform.openai.com/api-keys")
        case "custom": return SetupKeyLink(title: "Run models locally with Ollama", address: "https://ollama.com")
        case "fishAudio": return SetupKeyLink(title: getFreeKey, address: "https://fish.audio/app/api-keys/")
        case "elevenLabs": return SetupKeyLink(title: getKey, address: "https://elevenlabs.io/app/settings/api-keys")
        case "deepgram": return SetupKeyLink(title: getKey, address: "https://console.deepgram.com")
        default: return nil
        }
    }

    static let getKey = "Get a key"
    static let getFreeKey = "Get a free key"
    static let geminiFreeTierInfo = "Google's free tier has rate limits, and Google may use free-tier prompts to improve its products."

    static let voiceLabel = "Voice"
    static let chooseVoice = "Choose a voice"
    static let playSample = "Play sample"
    /// The voice search under the Voice row: the field's name for VoiceOver, its button's, and each result's button.
    static let voiceSearchLabel = "Voice search"
    static let searchVoices = "Search voices"
    static let useVoice = "Use"
    static func useVoiceLabel(_ name: String) -> String { "Use \(name)" }
    static let loadingVoices = "Loading voices…"
    static let noVoices = "No voices found. Check the key."
    static let tryAgain = "Try again"
    /// Under a model list that could not be loaded for a saved key: the person need not wait for it.
    static let modelLater = "You can choose a model later in Settings."
    /// Under the voice row when the sample of the chosen voice could not be made, which is how a wrong key shows.
    static let sampleFailed = "Couldn't play a sample. Check the key."
    /// What the voice page's event names as the provider when the person keeps the Mac's own voice.
    static let systemVoiceProvider = "system"
    /// The same, when the person skips while another saved key already gives the app a voice.
    static let savedVoiceProvider = "saved_key"
    /// Why the model page's Continue is off. A provider reached at an address needs the address, not a key.
    static func needsModel(usesEndpoint: Bool) -> String {
        usesEndpoint ? "Save the address and choose a model to continue." : "Save a key and choose a model to continue."
    }
    static let needsVoiceKey = "Save a key to continue, or use your Mac's voice."
    static let needsVoiceKeyOrSkip = "Save a key to continue, or skip for now."
}
