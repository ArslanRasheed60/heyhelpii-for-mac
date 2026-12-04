import Combine
import Foundation

public struct DictationClipboardNotice: Sendable, Equatable {
    public var title: String
    public var subtitle: String

    public init(title: String = DictationCopy.clipboardNoticeTitle, subtitle: String = DictationCopy.clipboardNoticeSubtitle) {
        self.title = title
        self.subtitle = subtitle
    }

    public static let copied = DictationClipboardNotice()
}

/// The notch owner renders them.
@MainActor
public final class DictationNoticeCenter: ObservableObject {
    public static let noticeLifetime: TimeInterval = 6

    /// Empty counts as nil. The notch's priority 4 surface.
    @Published public private(set) var dictationLabel: String?
    @Published public private(set) var isDictationRecording = false
    /// True while a label shows. The quiet monitor's own-microphone check reads this.
    @Published public private(set) var isDictationSessionActive = false
    /// Priority 28.
    @Published public private(set) var activeLearnedWord: String?
    /// Priority 20.
    @Published public private(set) var activeClipboardNotice: DictationClipboardNotice?

    private let clock: any DictationClock
    private let chimes: any DictationChimePlaying
    private let vocabulary: DictationVocabulary
    private var learnedWordAutoHide: (any DictationWorkItem)?
    private var clipboardAutoHide: (any DictationWorkItem)?

    public init(clock: any DictationClock, chimes: any DictationChimePlaying, vocabulary: DictationVocabulary) {
        self.clock = clock
        self.chimes = chimes
        self.vocabulary = vocabulary
    }

    /// Routes the controller's callbacks here.
    public func bind(to controller: DictationController) {
        controller.onNotchLabelChanged = { [weak self] label, isRecording in
            self?.handleLabelChange(label, isRecording: isRecording)
        }
        controller.onLearnedDictationWord = { [weak self] word in
            self?.showLearnedWord(word)
        }
        controller.onDictationCopiedToClipboard = { [weak self] notice in
            self?.showClipboardNotice(notice)
        }
    }

    /// A true flag hides the clipboard notice, and the active state follows whether a label shows.
    public func handleLabelChange(_ label: String?, isRecording: Bool) {
        if isRecording { dismissClipboardNotice() }
        let shown = label.flatMap { $0.isEmpty ? nil : $0 }
        let isActive = shown != nil
        if isDictationSessionActive != isActive { isDictationSessionActive = isActive }
        dictationLabel = shown
        isDictationRecording = isRecording
    }

    /// Trim; chime; show; 6 s then clear if the word is unchanged. The timer runs while the notice waits behind a
    /// higher priority surface.
    public func showLearnedWord(_ word: String) {
        let trimmed = word.trimmedForDictation
        guard !trimmed.isEmpty else { return }
        chimes.play(.learnedWord)
        activeLearnedWord = trimmed
        learnedWordAutoHide?.cancel()
        learnedWordAutoHide = clock.schedule(after: Self.noticeLifetime) { [weak self] in
            guard let self, self.activeLearnedWord == trimmed else { return }
            self.activeLearnedWord = nil
            self.learnedWordAutoHide = nil
        }
    }

    /// The `Remove` action. Takes the word back out and hides the notice.
    public func undoLearnedWord() {
        if let word = activeLearnedWord {
            vocabulary.remove(word)
        }
        dismissLearnedWord()
    }

    public func dismissLearnedWord() {
        learnedWordAutoHide?.cancel()
        learnedWordAutoHide = nil
        activeLearnedWord = nil
    }

    /// The hide timer starts when the notch first displays the notice, not here.
    public func showClipboardNotice(_ notice: DictationClipboardNotice = .copied) {
        clipboardAutoHide?.cancel()
        clipboardAutoHide = nil
        activeClipboardNotice = notice
    }

    /// Call when the notch resolver first shows the notice. Waiting behind a higher priority surface costs it no time.
    /// Arms only if no timer exists.
    public func clipboardNoticeDidDisplay() {
        guard activeClipboardNotice != nil, clipboardAutoHide == nil else { return }
        clipboardAutoHide = clock.schedule(after: Self.noticeLifetime) { [weak self] in
            self?.dismissClipboardNotice()
        }
    }

    /// The close button and the auto-hide.
    public func dismissClipboardNotice() {
        clipboardAutoHide?.cancel()
        clipboardAutoHide = nil
        if activeClipboardNotice != nil { activeClipboardNotice = nil }
    }
}
