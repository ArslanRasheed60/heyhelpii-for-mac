import Foundation

extension TakeOverController {
    // MARK: Starting

    /// Starts toward `goal`. No-op while already driving or with the host gone.
    func startDrive(goal: String) {
        guard !isDriving, let host else { return }

        if agentDriveEnded == nil, let adoption = host.approvedJobStep(matching: goal) {
            install(adoption)
        }

        driveKind = pendingKind ?? .user
        pendingKind = nil
        let identifier = UUID()
        driveIdentifier = identifier
        driveStartedAt = deps.clock.now
        hasHelpiiActedThisDrive = false
        userMousePauseCount = 0
        driveEnding = .finished
        stoppedShort = false

        driveThen = isJobStep ? nil : offeredThen
        offeredThen = nil
        deps.consentCard.dismiss(animated: true)
        phase = .driving(goal: goal, step: 0)
        endSummary = nil
        actionLog = []

        driveOrigin = pendingOrigin ?? "offer_card"
        pendingOrigin = nil
        driveThreadID = pendingThreadID
        pendingThreadID = nil
        driveTakenBackBy = nil
        deps.log("[take-over] begin: \(goal)")
        record("started", [
            "drive_id": .string(identifier.uuidString),
            "origin": .string(driveOrigin),
            "billing": .string(driveKind.rawValue),
            "is_job_step": .bool(isJobStep),
            "has_then": .bool(driveThen != nil),
        ])

        host.clearScreenDrawingForDrive()

        overlayStatus = TakeOverCopy.gettingStarted
        let screen = deps.screens.workScreen(targetBundleID: targetBundleID) ?? deps.screens.fallbackScreen
        deps.overlay.show(on: screen, accent: deps.accent(), status: overlayStatus)

        deps.chimes.play(.agentLaunch, volume: TakeOverConstants.launchChimeVolume)

        movesIgnoredUntil = deps.clock.now.addingTimeInterval(TakeOverConstants.movesIgnoredAfterStart)
        deps.inputMonitor.start { [weak self] kind, location in
            self?.handleUserInput(kind, at: location)
        }
        deps.actuator.shouldHalt = { [weak self] in
            guard let self else { return true }
            return !self.isDriving || self.driveIdentifier != identifier
        }
        let clock = deps.clock
        loopTask = Task { [weak self] in
            try? await clock.sleep(seconds: TakeOverConstants.firstCaptureDelay)
            guard !Task.isCancelled else { return }
            await self?.runFirstTurn(goal: goal)
        }
    }

    /// A job's approved step. Requires idle.
    public func startJobDrive(goal: String, jobName: String?, threadID: String?, onEnded: @escaping @MainActor (AgentDriveOutcome) -> Void) -> Bool {
        guard isIdle else {
            record("start_refused", ["reason": "busy", "origin": "job_step_approved"])
            return false
        }
        install(JobDriveAdoption(jobName: jobName, threadID: threadID, onEnded: onEnded))
        pendingOrigin = "job_step_approved"
        startDrive(goal: goal)
        if !isDriving { clearPendingDrive() }
        return isDriving
    }

    /// An app setup drive. Same guard as a job.
    public func startAppSetupDrive(goal: String, targetBundleID: String?, threadID: String?) -> Bool {
        guard isIdle else {
            record("start_refused", ["reason": "busy", "origin": "app_setup"])
            return false
        }
        pendingKind = .setup
        pendingOrigin = "app_setup"
        pendingThreadID = threadID
        self.targetBundleID = targetBundleID
        startDrive(goal: goal)
        if !isDriving { clearPendingDrive() }
        return isDriving
    }

    private func clearPendingDrive() {
        pendingKind = nil
        pendingOrigin = nil
        pendingThreadID = nil
        targetBundleID = nil
        agentDriveEnded = nil
        agentDriveHelpiiName = nil
    }

    // MARK: First turn

    /// Captures, sends the instruction, then finishes when the turn returns.
    private func runFirstTurn(goal: String) async {
        guard isDriving else { return }
        let captures = await deps.screens.captureAllScreens()
        guard isDriving else { return }
        guard let capture = pickCapture(from: captures) else {
            driveEnding = .couldNotSee
            finish(line: TakeOverCopy.cannotSeeScreen, chime: .agentDone)
            return
        }
        stepCapture = capture
        let instruction = TakeOverCopy.driveInstruction(goal: goal, jobName: agentDriveHelpiiName)
        await host?.runDriveTurn(instruction: instruction, capture: capture)
        guard isDriving else { return }
        if driveEnding == .failed {
            finish(line: stoppedShort ? TakeOverCopy.stoppedShort : TakeOverCopy.lostConnection, chime: .agentClose)
        } else {
            finish(line: nil, chime: .agentDone)
        }
    }

    /// Chooses the capture and moves the overlay if the work moved screens.
    func pickCapture(from captures: [DriveScreenCapture]) -> DriveScreenCapture? {
        let previous = stepCapture
        let work = deps.screens.workScreen(targetBundleID: targetBundleID)
        guard let capture = selectDriveCapture(
            from: captures, workScreenFrame: work?.frame, previous: previous, mouseLocation: deps.screens.mouseLocation)
        else { return nil }
        if let previous, previous.frame != capture.frame {
            deps.log(TakeOverCopy.workMovedLog)
            let screen = work?.frame == capture.frame ? work : DriveScreen(frame: capture.frame)
            deps.overlay.show(on: screen, accent: deps.accent(), status: overlayStatus)
        }
        return capture
    }

    // MARK: Ending

    /// Chime, teardown, then the line.
    func finish(line: String?, chime: TakeOverChime) {
        guard isDriving else { return }
        deps.log("[take-over] finished")
        deps.chimes.play(chime, volume: TakeOverConstants.finishChimeVolume)
        teardown()
        if let line {
            host?.stopVoiceOutput()  // Then the line.
            host?.speak(line)
        }
    }

    /// The hosted plan ran out. Kept so paths stay parallel.
    public func outOfAgentMessages() {
        guard isDriving else { return }
        driveEnding = .outOfAgentMessages
        finish(line: TakeOverCopy.outOfMessages, chime: .agentClose)
    }

    /// A safety notice stops the drive.
    public func stopForSafetyChecks(_ checks: [ComputerSafetyCheck]) {
        guard isDriving else { return }
        let reason = checks.first?.message?.nonEmptyTrimmed ?? TakeOverCopy.defaultSafetyReason
        deps.log("[take-over] safety check: \(reason)")
        driveEnding = .safetyStop
        finish(
            line: TakeOverCopy.safetyStopLine(reason: String(reason.prefix(TakeOverConstants.safetyReasonCharacterLimit))),
            chime: .agentClose)
    }

    /// Exact order from. Hosted steps (refund, credit refresh) are omitted.
    func teardown() {
        let stepCount: Int
        if case .driving(_, let step) = phase { stepCount = step } else { stepCount = 0 }
        deps.actuator.releaseHeldMouse()

        lastTakeOverEndedAt = deps.clock.now
        loopTask?.cancel()
        loopTask = nil
        phase = .idle
        stepCapture = nil
        targetBundleID = nil

        resetMovementState()
        deps.overlay.hide(animated: true)

        host?.restoreCompanionAfterDrive()

        let ending = driveEnding
        let duration = driveStartedAt.map { deps.clock.now.timeIntervalSince($0) } ?? 0
        var properties: TakeoverJSONObject = [
            "drive_id": .string(driveIdentifier?.uuidString ?? ""),
            "origin": .string(driveOrigin),
            "billing": .string(driveKind.rawValue),
            "outcome": .string(ending.analyticsName),
            "duration_seconds": .number(duration),
            "action_count": .number(Double(actionLog.count)),
            "step_count": .number(Double(stepCount)),
            "brain_called_end": .bool(endSummary != nil),
            "is_job_step": .bool(isJobStep),
            "early_refund_requested": false,
            "mouse_pauses": .number(Double(userMousePauseCount)),
        ]
        if let takenBackBy = driveTakenBackBy {
            properties["taken_back_by"] = .string(takenBackBy.rawValue)
        }
        record("ended", properties)

        let summary = endSummary
        let actions = actionLog
        let ended = agentDriveEnded
        let then = driveThen
        driveKind = .user
        agentDriveEnded = nil
        agentDriveHelpiiName = nil
        driveThen = nil
        driveIdentifier = nil
        driveStartedAt = nil
        actuatingUntil = nil
        movesIgnoredUntil = nil
        driveThreadID = nil
        ended?(AgentDriveOutcome(ending: ending, summary: summary, actions: actions))

        if ending == .finished, let then, !then.isEmpty {
            let trimmedSummary = summary?.nonEmptyTrimmed
            let message = TakeOverCopy.screenStepDoneMessage(summary: trimmedSummary, then: then)
            Task { [weak self] in
                self?.host?.sendBrainAppMessage(message)
            }
        }
    }
}
