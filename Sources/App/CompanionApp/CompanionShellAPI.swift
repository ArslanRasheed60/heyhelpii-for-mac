import VoiceKit
import DictationKit
import HelpiiSound
import HelpiiModel
import Foundation
import LessonsKit

/// What the shell needs beyond `CompanionInterface`. New interface, connected by `AppShell`.
extension CompanionFeature {
    /// A silent `[App]` line for the next voice turn.
    public func addAppNote(_ text: String) {
        pendingNotes.append(ContextNote(prefix: "[App]", body: text))
    }

    /// A note for the next turn with its own marker, such as `[Welcome tour]`.
    public func addNote(_ note: ContextNote) { pendingNotes.append(note) }

    /// Settings › Developer › "Start a fresh session": the session that ends has its memory written, then the model's
    /// thread, the notes waiting for the next turn, the held highlight, the actions waiting for a drawing and the turn
    /// stats are dropped, so the next turn starts from turn 1. What the person sees in the chat stays
    /// (`ConversationRecord.messages`): only the model's own history (`thread`) is emptied.
    public func startFreshSession() {
        let store = environment.conversations
        if let id = store.selectedID(), var record = try? store.load(id), record.agentSlug == nil {
            // The ending session still gets its note and memory saved.
            voiceExtras.sessionEnd?.cancel()
            voiceExtras.sessionEnd = Task { [weak self] in await self?.writeSessionEnd(recordID: id) }
            record.thread = ConversationThread()
            try? store.save(record)
            voiceExtras.lastFoldInput[id] = nil
        }
        // A turn still running saves the thread it loaded; the next turn's load drops it again.
        voiceExtras.freshSessionPending = true
        pendingNotes = []
        voiceExtras.lastSubmittedHighlight = nil
        voiceExtras.lastSubmittedDocument = nil
        voiceExtras.heldOpens = []
    }

    public func savedMemoryText() -> String? {
        let facts = CompanionMemory(file: environment.paths.support.appendingPathComponent("memory.json")).load().map { "- \($0.fact)" }
        let profile = UserProfileFile(support: environment.paths.support).load()
        var parts: [String] = []
        if let profile { parts.append(profile) }
        if !facts.isEmpty { parts.append((profile == nil ? "" : "Things they asked HeyHelpii to remember:\n") + facts.joined(separator: "\n")) }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// The voice state's name, for a bug report's state file.
    public var voiceStateLabel: String { String(describing: state.voiceState) }

    /// A canvas time as a date.
    public func canvasDate(_ canvasTime: Double) -> Date { Date(timeIntervalSinceReferenceDate: canvasTime) }

    /// True when nothing is playing or waiting to play.
    public var isMouthQuiet: Bool { !mouth.isResponseInFlight && !mouth.hasPendingLine && mouth.outstandingBufferCount == 0 }

    /// `realtimeResponseAudioPlaybackBeganCount` and its arrival twin. They only count up.
    public var speechAudioCounts: (arrived: Int, began: Int) { (mouth.audioArrivedCount, mouth.playbackBeganCount) }

    /// Runs the same turn a key release does, with these words: screen, drawing and voice.
    public func playCue(_ trigger: ChimeTrigger) { system.chimes.play(trigger) }

    public func setDictationTutorialGate(_ gate: (any DictationTutorialGating)?) { system.dictationTutorial?.gate = gate }

    /// The coordinator hears it first. Dictation recording, the video and the tour's refusal end it there.
    func handleTextTrigger() {
        surfaceEffects?.perform(VoicePressEffect.notifyNotchSystemOverlay)
        if dictation.isRecordingFromKeyboard { return }
        if surfaceEffects?.escapeSurfaces().isOnboardingVideoShowing == true { return }
        if shellHooks.textOpenAllowed?() == false { return }
        surfaceEffects?.perform(VoicePressEffect.hideOnboardingPrompt)
        state.showsCursorBubble = false
        surfaceEffects?.textTriggerPressed()
    }

    /// Latest per task.
    public func relayAgentCommentary(key: String, name: String, helpiiSlug: String?, text: String) {
        let words = Self.normalizedCommentary(text)
        guard !words.isEmpty else { return }
        clearAgentCommentary(key: key)
        let who = helpiiSlug.map { "Helpii \"\(name)\" (helpii_slug: \($0))" } ?? "Job \"\(name)\""
        let note = ContextNote(prefix: "[App]", body: "\(who) is still busy; its latest words: \"\(words)\"")
        voiceExtras.commentaryNotes[key] = note
        pendingNotes.append(note)
    }

    public func clearAgentCommentary(key: String) {
        if let old = voiceExtras.commentaryNotes.removeValue(forKey: key) { pendingNotes.removeAll { $0 == old } }
    }

    nonisolated static func normalizedCommentary(_ text: String) -> String {
        let joined = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return joined.count > 240 ? String(joined.prefix(240)) + "…" : joined
    }

    /// A turn the app starts has no words of theirs.
    nonisolated static func appStarted(_ request: CompanionTurnRequest) -> CompanionTurnRequest {
        var started = request
        started.isAppStarted = true
        return started
    }

    public func runAppTurn(words: String, isOnboarding: Bool = false, carriesStandingNotes: Bool = true, prefetch: CompanionTurnPrefetch? = nil) {
        interruptResponse()
        state.beginTurn()
        // Busy from here, as after a key release.
        state.voiceState = .processing
        startScreenCapture(highResolution: false)
        turnTask = Task { [weak self] in
            await self?.performTurn(
                Self.appStarted(.init(words: words, threadKey: nil, isTyped: false, isOnboarding: isOnboarding, carriesStandingNotes: carriesStandingNotes, prefetch: prefetch)))
        }
    }

    /// The voice lane's Escape decision, for the key tap and for callers outside it.
    public func cancelVoiceTurn() { fullInterrupt() }
}

/// The canvas parts LessonsKit needs beyond `CompanionInterface` (Work's `WorkLessonCanvases`).
@MainActor public final class CompanionLessonCanvases: LessonSaveCanvas, LessonOfferCanvas, LessonAnswerHost {
    private let owner: CompanionFeature
    public var onScreenDrawingDidEnd: (() -> Void)?
    public private(set) var awaitingPrint: HelpiiLessonPrintJob?
    public var insertChat: ((UUID, String) -> Void)?
    public var isDrawnTourRunning = false

    public var onDrawingDidLeaveScreen: (() -> Void)?

    public init(owner: CompanionFeature) {
        self.owner = owner
        // One canvas callback, two listeners: the saver's and the offer's.
        owner.canvas.onDrawingDidLeaveScreen = { [weak self] in
            self?.onDrawingDidLeaveScreen?()
            self?.onScreenDrawingDidEnd?()
        }
    }

    public var onScreenDrawingHandle: String? { owner.lessons.onScreenDrawingHandle }
    public func setLessonAwaitingPrint(_ job: HelpiiLessonPrintJob?) { awaitingPrint = job }
    public func clear(fade: Bool, printLesson: Bool) {
        owner.heldPrintJob = awaitingPrint
        owner.canvas.clear(fade: fade, printLesson: printLesson)
    }
    public func playPageClearSound() { owner.engine?.playPageClear() }
    public func injectIntoModelContext(_ line: String) { owner.addAppNote(line) }
    public func insertChatDrawing(lessonID: UUID, title: String) { insertChat?(lessonID, title) }
}
