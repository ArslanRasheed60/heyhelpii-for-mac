import HelpiiModel
import Foundation
import AppCore
import SystemContext
import VoiceKit

/// Work reports a finished job through the shell; these are its facts.
public struct CompanionAgentFinishedCue: Sendable, Equatable {
    public var id: UUID
    public var jobID: String
    public var name: String
    public var finalReplyText: String
    public var didOpenArtifact: Bool
    public var suppressBubble: Bool
    public var isDemo: Bool
    public var isScheduledRoutineRun: Bool
    /// The artifact opened in the notch document tab, or the job card shows the reply: already delivered.
    public var isAlreadyVisiblyDelivered: Bool
    /// Pending computer use or extra effort approval.
    public var taskNeedsUser: Bool
    /// More approved work for this Helpii is queued.
    public var hasMoreQueuedWork: Bool

    public init(
        id: UUID = UUID(), jobID: String, name: String, finalReplyText: String, didOpenArtifact: Bool = false, suppressBubble: Bool = false, isDemo: Bool = false,
        isScheduledRoutineRun: Bool = false, isAlreadyVisiblyDelivered: Bool = false, taskNeedsUser: Bool = false, hasMoreQueuedWork: Bool = false
    ) {
        self.id = id
        self.jobID = jobID
        self.name = name
        self.finalReplyText = finalReplyText
        self.didOpenArtifact = didOpenArtifact
        self.suppressBubble = suppressBubble
        self.isDemo = isDemo
        self.isScheduledRoutineRun = isScheduledRoutineRun
        self.isAlreadyVisiblyDelivered = isAlreadyVisiblyDelivered
        self.taskNeedsUser = taskNeedsUser
        self.hasMoreQueuedWork = hasMoreQueuedWork
    }
}

public enum CompanionFinishedCuePolicy {
    public static let pollSeconds = 0.12
    public static let settleSeconds = 1.5
    public static let capSeconds = 180.0
    public static let openedPrefix =
        "This task's result has been opened for the user. Say briefly that you opened it and what is ready. Skip any old offer to open it; never read file paths out loud. "
    public static let moreWorkPrefix =
        "Only THIS task is done; this Helpii still has another approved task ahead. Point that out briefly, and don't suggest all its work is finished. "
    public static let resultPrefix = "Completed task result: "

    public enum Delivery: Equatable, Sendable {
        case speak(String)
        case bubble(String)
        case nothing
    }

    /// Final reply presentation is skipped in a compatibility mode, when the task needs the user, and for demo or
    /// `suppressBubble` cues.
    public static func presents(_ cue: CompanionAgentFinishedCue, compatibilityActive: Bool) -> Bool {
        !compatibilityActive && !cue.taskNeedsUser && !cue.isDemo && !cue.suppressBubble && !cue.finalReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// In order; each failure ends without speaking. Then the bubble follows the text key under the same quiet check.
    public static func decide(
        _ cue: CompanionAgentFinishedCue, quiet: QuietContextReason?, voiceAnnouncements: Bool, textAnnouncements: Bool
    ) -> Delivery {
        let text = cue.finalReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cue.isDemo, !text.isEmpty else { return .nothing }
        let quietBlocks = QuietRules.suppressesJobFinishedCue(reason: quiet, isScheduledRoutineRun: cue.isScheduledRoutineRun)
        if !cue.isAlreadyVisiblyDelivered, !cue.taskNeedsUser, voiceAnnouncements, !quietBlocks {
            return .speak(spokenRequest(cue, text: text))
        }
        if !cue.suppressBubble, !cue.taskNeedsUser,
            !QuietRules.suppressesJobFinishBubble(reason: quiet, isScheduledRoutineRun: cue.isScheduledRoutineRun, textAnnouncementsEnabled: textAnnouncements)
        {
            return .bubble(text)
        }
        return .nothing
    }

    public static func spokenRequest(_ cue: CompanionAgentFinishedCue, text: String) -> String {
        (cue.didOpenArtifact ? openedPrefix : "") + (cue.hasMoreQueuedWork ? moreWorkPrefix : "") + resultPrefix + text
    }
}

extension CompanionFeature {
    /// A job finished. Waits for a free voice, keyed by job, as `pendingAgentFinishedVoiceCueTasks` does. Work is untouched by quiet.
    public func agentFinished(_ incoming: CompanionAgentFinishedCue) {
        var cue = incoming
        if !cue.isAlreadyVisiblyDelivered,
            shellHooks.isJobVisiblyDelivered?(cue.jobID) == true || (cue.didOpenArtifact && shellHooks.isNotchDocumentTabSelected?() == true) {
            cue.isAlreadyVisiblyDelivered = true
        }
        guard CompanionFinishedCuePolicy.presents(cue, compatibilityActive: compatibility?.isAnyActive ?? false) else { return }
        voiceExtras.finishedCueTasks[cue.id]?.cancel()
        voiceExtras.finishedCueTasks[cue.id] = Task { [weak self] in
            await self?.waitForFreeVoice()
            guard !Task.isCancelled, let self else { return }
            self.voiceExtras.finishedCueTasks[cue.id] = nil
            await self.deliverFinishedCue(cue)
        }
    }

    /// `.cancelFinishedCues`: all of them, with their keys.
    func cancelFinishedCues() {
        for task in voiceExtras.finishedCueTasks.values { task.cancel() }
        voiceExtras.finishedCueTasks = [:]
    }

    public var pendingFinishedCueCount: Int { voiceExtras.finishedCueTasks.count }

    /// While the voice is busy, sleep the poll; once free, sleep the settle and recheck; past the cap, proceed.
    func waitForFreeVoice() async {
        let sleeper = system.voiceSleeper
        let clock = system.voiceClock
        let start = clock.now()
        while !Task.isCancelled, clock.now() - start < CompanionFinishedCuePolicy.capSeconds {
            if state.voiceState != .idle {
                await sleeper.sleep(seconds: CompanionFinishedCuePolicy.pollSeconds)
                continue
            }
            await sleeper.sleep(seconds: CompanionFinishedCuePolicy.settleSeconds)
            if state.voiceState == .idle { return }
        }
    }

    func deliverFinishedCue(_ cue: CompanionAgentFinishedCue) async {
        await quiet?.evaluate()
        let announcements = AnnouncementPreferences(defaults: environment.defaults)
        let delivery = CompanionFinishedCuePolicy.decide(
            cue, quiet: quiet?.lastObservedQuietContextReason, voiceAnnouncements: announcements.voiceEnabled, textAnnouncements: announcements.textEnabled)
        switch delivery {
        case .speak(let request):
            await relayAndSpeak(update: request, kind: cue.didOpenArtifact ? .resultOpened : .finished, fallback: cue.finalReplyText)
        case .bubble(let text):
            if let bubble = shellHooks.finishedCueBubble {
                bubble(text)
                return
            }
            state.cursorBubbleText = text
            state.showsCursorBubble = true
        case .nothing:
            break
        }
    }

    /// Relay lane on the person's key, then the mouth.
    func relayAndSpeak(update: String, kind: RelayPrompt.Kind, fallback: String) async {
        let line: String
        do {
            line = try await laneAccess.oneShot(.relay, user: RelayPrompt.userMessage(update: update, kind: kind))
        } catch {
            say(fallback)
            return
        }
        say(line.isEmpty ? fallback : line)
    }
}
