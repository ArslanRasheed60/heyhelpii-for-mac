import AppKit
import CoreAudio
import DictationKit
import Speech

/// The whole dictation stack wired to the real system. The app supplies chimes, the tutorial gate and, optionally,
/// a cleanup step and microphone choice. Nothing here asks for a permission until a press reaches the start gate.
@MainActor
public final class DictationSystem {
    public let controller: DictationController
    public let notices: DictationNoticeCenter
    public let typedDelivery: DictationTypedDelivery
    public let archive: DictationTranscriptArchive
    public let vocabulary: DictationVocabulary
    public let languageSettings: DictationLanguageSettings
    public let focusCapturer: DictationFocusCapturer

    public init(
        store: UserDefaults = .standard,
        applicationSupport: URL,
        chimes: any DictationChimePlaying,
        tutorial: any DictationTutorialGating = DictationNoTutorial(),
        refusalThrottle: DictationRevealRefusalThrottle = DictationRevealRefusalThrottle(),
        cleaner: (any DictationTranscriptCleaning)? = nil,
        selectedMicrophone: @escaping () -> AudioDeviceID? = { nil },
        transcriberFactory: (any DictationTranscriberFactory)? = nil
    ) {
        let clock = MainQueueDictationClock()
        let accessibility = SystemDictationAccessibility()
        let workspace = SystemDictationWorkspace()
        let keyEvents = SystemDictationKeyEvents()
        let pasteboard = SystemDictationPasteboard()
        let fieldReader = UtilityQueueDictationFieldReader()
        let primitive = DictationPastePrimitive(
            pasteboard: pasteboard,
            keyEvents: keyEvents,
            fieldReader: fieldReader,
            clock: clock,
            sourceIdentifier: Bundle.main.bundleIdentifier ?? DictationFocusCapturer.fallbackOwnBundleIdentifier
        )
        let capturer = DictationFocusCapturer(accessibility: accessibility, workspace: workspace, clock: clock, siteHostResolver: SystemDictationSiteHostResolver())
        let inserter = DictationInserter(accessibility: accessibility, workspace: workspace, keyEvents: keyEvents, primitive: primitive, clock: clock)

        archive = DictationTranscriptArchive(directory: DictationTranscriptArchive.defaultDirectory(applicationSupport: applicationSupport))
        vocabulary = DictationVocabulary(store: store)
        languageSettings = DictationLanguageSettings(store: store)
        focusCapturer = capturer
        typedDelivery = DictationTypedDelivery(accessibility: accessibility, workspace: workspace, keyEvents: keyEvents, primitive: primitive, clock: clock)
        controller = DictationController(dependencies: DictationControllerDependencies(
            clock: clock,
            permissions: SystemDictationPermissions(),
            microphone: SystemDictationMicrophone(selectedDevice: selectedMicrophone),
            transcriberFactory: transcriberFactory ?? AppleSpeechDictationTranscriberFactory(),
            batchRecognizer: AppleSpeechBatchRecognizer(),
            cleaner: cleaner,
            focusCapturer: capturer,
            inserter: inserter,
            pasteboard: pasteboard,
            learner: DictationCorrectionLearner(clock: clock, fieldReader: fieldReader),
            chimes: chimes,
            archive: archive,
            store: store,
            tutorial: tutorial,
            refusalThrottle: refusalThrottle
        ))
        notices = DictationNoticeCenter(clock: clock, chimes: chimes, vocabulary: vocabulary)
        notices.bind(to: controller)
    }

    /// Whether this Mac can recognize a catalog code locally. Pass to `DictationSettingsModel`, or use it to mark
    /// languages. Reading the supported locales needs no permission.
    public nonisolated static func hasLocalRecognizer(forLanguageCode code: String) -> Bool {
        AppleSpeechSetup.hasRecognizer(forLanguageCode: code)
    }
}
