import DrawingPacing
import Foundation

/// `ScreenDrawingStreamState`, the fields the two tasks share.
@MainActor public final class DrawingStreamState {
    public internal(set) var lines: [String] = []
    public internal(set) var pointers: [ProgramAction] = []
    public internal(set) var pointingLines: [Int] = []
    public internal(set) var cardLines: [Int] = []
    public internal(set) var markCount = 0
    public internal(set) var inkedMarkCount = 0
    public internal(set) var drawsPicture = false
    public internal(set) var finished = false
    public internal(set) var failure: String?
    public internal(set) var firstLineIndex = 0
    public internal(set) var earlierCode: String?
    public internal(set) var isContinuationDecided = true
    public internal(set) var capture: DrawingCapture?
    public internal(set) var isDisplayDecided = true
    public internal(set) var drewOnOtherDisplay = false
    public internal(set) var programSoFar = ""
    public var answersInTextOnly = false
    public var startedFromTypedTurn = false
    public var followUpRound = 0
    public var isSearchingTheWeb = false
    public var modelIdentifier: String?

    public init() {}

    /// One-off runners should see the state as the feed left it.
    public func absorb(_ analysis: DrawingPacing.ProgramAnalysis) {
        lines = analysis.lines
        pointers = analysis.actions
        pointingLines = analysis.pointingLines
        cardLines = analysis.cardLines
        markCount = analysis.marks
        inkedMarkCount = analysis.inked
        drawsPicture = analysis.picture
    }
}

/// What a drawing request is. `captures[0]` is the primary display.
public struct DrawingTurnRequest: Sendable {
    public var captures: [DrawingCapture]
    public var answersInTextOnly: Bool
    public var notchPresents: Bool
    public var startedFromTypedTurn: Bool
    public var modelIdentifier: String?

    public init(captures: [DrawingCapture], answersInTextOnly: Bool = false, notchPresents: Bool = false, startedFromTypedTurn: Bool = false, modelIdentifier: String? = nil) {
        self.captures = captures
        self.answersInTextOnly = answersInTextOnly
        self.notchPresents = notchPresents
        self.startedFromTypedTurn = startedFromTypedTurn
        self.modelIdentifier = modelIdentifier
    }
}

public struct DrawingToolResult: Sendable, Equatable {
    public var status: String
    public var answer = ""
    public var appSpokenGuidance = true
    public var visualGuidanceShown = true
    public var message: String
    public var opened: Bool

    public init(status: String, answer: String = "", appSpokenGuidance: Bool = true, visualGuidanceShown: Bool = true, message: String, opened: Bool) {
        self.status = status
        self.answer = answer
        self.appSpokenGuidance = appSpokenGuidance
        self.visualGuidanceShown = visualGuidanceShown
        self.message = message
        self.opened = opened
    }

    public var json: [String: any Sendable] {
        ["status": status, "answer": answer, "app_spoken_guidance": appSpokenGuidance, "visual_guidance_shown": visualGuidanceShown, "message": message]
    }
}

/// Waits. The real one sleeps; tests move a manual clock.
public protocol DriverTime: AnyObject, Sendable {
    func now() -> Double
    func sleep(_ seconds: Double) async
}

public final class WallDriverTime: DriverTime {
    public init() {}
    public func now() -> Double { Date().timeIntervalSinceReferenceDate }
    public func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}

/// Task A: from the model's stream of whole-program chunks to the bridge.
@MainActor public final class DrawingStreamDriver {
    public let canvas: DrawingCanvas
    public private(set) var state = DrawingStreamState()
    private let time: any DriverTime
    private let log: (String) -> Void
    /// `realtimeVoiceTurnGeneration` unchanged, controller alive.
    public var isAlive: () -> Bool = { true }
    /// Painter settled, polled before continuing on a continued card.
    public var isPainterSettled: () -> Bool = { true }
    /// The photo queries of each fed chunk, to preload. The provider shares a load per query.
    public var onPhotoQueries: (([String]) -> Void)?
    /// Called when a capture changes, to swap a capture for its annotated twin.
    public var onCaptureOpened: ((DrawingCapture) -> Void)?

    private var captures: [DrawingCapture] = []
    private var programTask: Task<Void, Never>?

    public init(canvas: DrawingCanvas, time: any DriverTime = WallDriverTime(), log: @escaping (String) -> Void = { _ in }) {
        self.canvas = canvas
        self.time = time
        self.log = log
    }

    /// Before its tasks. Returns the tool result; nil state means nothing opened.
    public func begin(_ request: DrawingTurnRequest) async -> DrawingToolResult {
        canvas.cancelStream()
        state = DrawingStreamState()
        state.answersInTextOnly = request.answersInTextOnly
        state.startedFromTypedTurn = request.startedFromTypedTurn
        state.modelIdentifier = request.modelIdentifier
        captures = request.captures
        canvas.hidesLoneSources = request.answersInTextOnly && request.notchPresents
        guard let primary = captures.first else { return failed("no screen capture") }
        state.capture = primary

        if canvas.canContinue(with: primary), let result = canvas.continueTurn(capture: primary) {
            state.firstLineIndex = result.firstLine
            state.earlierCode = result.code
            state.isContinuationDecided = false
            var waited = 0.0
            while waited < NarrationTiming.continuationSettleWait, !isPainterSettled() {
                await time.sleep(NarrationTiming.poll)
                waited += NarrationTiming.poll
            }
        } else if captures.count < 2 {
            guard canvas.beginStream(primary) else { return failed(Self.canvasCouldNotOpen) }
            onCaptureOpened?(primary)
        } else {
            state.isDisplayDecided = false
            canvas.clear(fade: false)
            canvas.resetStaleState()
        }
        return DrawingToolResult(status: "ok", message: Self.drawingIsBeingSpoken, opened: true)
    }

    public static let drawingIsBeingSpoken = "HeyHelpii is already drawing this on screen and narrating each line aloud. Add nothing further about it."

    /// The tool result's message when the canvas does not open.
    public static let canvasCouldNotOpen = "The drawing canvas failed to open. Say sorry in a single short line and suggest another try."

    private func failed(_ message: String) -> DrawingToolResult {
        DrawingToolResult(status: "error", appSpokenGuidance: false, visualGuidanceShown: false, message: message, opened: false)
    }

    /// Consumes the chunks to the end. Run this as Task A.
    public func run(chunks: AsyncThrowingStream<String, any Error>) async {
        do {
            for try await code in chunks {
                await handleChunk(code, done: false)
                if Task.isCancelled { throw CancellationError() }
            }
            await handleChunk(state.programSoFar, done: true)
            log("\(state.modelIdentifier ?? "model") program done, \(state.lines.count) line(s), \(state.markCount) marks")
        } catch is CancellationError {
            state.failure = "cancelled"
            log("\(state.modelIdentifier ?? "model") stream stopped: the drawing ended before the program finished")
        } catch {
            state.failure = "\(error)"
            log("\(state.modelIdentifier ?? "model") failed: \(error)")
        }
        state.finished = true
    }

    public func cancelProgram() { programTask?.cancel() }
    public func track(programTask: Task<Void, Never>) { self.programTask = programTask }

    /// One chunk is the whole program so far, not a delta.
    public func handleChunk(_ code: String, done: Bool) async {
        if code.count > state.programSoFar.count {
            state.isSearchingTheWeb = false
        }
        state.programSoFar = code

        if !state.isDisplayDecided {
            guard case .display(let index) = FirstStatement.display(code: code, done: done, displayCount: captures.count) else { return }
            state.isDisplayDecided = true
            guard open(displayIndex: index) else { return }
        } else if !state.isContinuationDecided {
            if captures.count > 1, case .display(let index) = FirstStatement.display(code: code, done: done, displayCount: captures.count), index > 0 {
                state.isContinuationDecided = true
                log("the model drew on display \(index + 1) of \(captures.count): moving the drawing there")
                guard await reopen(captures[index], failure: "the canvas could not open") else { return }
            } else {
                switch FirstStatement.continuation(code: code, done: done) {
                case .undecided: return
                case .buildOn: state.isContinuationDecided = true
                case .startOver:
                    state.isContinuationDecided = true
                    log("model chose a fresh start: wiping the on-screen drawing")
                    guard await reopen(state.capture ?? captures[0], failure: "the canvas could not reopen") else { return }
                }
            }
        }
        if let analysis = canvas.feed(code: code, done: done) {
            state.absorb(analysis)
            // Every pointer action with role `photo` starts loading as the program arrives.
            let photos = Self.photoQueries(analysis.actions)
            if !photos.isEmpty { onPhotoQueries?(photos) }
        }
    }

    public static func photoQueries(_ actions: [ProgramAction]) -> [String] {
        actions.filter { $0.role == "photo" }.compactMap { $0.text.flatMap { $0.isEmpty ? nil : $0 } }
    }

    private func open(displayIndex index: Int) -> Bool {
        let capture = captures[index]
        state.capture = capture
        state.drewOnOtherDisplay = index != 0
        log("the program drew on display \(index + 1) of \(captures.count)")
        guard canvas.beginStream(capture) else {
            state.failure = "the canvas could not open"
            return false
        }
        onCaptureOpened?(capture)
        return true
    }

    /// `clear(1, 0)`, sleep 450 ms, generation check, beginStream, reset.
    private func reopen(_ capture: DrawingCapture, failure: String) async -> Bool {
        canvas.clear(fade: true)
        await time.sleep(NarrationTiming.reopenSleep)
        guard isAlive() else { return false }
        guard canvas.beginStream(capture) else {
            state.failure = failure
            return false
        }
        state.capture = capture
        state.firstLineIndex = 0
        state.earlierCode = nil
        onCaptureOpened?(capture)
        return true
    }
}
