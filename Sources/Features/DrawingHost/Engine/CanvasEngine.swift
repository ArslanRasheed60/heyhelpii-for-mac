import Drawing3DKernel
import HelpiiSound
import CoreGraphics
import CursorMotionKit
import DrawingMarks
import DrawingPacing
import DrawingPen
import DrawingProgram
import DrawingRender
import Foundation
import QuartzCore

extension PaintedSchedule: PaintScheduling {}

/// What `DrawingCanvas` asks of the engine: the wrappers of. A fake stands in for tests of the lifecycle.
@MainActor public protocol CanvasEngine: AnyObject {
    var stageLayer: CALayer { get }
    var stageHeight: CGFloat { get }
    @discardableResult
    func beginStream(width: Double, scale: Double, w: Int, h: Int, imageData: Data?, hidesLoneSources: Bool) -> Bool
    func feed(code: String, done: Bool) -> DrawingPacing.ProgramAnalysis?
    @discardableResult func line(_ k: Int) -> Bool
    func lineLength(_ k: Int, seconds: Double)
    func finish()
    func continueStream() -> ContinuationResult?
    func dropPointing() -> DropPointingResult?
    func clear()
    func fadeOut(duration: Double)
    func playPageClear()
    /// C: `__hideLoneSources` follows the canvas field on every feed.
    func setHidesLoneSources(_ hides: Bool)
    var onButtonReady: ((Double, Int) -> Void)? { get set }
}

public extension CanvasEngine {
    func setHidesLoneSources(_ hides: Bool) {}
}

private final class LoneSourcesFlag: @unchecked Sendable {
    var hides = false
}

/// The engine: `DrawingProgramSession` paced, `DrawingBoard` deciding what to paint, `CanvasPainter` painting, plus
/// sounds and the pen.
@MainActor public final class ProgramCanvasEngine: CanvasEngine {
    public struct Environment {
        public var clock: HostClock
        public var painter: CanvasPainter
        public var pen: PenCursorController?
        public var sound: DrawingSoundDirector?
        public var stage3D: Stage3DAdapter?
        public var preferences: HostPreferences
        public var textMeasure: any TextMeasuring
        public var log: (String) -> Void

        public init(clock: HostClock, painter: CanvasPainter, pen: PenCursorController? = nil, sound: DrawingSoundDirector? = nil,
                    stage3D: Stage3DAdapter? = nil, preferences: HostPreferences = HostPreferences(),
                    textMeasure: any TextMeasuring = CoreTextShaper(), log: @escaping (String) -> Void = { _ in }) {
            self.clock = clock
            self.painter = painter
            self.pen = pen
            self.sound = sound
            self.stage3D = stage3D
            self.preferences = preferences
            self.textMeasure = textMeasure
            self.log = log
        }
    }

    /// The session's hooks are `@Sendable` closures but only ever run inside this engine's calls, on the main actor.
    private final class EditBridge: @unchecked Sendable {
        var perform: ((PacedMark, Int, Double, Double) -> DrawingSession.EditOutcome)?
        var arrive: ((Int) -> Mark?)?
        var place: ((Int, Double, Double) -> PlacedInterval?)?
    }

    public var onButtonReady: ((Double, Int) -> Void)?
    public var onCaption: ((SubtitleCaption?) -> Void)?
    public var stageLayer: CALayer { environment.painter.stageLayer }
    public var stageHeight: CGFloat { environment.painter.stageLayer.bounds.height }

    private let environment: Environment
    private let bridge = EditBridge()
    private var program: DrawingProgramSession?
    private(set) var board: DrawingBoard?
    /// Held apart from `program`: an edit hook reads it while the session is mid-mutation.
    private var ledger: ProgramLedger?
    /// What the session's hooks already drew during a release, waiting for its paint.
    private var pendingDraws: [Int: DrawResult] = [:]
    /// Session time is the clock less this; the board's time and `landsAt` are session time.
    private var sessionOrigin = 0.0
    private var tickToken: Int?
    private var builtShapes = 0
    public private(set) var releasedIndices: Set<Int> = []

    public init(environment: Environment) {
        self.environment = environment
        let painter = environment.painter
        painter.now = { [clock = environment.clock] in clock.now() }
        painter.stage3D = environment.stage3D
        painter.onPenStrokes = { [pen = environment.pen, weak painter] strokes in
            guard let painter else { return }
            pen?.register(pointsPerUnit: painter.metrics.pointsPerUnit, strokes: strokes)
        }
        painter.onMarkTimings = { [sound = environment.sound, weak painter] timings in
            guard let sound, let painter else { return }
            sound.marksPainted(timings.map(Self.soundTiming), pointsPerUnit: painter.metrics.pointsPerUnit)
        }
        bridge.perform = { [weak self] mark, index, delay, pace in
            MainActor.assumeIsolated { self?.performEdit(index: index, pace: pace) ?? .init(took: 0) }
        }
        bridge.arrive = { [weak self] index in
            MainActor.assumeIsolated {
                self?.syncBoard()
                return self?.board?.mark(index)
            }
        }
        bridge.place = { [weak self] index, time, pace in
            MainActor.assumeIsolated { self?.drawAtRelease(index: index, time: time, pace: pace) }
        }
    }

    private static func soundTiming(_ timing: MarkPaintTiming) -> PaintedMarkTiming {
        PaintedMarkTiming(
            markIndex: timing.mark, beginTime: timing.beginTime, endTime: timing.endTime,
            strokes: timing.penStrokes.map { stroke in
                PaintedPenStroke(
                    points: stroke.points.map { SoundPoint(x: $0.x, y: $0.y) }, beginTime: stroke.beginTime, duration: stroke.duration,
                    timing: UnitBezierTiming(x1: stroke.timing.x1, y1: stroke.timing.y1, x2: stroke.timing.x2, y2: stroke.timing.y2))
            })
    }

    // MARK: Bridge

    private var loneSources: LoneSourcesFlag?

    public func beginStream(width: Double, scale: Double, w: Int, h: Int, imageData: Data?, hidesLoneSources: Bool) -> Bool {
        environment.stage3D?.warmUp?()
        environment.sound?.clear()
        environment.sound?.beginStream()
        cancelTick()
        environment.painter.reset()
        environment.stage3D?.reset()
        environment.painter.configure(canvasWidth: Double(w), canvasHeight: Double(h), pointsWidth: width, backing: scale)
        pendingDraws = [:]
        releasedIndices = []
        builtShapes = 0

        let preferences = environment.preferences
        var host = CanvasHost(
            screen: ScreenshotDecoder.decode(imageData, width: w, height: h),
            figuresFloat: { preferences.figuresFloat },
            hidesLoneSources: hidesLoneSources,
            textMeasure: environment.textMeasure)
        let loneSources = LoneSourcesFlag()
        loneSources.hides = hidesLoneSources
        self.loneSources = loneSources
        host.hidesLoneSourcesNow = { loneSources.hides }
        let perform = bridge
        let hooks = DrawingSession.Hooks(
            // `Layout.add`: the session paces and flies the mark the board laid out.
            layoutMark: { mark, index in perform.arrive?(index).map(PacedMarkMapping.pacedMark(for:)) ?? mark },
            // `planMark`: resolved against the parts as the edit arrives.
            planEdit: { _, index in perform.arrive?(index)?.estimate },
            performEdit: { mark, index, delay, pace in
                perform.perform?(mark, index, delay, pace) ?? .init(took: 0)
            },
            placeMark: { _, index, time, pace in perform.place?(index, time, pace) })
        var session = DrawingProgramSession(clock: environment.clock, host: host, hooks: hooks)
        let ink = preferences.inkHex
        let opened = session.beginStream(StreamOptions(w: Double(w), h: Double(h), width: width, subtitles: false, ink: ink))
        sessionOrigin = session.session.timeOrigin ?? environment.clock.now()
        program = session
        ledger = session.ledger
        board = DrawingBoard(
            config: CanvasConfig(width: Double(w), height: Double(h), displayWidth: width, ink: ink), host: host, pen: .screen, surface: .none)
        environment.stage3D?.canvasLayer = environment.painter.canvasLayer
        environment.stage3D?.configure(canvas: CGSize(width: w, height: h), pointsPerUnit: environment.painter.metrics.pointsPerUnit, backing: scale)
        environment.stage3D?.tickProvider = { [weak self] stage, ticks, dt in
            self?.program?.tick3d(stage: stage, ticks: ticks.map { TickEntry(id: $0.0, seconds: $0.1) }, dt: dt)
        }
        drain()
        return opened
    }

    public func feed(code: String, done: Bool) -> DrawingPacing.ProgramAnalysis? {
        guard program != nil else { return nil }
        let analysis = program?.feed(code: code, done: done)
        syncBoard()
        drain()
        return analysis
    }

    @discardableResult public func line(_ k: Int) -> Bool {
        defer { drain() }
        return program?.session.line(k) ?? false
    }

    public func lineLength(_ k: Int, seconds: Double) {
        program?.session.lineLength(k, seconds)
        drain()
    }

    public func finish() {
        program?.session.finish()
        drain()
    }

    /// A rebased program cannot shrink the board, which would misalign indices; then nil, so the next drawing starts fresh.
    public func continueStream() -> ContinuationResult? {
        guard let result = program?.session.continueStream(subtitles: false), var board else { return nil }
        syncBoard()
        board = self.board ?? board
        guard result.start >= board.marks.count else {
            environment.log("continueStream: program rebased to \(result.start) marks under \(board.marks.count)")
            return nil
        }
        let released = Set(result.releasedIndices)
        board.dropUnreleased(keep: result.keep, upTo: result.start) { released.contains($0) }
        self.board = board
        environment.stage3D?.holdAllStillIfNeeded(hasCode: !result.code.isEmpty)
        drain()
        return result
    }

    // MARK: Card handles. `CanvasSurfaces` owners move and zoom cards through here, so the board and the painter stay in step.

    /// The board's cards, as the handles read them.
    public var cards: [DrawingCard] { board?.cards ?? [] }

    public func mark(at index: Int) -> Mark? { board?.mark(index) }

    public func drawnBox(at index: Int) -> CGRect? {
        guard let edges = board?.box(index), edges.x1 > edges.x0, edges.y1 > edges.y0 else { return nil }
        return CGRect(x: edges.x0, y: edges.y0, width: edges.x1 - edges.x0, height: edges.y1 - edges.y0)
    }

    public func setHidesLoneSources(_ hides: Bool) { loneSources?.hides = hides }

    /// Nil with no board.
    public func buttonSpot(box: Box, gap: Double, avoid: [Box]) -> Box? { board?.buttonSpot(box: box, gap: gap, avoid: avoid) }

    /// A dragged card lands. Returns how many marks moved.
    @discardableResult public func moveCard(marks: [Int], dx: Double, dy: Double) -> Int {
        guard let result = board?.moveCard(marks: marks, dx: dx, dy: dy) else { return 0 }
        applyMotions(result.motions)
        noteLiveBoxes(marks)
        return result.moved
    }

    /// Nil puts the card back. host.
    @discardableResult public func zoomCard(marks: [Int], to transform: MarkTransform?) -> Int {
        guard let result = board?.zoomCard(marks: marks, to: transform) else { return 0 }
        applyMotions(result.motions)
        noteLiveBoxes(marks)
        return result.moved
    }

    /// The engine's `closeCard`: the card's marks go, with a figure's built-in marks. Nil with no board.
    @discardableResult public func closeCard(marks: [Int]) -> (closed: Int, left: Int)? {
        let before = board.map { board in Set(board.marks.indices.filter { board.marks[$0].isErased }) } ?? []
        guard let result = board?.closeCard(marks: marks, now: environment.clock.now()) else { return nil }
        // The engine's close acts on the marks `visibleCount` and `dropPointing` read, so `left` and `state()` stay true.
        if let board { program?.session.noteErased(board.marks.indices.filter { board.marks[$0].isErased && !before.contains($0) }) }
        applyMotions(result.motions)
        return (result.closed, result.left)
    }

    /// `__xf` moved these: what the session tests against follows.
    private func noteLiveBoxes(_ marks: [Int]) {
        for index in marks {
            if let box = board?.drawnBox(index) {
                program?.session.noteDrawnBox(index, box: CanvasBox(minX: box.x0, minY: box.y0, maxX: box.x1, maxY: box.y1))
            }
        }
    }

    private func applyMotions(_ motions: [PaintMotion]) {
        guard !motions.isEmpty else { return }
        environment.painter.apply(PaintBatch(motions: motions, declaredAt: environment.painter.now()))
        drain()
    }

    public func dropPointing() -> DropPointingResult? {
        guard let result = program?.session.dropPointing() else { return nil }
        if let motions = board?.dropPointing(now: environment.clock.now()).motions, !motions.isEmpty {
            environment.painter.apply(PaintBatch(motions: motions, declaredAt: environment.painter.now()))
        }
        drain()
        return result
    }

    /// `clear`: sounds first, then the JS side, timers and the painter.
    public func clear() {
        environment.sound?.clear()
        program?.session.clear()
        _ = program?.session.drainEffects()
        program = nil
        ledger = nil
        board = nil
        pendingDraws = [:]
        cancelTick()
        environment.painter.reset()
        environment.stage3D?.reset()
    }

    public func fadeOut(duration: Double) {
        environment.painter.fadeOut(to: 0, duration: duration)
    }

    public func playPageClear() {
        guard let sound = environment.sound else { return }
        sound.pageClear()
    }

    // MARK: Reading

    public func timeline() -> DrawingTimeline? { program?.session.timeline() }
    public var marksOnBoard: Int { board?.marks.count ?? 0 }
    public var session: DrawingSession? { program?.session }
    public var currentBoard: DrawingBoard? { board }

    /// `state()` for the model: nil when nothing is visible.
    public func stateText() -> String? {
        guard let request = program?.session.cardStateRequest else { return nil }
        return board?.stateText(status: request.reportsFinished ? .continued : .drawing, maxChars: request.maxCharacters)
    }

    // MARK: Drain

    private func syncBoard() {
        guard let ledger, var board else { return }
        self.board = nil
        // A Library card's program sets its card-type flag; its words are set in Barlow from then on.
        board.usesCardType = ledger.usesCardType
        let all = ledger.marks
        if board.marks.count < all.count {
            for index in board.marks.count..<all.count { board.arrive(all[index]) }
        }
        self.board = board
        let shapes = ledger.shapeRequests
        if builtShapes < shapes.count {
            for shape in shapes[builtShapes...] { environment.stage3D?.prebuild(kind: shape.kind, recipeJSON: shape.recipeJSON) }
            builtShapes = shapes.count
        }
    }

    private func drain() {
        guard program != nil else { return }
        for effect in program?.session.drainEffects() ?? [] {
            switch effect {
            case .release(let release): paint(release)
            case .buttonReady(let mark, let delay): onButtonReady?(delay.isFinite ? max(0, delay) : 0, mark)
            case .caption(let caption): onCaption?(caption)
            case .erase, .clearCanvas, .finished: break  // the board's motions paint erases; the canvas owns clearing
            }
        }
        environment.sound?.drainUnpaintedMarks()
        rearmTick()
    }

    private func paint(_ release: MarkRelease) {
        releasedIndices.insert(release.index)
        guard var board else { return }
        self.board = nil
        defer { self.board = board }
        if board.marks.count <= release.index {
            self.board = board
            syncBoard()
            board = self.board ?? board
            self.board = nil
        }
        let result = pendingDraws.removeValue(forKey: release.index)
            ?? board.draw(release.index, now: release.releaseTime, pace: release.pace)
        receiveSound(result.sound, release: release)
        var batch = PaintBatch(windowUpdates: result.windowUpdates, declaredAt: environment.painter.now())
        if let painted = result.painted {
            batch.marks.append(painted)
            if let schedule = release.schedule { batch.schedules[release.index] = schedule }
        }
        if let edit = result.edit {
            batch.marks += edit.painted
            batch.motions += edit.motions
            batch.windowUpdates += edit.windowUpdates
        }
        if !batch.marks.isEmpty || !batch.motions.isEmpty || !batch.windowUpdates.isEmpty {
            environment.painter.apply(batch)
        }
        if let box = board.drawnBox(release.index) {
            program?.session.noteDrawnBox(release.index, box: CanvasBox(minX: box.x0, minY: box.y0, maxX: box.x1, maxY: box.y1))
        }
    }

    private func receiveSound(_ sound: DrawingMarks.MarkSound, release: MarkRelease) {
        guard let director = environment.sound, !sound.isEmpty else { return }
        let bridged = HelpiiSound.MarkSound(
            texture: sound.texture.flatMap(DrawingSoundTexture.init(rawValue:)),
            events: sound.events.map { MarkSoundEvent(id: $0.id, at: $0.at ?? 0, fromEnd: $0.fromEnd) })
        director.receive(
            markIndex: release.index,
            message: MarkSoundMessage(sound: bridged, startsIn: (release.soundDelay, release.soundDuration)))
    }

    private func performEdit(index: Int, pace: Double) -> DrawingSession.EditOutcome {
        syncBoard()
        guard var board else { return .init(took: 0) }
        let before = Set(board.marks.indices.filter { board.marks[$0].isErased })
        // Session time, as `landsAt` is: an edit waits for the pen as any paced mark does.
        let result = board.draw(index, now: environment.clock.now() - sessionOrigin, pace: pace)
        let erased = board.marks.indices.filter { board.marks[$0].isErased && !before.contains($0) }
        self.board = board
        pendingDraws[index] = result
        return .init(took: result.edit?.duration ?? 0, erased: erased)
    }

    /// The session asks at a mark's release, ahead of its effect, so the beat's button delay and the sound read the real paint.
    private func drawAtRelease(index: Int, time: Double, pace: Double) -> PlacedInterval? {
        syncBoard()
        guard var board else { return nil }
        self.board = nil
        let result = board.draw(index, now: time, pace: pace)
        self.board = board
        pendingDraws[index] = result
        return result.placed.map { PlacedInterval(start: $0.start, end: $0.end) }
    }

    // MARK: Timer

    private func rearmTick() {
        cancelTick()
        guard let deadline = program?.session.tickDeadline else { return }
        // The deadline is session time and the clock's events are its own: taken as is, on `CACurrentMediaTime` every tick fell due at once and the clock's drain spun.
        tickToken = environment.clock.schedule(at: deadline + sessionOrigin) { [weak self] in
            guard let self else { return }
            self.tickToken = nil
            self.program?.session.tick()
            self.syncBoard()
            self.drain()
        }
    }

    private func cancelTick() {
        if let tickToken { environment.clock.cancel(tickToken) }
        tickToken = nil
    }
}

extension DrawingSoundDirector {
    /// Page-clear at gain 0.55, when sounds are on.
    func pageClear() {
        DrawingSoundPlayer.shared.play(.clearButtonOrEscape, owner: DrawingSoundOwner(self))
    }
}
