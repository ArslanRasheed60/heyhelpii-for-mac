/// The drawing canvas as the app drives it: every call of the bridge, valid in every state.
///
/// A pure state machine with an injected clock. Time only moves through `DrawingClock`. The host calls `tick()` when
/// `tickDeadline` arrives, and drains `drainEffects()` after every call to learn what to paint.
public struct DrawingSession: Sendable {
    /// Seams for what lives in other packages. All optional.
    public struct Hooks: Sendable {
        /// `Layout.add`: may nudge a mark as it arrives, before `natural` reads it.
        public var layoutMark: (@Sendable (PacedMark, Int) -> PacedMark)?
        /// Tells the layout some marks left.
        public var forgetMarks: (@Sendable (Set<Int>) -> Void)?
        public var resetLayout: (@Sendable () -> Void)?
        /// `planMark`: an edit's estimate at pace 1 from what it really touches. `nil` falls back to the session's own.
        public var planEdit: (@Sendable (PacedMark, Int) -> Double?)?
        /// `runMark`: runs an edit `delay` seconds from now at `pace`, and says how long it took and what it erased.
        public var performEdit: (@Sendable (PacedMark, Int, Double, Double) -> EditOutcome)?
        /// The real paint of a mark as it releases, at this session time and pace: where its ink really runs. `nil` keeps the session's own schedule.
        public var placeMark: (@Sendable (PacedMark, Int, Double, Double) -> PlacedInterval?)?

        public init(
            layoutMark: (@Sendable (PacedMark, Int) -> PacedMark)? = nil,
            forgetMarks: (@Sendable (Set<Int>) -> Void)? = nil,
            resetLayout: (@Sendable () -> Void)? = nil,
            planEdit: (@Sendable (PacedMark, Int) -> Double?)? = nil,
            performEdit: (@Sendable (PacedMark, Int, Double, Double) -> EditOutcome)? = nil,
            placeMark: (@Sendable (PacedMark, Int, Double, Double) -> PlacedInterval?)? = nil
        ) {
            self.layoutMark = layoutMark
            self.forgetMarks = forgetMarks
            self.resetLayout = resetLayout
            self.planEdit = planEdit
            self.performEdit = performEdit
            self.placeMark = placeMark
        }
    }

    public struct EditOutcome: Sendable, Equatable {
        public var took: Double
        public var erased: [Int]

        public init(took: Double, erased: [Int] = []) {
            self.took = took
            self.erased = erased
        }
    }

    public struct Quirks: Sendable, Equatable {
        /// pacing Example P.3: `programMarkCount` survives a continuation, so a new turn's last-beat button goes up
        /// before the rest of its beat. Off by decision.
        public var staleProgramMarkCount: Bool

        public init(staleProgramMarkCount: Bool = false) {
            self.staleProgramMarkCount = staleProgramMarkCount
        }
    }

    /// Makes the evaluator for one stream, which needs the canvas size for the program's `W` and `H`.
    public typealias EvaluatorFactory = @Sendable (StreamOptions) -> any ProgramEvaluator

    private let clock: any DrawingClock
    private let makeEvaluator: EvaluatorFactory?
    private let hooks: Hooks
    private let quirks: Quirks
    private var pieces: String?
    private var live: LiveSession?
    private var wholeCard: WholeCardReport?
    private var effects: [DrawingSessionEffect] = []
    public private(set) var ink = PacingConstants.defaultInk
    /// How many screen points one canvas unit is. No pacing formula divides by this.
    public private(set) var canvasUnitPoints = 1.0

    /// `makeEvaluator` enables `feed` and `renderWhole(code:)`. Without one, the session takes `ingest` events only.
    public init(
        clock: any DrawingClock,
        makeEvaluator: EvaluatorFactory? = nil,
        hooks: Hooks = Hooks(),
        quirks: Quirks = Quirks()
    ) {
        self.clock = clock
        self.makeEvaluator = makeEvaluator
        self.hooks = hooks
        self.quirks = quirks
    }

    // MARK: Lifecycle

    public var state: DrawingSessionState {
        if let live { return live.state }
        return wholeCard == nil ? .idle : .wholeCard
    }

    @discardableResult
    public mutating func setPieces(_ source: String) -> Bool {
        pieces = source
        return true
    }

    /// Clears whatever is open, then starts.
    @discardableResult
    public mutating func beginStream(_ options: StreamOptions) -> Bool {
        clearNow()
        applyCanvasSettings(w: options.w, width: options.width, ink: options.ink)
        live = LiveSession(
            clock: clock, options: options, pieces: pieces ?? "", evaluator: makeEvaluator?(options), hooks: hooks,
            quirks: quirks)
        return true
    }

    /// Resets from any state. There is no erase animation.
    @discardableResult
    public mutating func clear() -> Bool {
        clearNow()
        return true
    }

    private mutating func clearNow() {
        if let taken = live?.takeEffects() { effects += taken }
        if live != nil || wholeCard != nil { effects.append(.clearCanvas) }
        live = nil
        wholeCard = nil
        effects.append(.caption(nil))
    }

    private mutating func applyCanvasSettings(w: Double, width: Double, ink requested: String?) {
        ink = Self.validatedInk(requested)
        canvasUnitPoints = w > 0 && width > 0 ? width / w : 1
    }

    /// Must be `#RRGGBB`. Anything else falls back to the default ink.
    static func validatedInk(_ requested: String?) -> String {
        guard let requested else { return PacingConstants.defaultInk }
        let units = Array(requested.utf8)
        guard units.count == 7, units[0] == UInt8(ascii: "#"),
            units.dropFirst().allSatisfy({ unit in
                (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(unit)
                    || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(unit)
                    || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains(unit)
            })
        else { return PacingConstants.defaultInk }
        return requested.uppercased()
    }

    public mutating func drainEffects() -> [DrawingSessionEffect] {
        if let taken = live?.takeEffects() { effects += taken }
        defer { effects = [] }
        return effects
    }

    // MARK: Time

    public func now() -> Double {
        live?.now() ?? 0
    }

    /// When the host should call `tick()`, in seconds on `now()`. `nil` when nothing is scheduled.
    public var tickDeadline: Double? { live?.tickDeadline }

    /// The same, in seconds from now.
    public var tickDelay: Double? { tickDeadline.map { max(0, $0 - now()) } }

    public mutating func tick() {
        live?.tick()
    }

    // MARK: Program

    /// Everything received so far for this turn, append-only. `nil` when idle or without an evaluator.
    public mutating func feed(code: String, done: Bool = false) -> ProgramAnalysis? {
        live?.feed(code: code, done: done)
    }

    /// The same as `feed`, for a host that already has the program's events.
    @discardableResult
    public mutating func ingest(_ events: [ProgramEvent], done: Bool = false) -> ProgramAnalysis? {
        live?.ingest(events: events, done: done)
    }

    // MARK: Line clock

    @discardableResult
    public mutating func line(_ k: Int) -> Bool {
        guard live != nil else { return false }
        live?.line(k)
        return true
    }

    @discardableResult
    public mutating func lineLength(_ k: Int, _ seconds: Double) -> Bool {
        live?.lineLength(k, seconds: seconds) ?? false
    }

    @discardableResult
    public mutating func finish() -> Bool {
        guard live != nil else { return false }
        live?.finish()
        return true
    }

    /// `true` when idle. Means every mark that will ever release has released, seen at a tick. It says nothing about
    /// ink still animating, and stays false forever if a line owning marks is never heard.
    public var isFinished: Bool { live?.finished ?? true }

    // MARK: Continuation and screen change

    @discardableResult
    public mutating func continueStream(subtitles: Bool? = nil) -> ContinuationResult? {
        live?.continueStream(subtitles: subtitles)
    }

    @discardableResult
    public mutating func keepNotesOnly() -> KeepNotesResult? {
        live?.keepNotesOnly()
    }

    @discardableResult
    public mutating func dropPointing() -> DropPointingResult? {
        live?.dropPointing()
    }

    /// The painter's real box for a drawn mark, which the on-card test prefers over the mark's own data.
    public mutating func noteDrawnBox(_ index: Int, box: CanvasBox) {
        live?.noteDrawnBox(index, box: box)
    }

    /// An editor outside this package erased these marks, drawn or still pending. Pending ones then never paint.
    /// The clock reading session time counts from. Hooks run while the session is mid-call, so an editor beside it takes this at the start.
    public var timeOrigin: Double? { live?.timeOrigin }

    public mutating func noteErased(_ indices: [Int]) {
        live?.noteErased(indices)
    }

    // MARK: Reading

    /// `nil` when nothing is visible, which is when `state()` gives the model nothing.
    public var cardStateRequest: CardStateRequest? {
        if let wholeCard { return wholeCard.visibleCount > 0 ? CardStateRequest(reportsFinished: false) : nil }
        guard let live, live.ledger.visibleCount > 0 else { return nil }
        return CardStateRequest(reportsFinished: !live.earlierCode.isEmpty)
    }

    /// `null` when idle.
    public mutating func timeline() -> DrawingTimeline? {
        live?.timeline()
    }

    /// When on, the host calls `refreshSubtitle()` at this interval.
    public var subtitleRefreshInterval: Double? {
        live?.subtitleTimerActive == true ? PacingConstants.subtitleRefreshInterval : nil
    }

    public mutating func refreshSubtitle() {
        live?.renderSubtitle()
    }

    public func startsIn(_ index: Int) -> (delay: Double, duration: Double)? {
        live?.startsIn(index)
    }

    public var visibleCount: Int { live?.ledger.visibleCount ?? wholeCard?.visibleCount ?? 0 }
    public var inkCount: Int { live?.ledger.inkCount ?? wholeCard?.inkCount ?? 0 }
    public var markCount: Int { live?.ledger.records.count ?? 0 }
    /// Line numbers are global across turns and count lines never heard.
    public var lineTexts: [String] { live?.sayTexts ?? [] }
    /// The bridge's view of the program's says, as of the last analysis.
    public var says: [ProgramSay] { live?.lastSays ?? [] }
    public var releases: [MarkRelease] { live?.releases ?? [] }
    public var pacer: DrawingPacer? { live?.pacer }
    public var log: StreamLog? { live?.log }
    public var report: SessionReport? { live?.report }
    public var penFlights: PenFlightTracker? { live?.flights }
    public var earlierCode: String { live?.earlierCode ?? "" }
    public var ranCode: String { live?.ranCode ?? "" }
    public var pendingButtons: [Int] { live?.pendingButtons ?? [] }
    public var programMarkCount: Int? { live?.programMarkCount }

    /// The pacer's owner for a mark still known to it.
    public func ownerLine(ofMark index: Int) -> Int? {
        live?.ownerLine(ofMark: index)
    }

    /// The bridge's beat for a mark.
    public func beat(ofMark index: Int) -> Int {
        BeatRule.beat(ofMark: index, says: live?.lastSays ?? [])
    }

    public func isDropped(_ index: Int) -> Bool {
        live?.isDropped(index) ?? false
    }

    // MARK: Whole card

    public var wholeCardReport: WholeCardReport? { wholeCard }

    /// Draws a whole program with no pacer, no flights and no voice. The record of released marks keeps a replay from
    /// losing marks that were really drawn. Returns `nil` without an evaluator.
    @discardableResult
    public mutating func renderWhole(
        _ options: StreamOptions, code: String, releasedIndices: Set<Int>? = nil
    ) -> WholeCardReport? {
        guard let evaluator = makeEvaluator?(options) else { return nil }
        let run = ProgramRunner(evaluator: evaluator).runWhole((pieces ?? "") + "\n" + code)
        return renderWhole(options, run: run, releasedIndices: releasedIndices)
    }

    @discardableResult
    public mutating func renderWhole(
        _ options: StreamOptions, events: [ProgramEvent], releasedIndices: Set<Int>? = nil
    ) -> WholeCardReport {
        var recorder = ProgramRecorder()
        var fault: String?
        for event in events where fault == nil {
            do {
                try recorder.record(event)
            } catch {
                let message = (error as? ProgramRecorderError)?.message ?? "\(error)"
                fault = "code stopped: \(message) (kept the \(recorder.output.marks.count) marks before it)"
            }
        }
        return renderWhole(
            options, run: ProgramRun(output: recorder.output, error: fault), releasedIndices: releasedIndices)
    }

    private mutating func renderWhole(
        _ options: StreamOptions, run: ProgramRun, releasedIndices: Set<Int>?
    ) -> WholeCardReport {
        clearNow()
        applyCanvasSettings(w: options.w, width: options.width, ink: options.ink)
        let report = WholeCardReport(run: run, releasedIndices: releasedIndices, hooks: hooks)
        wholeCard = report
        return report
    }
}
