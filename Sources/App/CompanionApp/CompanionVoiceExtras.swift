import HelpiiModel
import HelpiiSound
import Foundation
import AppCore
import SystemContext
import VoiceKit

/// State the voice extras keep. One object so `CompanionFeature` stays readable.
@MainActor final class CompanionVoiceExtrasState {
    /// The "how to talk" hint was shown this launch.
    var idleHintShown = false
    var tourRefusedPress = false
    var timeNoteGate = CurrentTimeNoteGate()
    var timeNoteThread: String?
    var tourPressAt: TimeInterval = 0
    var suppressedSilence: VoiceKit.OutputSilenceKind?
    var silentTurnLines: [String] = []
    /// Whether this turn's reply has begun, for the take-over's silent-turn lines. Nil outside a tracked turn.
    var turnReplyStreamed: Bool?
    /// This turn's program as far as it has come, for the walkthrough scans.
    var turnProgramText = ""
    /// A drive's reply text since its last tool ran: spoken before the next group of actions.
    var drivePendingText = ""
    /// `playbackBeganCount` as it stood before that line was handed to the voice, so the batch's narration wait counts the line's own audio.
    var driveAudioBaseline: Int?
    /// The turn generation whose own start call began the drive. That turn ends by itself (`ToolRunResult.endsTurn`),
    /// so the drive lets its last words play and waits for it to save, instead of cutting it off.
    var driveStartedByTurn: Int?
    var typedAnswerFoldedToCaptions = false
    /// The latest commentary note per job, while it waits for the next turn.
    var commentaryNotes: [String: ContextNote] = [:]
    var inFlightTurnIsOnboarding = false
    /// `lastSubmittedAnnotationGesture` and `Elements`, stored after the press, with the marked screen.
    var lastSubmittedHighlight: (gesture: String, elements: String?, markedJPEG: Data?)?
    /// `lastSubmittedActiveDocumentReference`: the open file or page at that press, for a job started from the marked
    /// turn.
    var lastSubmittedDocument: OpenDocumentReference?
    var silentNoticeExpiry: Task<Void, Never>?
    var finishedCueTasks: [UUID: Task<Void, Never>] = [:]
    var finalReplyTask: Task<Void, Never>?
    /// The turn an interrupt cancelled, still unwinding: the next turn waits for it to save before it reads the conversation.
    var unwindingTurn: Task<Void, Never>?
    var pageTask: Task<PageRead, Never>?
    /// Whether the press's page read has finished, so the turn knows if it will wait.
    var pageTaskFinished = false
    /// The last turn's token counts, for the fold check.
    var lastUsage: TokenUsage?
    var responseFirstAudioAt: TimeInterval?
    var droppedLineCut = DroppedLineCut()
    var heldOpens: [StreamedToolCall] = []
    /// A fresh session was started: the main conversation's next load starts from an empty thread.
    var freshSessionPending = false
    var heardLines: [String] = []
    /// For a plain reply's speaking state: what had arrived before it was handed over.
    var audioArrivedBeforeReply = 0
    /// The typed turn's files, for a job it spawns.
    var turnAttachmentPaths: [String] = []
    /// This turn's words of theirs (empty when the app started it), whether typed, and whether it is a report turn.
    var turnUserWords = ""
    var turnIsTyped = false
    var turnIsReport = false
    /// This turn's tool names, for the reply's action captions, and the agent its words went to.
    var turnToolNames: [String] = []
    /// The sites this turn's web searches drew on, in order, for the reply's "Searched the web (sources: …)" line.
    var turnSourceSites: [String] = []
    /// Compaction: the input size at each conversation's last fold, and folds still running.
    var lastFoldInput: [UUID: Int] = [:]
    var foldsInFlight: Set<UUID> = []
    var profileUpdate: Task<Void, Never>?
    /// The ended session's writing, the idle task, and this session's note from the last sessions (read at its first
    /// turn).
    var sessionEnd: Task<Void, Never>?
    var sessionIdle: Task<Void, Never>?
    var sessionNote: ContextNote?
    var turnSentTo: (name: String?, key: String?)?
    /// `realtimeResponseAudioArrivedCount` at the press, for the Bluetooth hold.
    var arrivedCountAtPress = 0
}

/// The speaker is muted or at zero: the reply goes to the clipboard and this shows for 10 s.
extension CompanionFeature {
    func wireVoiceExtras() {
        mouth.callbacks.shouldSuppressResponseAudioForSilentSpeaker = { [weak self] in self?.silentSpeakerCheck() ?? false }
        mouth.callbacks.responseDidFinish = { [weak self] in self?.silentResponseFinished() }
        mouth.callbacks.responseAudioPlaybackDidBegin = { [weak self] in
            guard let self else { return }
            self.voiceExtras.responseFirstAudioAt = self.system.voiceClock.now()
            // A line handed before a drawing stopped must not talk over it.
            if self.voiceExtras.droppedLineCut.consume(generation: self.state.turnGeneration, now: self.system.voiceClock.now()) {
                self.system.voiceScheduler.nextTask { [weak self] in self?.mouth.interrupt(reason: "dropped drawing line") }
            }
        }
        narrationVoice.onCut = { [weak self] in
            guard let self else { return }
            self.voiceExtras.droppedLineCut.arm(generation: self.state.turnGeneration, now: self.system.voiceClock.now())
        }
        narrationVoice.onSpeak = { [weak self] text in self?.noteSpokenLine(text) }
    }

    func noteSpokenLine(_ text: String) {
        voiceExtras.silentTurnLines.append(text)
    }

    /// Goes through the note so the silent path has the words. Use in place of `mouth.speakVerbatim`.
    func say(_ text: String) {
        noteSpokenLine(text)
        mouth.speakVerbatim(text)
    }

    /// Asked once per response at first audio.
    func silentSpeakerCheck() -> Bool {
        guard let device = system.outputVolume else { return false }
        let kind = SilentSpeakerPolicy.silence(of: device)
        let suppress = SilentSpeakerPolicy.shouldSuppress(isTextTurn: false, predicateHolds: shellHooks.isNewHelpiiInterviewActive?() ?? false, silence: kind)
        voiceExtras.suppressedSilence = suppress ? kind : nil
        return suppress
    }

    func silentResponseFinished() {
        if handsFreeBuilt { handsFree.responseFinished() }
        settleVoiceStateAfterDrain()
        guard let kind = voiceExtras.suppressedSilence else { return }
        voiceExtras.suppressedSilence = nil
        let reply = voiceExtras.silentTurnLines.joined(separator: " ")
        let notice = SilentSpeakerNotice.make(kind: kind, replyText: reply)
        system.writeClipboard(notice.clipboardText)
        activeSilentNotice = notice
        if shellHooks.silentNoticeChanged == nil {
            environment.features.surfaces?.showNotice(SurfaceNotice(text: notice.title + " " + notice.subtitle, duration: notice.seconds))
        }
        voiceExtras.silentNoticeExpiry?.cancel()
        let sleeper = system.voiceSleeper
        voiceExtras.silentNoticeExpiry = Task { [weak self] in
            await sleeper.sleep(seconds: notice.seconds)
            guard !Task.isCancelled else { return }
            self?.activeSilentNotice = nil
        }
    }

    func clearSilentNotice() {
        voiceExtras.silentNoticeExpiry?.cancel()
        activeSilentNotice = nil
    }

    /// The notice's button. Surfaces has no owner for output volume, so it calls this.
    public func restoreAudibleOutput() {
        if let device = system.outputVolume { SilentSpeakerPolicy.restoreAudibleOutput(device) }
        clearSilentNotice()
    }

    func settleVoiceStateAfterDrain() {
        guard !(handsFreeBuilt && handsFree.isOn), !state.isTextResponseInProgress, !guidance.isFollowUpInFlight, !canvas.isStreamingNarration,
            state.voiceState == .processing || state.voiceState == .responding
        else { return }
        setIdle()
    }

    // MARK: Status label

    func cancelPendingStatusLabel() {
        shellHooks.voiceToolStatusChanged?(nil, nil)
    }

    /// A tool of the voice lane starts or ends: the label comes from `NotchToolStatus`, on the other side of the hook.
    func noteVoiceToolStatus(name: String?, inputJSON: String?) {
        shellHooks.voiceToolStatusChanged?(name, inputJSON)
    }

    /// One status into the turn's stream state; nil starts a fresh state.
    func noteToolStreamStatus(_ status: String?) {
        shellHooks.toolStreamStatus?(status)
    }

    /// The reply stream's statuses (`searching`, cleared by the next status). Here a server `web_search` starting is
    /// `searching` and its result arriving is the next status (empty), which clears it the same way.
    nonisolated static func streamStatus(for event: ModelStreamEvent) -> String? {
        switch event {
        case .serverToolStarted(_, let name) where name == "web_search": "searching"
        case .serverToolFinished(_, let type, _) where type.hasPrefix("web_search"): ""
        default: nil
        }
    }

    // MARK: Job follow-up press

    /// The next voice press goes to this job. VoiceTurnRouting keeps it for 180 s.
    public func armJobFollowUpPress(jobID: String) {
        jobFollowUpPress = (jobID, system.voiceClock.now())
    }

    public var isJobFollowUpPressArmed: Bool { jobFollowUpPress != nil }

    // MARK: Page context

    func startPageContextTask() {
        let read = system.readActivePage
        let reference = system.readOpenDocument
        let defaults = environment.defaults
        voiceExtras.pageTaskFinished = false
        let task = Task { () -> PageRead in
            if case .file(let path)? = await reference(), !GuardedFolders.mayReadAtPress(filePath: path, defaults: defaults) { return .deferred }
            return .read(await read())
        }
        voiceExtras.pageTask = task
        Task { [weak self] in
            _ = await task.value
            if let self, self.voiceExtras.pageTask == task { self.voiceExtras.pageTaskFinished = true }
        }
    }

    /// When the text isn't in yet, the notch says "Reading your document…" while the turn waits (the reader gives up
    /// after 5 s), and the label it replaced comes back after. A read the press held back starts now; a read that
    /// finished without a refusal remembers its protected folder; a refusal shows the notch notice, and when the notice
    /// is suppressed the refusal is left out of what the model is told.
    func takePageContext() async -> OpenPageContext? {
        guard let task = voiceExtras.pageTask else { return nil }
        voiceExtras.pageTask = nil
        let waits = !voiceExtras.pageTaskFinished
        if waits { shellHooks.readingDocumentStatus?(true) }
        var page: OpenPageContext?
        switch await task.value {
        case .read(let read): page = read
        case .deferred: page = await system.readActivePage()
        }
        if waits { shellHooks.readingDocumentStatus?(false) }
        guard var found = page, found.kind == .document, let path = found.location, path.hasPrefix("/") else { return page }
        if found.readFinished, !found.accessDenied { GuardedFolders.recordRead(filePath: path, defaults: environment.defaults) }
        if found.accessDenied, shellHooks.presentDocumentAccessDenied?(path) == false { found.accessDenied = false }
        return found
    }
}

/// The press's read: done (or nothing open), or held back for the turn.
enum PageRead: Sendable {
    case read(OpenPageContext?)
    case deferred
}
