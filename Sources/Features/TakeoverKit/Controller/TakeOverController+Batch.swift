import CoreGraphics
import Foundation

extension TakeOverController {
    /// Runs a call, or stops the drive when the call carries a safety notice.
    public func runCall(_ call: ComputerCall, audioBaseline: Int) async -> DriveScreenCapture? {
        if !call.pendingSafetyChecks.isEmpty {
            stopForSafetyChecks(call.pendingSafetyChecks)
            return nil
        }
        return await runCalls(call.actions, audioBaseline: audioBaseline)
    }

    /// One group of actions, returning a fresh capture for the model. Results for this batch are in `lastCallResults`.
    public func runCalls(_ actions: [TakeoverJSONObject], audioBaseline: Int) async -> DriveScreenCapture? {
        lastCallResults = []
        guard isDriving, host != nil, let capture = stepCapture else { return nil }

        if ComputerBatch.isAllReadOnly(actions) {
            deps.log("[take-over] look: \(actions.count) read-only action(s)")
            for action in actions {
                guard isDriving else { return nil }
                await runAction(action, capture: capture)
            }
            guard isDriving else { return nil }
            return await recapture()
        }

        incrementStep()
        if case .driving(_, let step) = phase { deps.log("[take-over] step \(step): \(actions.count) action(s)") }
        await waitForNarration(baseline: audioBaseline)
        await waitForHandsOff()

        var fresh: DriveScreenCapture?
        if isDriving {
            actuatingUntil = deps.clock.now.addingTimeInterval(TakeOverConstants.actuatingWindowDuringBatch)
            hasHelpiiActedThisDrive = true
            deps.overlay.setActing(true)
            for action in actions {
                guard isDriving else { break }
                await runAction(action, capture: capture)
            }
            if isDriving {
                await deps.settleWaiter.waitForScreenToSettle(
                    around: deps.screens.mouseLocation, minimumDelay: TakeOverConstants.settleMinimum)
                if isDriving {
                    fresh = await recapture()
                }
            }
        }
        finishActing()
        deps.log("[take-over] step done: \(actionLog.count) action(s) so far, screen \(fresh == nil ? "not " : "")recaptured")
        return fresh
    }

    private func incrementStep() {
        if case .driving(let goal, let step) = phase {
            phase = .driving(goal: goal, step: step + 1)
        }
    }

    /// Lets the spoken line begin before the mouse moves.
    private func waitForNarration(baseline: Int) async {
        let deadline = deps.clock.now.addingTimeInterval(TakeOverConstants.narrationWait)
        while isDriving, deps.clock.now < deadline, (host?.audioPlaybackBeganCount ?? 0) <= baseline {
            guard (try? await deps.clock.sleep(seconds: TakeOverConstants.narrationPoll)) != nil else { return }
        }
    }

    /// Waits for the mouse to rest for 1.0 s, giving up with a take-back after 8.0 s.
    private func waitForHandsOff() async {
        let started = deps.clock.now
        while isDriving {
            guard let lastMove = tracker.lastUserMoveAt,
                deps.clock.now.timeIntervalSince(lastMove) < TakeOverConstants.handsOffQuiet
            else { return }
            guard deps.clock.now.timeIntervalSince(started) < TakeOverConstants.handsOffGiveUp else {
                takeBack(.mouseMove)
                return
            }
            guard (try? await deps.clock.sleep(seconds: TakeOverConstants.handsOffPoll)) != nil else { return }
        }
    }

    /// Every exit path of an acting batch.
    private func finishActing() {
        actuatingUntil = deps.clock.now.addingTimeInterval(TakeOverConstants.actuatingWindowAfterBatch)
        tracker.forgetRunAfterBatch()
        deps.overlay.setActing(false)
    }

    private func recapture() async -> DriveScreenCapture? {
        let captures = await deps.screens.captureAllScreens()
        guard isDriving, let capture = pickCapture(from: captures) else { return nil }
        stepCapture = capture
        return capture
    }

    // MARK: Dispatch

    /// The dispatcher. Every action is followed by a 120 ms pause.
    private func runAction(_ action: TakeoverJSONObject, capture: DriveScreenCapture) async {
        if let kind = ComputerActionKind(action: action) {
            await perform(kind, action: action, capture: capture)
        }
        try? await deps.clock.sleep(seconds: TakeOverConstants.afterActionPause)
    }

    private func mappedPoint(_ action: TakeoverJSONObject, mapper: ScreenshotCoordinateMapper) -> CGPoint? {
        guard let x = action[ComputerActionKey.x]?.doubleValue, let y = action[ComputerActionKey.y]?.doubleValue else {
            return nil
        }
        return mapper.coreGraphicsPoint(imageX: x, imageY: y)
    }

    private func normalizedKeys(_ action: TakeoverJSONObject) -> [String] {
        (action[ComputerActionKey.keys]?.arrayValue ?? []).compactMap(\.stringValue).map(ComputerKeyNormalizer.normalize)
    }

    private func perform(_ kind: ComputerActionKind, action: TakeoverJSONObject, capture: DriveScreenCapture) async {
        let actuator = deps.actuator
        let mapper = ScreenshotCoordinateMapper(capture: capture, primaryScreenHeight: deps.screens.primaryScreenHeight)
        let point = mappedPoint(action, mapper: mapper)

        switch kind {
        case .click, .doubleClick, .tripleClick:
            let target: CGPoint
            if let point {
                await actuator.move(to: point)
                target = point
            } else {
                target = actuator.pointerLocation
            }
            guard isDriving else { return }
            let flags = ComputerKeyNormalizer.clickFlags(from: (action[ComputerActionKey.keys]?.arrayValue ?? []).compactMap(\.stringValue))
            await actuator.click(
                at: target, button: ComputerBatch.button(named: action[ComputerActionKey.button]?.stringValue),
                count: kind.clickCount ?? 1, flags: flags)
            let x = Int(action[ComputerActionKey.x]?.doubleValue ?? 0)
            let y = Int(action[ComputerActionKey.y]?.doubleValue ?? 0)
            actionLog.append("\(kind.rawValue.replacingOccurrences(of: "_", with: " ")) at \(x),\(y)")

        case .move:
            guard let point else { return }
            await actuator.move(to: point)

        case .drag:
            let path = (action[ComputerActionKey.path]?.arrayValue ?? [])
                .compactMap(\.objectValue)
                .compactMap { mappedPoint($0, mapper: mapper) }
            guard path.count >= 2, let first = path.first else { return }
            await actuator.move(to: first)
            guard isDriving else { return }
            await actuator.drag(path: path)
            actionLog.append("drag")

        case .scroll:
            if let point {
                await actuator.move(to: point, duration: TakeOverConstants.preScrollMoveDuration)
            }
            await actuator.scroll(ticks: ComputerBatch.scrollTicks(scrollY: action[ComputerActionKey.scrollY]?.doubleValue ?? 0))
            actionLog.append("scroll")

        case .type:
            guard let text = action[ComputerActionKey.text]?.stringValue, !text.isEmpty else { return }
            await actuator.type(text)
            actionLog.append("typed \"\(text.prefix(TakeOverConstants.typedLogCharacterLimit))\"")

        case .keypress:
            let joined = normalizedKeys(action).joined(separator: "+")
            if !joined.isEmpty, await actuator.press(combo: joined) {
                actionLog.append("pressed \(joined)")
            } else {
                appendResult(for: action, text: TakeOverCopy.unknownKeyPressed(joined), isError: true)
            }

        case .wait:
            try? await deps.clock.sleep(seconds: TakeOverConstants.waitActionDuration)

        case .mouseDown:
            actuator.setMouseHeld(true)
            actionLog.append("mouse down")

        case .mouseUp:
            actuator.setMouseHeld(false)
            actionLog.append("mouse up")

        case .holdKey:
            let keys = normalizedKeys(action)
            let seconds = action[ComputerActionKey.seconds]?.doubleValue ?? TakeOverConstants.holdKeyDefaultSeconds
            let joined = keys.joined(separator: "+")
            if await actuator.hold(keys: keys, seconds: seconds) {
                actionLog.append("held \(joined)")
            } else {
                appendResult(for: action, text: TakeOverCopy.unknownKeyHeld(joined), isError: true)
            }

        case .cursorPosition:
            let imagePoint = mapper.imagePoint(coreGraphics: actuator.pointerLocation)
            let text = ComputerBatch.cursorPositionText(imagePoint: imagePoint, isOnScreen: mapper.containsImagePoint(imagePoint))
            appendResult(for: action, text: text)

        case .zoom:
            let region = (action[ComputerActionKey.region]?.arrayValue ?? []).compactMap(\.doubleValue)
            guard let rect = mapper.displayRect(region: region) else {
                appendResult(for: action, text: TakeOverCopy.zoomNeedsRegion, isError: true)
                return
            }
            do {
                let data = try await deps.screens.captureZoom(region: rect, of: capture)
                appendResult(for: action, imageURL: TakeOverCopy.zoomImagePrefix + data.base64EncodedString())
            } catch {
                appendResult(for: action, text: TakeOverCopy.zoomFailed(error.localizedDescription), isError: true)
            }

        case .screenshot:
            break
        }
    }

    /// One result per call index. Actions without an index have nowhere to report.
    private func appendResult(for action: TakeoverJSONObject, text: String? = nil, imageURL: String? = nil, isError: Bool = false) {
        guard let index = action[ComputerActionKey.claudeCallIndex]?.intValue ?? action[ComputerActionKey.callIndex]?.intValue,
            !lastCallResults.contains(where: { $0.callIndex == index })
        else { return }
        lastCallResults.append(ComputerCallResult(callIndex: index, text: text, imageURL: imageURL, isError: isError))
    }
}
