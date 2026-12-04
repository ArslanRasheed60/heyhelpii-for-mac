import Foundation

extension TakeOverController {
    private func errorResult(_ message: String) -> TakeoverJSONObject {
        ["status": "error", "message": .string(message)]
    }

    /// Handles `offer_screen_takeover`, `start_screen_takeover` and `end_screen_takeover`.
    public func handleTool(name: String, arguments: TakeoverJSONObject) -> TakeoverJSONObject {
        func argument(_ key: String) -> String? { arguments[key]?.stringValue?.nonEmptyTrimmed }
        let result: TakeoverJSONObject
        switch name {
        case Self.offerToolName:
            result = handleOffer(goal: argument("goal"), then: argument("then"), say: argument("say"))
        case Self.startToolName:
            result = handleStart(goal: argument("goal"), then: argument("then"))
        case Self.endToolName:
            endSummary = argument("summary") ?? TakeOverCopy.defaultEndSummary
            result = ["status": "ended"]
        default:
            result = errorResult(TakeOverCopy.unknownTool)
        }
        let message = result["message"]?.stringValue.map { " (\($0))" } ?? ""
        deps.log("[take-over] \(name) -> \(result["status"]?.stringValue ?? "?")\(message)")
        return result
    }

    private func handleOffer(goal: String?, then: String?, say: String?) -> TakeoverJSONObject {
        if isDriving {
            record("offer_refused", ["reason": "already_driving"])
            return errorResult(TakeOverCopy.alreadyDriving)
        }
        if isOffered {
            recordOfferAnswered("replaced")
        }
        let goal = goal ?? TakeOverCopy.defaultGoal
        // With "Ask before driving" off there is no card and no question: the offer drives at once.
        if host?.asksBeforeDriving == false {
            offerAnsweredBySpeaking = nil
            offeredThen = then
            record("consent_skipped", ["reason": "asking_off"])
            pendingOrigin = "asking_off"
            startDrive(goal: goal)
            return ["status": "started", "message": .string(TakeOverCopy.startedWithoutAsking)]
        }
        phase = .offered(goal: goal)
        offerAnsweredBySpeaking = nil
        offeredThen = then
        if !currentTurnProgramSpoke, let say {
            host?.speak(String(say.prefix(TakeOverConstants.sayCharacterLimit)))
            spokeForSilentTurn = true
        }
        showConsentCard(goal: goal, line: say.map { String($0.prefix(TakeOverConstants.cardLineCharacterLimit)) })
        record("offered", ["has_then": .bool(then != nil)])
        return ["status": "offered", "message": .string(TakeOverCopy.offerShown)]
    }

    private func handleStart(goal: String?, then: String?) -> TakeoverJSONObject {
        let now = deps.clock.now
        if let then, !isDriving { offeredThen = then }
        // a. An offer is up and the model heard a yes.
        if case .offered(let offeredGoal) = phase {
            recordOfferAnswered("yes_spoken")
            pendingOrigin = "offer_spoken"
            startDrive(goal: goal ?? offeredGoal)
            return ["status": "started"]
        }
        // b. The user answered the card by speaking, moments ago.
        if !isDriving, let spoken = offerAnsweredBySpeaking,
            now.timeIntervalSince(spoken.at) < TakeOverConstants.spokenYesWindow
        {
            offerAnsweredBySpeaking = nil
            recordOfferAnswered("yes_spoken")
            pendingOrigin = "offer_spoken"
            startDrive(goal: goal ?? spoken.goal)
            return ["status": "started"]
        }
        // c. They just said yes to a recent drive.
        if !isDriving, let goal, let endedAt = lastTakeOverEndedAt,
            now.timeIntervalSince(endedAt) < TakeOverConstants.recentYesWindow
        {
            record("consent_skipped", ["reason": "recent_yes"])
            pendingOrigin = "recent_yes"
            startDrive(goal: goal)
            return ["status": "started"]
        }
        // d. The job's card was the ask.
        if !isDriving, let goal, let adoption = host?.approvedJobStep(matching: goal) {
            record("consent_skipped", ["reason": "job_card_was_the_ask"])
            pendingOrigin = "job_step_spoken"
            install(adoption)
            startDrive(goal: goal)
            return ["status": "started"]
        }
        // e. No yes yet: ask for it. With "Ask before driving" off, the drive starts at once instead.
        if isIdle, host?.asksBeforeDriving == false {
            offerAnsweredBySpeaking = nil
            offeredThen = then
            record("consent_skipped", ["reason": "asking_off"])
            pendingOrigin = "asking_off"
            startDrive(goal: goal ?? TakeOverCopy.defaultGoal)
            return ["status": "started"]
        }
        if isIdle {
            let goal = goal ?? TakeOverCopy.defaultGoal
            phase = .offered(goal: goal)
            offerAnsweredBySpeaking = nil
            offeredThen = nil
            showConsentCard(goal: goal, line: nil)
            record("offered", ["has_then": false, "origin": "start_without_offer"])
            return ["status": "offered", "message": .string(TakeOverCopy.offerWithoutYes)]
        }
        // f. Refused. Mid-drive the message says so.
        record("start_refused", ["reason": isDriving ? "already_driving" : "no_offer", "origin": "brain"])
        return errorResult(isDriving ? TakeOverCopy.startWhileDriving : TakeOverCopy.offerFirst)
    }

    func install(_ adoption: JobDriveAdoption) {
        agentDriveEnded = adoption.onEnded
        agentDriveHelpiiName = adoption.jobName
        pendingKind = .job
        pendingThreadID = adoption.threadID
    }

    /// Voice lines for a silent turn that called a take-over tool.
    public func silentTurnFallback(toolName: String, arguments: TakeoverJSONObject) {
        switch toolName {
        case Self.offerToolName:
            // An offer that started the drive (asking off) asked nothing, so nothing is said for it.
            if isDriving {
                spokeForSilentTurn = false
            } else if spokeForSilentTurn {
                spokeForSilentTurn = false
            } else {
                host?.speak(TakeOverCopy.offerFallback)
            }
        case Self.endToolName:
            guard let summary = arguments["summary"]?.stringValue?.nonEmptyTrimmed else { return }
            let sentence = summary.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? summary
            let line = sentence.trimmedForTakeOver + "."
            host?.speak(String(line.prefix(TakeOverConstants.endSummaryLineCharacterLimit)))
        default:
            break
        }
    }

    // MARK: Consent

    func showConsentCard(goal: String, line: String?) {
        deps.consentCard.show(
            goal: goal, line: line, accent: deps.accent(),
            onYes: { [weak self] in self?.consentAccepted(goal: goal) },
            onNo: { [weak self] in self?.decline(reason: "no_card") },
            onTimeout: { [weak self] in self?.decline(reason: "timed_out") })
    }

    private func consentAccepted(goal: String) {
        guard isOffered else { return }
        recordOfferAnswered("yes_card")
        pendingOrigin = "offer_card"
        startDrive(goal: goal)
    }

    /// Only meaningful while an offer is up.
    func decline(reason: String) {
        guard isOffered else { return }
        recordOfferAnswered(reason)
        deps.log("[take-over] declined")
        phase = .idle
        offeredThen = nil
        host?.sendBrainAppMessage(TakeOverCopy.declinedMessage)
    }
}
