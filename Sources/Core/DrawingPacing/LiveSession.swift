/// One open drawing: the engine's stream and the bridge around it. `DrawingSession` wraps this with the calls that also
/// work when nothing is open.
struct LiveSession: Sendable {
    private let clock: any DrawingClock
    private let origin: Double
    private let pieces: String
    private let hooks: DrawingSession.Hooks
    private let quirks: DrawingSession.Quirks

    // MARK: Engine stream

    private(set) var pacer = DrawingPacer(configuration: .screenCanvas)
    private var ownership = LineOwnership()
    private(set) var ledger = CardLedger()
    private(set) var sayTexts: [String] = []
    private var streamScanner = StatementScanner()
    private var sent = -1
    private var source = ""
    private var doneSeen = false
    private(set) var finished = false
    /// The running timer, in seconds on `now()`. `nil` when none is set.
    private(set) var tickDeadline: Double?
    private var runner: ProgramRunner?
    private var recorder = ProgramRecorder()
    private var recorderFault: String?
    private(set) var log = StreamLog()
    private var logPositions: [Int: Int] = [:]
    private(set) var report = SessionReport()

    // MARK: Surface

    private(set) var flights = PenFlightTracker()
    private(set) var releases: [MarkRelease] = []

    // MARK: Bridge

    private var bridgeScanner = StatementScanner()
    private(set) var lineClock = LineClock()
    private var buttons = ButtonTracker()
    private var drawn: [Int: DrawnEntry] = [:]
    private var programSoFar = ""
    private(set) var lastSays: [ProgramSay] = []
    private var lastAnalysis: (program: String, analysis: ProgramAnalysis)?
    private(set) var earlierCode = ""
    private(set) var turnFirstLine = 0
    private(set) var turnFirstMark = 0
    private var pendingTurn: (number: Int, keep: Int)?
    private var statementCache: (length: Int, statements: [StatementRecord]) = (-1, [])
    private var showSubtitles: Bool
    private var subtitleLine = -1
    private(set) var subtitleTimerActive = false
    private var effects: [DrawingSessionEffect] = []

    init(
        clock: any DrawingClock,
        options: StreamOptions,
        pieces: String,
        evaluator: (any ProgramEvaluator)?,
        hooks: DrawingSession.Hooks,
        quirks: DrawingSession.Quirks
    ) {
        self.clock = clock
        origin = clock.now()
        self.pieces = pieces
        self.hooks = hooks
        self.quirks = quirks
        showSubtitles = options.subtitles
        runner = evaluator.map { ProgramRunner(evaluator: $0) }
    }

    func now() -> Double {
        clock.now() - origin
    }

    var timeOrigin: Double { origin }

    mutating func takeEffects() -> [DrawingSessionEffect] {
        defer { effects = [] }
        return effects
    }

    var state: DrawingSessionState {
        if finished { return .finished }
        return doneSeen ? .programDone : .open
    }

    // MARK: Program input

    private func programFor(_ code: String) -> String {
        pieces + "\n" + (earlierCode.isEmpty ? "" : earlierCode + "\n") + code
    }

    /// Text input: only statements proved complete run before `done`. `nil` without an evaluator.
    mutating func feed(code: String, done: Bool) -> ProgramAnalysis? {
        guard runner != nil else { return nil }
        let program = programFor(code)
        updateStream(program, done: done)
        startHeardLinesInEngine()
        let ends = bridgeScanner.scan(program)
        let complete = done ? program : JSText.prefix(program, utf16: ends.last ?? 0)
        let analysis = analyse(complete, knownEnds: ends)
        if done { noteProgramDone(markCount: analysis?.marks) }
        return analysis
    }

    /// Event input: for a host that already has the program's events. Same order as `feed`, so marks released while
    /// ingesting read the says of the previous update. A turn marks itself on the next call.
    mutating func ingest(events: [ProgramEvent], done: Bool) -> ProgramAnalysis {
        if !doneSeen {
            let before = recorder.output
            if let pending = pendingTurn {
                record(.turn(number: pending.number, keep: pending.keep))
                pendingTurn = nil
            }
            events.forEach { record($0) }
            let after = recorder.output
            ingest(
                ProgramDelta(
                    marks: Array(after.marks.dropFirst(before.marks.count)),
                    says: Array(after.says.dropFirst(before.says.count)),
                    warnings: Array(after.warnings.dropFirst(before.warnings.count)),
                    error: done ? recorderFault : nil
                ),
                done: done
            )
        }
        startHeardLinesInEngine()
        let run = ProgramRun(output: recorder.output, error: recorderFault)
        lastSays = run.output.says
        let analysis = ProgramAnalysis(run: run, firstLine: turnFirstLine, turnFirstMark: turnFirstMark)
        if done { noteProgramDone(markCount: analysis.marks) }
        return analysis
    }

    private mutating func record(_ event: ProgramEvent) {
        guard recorderFault == nil else { return }
        do {
            try recorder.record(event)
        } catch {
            let message = (error as? ProgramRecorderError)?.message ?? "\(error)"
            recorderFault = "code stopped: \(message) (kept the \(recorder.output.marks.count) marks before it)"
        }
    }

    private mutating func noteProgramDone(markCount: Int?) {
        if let markCount { buttons.programMarkCount = markCount }
        releaseButtons(through: -1)
    }

    private mutating func updateStream(_ code: String, done: Bool) {
        guard !doneSeen else { return }
        let ends = streamScanner.scan(code)
        let upto = done ? code.utf16.count : (ends.last ?? 0)
        if upto <= sent, !done { return }
        sent = upto
        source = JSText.prefix(code, utf16: upto)
        guard let delta = runner?.update(source, done: done, knownEnds: ends) else { return }
        ingest(delta, done: done)
    }

    private mutating func analyse(_ complete: String, knownEnds: [Int]) -> ProgramAnalysis? {
        if let cached = lastAnalysis, cached.program == complete { return cached.analysis }
        guard let runner else { return nil }
        let run = runner.runWhole(complete, knownEnds: knownEnds)
        programSoFar = complete
        lastSays = run.output.says
        let analysis = ProgramAnalysis(run: run, firstLine: turnFirstLine, turnFirstMark: turnFirstMark)
        lastAnalysis = (complete, analysis)
        return analysis
    }

    // MARK: Ingest

    private mutating func ingest(_ delta: ProgramDelta, done: Bool) {
        let time = now()
        if let mode = delta.mode { log.mode = mode }

        // A say whose `at` equals a mark's index is handled before that mark.
        let base = ledger.records.count
        var sayIndex = 0
        for (offset, mark) in delta.marks.enumerated() {
            while sayIndex < delta.says.count, delta.says[sayIndex].at <= base + offset {
                handleSay(delta.says[sayIndex], at: time)
                sayIndex += 1
            }
            handleMark(mark, index: base + offset, at: time)
        }
        while sayIndex < delta.says.count {
            handleSay(delta.says[sayIndex], at: time)
            sayIndex += 1
        }

        report.warnings += delta.warnings
        if let error = delta.error { report.errors.append(error) }

        if done, !doneSeen {
            doneSeen = true
            apply(ownership.closeStep())
            pacer.closeAll()
        }
        kick()
    }

    private mutating func handleSay(_ say: ProgramSay, at time: Double) {
        sayTexts.append(say.text)
        let line = sayTexts.count - 1
        log.lines.append(
            StreamLog.LineEntry(k: line, text: say.text, arrive: time, step: say.step, turn: say.turn))
        let assignments = ownership.say(line: line, step: say.stepKey)
        pacer.addLine(text: say.text, at: time)
        pacer.close(line: line - 1)
        assignments.forEach { apply($0) }
    }

    private mutating func handleMark(_ incoming: PacedMark, index: Int, at time: Double) {
        var mark = incoming
        if let operation = mark.editOperation {
            if operation.kind == .turn {
                handleTurn(mark, operation: operation, index: index, at: time)
                return
            }
            planEdit(&mark, operation: operation, index: index)
        } else if let layout = hooks.layoutMark {
            mark = layout(mark, index)
        }

        let natural = NaturalTiming.sequential(mark)
        ledger.records.append(MarkRecord(mark: mark))
        appendLog(
            StreamLog.MarkEntry(
                i: index, arrive: time, isTurn: false, step: mark.step, dur: natural.dur, adv: natural.adv))
        let assignments = ownership.mark(index, step: mark.stepKey)
        pacer.addItem(index: index, natural: natural, at: time)
        assignments.forEach { apply($0) }
    }

    private mutating func planEdit(_ mark: inout PacedMark, operation: EditOperation, index: Int) {
        if let hook = hooks.planEdit, let estimate = hook(mark, index) {
            mark.editEstimate = estimate
        } else if mark.editEstimate == nil {
            mark.editEstimate = ledger.plannedEstimate(for: operation, index: index)
        }
        switch operation.kind {
        case .startOver:
            hooks.resetLayout?()
        case .erase:
            if let touched = operation.touched { hooks.forgetMarks?(Set(touched)) }
        default:
            break
        }
    }

    /// The turn mark uses an index but is never paced or painted.
    private mutating func handleTurn(_ mark: PacedMark, operation: EditOperation, index: Int, at time: Double) {
        if let keep = operation.keep { dropRange(from: keep, upto: index) }
        apply(ownership.turn(step: mark.stepKey))
        ledger.records.append(MarkRecord(mark: mark, released: true))
        appendLog(
            StreamLog.MarkEntry(
                i: index, arrive: time, isTurn: true, step: mark.step, dur: 0, adv: 0, releaseTime: time))
    }

    private mutating func appendLog(_ entry: StreamLog.MarkEntry) {
        logPositions[entry.i] = log.marks.count
        log.marks.append(entry)
    }

    private mutating func apply(_ assignment: LineOwnership.Assignment?) {
        guard let assignment else { return }
        for index in assignment.marks {
            pacer.assign(index: index, toLine: assignment.line)
            if let position = logPositions[index] { log.marks[position].line = assignment.line }
        }
    }

    // MARK: Timer

    mutating func kick() {
        tickDeadline = nil
        tick()
    }

    mutating func tick() {
        tickDeadline = nil
        guard !finished else { return }
        let time = now()
        for item in pacer.due(at: time) {
            ledger.records[item.index].released = true
            release(item, at: time)
        }
        if let next = pacer.nextAt(time) {
            tickDeadline = time + max(PacingConstants.minimumTimer, next - time)
        } else if doneSeen, pacer.isEmpty {
            finishUp()
        }
    }

    private mutating func finishUp() {
        guard !finished else { return }
        finished = true
        for position in log.lines.indices {
            if let window = pacer.window(ofLine: log.lines[position].k) {
                log.lines[position].start = window.start
                log.lines[position].end = window.end
            }
        }
        for item in pacer.items {
            guard let position = logPositions[item.index] else { continue }
            log.marks[position].releaseTime = item.releaseTime
            log.marks[position].pace = item.pace
            log.marks[position].line = item.line
        }
        effects.append(.finished)
    }

    // MARK: Release

    private mutating func release(_ item: DrawingPacer.Item, at time: Double) {
        let mark = ledger.records[item.index].mark
        var release = MarkRelease(
            index: item.index, mark: mark, releaseTime: time, pace: item.pace, gap: item.gap, line: item.line,
            flight: 0, schedule: nil,
            soundDelay: PacingConstants.fallbackSoundDelay,
            soundDuration: PacingConstants.fallbackSoundDuration,
            edit: nil
        )

        if ledger.records[item.index].skip {
            ledger.records[item.index].passed = true
        } else {
            paint(&release, at: time)
        }
        releases.append(release)
        effects.append(.release(release))
        noteDrawn(release, at: time)
    }

    /// Flights and barrier, then the painted schedule.
    private mutating func paint(_ release: inout MarkRelease, at time: Double) {
        let index = release.index
        let mark = release.mark
        let ink = flights.inkStart(for: mark, releasedAt: time)
        release.flight = ink.flight

        let plan: PaintPlan
        if let operation = mark.editOperation {
            let execution = runEdit(mark, operation: operation, index: index, start: ink.start, now: time, pace: release.pace)
            release.edit = execution
            plan = PaintPlan(
                steps: [], duration: execution.took / max(release.pace, PacingConstants.painterPaceFloor))
        } else {
            plan = mark.resolvedPaintedGeometry().plan()
        }

        let schedule = PaintedSchedule(plan: plan, start: ink.start, pace: release.pace, declaredAt: time)
        release.schedule = schedule
        var placed = schedule.placed
        // `placed` is the real paint's, on the laid-out mark. An edit's is its own `took`.
        if mark.editOperation == nil, let real = hooks.placeMark?(mark, index, time, release.pace) { placed = real }
        ledger.records[index].placed = placed
        ledger.records[index].hasNodes = !schedule.animations.isEmpty
        release.soundDelay = max(0, placed.start - time)
        release.soundDuration = max(0, placed.length)
    }

    private mutating func runEdit(
        _ mark: PacedMark, operation: EditOperation, index: Int, start: Double, now time: Double, pace: Double
    ) -> EditExecution {
        let delay = max(0, start - time)
        if let perform = hooks.performEdit {
            let outcome = perform(mark, index, delay, pace)
            for erased in outcome.erased where ledger.records.indices.contains(erased) {
                ledger.records[erased].erased = true
                ledger.records[erased].skip = true
            }
            return EditExecution(delay: delay, pace: pace, took: outcome.took)
        }
        let estimate = mark.editEstimate ?? NaturalTiming.of(mark).dur
        let outcome = ledger.perform(operation, index: index, estimate: estimate, delay: delay, pace: pace)
        if !outcome.motions.isEmpty { effects.append(.erase(outcome.motions)) }
        return EditExecution(delay: delay, pace: pace, took: outcome.took)
    }

    private mutating func noteDrawn(_ release: MarkRelease, at time: Double) {
        let timing = NaturalTiming.of(release.mark)
        drawn[release.index] = DrawnEntry(
            time: time, pen: timing.dur * max(release.pace, PacingConstants.painterPaceFloor))

        let beat = BeatRule.beat(ofMark: release.index, says: lastSays)
        let placed = ledger.records[release.index].placed
        let end = time + (placed.map { max(0, $0.start - time) + max(0, $0.length) } ?? 0)
        buttons.beatDrawnUntil[beat] = max(buttons.beatDrawnUntil[beat] ?? 0, end)
        if release.mark.isButtonMark {
            buttons.pending.append(ButtonTracker.Pending(index: release.index, beat: beat))
        }
        releaseButtons(through: -1)
    }

    private mutating func releaseButtons(through beat: Int) {
        let drawn = drawn
        let ready = buttons.release(through: beat, now: now(), says: lastSays) { drawn[$0] != nil }
        for button in ready { effects.append(.buttonReady(mark: button.mark, delay: button.delay)) }
    }

    /// `startsIn(i)`: when the rounded `placed` data says a mark starts, from now, and for how long.
    func startsIn(_ index: Int) -> (delay: Double, duration: Double)? {
        guard ledger.records.indices.contains(index), let placed = ledger.records[index].placed else { return nil }
        return (placed.start - now(), placed.length)
    }

    /// `st.ran`: the program the runner has actually run. An unfinished trailing statement is not in it.
    var ranCode: String { runner?.code ?? source }

    var pendingButtons: [Int] { buttons.pending.map(\.index) }

    var programMarkCount: Int? { buttons.programMarkCount }

    // MARK: Line clock

    private mutating func engineLineStart(_ k: Int, at time: Double) {
        pacer.start(line: k, at: time)
        kick()
    }

    private mutating func engineLineEnd(_ k: Int, at time: Double? = nil) {
        pacer.end(line: k, at: time ?? now())
        kick()
    }

    /// A line may be heard before its statement has run.
    private mutating func startHeardLinesInEngine() {
        let known = log.lines.count
        for (k, start) in lineClock.starts.sorted(by: { $0.key < $1.key }) {
            if k >= known || lineClock.startedInEngine.contains(k) { continue }
            engineLineStart(k, at: start)
            if let length = lineClock.lengths[k] { engineLineEnd(k, at: start + length) }
            lineClock.startedInEngine.insert(k)
        }
    }

    mutating func line(_ k: Int) {
        if let previous = lineClock.lineToEnd(beforeHearing: k) { engineLineEnd(previous) }
        lineClock.starts[k] = now()
        lineClock.lastLine = k
        releaseButtons(through: k)
        startHeardLinesInEngine()
        if showSubtitles {
            subtitleLine = k
            renderSubtitle()
            subtitleTimerActive = true
        }
    }

    /// Ignored unless `seconds > 0`. Last write wins, including over an end set by the next line starting.
    mutating func lineLength(_ k: Int, seconds: Double) -> Bool {
        guard seconds > 0 else { return false }
        lineClock.lengths[k] = seconds
        if lineClock.startedInEngine.contains(k), let start = lineClock.starts[k] {
            engineLineEnd(k, at: start + seconds)
        }
        return true
    }

    /// It does not stop anything and does not set `finished`.
    mutating func finish() {
        if let last = lineClock.lineToEndAtFinish { engineLineEnd(last) }
        releaseButtons(through: Int.max)
    }

    // MARK: Continuation

    /// Marks in `[keep, upto)` that were never drawn leave for good. Released marks and turn marks are protected.
    private mutating func dropRange(from keep: Int, upto: Int) {
        let lower = max(0, keep)
        guard lower < upto else { return }
        var gone = Set<Int>()
        for index in lower..<min(upto, ledger.records.count) {
            let record = ledger.records[index]
            if record.released || record.mark.isTurnMark { continue }
            ledger.records[index].skip = true
            ledger.records[index].erased = true
            ledger.records[index].dropped = true
            gone.insert(index)
        }
        guard !gone.isEmpty else { return }
        pacer.drop { gone.contains($0) }
        hooks.forgetMarks?(gone)
        for index in gone {
            if let position = logPositions[index] { log.marks[position].dropped = true }
        }
    }

    /// The first mark not released and not a turn mark. A mark dropped earlier still reads as not released, so a later
    /// continuation reuses the old `keep`.
    private mutating func dropPending() -> Int {
        let count = ledger.records.count
        let keep = ledger.records.firstIndex { !$0.released && !$0.mark.isTurnMark } ?? count
        dropRange(from: keep, upto: count)
        return keep
    }

    private mutating func dropNow(_ indices: [Int]) {
        guard !indices.isEmpty else { return }
        let erased = ledger.erase(indices, at: 0, brisk: true)
        for index in indices { ledger.records[index].dropped = true }
        effects.append(.erase(erased.motions))
    }

    /// Start the runner again on the part that runs, after the old run failed.
    private mutating func rebase(code: String, count: Int) {
        guard var fresh = runner.map({ $0.restarted() }) else { return }
        _ = fresh.update(code, done: false)
        runner = fresh
        source = code
        sent = code.utf16.count
        if ledger.records.count > count {
            ledger.records.removeLast(ledger.records.count - count)
        }
    }

    mutating func continueStream(subtitles: Bool?) -> ContinuationResult {
        if let subtitles { showSubtitles = subtitles }

        var keep = dropPending()
        var kept = runner?.code ?? source
        var count = ledger.records.count
        if let runner, runner.mode == .full {
            let good = runner.runnablePrefix(kept)
            if good.code.utf16.count < kept.utf16.count || good.marks < count {
                if good.marks < count {
                    dropNow((good.marks..<count).filter { !ledger.records[$0].mark.isTurnMark })
                }
                rebase(code: good.code, count: good.marks)
                kept = good.code
                count = good.marks
                keep = min(keep, count)
            }
        }

        source = kept
        sent = kept.utf16.count
        doneSeen = false
        finished = false
        pacer.reopen()

        let turn = ledger.records.reduce(1) { max($0, $1.mark.turn ?? 1) } + 1
        keep = min(keep, count)

        let prefix = pieces + "\n"
        let program = JSText.hasPrefix(kept, prefix) ? JSText.suffix(kept, afterUTF16: prefix.utf16.count) : ""
        let separator = !program.isEmpty && program.utf16.last != 0x0A ? "\n" : ""
        earlierCode = program + separator + "__turn(\(turn), \(keep));"
        turnFirstLine = sayTexts.count
        turnFirstMark = count
        lastAnalysis = nil
        statementCache = (-1, [])
        pendingTurn = (turn, keep)

        if !quirks.staleProgramMarkCount { buttons.programMarkCount = nil }

        return ContinuationResult(
            firstLine: sayTexts.count,
            marks: ledger.visibleCount,
            code: earlierCode,
            keep: keep,
            turn: turn,
            start: count,
            releasedIndices: ledger.records.indices.filter {
                ledger.records[$0].released && !ledger.records[$0].mark.isTurnMark
            }
        )
    }

    // MARK: Screen change

    private func onCardTest(among visible: [Int]) -> (@Sendable (CanvasBox) -> Bool)? {
        let cardBoxes = visible.filter { ledger.records[$0].mark.isCardMark }.compactMap { ledger.box($0) }
        return ScreenClassification.onCardTest(cardBoxes: cardBoxes)
    }

    /// The screen changed under a finished drawing. With no card nothing is erased and the host clears it all.
    mutating func keepNotesOnly() -> KeepNotesResult {
        let visible = ledger.visibleIndices
        guard let onCard = onCardTest(among: visible) else { return KeepNotesResult(kept: 0, dropped: 0) }
        let drop = visible.filter { index in
            let mark = ledger.records[index].mark
            if mark.isCardMark || mark.role == .tie { return false }
            return !(ledger.box(index).map(onCard) ?? false)
        }
        dropNow(drop)
        return KeepNotesResult(kept: visible.count - drop.count, dropped: drop.count)
    }

    /// The screen changed while the answer is still told. Pending marks are unaffected.
    mutating func dropPointing() -> DropPointingResult {
        let visible = ledger.visibleIndices
        let onCard = onCardTest(among: visible)
        let drop = visible.filter { index in
            guard ledger.records[index].mark.pointsAtScreen else { return false }
            guard let onCard, let box = ledger.box(index) else { return true }
            return !onCard(box)
        }
        dropNow(drop)
        return DropPointingResult(dropped: drop.count, left: visible.count - drop.count)
    }

    mutating func noteDrawnBox(_ index: Int, box: CanvasBox) {
        guard ledger.records.indices.contains(index) else { return }
        ledger.records[index].drawnBox = box
    }

    /// An editor outside this package erased these marks.
    mutating func noteErased(_ indices: [Int]) {
        for index in indices where ledger.records.indices.contains(index) {
            ledger.records[index].erased = true
            ledger.records[index].skip = true
        }
    }

    // MARK: Timeline

    private mutating func statements() -> [StatementRecord] {
        let length = programSoFar.utf16.count
        if statementCache.length == length { return statementCache.statements }
        var list: [StatementRecord] = []
        if let runner {
            let skip = pieces.utf16.count
            for statement in runner.attribute(programSoFar) {
                if statement.end <= skip || statement.endMark <= statement.firstMark { continue }
                let span = JSText.suffix(
                    JSText.prefix(programSoFar, utf16: statement.end), afterUTF16: statement.start)
                let text = StatementLabel.withoutLeadIn(span)
                if JSText.hasPrefix(text, "__turn(") { continue }
                list.append(
                    StatementRecord(
                        label: StatementLabel.short(text),
                        firstMark: statement.firstMark,
                        endMark: statement.endMark,
                        line: BeatRule.beat(ofMark: statement.firstMark, says: lastSays)
                    ))
            }
        }
        statementCache = (length, list)
        return list
    }

    private func progress(_ statement: StatementRecord, now time: Double) -> DrawingTimeline.Statement {
        var started = 0
        var complete = 0
        var first: Double?
        var end: Double?
        for index in statement.firstMark..<statement.endMark {
            guard let entry = drawn[index] else { continue }
            started += 1
            if time >= entry.time + entry.pen { complete += 1 }
            first = min(first ?? entry.time, entry.time)
            end = max(end ?? entry.time + entry.pen, entry.time + entry.pen)
        }
        let marks = statement.endMark - statement.firstMark
        let state: DrawingTimeline.StatementState =
            complete == marks ? .done : started > 0 ? .drawing : .waiting
        return DrawingTimeline.Statement(
            label: statement.label, line: statement.line, state: state, first: first, end: end,
            drawnMarks: started, marks: marks)
    }

    mutating func timeline() -> DrawingTimeline {
        let time = now()
        let lines = lastSays.enumerated().map { k, say in
            DrawingTimeline.Line(k: k, text: say.text, start: lineClock.starts[k], length: lineClock.lengths[k])
        }
        return DrawingTimeline(
            lines: lines, statements: statements().map { progress($0, now: time) }, frames: nil)
    }

    mutating func renderSubtitle() {
        guard showSubtitles, subtitleLine >= 0 else {
            effects.append(.caption(nil))
            return
        }
        let k = subtitleLine
        let time = now()
        let chips = statements().compactMap { statement -> SubtitleCaption.Chip? in
            let state = progress(statement, now: time).state
            guard statement.line == k || (statement.line < k && state != .done) else { return nil }
            return SubtitleCaption.Chip(label: statement.label, state: state, late: statement.line < k)
        }
        let heard = lineClock.starts[k].map { time - $0 } ?? 0
        let length = lineClock.lengths[k].map { " / \(formattedSeconds($0))s" } ?? ""
        let header = "beat \(k + 1) of \(lastSays.count) · \(formattedSeconds(heard))s\(length)"
        let text = lastSays.indices.contains(k) ? lastSays[k].text : ""
        effects.append(.caption(SubtitleCaption(header: header, text: text, chips: chips)))
    }

    func ownerLine(ofMark index: Int) -> Int? {
        pacer.items.first { $0.index == index }?.line
    }

    func isDropped(_ index: Int) -> Bool {
        ledger.records.indices.contains(index) && ledger.records[index].dropped
    }
}
