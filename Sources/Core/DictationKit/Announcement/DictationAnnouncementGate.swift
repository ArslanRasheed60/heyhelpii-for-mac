import Combine
import Foundation

/// The announcement's "who sees it and when".
@MainActor
public final class DictationAnnouncementGate {
    public static let presentationDelay: TimeInterval = 5.0

    public struct Predicates {
        public var isOnboardingCompleted: () -> Bool
        /// Its body checks permission state and a published flag.
        public var isCompanionReady: () -> Bool
        /// Secure commerce or system capture compatibility mode.
        public var isCompatibilityModeActive: () -> Bool
        public var isPanelVisible: () -> Bool

        public init(
            isOnboardingCompleted: @escaping () -> Bool,
            isCompanionReady: @escaping () -> Bool,
            isCompatibilityModeActive: @escaping () -> Bool,
            isPanelVisible: @escaping () -> Bool
        ) {
            self.isOnboardingCompleted = isOnboardingCompleted
            self.isCompanionReady = isCompanionReady
            self.isCompatibilityModeActive = isCompatibilityModeActive
            self.isPanelVisible = isPanelVisible
        }
    }

    private let store: any DictationKeyValueStore
    private let clock: any DictationClock
    private let predicates: Predicates
    private let present: () -> Void

    public init(store: any DictationKeyValueStore, clock: any DictationClock, predicates: Predicates, present: @escaping () -> Void) {
        self.store = store
        self.clock = clock
        self.predicates = predicates
        self.present = present
    }

    /// From companion start. On first run it records whether this is an existing user, so a fresh install records false
    /// and never sees the window.
    public func companionDidStart() {
        if !store.bool(forKey: DictationDefaultsKey.announcementTrackingInitialized) {
            store.set(true, forKey: DictationDefaultsKey.announcementTrackingInitialized)
            store.set(predicates.isOnboardingCompleted(), forKey: DictationDefaultsKey.announcementExistingUser)
        }
        guard !store.bool(forKey: DictationDefaultsKey.announcementSeen),
              store.bool(forKey: DictationDefaultsKey.announcementExistingUser) else { return }
        clock.schedule(after: Self.presentationDelay) { [weak self] in
            self?.presentIfEligible()
        }
    }

    func presentIfEligible() {
        guard !store.bool(forKey: DictationDefaultsKey.announcementSeen),
              predicates.isOnboardingCompleted(),
              predicates.isCompanionReady(),
              !predicates.isCompatibilityModeActive(),
              !predicates.isPanelVisible() else { return }
        store.set(true, forKey: DictationDefaultsKey.announcementSeen)
        present()
    }
}

/// The recorder as the announcement sees it. ShortcutsKit owns the recorder itself.
@MainActor
public protocol DictationAnnouncementShortcutEditing: AnyObject {
    func startRecordingDictationShortcut()
    func cancelRecording()
}

/// The announcement window's state. Its shortcut row edits the dictation slot only.
@MainActor
public final class DictationAnnouncementModel: ObservableObject {
    /// Symbols for the chips, nil for `Not set`.
    @Published public var shortcutSymbols: [String]?
    @Published public var isRecordingShortcut = false
    @Published public private(set) var showsShortcutConflict = false
    @Published public private(set) var isAutoDetectEnabled: Bool
    @Published public private(set) var selectedLanguageCode: String

    private let settings: DictationLanguageSettings
    private let editor: any DictationAnnouncementShortcutEditing

    public let languages = DictationLanguageCatalog.pickerOrder

    public init(settings: DictationLanguageSettings, editor: any DictationAnnouncementShortcutEditing, shortcutSymbols: [String]? = nil) {
        self.settings = settings
        self.editor = editor
        self.shortcutSymbols = shortcutSymbols
        isAutoDetectEnabled = settings.isAutoDetectEnabled
        selectedLanguageCode = settings.selectedCode
    }

    public var languageMenuTitle: String {
        isAutoDetectEnabled ? DictationCopy.announcementAutoDetect : DictationLanguageCatalog.language(forCode: selectedLanguageCode).displayName
    }

    public func beginChangingShortcut() {
        showsShortcutConflict = false
        isRecordingShortcut = true
        editor.startRecordingDictationShortcut()
    }

    /// `Cancel`. Also what dismissing does.
    public func cancelChangingShortcut() {
        showsShortcutConflict = false
        isRecordingShortcut = false
        editor.cancelRecording()
    }

    /// The app calls this with the result of saving a captured value through the dictation slot.
    public func capturedShortcutSaved(_ didSave: Bool, symbols: [String]? = nil) {
        guard didSave else {
            showsShortcutConflict = true
            return
        }
        showsShortcutConflict = false
        if let symbols { shortcutSymbols = symbols }
        isRecordingShortcut = false
        editor.cancelRecording()
    }

    /// The menu's `Auto-detect` row.
    public func selectAutoDetect() {
        settings.isAutoDetectEnabled = true
        isAutoDetectEnabled = true
    }

    /// Selecting a language turns auto-detect off and stores the code.
    public func selectLanguage(_ code: String) {
        settings.isAutoDetectEnabled = false
        settings.selectedCode = code
        isAutoDetectEnabled = false
        selectedLanguageCode = code
    }
}
