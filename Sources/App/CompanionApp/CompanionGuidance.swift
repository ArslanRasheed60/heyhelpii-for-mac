import HelpiiModel
import CoreGraphics
import CursorMotionKit
import DrawingHost
import Foundation
import GuidanceKit
import AppCore
import SystemContext
import TakeoverKit
import VoiceKit

extension CompanionFeature: GuidanceHost {
    public var frontmostApplicationBundleIdentifier: String? { system.frontmostApplication().bundleID }
    public var ownBundleIdentifier: String? { system.ownBundleIdentifier }
    public var mouseLocation: CGPoint { system.mouseLocation() }
    public var isCanvasUp: Bool { canvas.isDrawingOnScreen }

    public func guidedTargetDidChange(_ target: GuidedClickTarget?) {
        flightRouter.route(target)
        // Arming a target takes down a highlight.
        if target != nil { environment.features.surfaces?.setAnnotationHighlight(globalRect: nil, label: nil, displayFrame: nil) }
        // The ring is the target's own radius, frame and element label, not the spoken line.
        environment.features.surfaces?.setGuidedTarget(
            id: target?.id, screenLocation: target?.screenLocation, radius: target?.radius ?? 0, elementFrame: target?.elementFrame, label: target?.elementLabel)
    }

    /// The target, then the canvas. The annotation overlay half serves the tag flow, which the voice lane doesn't use.
    public func clearGuidanceVisuals() {
        clearGuidedTargetSurface()
        environment.features.surfaces?.setAnnotationHold(held: nil, displayFrame: .some(nil))
        if canvas.liveDrawing != nil { canvas.clear(fade: true) }
    }

    func clearGuidedTargetSurface() {
        environment.features.surfaces?.setGuidedTarget(id: nil, screenLocation: nil, radius: 0, elementFrame: nil, label: nil)
    }

    public func retireCanvasForNextStep() { canvas.clear(fade: true) }

    /// The running response ends and its status label and stream bubble go, before the next request. No voice cut
    /// appears there, so a line being heard plays out.
    public func followUpDidBegin() {
        turnTask?.cancel()
        turnTask = nil
        canvas.cancelStream()
        state.beginTurn()
        cancelPendingStatusLabel()
        state.showsCursorBubble = false
        state.cursorBubbleText = ""
        machine.setVoiceState(.processing)
        state.voiceState = .processing
    }

    /// Each idle schedules the transient hide.
    public func followUpDidEnd(_ end: GuidedFollowUpEnd) {
        switch end {
        case .finished, .failed:
            setIdle()
        case .quiet, .unavailable:
            guard state.voiceState == .processing || state.voiceState == .responding else { return }
            setIdle()
        case .cancelled:
            return
        }
        surfaceEffects?.perform(VoicePressEffect.scheduleTransientHide)
    }

    public func addConversationNote(_ note: String) {
        pendingNotes.append(ContextNote(prefix: "[App]", body: note))
    }

    /// The log already holds the step.
    public func syncCompletedStep(_ text: String) {}

    public func allowsVisualAfterSpeechEnded() -> Bool { true }

    public func presentNextStep(_ response: GuidedNextStepResponse, for request: GuidedNextStepRequest) async {
        guard let reply = response.payload as? GuidedReply else { return }
        await presentGuidedReply(reply, round: request.context.followUpRound)
    }

    public func guidanceLog(_ line: String) { DrawingFlowLog.logger.notice("guide: \(line, privacy: .public)") }
    public func guidanceAnalytics(_ event: GuidanceAnalyticsEvent) {}

    /// Draws and speaks a reply already in hand: whole-program chunks, then the narrator, as a live turn does.
    func presentGuidedReply(_ reply: GuidedReply, round: Int) async {
        guard let program = reply.program else {
            speakWithoutCanvas(program: nil, text: reply.text, typed: false, answersInText: false)
            return
        }
        let generation = state.turnGeneration
        voiceExtras.turnProgramText = program
        driver.isAlive = { [weak self] in self?.state.isCurrent(turn: generation) ?? false }
        let opening = await driver.begin(DrawingTurnRequest(captures: reply.captures, modelIdentifier: reply.modelID))
        guard opening.opened else {
            speakWithoutCanvas(program: program, text: reply.text, typed: false, answersInText: false)
            return
        }
        let id = canvas.beginNarration()
        let chunks = AsyncThrowingStream<String, any Error> { continuation in
            continuation.yield(program)
            continuation.finish()
        }
        let driver = self.driver
        let programTask = Task { await driver.run(chunks: chunks) }
        driver.track(programTask: programTask)
        var request = CompanionTurnRequest(words: "", threadKey: currentThreadKey, isTyped: false)
        request.guidedRound = round
        let narrator = DrawingNarrator(canvas: canvas, driver: driver, voice: narrationVoice, time: system.driverTime, hooks: narratorHooks(request: request, drawing: reply.captures))
        let narration = Task { await narrator.run(id: id) }
        canvas.activeStreamTask = narration
        await narration.value
    }

    func noteReplyText(_ delta: String) {
        voiceExtras.turnReplyStreamed = true
        voiceExtras.turnProgramText += delta
    }

    var turnTaskLabel: String? { ProgramScans.taskLabels(in: voiceExtras.turnProgramText).first }

    func recordHeardLine(_ text: String) {
        let waits = ProgramScans.waitsForUser(voiceExtras.turnProgramText)
        if waits {
            guidance.recordStep(line: text, task: turnTaskLabel, fallbackTask: nil, countsAsStep: true)
        } else {
            guidance.recordSpokenLine(text)
        }
    }

    func requestGuidedNextStep(_ request: GuidedNextStepRequest) async throws -> GuidedNextStepResponse {
        guard let key = try environment.keys.currentKey() else { throw CancellationError() }
        let captures = await capture.captureAllOrEmpty(highResolution: false)
        var record = loadRecord(threadKey: currentThreadKey)
        var thread = record.thread
        // `fallbackQuery` speaks the tag grammar; the voice lane writes programs, so the wire payload carries the facts
        // and the words below ask for the next step.
        let front = system.frontmostApplication()
        let words = request.context.fallbackQuery
        thread.append(try VoiceTurnAssembler.assemble(VoiceTurnInput(
            words: words, screens: captures.map(Self.attachment), frontAppName: front.name, frontAppBundleID: front.bundleID, isScreenless: captures.isEmpty)))
        let model = try await resolveModel(key: key)
        let turnID = UUID().uuidString
        let threadKey = record.threadKey
        let result = try await turnRunner.run(
            configuration: voiceConfiguration(), model: model, key: key, thread: &thread,
            hooks: TurnHooks(execute: { [weak self] call in
                guard let self else { return ToolRunResult(content: ToolResults.cancelled, isError: true) }
                return await self.execute(call, threadKey: threadKey, turnID: turnID)
            }))
        record.thread = thread
        record.updatedAt = Date()
        try? environment.conversations.save(record)
        environment.approvals.endTurn(threadKey: threadKey, turnID: turnID)
        let program = ProgramExtractor.program(in: result.text, done: true)
        let beats = program.map { ProgramScans.spokenLines(in: $0).count } ?? (result.text.isEmpty ? 0 : 1)
        let visuals = program.map { ProgramScans.taskLabels(in: $0).count + (ProgramScans.waitsForUser($0) ? 1 : 0) } ?? 0
        return GuidedNextStepResponse(
            beats: beats, visuals: visuals, payload: GuidedReply(text: result.text, program: program, captures: captures.map(Self.drawingCapture), modelID: model.id))
    }
}

/// The reply as requested and not yet rendered.
struct GuidedReply: Sendable {
    var text: String
    var program: String?
    var captures: [DrawingCapture]
    var modelID: String
}

final class CompanionGuidedRequester: GuidedNextStepRequesting, @unchecked Sendable {
    private weak var owner: CompanionFeature?
    init(owner: CompanionFeature) { self.owner = owner }

    func realtimeNextStep(_ request: GuidedNextStepRequest) async throws -> GuidedNextStepResponse? { nil }

    func plainNextStep(_ request: GuidedNextStepRequest) async throws -> GuidedNextStepResponse {
        guard let owner = await owner else { throw CancellationError() }
        return try await owner.requestGuidedNextStep(request)
    }
}

struct CompanionGuidedSampling: GuidedScreenSampling {
    final class Owner: @unchecked Sendable {
        weak var value: CompanionFeature?
        var sampler: (any SettleSampling)?
        init(_ v: CompanionFeature) { value = v }
    }
    let owner: Owner
    init(owner: CompanionFeature) { self.owner = Owner(owner) }

    /// One sampler per wait. A failure takes the fallback delay.
    @MainActor func begin(around point: CGPoint) async throws {
        guard let composition = owner.value else { throw CancellationError() }
        owner.sampler = try await composition.capture.makeSampler(x: point.x, y: point.y)
    }

    @MainActor func sample(around point: CGPoint) async throws -> [UInt8] {
        guard let frame = try await owner.sampler?.sample() else { throw GuidedSampleUnavailable() }
        return frame.bytes
    }

    func difference(_ a: [UInt8], _ b: [UInt8]) -> Double { FrameComparison.diff(a, b) }
}
