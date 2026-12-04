import HelpiiModel
import Foundation
import AppCore
import TakeoverKit

/// `mac_step` and its approved drive. The job side (card, notch line, relay) is `MacStepHost`, from the shell.
extension CompanionFeature {
    func makeMacSteps() -> MacStepCoordinator {
        MacStepCoordinator(controller: takeOver, waiters: MacStepWaiters(clock: system.takeoverClock), chimes: chimeBridge, host: nil)
    }

    /// The shell supplies Work's side here. Adoption is then the coordinator's, unless something more specific was set.
    public func connectMacStepHost(_ host: any MacStepHost) {
        macSteps.host = host
        macStepHost = host
    }

    public func approveMacStep(jobID: UUID) -> Bool { macSteps.approve(jobID: jobID) }
    public func declineMacStep(jobID: UUID) { macSteps.decline(jobID: jobID) }
    public func pendingMacStep(jobID: UUID) -> MacStepRequest? { macSteps.pendingRequest(for: jobID) }
    public func userSpokeToJob(jobID: String) { MacStepJobIdentity.uuid(jobID: jobID).map(macSteps.liftDecline) }

    func runMacStep(_ call: StreamedToolCall, jobID: String?, jobName: String?) async -> ToolRunResult {
        var request: MacStepRequest?
        if let jobID, let id = MacStepJobIdentity.uuid(jobID: jobID), let step = call.input["step"]?.stringValue {
            request = MacStepRequest(jobID: id, jobName: jobName, step: step, label: call.input["label"]?.stringValue, reason: call.input["reason"]?.stringValue)
        }
        let answer = await macSteps.handleCall(request)
        let status = answer["status"].flatMap { value -> String? in if case .string(let s) = value { return s } else { return nil } }
        return ToolRunResult(content: Self.jsonValue(.object(answer)), isError: status == "error")
    }

    /// The ask for one step, said out loud. Relay lane; the fixed update line if the lane can't run.
    public func relayMacStepAsk(jobName: String, update: String, instruction: String) {
        Task { [weak self] in
            await self?.relayAndSpeak(update: instruction + "\n" + update, kind: .askingToDrive(jobName: jobName), fallback: update)
        }
    }

    /// Their yes or no goes through `sessions_answer_request`, request extra_usage.
    public func relayExtraUsageAsk(jobName: String, helpiiSlug: String?) {
        let update = Self.extraUsageUpdate(jobName: jobName, helpiiSlug: helpiiSlug)
        Task { [weak self] in
            await self?.relayAndSpeak(update: update, kind: .askingToKeepGoing(jobName: jobName), fallback: Self.extraUsageSpoken(jobName: jobName))
        }
    }

    /// The update opens with the name and slug.
    nonisolated static func extraUsageUpdate(jobName: String, helpiiSlug: String?) -> String {
        "\(jobName)\(helpiiSlug.map { " (helpii_slug: \($0))" } ?? "") is on hold: this big task needs more agent messages to finish. Say yes and it carries on to the end."
    }

    nonisolated static func extraUsageSpoken(jobName: String) -> String {
        "\(jobName) is on hold: this big task needs more agent messages to finish. Say yes and it carries on to the end."
    }

    /// `sessions_answer_request` while a Mac step waits: the answer is the coordinator's, so the approved drive really starts. Nil when no step waits.
    func answerMacStep(_ call: StreamedToolCall) -> ToolRunResult? {
        // extra_usage is Work's.
        guard call.input["request"]?.stringValue != "extra_usage" else { return nil }
        let id: UUID?
        if let text = call.input["job_id"]?.stringValue, let parsed = MacStepJobIdentity.uuid(jobID: text) {
            id = parsed
        } else if let slug = call.input["helpii_slug"]?.stringValue {
            id = macSteps.pendingRequest(forSlug: slug)?.jobID
        } else {
            id = nil
        }
        guard let id, macSteps.pendingRequest(for: id) != nil else { return nil }
        if call.input["decision"]?.stringValue == "approve" {
            guard macSteps.approve(jobID: id) else { return ToolRunResult(content: ToolResults.status("error", message: MacStepCopy.couldNotStart), isError: true) }
        } else {
            macSteps.decline(jobID: id)
        }
        return ToolRunResult(content: ToolResults.status("answered"))
    }
}
