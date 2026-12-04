import HelpiiModel
import Combine
import DictationKit
import Foundation
import AppCore

/// Forwards to the tour once the shell has connected it. Until then, and with no tour, there is no tutorial.
@MainActor public final class LateDictationTutorial: DictationTutorialGating {
    public var gate: (any DictationTutorialGating)?
    public init() {}
    public var tutorialPhase: DictationTutorialPhase { gate?.tutorialPhase ?? .inactive }
    public var isOnboardingRevealInProgress: Bool { gate?.isOnboardingRevealInProgress ?? false }
    public func endInviteForDictation() { gate?.endInviteForDictation() }
    public func showShortcutRefusalBubble(_ text: String) { gate?.showShortcutRefusalBubble(text) }
}

/// What the notch shows for dictation. `DictationNoticeCenter`'s state, for the shell to hand to `NotchCore`.
public struct CompanionDictationStatus: Equatable, Sendable {
    public var label: String?
    public var isRecording: Bool
    public var learnedWord: String?
    public var clipboardTitle: String?
    public init(label: String? = nil, isRecording: Bool = false, learnedWord: String? = nil, clipboardTitle: String? = nil) {
        self.label = label
        self.isRecording = isRecording
        self.learnedWord = learnedWord
        self.clipboardTitle = clipboardTitle
    }
}

/// Dictation cleanup on the person's key (our own cleanup prompt). A failure inserts the raw text.
@MainActor final class CompanionDictationCleaner: DictationTranscriptCleaning {
    weak var access: CompanionLaneAccess?

    func clean(_ request: DictationCleanupRequest, completion: @escaping @MainActor (Result<String, any Error>) -> Void) {
        guard let access else {
            completion(.success(request.transcript))
            return
        }
        let source = request.context
        let context = DictationCleanupPrompt.Context(
            appName: source.appName, beforeText: source.beforeText, selectedText: source.selectedText, afterText: source.afterText, isSingleLine: source.singleLine,
            siteHost: source.siteHost, knownTerms: Array(source.knownTerms.prefix(DictationCleanupPrompt.knownTermLimit)))
        let user = DictationCleanupPrompt.userMessage(transcript: request.transcript, audioSeconds: request.audioSeconds, context: context)
        Task {
            do {
                let result = try await access.run(access.configuration(for: .dictationCleanup), user: user)
                completion(.success(DictationCleanupPrompt.cleanedText(from: result.finalResponse, rawTranscript: request.transcript)))
            } catch {
                completion(.failure(error))
            }
        }
    }
}

extension CompanionFeature {
    /// Controller callbacks, notices and the announcement gate. Everything is passive until a press or `start()`.
    func wireDictation() {
        dictationCleaner.access = laneAccess
        dictation.onUserVisibleError = { [weak self] message in
            self?.environment.features.surfaces?.showNotice(SurfaceNotice(text: message, duration: 6))
        }
        dictation.onDelivered = { [weak self] report in self?.lastDictationReport = report }
        dictation.statusPublisher
            .sink { [weak self] status in
                self?.dictationStatus = status
                self?.dictationStatusSink?(status)
            }
            .store(in: &subscriptions)
    }

    /// The tutorial box takes dictated text when it wants it (stage 9). Set by the onboarding connection.
    public func setDictationTutorialSink(_ sink: ((String) -> Bool)?) { dictation.onTutorialTranscript = sink }

    /// The notice's `Remove` action, for Surfaces' learned word notice.
    public func undoLearnedDictationWord() { dictation.undoLearnedWord() }

    /// The notch first showed the clipboard notice; its 6 s starts now.
    public func dictationClipboardNoticeDisplayed() { dictation.clipboardNoticeDidDisplay() }

    /// Typed delivery needs the last screenshot's geometry to place the insertion. Uses the screen under the pointer.
    func typedDeliveryContext() -> (point: CGPoint, capture: DictationScreenCapture?) {
        guard let last = latestCapture else { return (.zero, nil) }
        let mouse = system.mouseLocation()
        let frame = last.displayFrame
        let scaleX = frame.width > 0 ? Double(last.screenshotWidthInPixels) / frame.width : 1
        let scaleY = frame.height > 0 ? Double(last.screenshotHeightInPixels) / frame.height : 1
        let point = CGPoint(x: (mouse.x - frame.minX) * scaleX, y: (frame.maxY - mouse.y) * scaleY)
        let capture = DictationScreenCapture(
            imageWidth: Double(last.screenshotWidthInPixels), imageHeight: Double(last.screenshotHeightInPixels), displayWidth: frame.width, displayHeight: frame.height, frame: frame)
        return (point, capture)
    }
}

extension CompanionFeature {
    /// `present` of the announcement gate. The window is `DictationAnnouncementWindowController`, shown through this hook.
    func presentDictationAnnouncement() { dictationAnnouncementPresenter?() }
}
