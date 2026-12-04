import Foundation

public struct SettingsLanguage: Identifiable, Equatable, Sendable {
    public var code: String
    public var name: String
    public var subtitle: String

    public var id: String { code }

    public init(code: String, name: String, subtitle: String) {
        self.code = code
        self.name = name
        self.subtitle = subtitle
    }
}

/// Trim, lowercase, match name and code.
public enum SettingsLanguageFilter {
    public static func filter(_ languages: [SettingsLanguage], query: String) -> [SettingsLanguage] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return languages }
        return languages.filter { $0.name.lowercased().contains(needle) || $0.code.lowercased().contains(needle) }
    }
}

public struct VoiceTileOption: Identifiable, Equatable, Sendable {
    public var id: String
    public var displayName: String
    public var subtitle: String
    public var iconSystemName: String
    public var iconRed: Double
    public var iconGreen: Double
    public var iconBlue: Double
    /// A voice the person added from a provider's library, which they can take off their list again.
    public var isRemovable: Bool

    public init(id: String, displayName: String, subtitle: String, iconSystemName: String, iconRed: Double, iconGreen: Double, iconBlue: Double, isRemovable: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.iconSystemName = iconSystemName
        self.iconRed = iconRed
        self.iconGreen = iconGreen
        self.iconBlue = iconBlue
        self.isRemovable = isRemovable
    }
}

/// One tile grid. This build's catalog is injected, because hosted voices do not exist here (VoiceKit's
/// `SystemVoiceCatalog` is the source).
public struct VoiceTileSection: Identifiable, Equatable, Sendable {
    public var title: String
    public var caption: String?
    public var voices: [VoiceTileOption]
    /// What the section says in place of its tiles while it has none; set for a provider whose voices arrive over the
    /// network, so an empty section is not left unexplained.
    public var emptyNote: String?
    /// Set for a provider whose library can be searched from this page (Fish Audio, ElevenLabs).
    public var finder: VoiceFinderInfo?

    public var id: String { title }

    public init(title: String, caption: String? = nil, voices: [VoiceTileOption], emptyNote: String? = nil, finder: VoiceFinderInfo? = nil) {
        self.title = title
        self.caption = caption
        self.voices = voices
        self.emptyNote = emptyNote
        self.finder = finder
    }

    /// The note to show now: only while there is no voice.
    public var shownEmptyNote: String? { voices.isEmpty ? emptyNote : nil }
}

/// A section's search box: which provider it asks, what the empty field says, and a line shown under it.
public struct VoiceFinderInfo: Equatable, Sendable {
    public var providerID: String
    public var placeholder: String
    public var notice: String?

    public init(providerID: String, placeholder: String, notice: String? = nil) {
        self.providerID = providerID
        self.placeholder = placeholder
        self.notice = notice
    }
}

/// What the search box acts through. Provider ids are the app's own.
@MainActor
public protocol VoiceFinderServices: AnyObject {
    /// Voices matching the words, or the one voice a pasted id or link names. Empty for none.
    func findVoices(provider: String, query: String) async throws -> [VoiceTileOption]
    /// Keeps a found voice on the person's list for that provider.
    func keepVoice(_ voice: VoiceTileOption, provider: String)
    func removeVoice(id: String, provider: String)
}

public enum VoiceFinderCopy {
    public static let search = "Search"
    public static let add = "Add"
    public static let remove = "Remove from my voices"
    public static let nothingFound = "No voices found."
    public static let alreadyListed = "Already on your list."
    public static let failed = "Couldn't search. Check the key and connection."
}

public struct VoiceSpeedOption: Hashable, Sendable {
    public var label: String
    public var rate: Double

    public static let all = [
        VoiceSpeedOption(label: "0.5x", rate: 0.5),
        VoiceSpeedOption(label: "0.75x", rate: 0.75),
        VoiceSpeedOption(label: "1x", rate: 1),
        VoiceSpeedOption(label: "1.25x", rate: 1.25),
        VoiceSpeedOption(label: "1.5x", rate: 1.5),
    ]
}

@MainActor
public protocol VoiceSettingsServices: AnyObject {
    /// Volume 0.95, rate from `speed`; a newer request supersedes an older one.
    func previewVoice(id: String, speed: Double)
    func setPreviewRate(_ rate: Double)
    func stopPreview()
    func prefetchPreviews(for voiceIDs: [String])
    /// The voices whose sample is being made, each time that changes.
    func observePreviewLoading(_ update: @escaping @MainActor (Set<String>) -> Void)
    /// The voice whose sample could not be made, each time one fails.
    func observePreviewFailure(_ update: @escaping @MainActor (String) -> Void)
}

public extension VoiceSettingsServices {
    func observePreviewLoading(_ update: @escaping @MainActor (Set<String>) -> Void) {}
    func observePreviewFailure(_ update: @escaping @MainActor (String) -> Void) {}
}

@MainActor
public final class VoiceSettingsModel: ObservableObject {
    public static let maximumLanguages = 5

    @Published public private(set) var captionsEnabled: Bool
    @Published public private(set) var selectedLanguageCodes: [String]
    @Published public private(set) var isChoosingLanguages = false
    @Published public private(set) var languageLimitReached = false
    @Published public private(set) var isLanguageListOpen = false
    @Published public var languageSearchText = ""
    @Published public private(set) var selectedSpeed: Double
    @Published public private(set) var selectedVoiceID: String?
    @Published public var previewLoadingIDs: Set<String> = []
    /// The voice whose sample could not be made, until another sample is asked for, the list is loaded again or the
    /// page is left. A wrong key shows up this way: its sample stays silent.
    @Published public var previewFailedID: String?
    @Published public var sections: [VoiceTileSection]
    /// The search boxes' state, by provider id.
    @Published public var finderQueries: [String: String] = [:]
    @Published public private(set) var finderResults: [String: [VoiceTileOption]] = [:]
    @Published public private(set) var finderMessages: [String: String] = [:]
    @Published public private(set) var finderBusy: Set<String> = []
    /// Nil where voices cannot be searched; the page then shows no search box.
    public var finder: (any VoiceFinderServices)?
    private var finderTasks: [String: Task<Void, Never>] = [:]

    public let languages: [SettingsLanguage]
    private let store: SettingsKeyValueStore
    private let services: VoiceSettingsServices

    public init(store: SettingsKeyValueStore, services: VoiceSettingsServices, languages: [SettingsLanguage], sections: [VoiceTileSection]) {
        self.store = store
        self.services = services
        self.languages = languages
        self.sections = sections
        captionsEnabled = store.bool(forKey: SettingsKey.voiceCaptions) ?? false
        selectedLanguageCodes = store.stringArray(forKey: SettingsKey.voiceLanguageCodes) ?? []
        selectedSpeed = store.double(forKey: SettingsKey.speechSpeed) ?? 1
        selectedVoiceID = store.string(forKey: SettingsKey.voiceID)
        // The setup page's rows follow the check's line.
        voiceCheck.willChange = { [weak self] in self?.objectWillChange.send() }
    }

    // MARK: Voice check

    /// The tiny spoken test of the speaking voice, under the Voice row.
    public let voiceCheck = KeyCheckModel(kind: .voice)

    /// The check for a voice, from the app: nil for a voice that needs none (the Mac's own) or that has no key to
    /// check with. Without it nothing is checked. Setting it checks nothing yet: a check starts when the voices are
    /// shown or a voice, key or provider changes, never at launch.
    public var voiceCheckJob: ((_ voiceID: String) -> KeyCheckJob?)?

    /// Checks the speaking voice, unless that check is already under way or answered.
    public func syncVoiceCheck() {
        voiceCheck.update(effectiveVoiceID.flatMap { id in voiceCheckJob?(id) })
    }

    /// A key, its provider or its speech model changed elsewhere (the voices card): the speaking voice may be another
    /// one now, so the list and the check follow.
    public func keysChanged() { reloadVoices() }

    public var languageCountCaption: String { "\(languages.count) supported" }
    public var searchPlaceholder: String { "Search \(languages.count) languages" }
    public var visibleLanguages: [SettingsLanguage] { SettingsLanguageFilter.filter(languages, query: languageSearchText) }
    public var noMatchesText: String? { visibleLanguages.isEmpty ? "No languages match \"\(languageSearchText)\"." : nil }

    public var isAutomatic: Bool { selectedLanguageCodes.isEmpty && !isChoosingLanguages }

    /// The line under "Speak to me in", only where the value beside it needs one: with several languages picked.
    public var disclosureLine: String? {
        !isAutomatic && selectedLanguageCodes.count > 1 ? "Whichever you speak" : nil
    }

    public var disclosureValue: String {
        selectedLanguageCodes.isEmpty ? "Automatic" : selectedLanguageCodes.map(languageName).joined(separator: ", ")
    }

    /// Falls back to the first voice when unset or unknown.
    public var effectiveVoiceID: String? {
        let all = sections.flatMap(\.voices)
        if let selectedVoiceID, all.contains(where: { $0.id == selectedVoiceID }) { return selectedVoiceID }
        return all.first?.id
    }

    public var currentSections: (() -> [VoiceTileSection])?
    public var refreshSections: (() async -> Void)?

    /// Whether the Mac has a Premium or Enhanced voice, read again each time the voices are loaded.
    public var naturalMacVoiceCheck: () -> Bool = MacVoiceTip.naturalVoiceInstalled
    @Published public private(set) var hasNaturalMacVoice = true

    /// With no provider's voices listed, lines are spoken in the Mac's own voice: the page then offers the tip when
    /// that voice is a plain one.
    public var showsMacVoiceTip: Bool { MacVoiceTip.isShown(speaksInMacVoice: sections.isEmpty, hasNaturalVoice: hasNaturalMacVoice) }

    private func reloadVoices() {
        if let currentSections { sections = currentSections() }
        selectedVoiceID = store.string(forKey: SettingsKey.voiceID)
        let natural = naturalMacVoiceCheck()
        if natural != hasNaturalMacVoice { hasNaturalMacVoice = natural }
        syncVoiceCheck()
    }

    public func pageAppeared() {
        previewFailedID = nil
        reloadVoices()
        services.prefetchPreviews(for: sections.flatMap(\.voices).map(\.id))
        guard let refreshSections else { return }
        Task { [weak self] in
            await refreshSections()
            self?.reloadVoices()
        }
    }

    public func pageDisappeared() {
        previewFailedID = nil
        services.stopPreview()
    }

    public func setCaptions(_ enabled: Bool) {
        captionsEnabled = enabled
        store.set(enabled, forKey: SettingsKey.voiceCaptions)
    }

    public func toggleLanguageList() {
        isLanguageListOpen.toggle()
        languageSearchText = ""
    }

    public func setAutomatic(_ automatic: Bool) {
        languageLimitReached = false
        if automatic {
            isChoosingLanguages = false
            writeLanguages([])
        } else {
            isChoosingLanguages = true
        }
    }

    public func toggleLanguage(_ code: String) {
        if selectedLanguageCodes.contains(code) {
            languageLimitReached = false
            writeLanguages(selectedLanguageCodes.filter { $0 != code })
        } else if selectedLanguageCodes.count < Self.maximumLanguages {
            languageLimitReached = false
            writeLanguages(selectedLanguageCodes + [code])
        } else {
            languageLimitReached = true
        }
    }

    public func selectSpeed(_ rate: Double) {
        guard rate != selectedSpeed else { return }
        selectedSpeed = rate
        store.set(rate, forKey: SettingsKey.speechSpeed)
        services.setPreviewRate(rate)
    }

    /// A press always previews, and writes only when the voice changed.
    public func selectVoice(_ id: String) {
        if id != selectedVoiceID {
            selectedVoiceID = id
            store.set(id, forKey: SettingsKey.voiceID)
        }
        previewFailedID = nil
        services.previewVoice(id: id, speed: selectedSpeed)
        syncVoiceCheck()
    }

    // MARK: Voice search

    /// Asks the provider for voices matching what is typed. A newer search replaces an older one.
    public func findVoices(provider: String) {
        let query = (finderQueries[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let finder, !query.isEmpty else { return }
        finderTasks[provider]?.cancel()
        finderBusy.insert(provider)
        finderMessages[provider] = nil
        finderTasks[provider] = Task { @MainActor [weak self] in
            let outcome: Result<[VoiceTileOption], Error>
            do { outcome = .success(try await finder.findVoices(provider: provider, query: query)) } catch { outcome = .failure(error) }
            guard let self, !Task.isCancelled else { return }
            self.finderBusy.remove(provider)
            switch outcome {
            case .success(let found):
                // A voice already on the list is not offered again; a search that found only those says so.
                let known = Set(self.sections.flatMap(\.voices).map(\.id))
                let fresh = found.filter { !known.contains($0.id) }
                self.finderResults[provider] = fresh
                self.finderMessages[provider] = found.isEmpty ? VoiceFinderCopy.nothingFound : fresh.isEmpty ? VoiceFinderCopy.alreadyListed : nil
            case .failure:
                self.finderResults[provider] = []
                self.finderMessages[provider] = VoiceFinderCopy.failed
            }
        }
    }

    /// For tests: the search in flight.
    public func finderFinished(provider: String) async { await finderTasks[provider]?.value }

    /// Forgets a provider's search: what was typed, what was found, its message, and a search still under way.
    public func clearFinder(provider: String) {
        finderTasks[provider]?.cancel()
        finderTasks[provider] = nil
        finderBusy.remove(provider)
        finderQueries[provider] = nil
        finderResults[provider] = nil
        finderMessages[provider] = nil
    }

    /// Adds a found voice to the person's list and makes it the speaking voice.
    public func keepVoice(_ voice: VoiceTileOption, provider: String) {
        guard let finder else { return }
        finder.keepVoice(voice, provider: provider)
        finderResults[provider]?.removeAll { $0.id == voice.id }
        reloadVoices()
        selectVoice(voice.id)
    }

    /// Takes an added voice off the list. If it was speaking, the first voice left speaks.
    public func removeVoice(_ voice: VoiceTileOption, provider: String) {
        guard let finder, voice.isRemovable else { return }
        finder.removeVoice(id: voice.id, provider: provider)
        let wasSelected = selectedVoiceID == voice.id
        reloadVoices()
        if wasSelected, let next = sections.flatMap(\.voices).first?.id {
            selectedVoiceID = next
            store.set(next, forKey: SettingsKey.voiceID)
        }
        syncVoiceCheck()
    }

    private func writeLanguages(_ codes: [String]) {
        selectedLanguageCodes = codes
        store.set(codes, forKey: SettingsKey.voiceLanguageCodes)
    }

    private func languageName(_ code: String) -> String {
        languages.first { $0.code == code }?.name ?? code
    }
}
