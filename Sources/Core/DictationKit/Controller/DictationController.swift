import Foundation

/// The permission facts the start gate reads. Requests happen only from here, on a user's press.
public enum DictationAuthorization: Sendable, Equatable {
    case notDetermined
    case restricted
    case denied
    case authorized
}

@MainActor
public protocol DictationPermissions: AnyObject {
    var isAccessibilityTrusted: Bool { get }
    var microphoneAuthorization: DictationAuthorization { get }
    func requestMicrophoneAccess()
    /// The local recognizer's permission.
    var speechRecognitionAuthorization: DictationAuthorization { get }
    func requestSpeechRecognitionAccess()
}

/// What delivery produced.
public struct DictationDeliveryReport: Sendable, Equatable {
    public enum Outcome: Int, Sendable, Equatable {
        case inserted = 0
        case blindPasted = 1
        case copiedToClipboard = 2
    }

    public var text: String
    public var wordCount: Int
    public var characterCount: Int
    public var outcome: Outcome
    public var failureReason: String?
    public var targetAppName: String?
    public var usedHandsFree: Bool
    public var usedBatchFallback: Bool
    public var provider: String
    public var usedWarmConnection: Bool
    public var usedLateRecapture: Bool
    public var transcriptWaitMilliseconds: Int?
    public var cleanupMilliseconds: Int?
}

/// Everything the controller drives. The system target builds a live set; tests pass fakes.
@MainActor
public struct DictationControllerDependencies {
    public var clock: any DictationClock
    public var permissions: any DictationPermissions
    public var microphone: any DictationMicrophone
    public var transcriberFactory: any DictationTranscriberFactory
    public var batchRecognizer: any DictationBatchRecognizing
    public var cleaner: (any DictationTranscriptCleaning)?
    public var focusCapturer: DictationFocusCapturer
    public var inserter: DictationInserter
    public var pasteboard: any DictationPasteboard
    public var learner: DictationCorrectionLearner
    public var chimes: any DictationChimePlaying
    public var archive: (any DictationTranscriptArchiving)?
    public var store: any DictationKeyValueStore
    public var tutorial: any DictationTutorialGating
    public var refusalThrottle: DictationRevealRefusalThrottle
    public var log: DictationLog

    public init(
        clock: any DictationClock,
        permissions: any DictationPermissions,
        microphone: any DictationMicrophone,
        transcriberFactory: any DictationTranscriberFactory,
        batchRecognizer: any DictationBatchRecognizing,
        cleaner: (any DictationTranscriptCleaning)? = nil,
        focusCapturer: DictationFocusCapturer,
        inserter: DictationInserter,
        pasteboard: any DictationPasteboard,
        learner: DictationCorrectionLearner,
        chimes: any DictationChimePlaying,
        archive: (any DictationTranscriptArchiving)?,
        store: any DictationKeyValueStore,
        tutorial: any DictationTutorialGating = DictationNoTutorial(),
        refusalThrottle: DictationRevealRefusalThrottle = DictationRevealRefusalThrottle(),
        log: @escaping DictationLog = DictationLogging.system
    ) {
        self.clock = clock
        self.permissions = permissions
        self.microphone = microphone
        self.transcriberFactory = transcriberFactory
        self.batchRecognizer = batchRecognizer
        self.cleaner = cleaner
        self.focusCapturer = focusCapturer
        self.inserter = inserter
        self.pasteboard = pasteboard
        self.learner = learner
        self.chimes = chimes
        self.archive = archive
        self.store = store
        self.tutorial = tutorial
        self.refusalThrottle = refusalThrottle
        self.log = log
    }
}

@MainActor
public final class DictationController {
    public static let tailDelay: TimeInterval = 0.15
    public static let failureLabelClearDelay: TimeInterval = 2.5
    public static let failureLabelMaxLength = 64
    public static let warmConnectionLifetime: TimeInterval = 120
    public static let batchProviderName = "batch"

    // The notice center takes the label, learned word and clipboard ones.
    public var onUserVisibleError: ((String) -> Void)?
    public var onNotchLabelChanged: ((String?, Bool) -> Void)?
    public var onLearnedDictationWord: ((String) -> Void)?
    public var onDictationCopiedToClipboard: ((DictationClipboardNotice) -> Void)?
    public var onOnboardingTutorialDictationTranscript: ((String) -> Bool)?
    public var onDelivered: ((DictationDeliveryReport) -> Void)?

    /// Set from `DictationHandsFreeRouting.isDedicated`.
    public var isDedicatedHandsFreeShortcutConfigured = false

    public private(set) var isSessionActive = false
    public private(set) var currentNotchLabel: String?
    public var engagement: DictationEngagementMachine.Engagement { machine.engagement }

    private let clock: any DictationClock
    private let permissions: any DictationPermissions
    private let microphone: any DictationMicrophone
    private let transcriberFactory: any DictationTranscriberFactory
    private let batchRecognizer: any DictationBatchRecognizing
    private let cleaner: (any DictationTranscriptCleaning)?
    private let focusCapturer: DictationFocusCapturer
    private let inserter: DictationInserter
    private let pasteboard: any DictationPasteboard
    private let learner: DictationCorrectionLearner
    private let chimes: any DictationChimePlaying
    private let archive: (any DictationTranscriptArchiving)?
    private let store: any DictationKeyValueStore
    private let tutorial: any DictationTutorialGating
    private let refusalThrottle: DictationRevealRefusalThrottle
    private let log: DictationLog
    private let vocabulary: DictationVocabulary
    private let languageSettings: DictationLanguageSettings

    private var machine = DictationEngagementMachine()
    private var bounceReleaseWork: (any DictationWorkItem)?
    private var quickTapFinishWork: (any DictationWorkItem)?
    private var tailWork: (any DictationWorkItem)?

    private var sessionToken = 0
    private var capturedContext: DictationFocusContext?
    private var keyDownApp: DictationKeyDownApp?
    private var realtimeTranscriber: (any DictationStreamingTranscriber)?
    private var batchClient: DictationBatchClient?
    /// The batch client's terms.
    private var batchKnownTerms: [String]?
    private var warmTranscriber: WarmTranscriber?
    private var didStreamingTranscriberFail = false
    private var hasReleaseFinishFired = false
    private var streamingPartialBeforeFailure: String?
    private var startedOnTutorialDictationStep = false
    private var releaseAt: Date?
    private var transcriptWaitMilliseconds: Int?
    private var cleanupMilliseconds: Int?
    private var usedWarmConnection = false

    private final class WarmTranscriber {
        let transcriber: any DictationStreamingTranscriber
        let languageCode: String
        let customWords: [String]
        var expiry: (any DictationWorkItem)?

        init(transcriber: any DictationStreamingTranscriber, languageCode: String, customWords: [String]) {
            self.transcriber = transcriber
            self.languageCode = languageCode
            self.customWords = customWords
        }
    }

    public init(dependencies: DictationControllerDependencies) {
        clock = dependencies.clock
        permissions = dependencies.permissions
        microphone = dependencies.microphone
        transcriberFactory = dependencies.transcriberFactory
        batchRecognizer = dependencies.batchRecognizer
        cleaner = dependencies.cleaner
        focusCapturer = dependencies.focusCapturer
        inserter = dependencies.inserter
        pasteboard = dependencies.pasteboard
        learner = dependencies.learner
        chimes = dependencies.chimes
        archive = dependencies.archive
        store = dependencies.store
        tutorial = dependencies.tutorial
        refusalThrottle = dependencies.refusalThrottle
        log = dependencies.log
        vocabulary = DictationVocabulary(store: dependencies.store)
        languageSettings = DictationLanguageSettings(store: dependencies.store)
    }

    // MARK: Shortcut input

    /// The dictation hold transition from the monitor. Presses pass the gate, releases do not need it.
    public func handleShortcutTransition(_ transition: DictationShortcutTransition) {
        switch transition {
        case .none:
            break
        case .pressed:
            guard passesPressGate() else { return }
            apply(machine.press(now: clock.now))
        case .released:
            apply(machine.release(now: clock.now, isDedicatedHandsFree: isDedicatedHandsFreeShortcutConfigured, isOnboardingTutorialActive: isOnboardingTutorialActive))
        }
    }

    /// The dedicated hands-free shortcut. Ignored while the onboarding tutorial is active.
    public func handleHandsFreeToggle() {
        guard !isOnboardingTutorialActive else { return }
        apply(machine.handsFreeToggle())
    }

    /// Escape chain row 9 (companion-core). Returns whether a session was active, which means consumed.
    @discardableResult
    public func cancel() -> Bool {
        guard isSessionActive else { return false }
        chimes.play(.cancelled)
        cancelSession()
        return true
    }

    /// App teardown: ends any session without a chime and lets go of the warm transcriber.
    public func shutdown() {
        if isSessionActive { cancelSession() }
        learner.cancel()
        shutDownWarmTranscriber()
    }

    private var isOnboardingTutorialActive: Bool {
        tutorial.tutorialPhase.isOnboardingTutorialActive
    }

    private func passesPressGate() -> Bool {
        let phase = tutorial.tutorialPhase
        switch DictationPressGate.decide(phase: phase, isRevealInProgress: tutorial.isOnboardingRevealInProgress) {
        case .allow:
            return true
        case .endInviteThenAllow:
            tutorial.endInviteForDictation()
            return true
        case .refuseDuringReveal:
            if refusalThrottle.shouldShow(now: clock.now) {
                tutorial.showShortcutRefusalBubble(DictationCopy.revealShortcutRefusal)
            }
            log("press held back by the tutorial gate (phase=\(phase))")
            return false
        case .refuseTutorialStep:
            log("press held back by the tutorial gate (phase=\(phase))")
            return false
        }
    }

    private func apply(_ effects: [DictationEngagementMachine.Effect]) {
        for effect in effects {
            switch effect {
            case .attemptStart(let reason):
                let wasActive = isSessionActive
                runStartGate()
                if !wasActive, isSessionActive {
                    apply(machine.sessionStarted(reason, now: clock.now))
                }
            case .finishSession:
                finishSession()
            case .showHandsFreeLabel(let playLockChime):
                setLabel(DictationCopy.dictatingHandsFreeLabel, isRecording: true)
                if playLockChime { chimes.play(.handsFreeLocked) }
            case .cancelBounceRelease:
                bounceReleaseWork?.cancel()
                bounceReleaseWork = nil
            case .cancelQuickTapFinish:
                quickTapFinishWork?.cancel()
                quickTapFinishWork = nil
            case .scheduleBounceRelease(let delay):
                bounceReleaseWork = clock.schedule(after: delay) { [weak self] in
                    self?.bounceReleaseFired()
                }
            case .scheduleQuickTapFinish(let delay):
                quickTapFinishWork = clock.schedule(after: delay) { [weak self] in
                    self?.quickTapFinishFired()
                }
            case .log(let message):
                log(message)
            }
        }
    }

    private func bounceReleaseFired() {
        bounceReleaseWork = nil
        apply(machine.bounceReleaseFired(now: clock.now, isDedicatedHandsFree: isDedicatedHandsFreeShortcutConfigured, isOnboardingTutorialActive: isOnboardingTutorialActive))
    }

    private func quickTapFinishFired() {
        quickTapFinishWork = nil
        apply(machine.quickTapFinishFired())
    }

    private func resetPressState() {
        bounceReleaseWork?.cancel()
        bounceReleaseWork = nil
        quickTapFinishWork?.cancel()
        quickTapFinishWork = nil
        machine.resetPressState()
    }

    // MARK: Start

    /// A running session makes this a no-op.
    private func runStartGate() {
        guard !isSessionActive else { return }
        guard permissions.isAccessibilityTrusted else {
            showFailureLabel(DictationCopy.enableAccessibilityToUse)
            return
        }
        switch permissions.microphoneAuthorization {
        case .notDetermined:
            permissions.requestMicrophoneAccess()
            return
        case .restricted, .denied:
            showFailureLabel(DictationCopy.microphoneNeeded)
            return
        case .authorized:
            break
        }
        switch permissions.speechRecognitionAuthorization {
        case .notDetermined:
            permissions.requestSpeechRecognitionAccess()
        case .restricted, .denied:
            showFailureLabel(DictationCopy.speechRecognitionNeeded)
        case .authorized:
            startSession()
        }
    }

    /// The numbered comments are the steps.
    private func startSession() {
        guard !isSessionActive else { return }

        learner.cancel()
        isSessionActive = true
        machine.sessionWillStart()
        streamingPartialBeforeFailure = nil
        releaseAt = nil
        transcriptWaitMilliseconds = nil
        cleanupMilliseconds = nil
        usedWarmConnection = false
        startedOnTutorialDictationStep = tutorial.tutorialPhase.isDictationStepActive

        capturedContext = focusCapturer.capture()
        keyDownApp = capturedContext == nil ? focusCapturer.keyDownApp() : nil

        chimes.play(.sessionStartCue)
        setLabel(DictationCopy.dictatingLabel, isRecording: true)
        log("dictation session started; focus target \(capturedContext == nil ? "none" : "captured")")

        sessionToken += 1
        let token = sessionToken

        let languageCode = languageSettings.effectiveLanguageCode
        let customWords = sessionCustomWords()

        let contextTerms = capturedContext.map { DictationContextTerms.extract(from: $0.surroundingText) } ?? []
        let allTerms = Array((customWords + contextTerms).prefix(DictationClientContext.knownTermsLimit))

        didStreamingTranscriberFail = false
        hasReleaseFinishFired = false

        let events = transcriberEvents(token: token)
        realtimeTranscriber = nil
        if let adopted = adoptWarmTranscriber(languageCode: languageCode, customWords: customWords) {
            if adopted.attach(events: events) {
                realtimeTranscriber = adopted
            } else {
                adopted.shutdown()
            }
        }

        // 9. The stream already knows the custom words, so the batch client carries the context terms when one was adopted.
        let batchTerms = realtimeTranscriber == nil ? customWords : allTerms
        batchKnownTerms = batchTerms
        batchClient = DictationBatchClient(
            recognizer: batchRecognizer,
            languageCode: languageCode,
            context: clientContext(knownTerms: batchTerms)
        )

        if realtimeTranscriber == nil {
            let transcriber = transcriberFactory.makeTranscriber(languageCode: languageCode, knownTerms: allTerms)
            realtimeTranscriber = transcriber
            transcriber.start(events: events)
        }

        // 11. Audio goes to both paths, so a stream failure can recover from the batch copy.
        microphone.start(
            onFrame: { [weak self] frame in
                guard let self, self.sessionToken == token else { return }
                self.realtimeTranscriber?.append(frame)
                self.batchClient?.append(frame)
            },
            onRunning: { [weak self] in
                guard let self, self.sessionToken == token else { return }
                self.chimes.microphoneDidStartRunning()
            },
            onFailure: { [weak self] error in
                guard let self, self.sessionToken == token, self.isSessionActive else { return }
                self.failSession(message: error.localizedDescription)
            }
        )
    }

    private func transcriberEvents(token: Int) -> DictationTranscriberEvents {
        DictationTranscriberEvents(
            onResult: { [weak self] result in
                self?.handleStreamedResult(result, token: token)
            },
            onError: { [weak self] error in
                self?.handleStreamError(error, token: token)
            }
        )
    }

    private func sessionCustomWords() -> [String] {
        vocabulary.sessionWords(isOnboardingTutorialActive: isOnboardingTutorialActive)
    }

    private func clientContext(knownTerms: [String]) -> DictationClientContext {
        guard let capturedContext else {
            let fallback = focusCapturer.contextWithoutCapture()
            return DictationClientContext(appName: fallback.appName, siteHost: fallback.siteHost, knownTerms: knownTerms)
        }
        return DictationClientContext(
            appName: capturedContext.appName,
            beforeText: capturedContext.beforeText,
            selectedText: capturedContext.selectedText,
            afterText: capturedContext.afterText,
            singleLine: capturedContext.isSingleLine,
            siteHost: capturedContext.siteHost,
            knownTerms: knownTerms
        )
    }

    // MARK: Finish

    private func finishSession() {
        guard isSessionActive else { return }
        chimes.play(.transcribing)
        setLabel(DictationCopy.transcribingLabel, isRecording: false)
        releaseAt = clock.now
        tailWork?.cancel()
        tailWork = clock.schedule(after: Self.tailDelay) { [weak self] in
            self?.tailFired()
        }
    }

    private func tailFired() {
        tailWork = nil
        microphone.stop()
        hasReleaseFinishFired = true
        if didStreamingTranscriberFail || realtimeTranscriber == nil {
            finishBatch()
        } else {
            realtimeTranscriber?.finish()
        }
    }

    private func finishBatch() {
        let token = sessionToken
        batchClient?.finish { [weak self] result in
            guard let self, self.sessionToken == token else { return }
            switch result {
            case .success(let text):
                self.deliver(text, token: token)
            case .failure(let error):
                self.failSession(message: error.localizedDescription)
            }
        }
    }

    // MARK: Results

    private func handleStreamedResult(_ result: DictationStreamedTranscript, token: Int) {
        guard token == sessionToken, isSessionActive else { return }
        if let releaseAt {
            transcriptWaitMilliseconds = clock.now.milliseconds(since: releaseAt)
        }
        usedWarmConnection = result.usedWarmConnection

        let trimmed = result.transcript.trimmedForDictation
        guard !trimmed.isEmpty else {
            deliver("", token: token)
            return
        }
        batchClient?.cancel()

        guard let cleaner else {
            deliver(trimmed, token: token)
            return
        }
        let cleanupStarted = clock.now
        let request = DictationCleanupRequest(
            transcript: trimmed,
            audioSeconds: result.audioSeconds,
            context: clientContext(knownTerms: batchKnownTerms ?? vocabulary.sessionWords(isOnboardingTutorialActive: isOnboardingTutorialActive)),
            sttMilliseconds: transcriptWaitMilliseconds ?? 0,
            sttProvider: realtimeTranscriber?.providerName ?? ""
        )
        cleaner.clean(request) { [weak self] cleaned in
            guard let self, token == self.sessionToken else { return }
            self.cleanupMilliseconds = self.clock.now.milliseconds(since: cleanupStarted)
            switch cleaned {
            case .success(let text):
                self.deliver(text, token: token)
            case .failure:
                self.log("cleanup failed; inserting the raw streamed transcript")
                self.deliver(trimmed, token: token)
            }
        }
    }

    /// The batch copy has every buffer, so nothing is lost yet.
    private func handleStreamError(_ error: any Error, token: Int) {
        guard token == sessionToken, isSessionActive else { return }
        log("streaming failed; falling back to batch")
        didStreamingTranscriberFail = true
        streamingPartialBeforeFailure = realtimeTranscriber?.partialTranscript
        realtimeTranscriber?.shutdown()
        realtimeTranscriber = nil
        if hasReleaseFinishFired {
            finishBatch()
        }
    }

    /// A partial transcript is worth more than an error, so it goes to the archive and the clipboard.
    private func failSession(message: String) {
        let partial = (realtimeTranscriber?.partialTranscript ?? streamingPartialBeforeFailure ?? "").trimmedForDictation
        let appName = capturedContext?.appName ?? keyDownApp?.name
        resetSession()
        capturedContext = nil
        keyDownApp = nil
        if partial.isEmpty {
            showFailureLabel(message)
        } else {
            log("dictation failed; salvaged \(partial.count) partial chars to clipboard")
            archive?.append(text: partial, app: appName, at: clock.now)
            copyToClipboard(partial)
            onUserVisibleError?(message)
        }
    }

    private func showFailureLabel(_ message: String) {
        let label = message.count <= Self.failureLabelMaxLength ? message : DictationCopy.failedFallbackLabel
        setLabel(label, isRecording: false)
        clock.schedule(after: Self.failureLabelClearDelay) { [weak self] in
            guard let self, self.currentNotchLabel == label else { return }
            self.setLabel(nil, isRecording: false)
        }
        onUserVisibleError?(message)
    }

    // MARK: Delivery

    /// The numbered comments are the steps.
    private func deliver(_ transcript: String, token: Int) {
        guard token == sessionToken else { return }
        let usedBatch = didStreamingTranscriberFail
        let provider = usedBatch ? Self.batchProviderName : (realtimeTranscriber?.providerName ?? Self.batchProviderName)
        let startedOnTutorial = startedOnTutorialDictationStep
        resetSession()

        let text = transcript.trimmedForDictation
        guard !text.isEmpty else {
            setLabel(nil, isRecording: false)
            clearCapture()
            return
        }

        let now = clock.now
        store.set(now, forKey: DictationDefaultsKey.lastCompletedAt)
        archive?.append(text: text, app: capturedContext?.appName ?? keyDownApp?.name, at: now)

        var outcome = DictationDeliveryReport.Outcome.copiedToClipboard
        var failureReason: String?
        var targetAppName: String?
        var usedLateRecapture = false

        if onOnboardingTutorialDictationTranscript?(text) == true {
            log("tutorial box took the transcript (\(text.count) chars)")
            chimes.play(.delivered)
            setLabel(nil, isRecording: false)
            outcome = .inserted
        } else if startedOnTutorial {
            log("discarding a tutorial-step transcript that arrived after navigating away")
            setLabel(nil, isRecording: false)
            clearCapture()
            return
        } else {
            if capturedContext == nil, let late = focusCapturer.capture() {
                if let keyDownApp, keyDownApp.processIdentifier != late.processIdentifier {
                    log("late re-capture landed in another app's field; staying with the clipboard")
                } else {
                    capturedContext = late
                    usedLateRecapture = true
                    log("focus capture at key-down missed; the late re-capture found the field")
                }
            }

            if let context = capturedContext, !context.isSecure {
                switch inserter.insert(text, into: context) {
                case .inserted(let appName):
                    chimes.play(.delivered)
                    setLabel(nil, isRecording: false)
                    startLearner(element: context.element, insertedText: text)
                    outcome = .inserted
                    targetAppName = appName
                case .failed(let failure):
                    copyToClipboard(text)
                    failureReason = failure.rawValue
                case .refusedAccessibilityPermission:
                    onUserVisibleError?(DictationCopy.enableAccessibilityToInsert)
                    copyToClipboard(text)
                    failureReason = "ax_permission"
                case .refusedUnsafeTarget:
                    copyToClipboard(text)
                    failureReason = "secure_field"
                }
            } else if let app = keyDownApp, app.allowsBlindPaste, inserter.blindPaste(text, into: app) {
                log("blind-paste fallback into \(app.name)")
                chimes.play(.delivered)
                setLabel(nil, isRecording: false)
                outcome = .blindPasted
                targetAppName = app.name
            } else {
                failureReason = capturedContext == nil ? "no_focus_target" : "secure_field"
                copyToClipboard(text)
            }
        }

        clearCapture()
        onDelivered?(DictationDeliveryReport(
            text: text,
            wordCount: text.split(whereSeparator: \.isWhitespace).count,
            characterCount: text.count,
            outcome: outcome,
            failureReason: failureReason,
            targetAppName: targetAppName,
            usedHandsFree: machine.usedHandsFree,
            usedBatchFallback: usedBatch,
            provider: provider,
            usedWarmConnection: usedWarmConnection,
            usedLateRecapture: usedLateRecapture,
            transcriptWaitMilliseconds: transcriptWaitMilliseconds,
            cleanupMilliseconds: cleanupMilliseconds
        ))
        if !usedBatch {
            rearmWarmTranscriber()
        }
    }

    private func copyToClipboard(_ text: String) {
        pasteboard.copyPlainText(text)
        onDictationCopiedToClipboard?(.copied)
        setLabel(nil, isRecording: false)
    }

    private func startLearner(element: any DictationAXElement, insertedText: String) {
        learner.start(element: element, insertedText: insertedText) { [weak self] correction in
            self?.learned(correction)
        }
    }

    /// Only a new word re-warms and shows the notice.
    private func learned(_ correction: DictationLearnedCorrection) {
        guard vocabulary.add(correction.corrected) else { return }
        if warmTranscriber != nil {
            rearmWarmTranscriber()
        }
        onLearnedDictationWord?(correction.corrected)
    }

    // MARK: Session state

    /// Keeps the captured context, because delivery still needs it.
    private func resetSession() {
        sessionToken += 1
        tailWork?.cancel()
        tailWork = nil
        microphone.stop()
        realtimeTranscriber?.shutdown()
        realtimeTranscriber = nil
        batchClient = nil
        streamingPartialBeforeFailure = nil
        isSessionActive = false
        hasReleaseFinishFired = false
        resetPressState()
    }

    private func cancelSession() {
        sessionToken += 1
        tailWork?.cancel()
        tailWork = nil
        microphone.stop()
        realtimeTranscriber?.shutdown()
        realtimeTranscriber = nil
        batchClient?.cancel()
        batchClient = nil
        clearCapture()
        isSessionActive = false
        resetPressState()
        setLabel(nil, isRecording: false)
    }

    private func clearCapture() {
        capturedContext = nil
        keyDownApp = nil
    }

    private func setLabel(_ label: String?, isRecording: Bool) {
        currentNotchLabel = label
        onNotchLabelChanged?(label, isRecording)
    }

    // MARK: Warm transcriber

    /// Cancels the expiry and empties the slot whatever happens; only a matching instance is reused.
    private func adoptWarmTranscriber(languageCode: String, customWords: [String]) -> (any DictationStreamingTranscriber)? {
        guard let warm = warmTranscriber else { return nil }
        warm.expiry?.cancel()
        warmTranscriber = nil
        if warm.languageCode == languageCode, warm.customWords == customWords {
            return warm.transcriber
        }
        warm.transcriber.shutdown()
        return nil
    }

    /// The expiry only acts if the same instance is still held.
    private func rearmWarmTranscriber() {
        shutDownWarmTranscriber()
        let languageCode = languageSettings.effectiveLanguageCode
        let customWords = sessionCustomWords()
        let transcriber = transcriberFactory.makeTranscriber(languageCode: languageCode, knownTerms: customWords)
        transcriber.prewarm()
        let warm = WarmTranscriber(transcriber: transcriber, languageCode: languageCode, customWords: customWords)
        warm.expiry = clock.schedule(after: Self.warmConnectionLifetime) { [weak self, weak warm] in
            guard let self, let warm, self.warmTranscriber === warm else { return }
            self.shutDownWarmTranscriber()
        }
        warmTranscriber = warm
    }

    private func shutDownWarmTranscriber() {
        warmTranscriber?.expiry?.cancel()
        warmTranscriber?.transcriber.shutdown()
        warmTranscriber = nil
    }
}
