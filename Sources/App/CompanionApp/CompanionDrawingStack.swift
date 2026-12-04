import AppKit
import HelpiiModel
import HelpiiSound
import CursorMotionKit
import DictationKit
import Drawing3DStage
import DrawingHost
import DrawingPacing
import DrawingPen
import DrawingProgram
import DrawingRender
import Foundation
import GuidanceKit
import AppCore
import SystemContext

extension CompanionFeature {
    func canvasLayers() -> [CALayer] {
        [painter?.stageLayer, pen?.layers.container, caption.layer].compactMap { $0 }
    }

    func makeEngine() -> (any CanvasEngine)? {
        if let engine { return engine }
        // The engine is loaded at the first drawing; if it does not load, the canvas logs that nothing is drawn and the
        // stream does not open. Nothing is kept, so the next drawing tries again.
        guard DrawingEngineLoad.check(log: { DrawingFlowLog.logger.notice("\($0, privacy: .public)") }) else { return nil }
        let clock = drawingClock
        let painter = CanvasPainter(textShaper: shaper, scheduler: system.renderScheduler, now: { clock.now() }, reduceMotion: system.reduceMotion)
        self.painter = painter
        painter.photoImageProvider = photoProvider.map { provider in { query, done in provider.image(for: query, completion: done) } }
        if let source = penSource {
            let pen = PenCursorController(
                environment: .init(
                    scheduler: system.cursorScheduler, reduceMotion: system.reduceMotion, handoff: source.penHandoff,
                    publishFollowerStroke: { [weak source] message in MainActor.assumeIsolated { source?.publishFollowerStroke(message) } }))
            self.pen = pen
        }
        let stage = Stage3DAdapter(now: { clock.now() })
        driver.isPainterSettled = { [weak stage] in stage?.isSettled ?? true }
        stage.onStageCreated = { [weak self] model, host in self?.canvasSurfaces.stageCreated(model: model, host: host) }
        stage.onStageGone = { [weak self] model, _ in self?.canvasSurfaces.stageGone(model: model) }
        if let registry = stageRegistry {
            stage.makeHost = { model, ppu in registry.makeHost(model, ppu) }
            stage.warmUp = { registry.warmUp() }
        }
        self.stage = stage
        let defaults = environment.defaults
        let sound = DrawingSoundDirector(
            player: system.soundPlayer,
            preferences: {
                DrawingSoundPreferences(
                    soundsValue: defaults.object(forKey: DrawingSoundPreferences.soundsKey) as? Bool,
                    penSoundsValue: defaults.object(forKey: DrawingSoundPreferences.penSoundsKey) as? Bool)
            },
            drawingClock: { .init(now: clock.now(), isPaused: clock.isPaused) })
        soundDirector = sound
        let engine = ProgramCanvasEngine(
            environment: .init(
                clock: clock, painter: painter, pen: pen, sound: sound, stage3D: stage, preferences: HostPreferences(defaults: defaults), textMeasure: shaper, log: { DrawingFlowLog.logger.notice("\($0, privacy: .public)") }))
        self.engine = engine
        return engine
    }

    /// `noteUserActed`: wait, recapture, compare at the acted threshold. Nil is unknown.
    func screenChanged(since drawing: DrawingCapture, time: any DriverTime) async -> Bool? {
        guard let before = drawing.imageData else { return nil }
        await time.sleep(SettleFallback.drawingNoteUserActed)
        let captures = await capture.captureAllOrEmpty(highResolution: false)
        guard let after = captures.first(where: { $0.displayFrame == drawing.displayFrame }) else { return nil }
        return !FrameComparison.isSameFrame(threshold: FrameComparison.drawingActedThreshold, jpegA: before, jpegB: after.imageData)
    }

    func runActions(_ actions: [ProgramAction], round: Int) async -> Bool {
        var armed = false
        for action in actions {
            let lines = driver.state.lines
            switch action.role {
            case "link":
                // An invisible hit area over the words, opened only by a click. http(s) with a host.
                if let url = DrawingActionLine.webURL(action.text) { canvasSurfaces.linkHeard(mark: action.i, url: url) }
            case "type":
                if let text = action.text, !text.isEmpty { await typeFromDrawing(text, action: action) }
            case "copy":
                if let text = action.text, !text.isEmpty {
                    if copyToClipboard(text) {
                        shellHooks.drawingTextDelivered?(text, nil, true)
                    } else {
                        drawingActionLines.append(DrawingActionLine.copyFailed)
                    }
                }
            case "button":
                canvasSurfaces.buttonHeard(mark: action.i, beat: action.line, payload: action.text)
            case "open":
                if let text = action.text, !text.isEmpty { await openFromDrawing(text, action: action) }
            case "target", "hover":
                guard let capture = driver.state.capture else { continue }
                // The line count can grow during the wait, so it is read after.
                await waitForBeat(action.line, upTo: GuidanceConstants.beatClickTargetWait)
                let decision = GuidedBeatTargetGate.decide(beatIndex: action.line, beatCount: driver.state.lines.count, screenIsStale: canvas.isStale)
                guard decision == .arm else {
                    canvasSurfaces.log("target in beat \(action.line + 1) of \(driver.state.lines.count) not armed: \(decision)")
                    continue
                }
                // x, y, width, height. pieces:188-199, native:590.
                var box = action.box.flatMap { $0.count >= 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
                let mapping = GuidedCoordinateMapping(
                    imageSize: CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels), displayFrame: capture.displayFrame)
                if let modelBox = box {
                    let snap = await snapped(box: modelBox, label: action.label, mapping: mapping)
                    box = snap.box
                    if let line = snap.log { canvasSurfaces.log(line) }
                }
                let line = lines.indices.contains(action.line) ? lines[action.line] : nil
                // The setters are named by accessor order next to the `$` getters.
                environment.features.surfaces?.setAnnotationHold(held: true, displayFrame: .some(capture.displayFrame))
                let request = GuidedTargetRequest(
                    modelPoint: CGPoint(x: action.x, y: action.y), modelRadius: action.r > 0 ? action.r : 74, modelBox: box, label: action.label,
                    spokenInstruction: line, isHover: action.role == "hover", followUpRound: round, mapping: mapping, source: .screenDrawing)
                if guidance.armFromDrawing(request, line: line, task: turnTaskLabel ?? action.text) { armed = true }
            case "handoff":
                let started = await canvasSurfaces.startHandOff(payloadText: action.text)
                if let reason = started, DrawingActionLine.handOffNeverTried.contains(reason) {
                    canvasSurfaces.log("handOff in beat \(action.line + 1) not started: \(reason)")
                    drawingActionLines.append(DrawingActionLine.handOffNotStarted)
                } else if let reason = started {
                    canvasSurfaces.log("handOff not started: \(reason)")  // Which said its own line
                }
            case "tourjob", "tourtuck", "tourasks", "tournotch", "tourfade":
                shellHooks.tourMark?(action.role, action.text)
            default:
                break  // Plain pointing marks are drawn; nothing waits on them.
            }
        }
        return armed
    }

    /// At the mark's point, on the capture the drawing was made from. Typed says nothing; the clipboard and every
    /// refusal say their line.
    private func typeFromDrawing(_ text: String, action: ProgramAction) async {
        canvasSurfaces.log("typeText in beat \(action.line + 1) (\(text.count) chars)")
        // Typing into another app is an external action.
        let decision = await environment.approvals.request(
            ApprovalRequest(kind: .desktopAction, title: "Type this into the front app", payload: text, threadKey: currentThreadKey, turnID: currentTurnID))
        guard decision != .decline else {
            addDrawingNote("They declined, so this was not typed: \(text)")
            return
        }
        let capture = driver.state.capture.map {
            DictationScreenCapture(
                imageWidth: Double($0.screenshotWidthInPixels), imageHeight: Double($0.screenshotHeightInPixels), displayWidth: $0.displayFrame.width,
                displayHeight: $0.displayFrame.height, frame: $0.displayFrame)
        }
        switch dictation.deliverTyped(text, imagePoint: CGPoint(x: action.x, y: action.y), capture: capture) {
        case .typed:
            shellHooks.drawingTextDelivered?(text, system.frontmostApplication().name, false)  // With the front app's name, flag 0
        case .copiedToClipboard:
            shellHooks.drawingTextDelivered?(text, nil, true)  // flag 1
            drawingActionLines.append(DrawingActionLine.leftOnClipboard)
        default: drawingActionLines.append(DrawingActionLine.unsafeField)
        }
    }

    private func openFromDrawing(_ text: String, action: ProgramAction) async {
        guard let url = DrawingActionLine.webURL(text) else {
            canvasSurfaces.log("openPage in beat \(action.line + 1): refused \(text.prefix(80))")
            drawingActionLines.append(DrawingActionLine.openRefused)
            return
        }
        canvasSurfaces.log("openPage in beat \(action.line + 1): \(url.host ?? "")")
        let decision = await environment.approvals.request(
            ApprovalRequest(kind: .externalTool, title: "Open this page", payload: url.absoluteString, threadKey: currentThreadKey, turnID: currentTurnID))
        guard decision != .decline else {
            addDrawingNote("They declined, so this page did not open: \(url.absoluteString)")
            return
        }
        if !system.openURL(url) { drawingActionLines.append(DrawingActionLine.openRefused) }
    }

    /// `setString(_:forType:)`'s answer where the system gives one.
    func copyToClipboard(_ text: String) -> Bool {
        if let copy = system.copyText { return copy(text) }
        system.writeClipboard(text)
        return true
    }

    /// The lines a beat's actions left.
    func flushDrawingActionLines(typed: Bool) {
        guard !drawingActionLines.isEmpty else { return }
        let lines = drawingActionLines
        drawingActionLines = []
        pendingNotes.append(ContextNote(prefix: "[App]", body: "Once your answer had been spoken, this failed: \(lines.joined(separator: "; ")). They have already been told."))
        let spoken = lines.joined(separator: " ")
        if typed {
            appendTypedAnswerText(spoken)
        } else {
            say(spoken)
        }
    }

    func noteToolForDrawing(_ name: String) {
        if name == "web_search" { driver.state.isSearchingTheWeb = true }
    }

    /// Up to 1.15 s, every 40 ms, before the picture of the drawing is taken.
    func waitForPainterSettled() async {
        var waited = 0.0
        while waited < NarrationTiming.continuationSettleWait, !driver.isPainterSettled(), !Task.isCancelled {
            await system.driverTime.sleep(NarrationTiming.poll)
            waited += NarrationTiming.poll
        }
    }
}

/// Fixed lines spoken after drawing actions, and the reasons that mean a hand-off was never tried.
enum DrawingActionLine {
    static let leftOnClipboard = "That field wouldn't take it, so I copied it for you. Press Command V to paste."
    static let unsafeField = "I left that field empty because typing there didn't look safe."
    static let copyFailed = "Copying to the clipboard failed, so ask again if you still want the text."
    static let openRefused = "That page wouldn't open. Ask again and I'll find a different link."
    static let handOffNotStarted = "No job got started for that. Ask again and I'll set one up."
    /// Reasons that never reached a dispatcher, unlike a tool that answered.
    static let handOffUnreadable = "unreadable payload"
    static let handOffNoDispatcher = "no dispatcher"
    static let handOffNeverTried: Set<String> = [handOffUnreadable, handOffNoDispatcher]

    /// Scheme lowercased: http or https, and a host.
    static func webURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }
}
