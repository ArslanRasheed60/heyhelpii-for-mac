import Foundation

/// `MacStepRequest` keys jobs by UUID; a job's id is ten hex digits (JobsKit). The id sits in the UUID's tail, so it converts both ways.
public enum MacStepJobIdentity {
    public static func uuid(jobID: String) -> UUID? {
        let id = jobID.lowercased()
        guard id.count == 10, id.allSatisfy(\.isHexDigit) else { return UUID(uuidString: jobID) }
        return UUID(uuidString: "00000000-0000-0000-0000-00\(id)")
    }

    public static func jobID(uuid: UUID) -> String {
        let text = uuid.uuidString.lowercased()
        return text.hasPrefix("00000000-0000-0000-0000-00") ? String(text.suffix(10)) : uuid.uuidString
    }
}

/// Fixed text the `mac_step` tool returns to a job.
public enum MacStepCopy {
    public static let noJob = "No running job for this call."
    public static let unavailable =
        "HeyHelpii is unable to act on the screen at the moment. Complete whatever you can, and in your reply give the user the exact clicks or typing for this step as a short numbered list."
    public static let duplicate = "The user still has to answer an earlier Mac step request. Let that one resolve before requesting another."
    public static let declined =
        "The user said not now. Complete what you can without this step, and in your reply spell out exactly what they still need to do there (the clicks, as a short numbered list). Only request this step again if they tell you to go ahead with it."
    public static let declinedBefore =
        "The user has already turned this step down. Only request it again if they tell you to go ahead with it; for now, complete what you can without it, and in your reply spell out exactly what they still need to do there (the clicks, as a short numbered list)."
    public static let noAnswer =
        "No answer came from the user. Complete what you can without this step, and in your reply spell out exactly what they still need to do there."
    public static let waiting =
        "No answer yet; the request remains on your card. Finish your turn now: in one line, say you're waiting on this step on their Mac, and close your final message with <COMPUTER_USE_REQUEST>\n</COMPUTER_USE_REQUEST>. Once the step is done, HeyHelpii resumes this conversation and sends what happened as your next message. Don't ask for it again."
    public static let inProgress =
        "HeyHelpii is carrying out this step on their screen at the moment. Finish your turn now with a single line saying you're waiting on it (no request block). Once the step is done, HeyHelpii resumes this conversation and sends what happened as your next message."
    public static let couldNotStart =
        "Nothing happened for this step because HeyHelpii was already busy driving the screen. Complete what you can and say what remains."

    public static let defaultJobName = "Your job"
    public static let notchWaitingLine = "needs a yes so HeyHelpii can drive the Mac for one step"
    public static let voiceRelayInstruction =
        "In the [helpii update] text, one of the user's Helpiis wants HeyHelpii to drive their Mac for a single step while they watch; the text starts with that Helpii's name and helpii_slug. Pass the request on in one short, natural line in your own warm voice, saying the Helpii's name but never the slug, then let the user reply. Make no tool calls in this response. If the user then says yes / go ahead / drive, call sessions_answer_request with that helpii_slug, request computer_use, decision approve; for not now, use decision decline."

    /// The update opens with the name and slug.
    public static func voiceRelayUpdate(jobName: String, jobSlug: String? = nil, requestText: String) -> String {
        "\(jobName)\(jobSlug.map { " (helpii_slug: \($0))" } ?? "") needs HeyHelpii to drive the Mac for one step: \(requestText)"
    }

    // Messages sent to the job, in the user's voice, when a step is declined at the end of a turn.
    public static func driveUnavailableMessage(step: String) -> String {
        " HeyHelpii is unable to drive the screen at the moment, so this step was not done on the Mac: \(step) Complete what you can without it, and give me the exact clicks or typing for that step so I can do it myself."
    }

    public static func driveBusyMessage(step: String) -> String {
        " HeyHelpii was busy with another drive, so it couldn't take this one. This step was not done on the Mac: \(step) Complete what you can without it and tell me which step remains for me."
    }

    public static let answerPreface =
        "This message relays the user's answer to your request for a step on their Mac (they picked it on HeyHelpii's card and did not type this message)."
    public static let drovePreface =
        "This message reports how the Mac step you requested went; HeyHelpii carried it out (the user did not type this message)."
}

/// Sentences a job hears after a drive.
public enum MacStepResultComposer {
    public static func endingSentence(for outcome: AgentDriveOutcome) -> String {
        switch outcome.ending {
        case .finished:
            outcome.actions.isEmpty ? "No screen actions were taken, so this step might not be done." : "It finished."
        case .userTookOver:
            "The user took over midway, so this step might be incomplete."
        case .safetyStop:
            "A safety check halted it, so that part is the user's decision."
        case .couldNotSee:
            "The screen wasn't visible to it, so nothing happened."
        case .outOfAgentMessages:
            "It halted midway because the user has no agent messages left for now, so this step might be incomplete."
        case .failed:
            "Its connection dropped midway, so this step might be incomplete."
        }
    }

    /// Prefix that marks a job message as the report of a drive.
    public static let marker = "[Helpii handled this step on your screen]"

    public static func compose(step: String, outcome: AgentDriveOutcome) -> String {
        var text = "\(marker) For the step you requested, HeyHelpii drove the user's screen: \(step)"
        text += " " + endingSentence(for: outcome)
        if let summary = outcome.summary?.nonEmptyTrimmed {
            text += " Its summary: \(summary)"
        }
        if !outcome.actions.isEmpty {
            text += " What it did on screen: \(outcome.actions.joined(separator: ", "))."
        }
        text +=
            " Continue the rest of the task from this point. Where possible, verify the result yourself (open the file, read the page) rather than assuming it worked; don't repeat a step that succeeded, and if anything on the Mac is still left, request it again the same way."
        return text
    }
}

/// A `mac_step` call.
public struct MacStepRequest: Sendable, Equatable {
    public var jobID: UUID
    public var jobName: String?
    public var jobSlug: String?
    public var step: String
    public var label: String?
    public var reason: String?

    public init(jobID: UUID, jobName: String?, jobSlug: String? = nil, step: String, label: String? = nil, reason: String? = nil) {
        self.jobID = jobID
        self.jobName = jobName
        self.jobSlug = jobSlug
        self.step = step
        self.label = label
        self.reason = reason
    }

    /// The card's line: label and reason, each trimmed of spaces and periods, joined with a comma. Falls back to the
    /// step text.
    public var cardText: String {
        let marks = CharacterSet(charactersIn: " .")
        let parts = [label, reason].compactMap { $0?.trimmingCharacters(in: marks) }.filter { !$0.isEmpty }
        return parts.isEmpty ? step.trimmingCharacters(in: marks) : parts.joined(separator: ", ")
    }
}

/// What `mac_step` needs from the job system. `JobsKit` supplies it at integration.
@MainActor
public protocol MacStepHost: AnyObject {
    /// The screen can be driven for this job.
    func isDriveAvailable(jobID: UUID) -> Bool
    func isJobRunning(jobID: UUID) -> Bool
    /// The card, the notch line and the voice relay, with the chime already played.
    func surfaceRequest(_ request: MacStepRequest, notchLine: String, voiceRelayUpdate: String, voiceRelayInstruction: String)
}

/// The job side of computer use: the `mac_step` tool, its answers, and starting the approved drive.
@MainActor
public final class MacStepCoordinator {
    public let waiters: MacStepWaiters
    public weak var host: (any MacStepHost)?
    private let controller: TakeOverController
    private let chimes: any TakeOverChimePlaying
    private var pendingRequests: [UUID: MacStepRequest] = [:]
    /// Telling the job to go ahead changes that). When each job may ask again.
    public private(set) var declinedUntil: [UUID: Date] = [:]

    public init(controller: TakeOverController, waiters: MacStepWaiters, chimes: any TakeOverChimePlaying, host: (any MacStepHost)?) {
        self.controller = controller
        self.waiters = waiters
        self.chimes = chimes
        self.host = host
    }

    /// The relay's `helpii_slug` answer. Nil when none or more than one such step waits, so the model asks which.
    public func pendingRequest(forSlug slug: String) -> MacStepRequest? {
        let matches = pendingRequests.values.filter { $0.jobSlug == slug }
        return matches.count == 1 ? matches.first : nil
    }

    public func pendingRequest(for jobID: UUID) -> MacStepRequest? {
        pendingRequests[jobID]
    }

    /// `mac_step`. nil `request` means the call came from no running job.
    public func handleCall(_ request: MacStepRequest?) async -> TakeoverJSONObject {
        guard let request, let host, host.isJobRunning(jobID: request.jobID) else {
            return ["status": "error", "message": .string(MacStepCopy.noJob)]
        }
        guard host.isDriveAvailable(jobID: request.jobID) else {
            return ["status": "unavailable", "message": .string(MacStepCopy.unavailable)]
        }
        if let until = declinedUntil[request.jobID] {
            if controller.deps.clock.now < until { return ["status": "declined", "message": .string(MacStepCopy.declinedBefore)] }
            declinedUntil[request.jobID] = nil
        }
        if let open = waiters.waitingStep(for: request.jobID) ?? pendingRequests[request.jobID]?.step {
            guard open == request.step else {
                return ["status": "busy", "message": .string(MacStepCopy.duplicate)]
            }
        } else {
            pendingRequests[request.jobID] = request
            surface(request)
        }
        let answer = await waiters.wait(for: request.jobID, step: request.step) { [weak host] in
            host?.isJobRunning(jobID: request.jobID) ?? false
        }
        return Self.result(for: answer)
    }

    /// The JSON the job sees for an answer. The status of `could_not_start` on the wire is `busy`; `could_not_start`
    /// is its analytics name.
    public static func result(for answer: MacStepAnswer) -> TakeoverJSONObject {
        switch answer {
        case .drove(let result): ["status": "done", "result": .string(result)]
        case .declined: ["status": "declined", "message": .string(MacStepCopy.declined)]
        case .noAnswer: ["status": "no_answer", "message": .string(MacStepCopy.noAnswer)]
        case .notYet: ["status": "waiting", "message": .string(MacStepCopy.waiting)]
        case .beingDriven: ["status": "in_progress", "message": .string(MacStepCopy.inProgress)]
        case .couldNotStart: ["status": "busy", "message": .string(MacStepCopy.couldNotStart)]
        }
    }

    private func surface(_ request: MacStepRequest) {
        chimes.play(.agentNeedsYou, volume: TakeOverConstants.macStepChimeVolume)
        let name = request.jobName ?? MacStepCopy.defaultJobName
        host?.surfaceRequest(
            request,
            notchLine: MacStepCopy.notchWaitingLine,
            voiceRelayUpdate: MacStepCopy.voiceRelayUpdate(jobName: name, jobSlug: request.jobSlug, requestText: request.cardText),
            voiceRelayInstruction: MacStepCopy.voiceRelayInstruction)
    }

    /// `sessions_answer_request(computer_use, decline)` or the card's Not now.
    public func decline(jobID: UUID) {
        pendingRequests.removeValue(forKey: jobID)
        declinedUntil[jobID] = controller.deps.clock.now.addingTimeInterval(TakeOverConstants.macStepDeclineBlock)
        waiters.resolve(jobID, with: .declined)
    }

    public func liftDecline(jobID: UUID) { declinedUntil[jobID] = nil }

    /// `sessions_answer_request(computer_use, approve)` or the card's yes: starts the drive. Refused drives resolve as
    /// `couldNotStart`. The result reaches the waiting call, or `deliver` when that call has already ended.
    @discardableResult
    public func approve(jobID: UUID, deliver: @escaping @MainActor (String) -> Void = { _ in }) -> Bool {
        guard let request = pendingRequests.removeValue(forKey: jobID) else { return false }
        let wasOpen = waiters.waitingStep(for: jobID) != nil
        waiters.markDriving(jobID)
        let started = controller.startJobDrive(
            goal: request.step, jobName: request.jobName ?? MacStepCopy.defaultJobName, threadID: nil
        ) { [weak self] outcome in
            guard let self else { return }
            let text = MacStepResultComposer.compose(step: request.step, outcome: outcome)
            if self.waiters.waitingStep(for: jobID) != nil {
                self.waiters.resolve(jobID, with: .drove(text))
            } else {
                self.waiters.resolve(jobID, with: .drove(text))
                deliver(MacStepCopy.drovePreface + text)
            }
        }
        if !started {
            waiters.resolve(jobID, with: .couldNotStart)
            if !wasOpen {
                deliver(MacStepCopy.answerPreface + MacStepCopy.couldNotStart)
            }
        }
        return started
    }

    /// The take-over controller's job-step lookup. Plug this into `TakeOverHost.approvedJobStep(matching:)`: a spoken
    /// start adopts the pending step, and the job then hears how the drive went.
    public func adoptPendingStep(matching goal: String, deliver: @escaping @MainActor (String) -> Void = { _ in }) -> JobDriveAdoption? {
        let candidates = Array(pendingRequests.values)
        guard let match = JobStepMatching.match(goal: goal, candidates: candidates, step: \.step) else { return nil }
        let jobID = match.jobID
        pendingRequests.removeValue(forKey: jobID)
        waiters.markDriving(jobID)
        return JobDriveAdoption(jobName: match.jobName ?? MacStepCopy.defaultJobName, threadID: nil) { [weak self] outcome in
            guard let self else { return }
            let text = MacStepResultComposer.compose(step: match.step, outcome: outcome)
            let wasOpen = self.waiters.waitingStep(for: jobID) != nil
            self.waiters.resolve(jobID, with: .drove(text))
            if !wasOpen { deliver(MacStepCopy.drovePreface + text) }
        }
    }
}
