/// Tunables of one pacer. `screenCanvas` is what the drawing canvas uses; the other values only exist so
/// the reference vectors for the engine's defaults can run.
public struct PacerConfiguration: Sendable, Equatable {
    public enum Speech: Sendable, Equatable {
        /// Lines start only when the host says so.
        case external
        /// Lines run back to back at `wordsPerSecond`. Not used by the canvas.
        case estimate
    }

    public var speech: Speech
    public var wordsPerSecond: Double
    public var gap: Double
    public var lead: Double
    public var tail: Double
    public var minPace: Double
    public var maxSlow: Double
    public var rushPace: Double
    public var maxSpread: Double

    public init(
        speech: Speech = .estimate,
        wordsPerSecond: Double = PacingConstants.wordsPerSecond,
        gap: Double = PacingConstants.estimatedLineGap,
        lead: Double = PacingConstants.lead,
        tail: Double = PacingConstants.tail,
        minPace: Double = PacingConstants.defaultMinPace,
        maxSlow: Double = PacingConstants.defaultMaxSlow,
        rushPace: Double? = nil,
        maxSpread: Double = .infinity
    ) {
        self.speech = speech
        self.wordsPerSecond = wordsPerSecond
        self.gap = gap
        self.lead = lead
        self.tail = tail
        self.minPace = minPace
        self.maxSlow = maxSlow
        self.rushPace = min(rushPace ?? minPace, minPace)  // RUSH, clamped to FAST
        self.maxSpread = maxSpread
    }

    public static let engineDefaults = PacerConfiguration()

    public static let screenCanvas = PacerConfiguration(
        speech: .external,
        minPace: PacingConstants.screenMinPace,
        maxSlow: PacingConstants.screenMaxSlow,
        rushPace: PacingConstants.screenRushPace,
        maxSpread: PacingConstants.screenMaxSpread
    )
}

/// Decides when each mark is released and how fast it runs.
///
/// Pace and spread are not decided when a mark arrives or when its line starts. Every planning pass recomputes
/// them from scratch for every unreleased item, so they are settled at the moment of release from what is known then.
public struct DrawingPacer: Sendable {
    public struct Line: Sendable, Equatable {
        public let index: Int
        public let text: String
        public let words: Int
        public let arrive: Double
        public fileprivate(set) var start: Double?
        public fileprivate(set) var end: Double?
    }

    public struct Item: Sendable, Equatable {
        /// The mark's program index.
        public let index: Int
        public let arrive: Double
        /// `nil`: no owner yet, which holds this item and everything after it. `DrawingPacer.noLine` (-1): no line
        /// at all, so it runs at pace 1. Otherwise the owning line.
        public fileprivate(set) var line: Int?
        public let dur: Double
        public let adv: Double
        public fileprivate(set) var plannedTime: Double?
        public fileprivate(set) var pace: Double = 1
        public fileprivate(set) var gap: Double = 0
        public fileprivate(set) var releaseTime: Double?
    }

    public struct Window: Sendable, Equatable {
        public var start: Double
        public var end: Double
    }

    public static let noLine = -1

    public let configuration: PacerConfiguration
    public private(set) var lines: [Line] = []
    public private(set) var items: [Item] = []
    /// Released items never leave `items`.
    public private(set) var releasedCount = 0
    public private(set) var closedThrough = -1
    public private(set) var programDone = false
    public private(set) var isRushing = false

    public init(configuration: PacerConfiguration = .screenCanvas) {
        self.configuration = configuration
    }

    // MARK: Building up

    @discardableResult
    public mutating func addLine(text: String, at time: Double) -> Int {
        let index = lines.count
        lines.append(Line(index: index, text: text, words: JSText.wordCount(text), arrive: time, start: nil, end: nil))
        return index
    }

    public mutating func addItem(index: Int, natural: NaturalTiming, at time: Double) {
        items.append(Item(index: index, arrive: time, line: nil, dur: natural.dur, adv: natural.adv))
    }

    /// Ignores a mark that is no longer here, so a drop cannot strand an owner assignment.
    public mutating func assign(index: Int, toLine line: Int) {
        var position = items.count - 1
        while position >= releasedCount {
            if items[position].index == index {
                items[position].line = line
                return
            }
            position -= 1
        }
    }

    public mutating func close(line: Int) {
        closedThrough = max(closedThrough, line)
    }

    public mutating func closeAll() {
        programDone = true
    }

    /// `finishNow` in the engine. The canvas cannot reach it. It exists for vector V20.
    public mutating func rush() {
        isRushing = true
    }

    /// First write wins.
    public mutating func start(line k: Int, at time: Double) {
        guard lines.indices.contains(k), lines[k].start == nil else { return }
        lines[k].start = time
    }

    /// Always overwrites, and also sets the start if it was unset. A line not ingested yet is a no-op.
    public mutating func end(line k: Int, at time: Double) {
        guard lines.indices.contains(k) else { return }
        if lines[k].start == nil { lines[k].start = time }
        lines[k].end = time
    }

    /// Removes unreleased items whose mark index is gone.
    @discardableResult
    public mutating func drop(where gone: (Int) -> Bool) -> [Item] {
        var dropped: [Item] = []
        var position = items.count - 1
        while position >= releasedCount {
            if gone(items[position].index) {
                dropped.append(items.remove(at: position))
            }
            position -= 1
        }
        return dropped
    }

    /// Takes more lines and strokes after the program was done. `closedThrough` is left as it is.
    public mutating func reopen() {
        programDone = false
        isRushing = false
    }

    // MARK: Reading

    public var isEmpty: Bool { releasedCount >= items.count }

    /// `T(k)`. `nil` when the line has not been heard, which stops the planning pass there.
    public func window(ofLine k: Int) -> Window? {
        var memo: [Int: Window?] = [:]
        return window(ofLine: k, memo: &memo)
    }

    private func window(ofLine k: Int, memo: inout [Int: Window?]) -> Window? {
        if let known = memo[k] { return known }
        var result: Window?
        if lines.indices.contains(k) {
            let line = lines[k]
            var start = line.start
            if start == nil, configuration.speech == .estimate {
                let previous = k > 0 ? window(ofLine: k - 1, memo: &memo) : nil
                if k == 0 || previous != nil {
                    start = max(line.arrive, previous.map { $0.end + configuration.gap } ?? line.arrive)
                }
            }
            if let start {
                let end = line.end ?? start + Double(line.words) / configuration.wordsPerSecond
                result = Window(start: start, end: max(end, start + PacingConstants.minimumWindow))
            }
        }
        memo[k] = .some(result)
        return result
    }

    // MARK: Planning

    /// One planning pass. Recomputes `plannedTime`, `pace` and `gap` for every unreleased item.
    public mutating func plan(at now: Double) {
        if isRushing {
            var time = now
            for position in releasedCount..<items.count {
                items[position].plannedTime = time
                items[position].pace = PacingConstants.rushedPace
                items[position].gap = items[position].adv * PacingConstants.rushedGapFactor
                time += items[position].gap
            }
            return
        }

        var cursor = now
        if releasedCount > 0, let lastRelease = items[releasedCount - 1].releaseTime {
            cursor = max(now, lastRelease + items[releasedCount - 1].gap)
        }

        var memo: [Int: Window?] = [:]
        var position = releasedCount
        planning: while position < items.count {
            guard let line = items[position].line else { break planning }

            var runEnd = position + 1
            while runEnd < items.count, items[runEnd].line == line { runEnd += 1 }

            if line < 0 {
                for item in position..<runEnd {
                    items[item].plannedTime = cursor
                    items[item].pace = 1
                    items[item].gap = items[item].adv
                    cursor += items[item].adv
                }
                position = runEnd
                continue
            }

            guard let window = window(ofLine: line, memo: &memo) else { break planning }

            let windowStart = max(cursor, window.start + configuration.lead)
            let available = window.end - configuration.tail - windowStart
            let isClosed = programDone || line <= closedThrough

            var advanceSum = 0.0
            for item in position..<(runEnd - 1) { advanceSum += items[item].adv }
            let lastDur = items[runEnd - 1].dur

            var fit: Double
            if available <= PacingConstants.availDeadZone {
                fit = 0
            } else {
                let work = advanceSum + lastDur
                fit = available / (work != 0 ? work : PacingConstants.noWorkDenominator)
            }
            if !isClosed { fit = min(fit, PacingConstants.openLineCap) }

            let pace: Double
            var spread: Double
            if fit < configuration.minPace {
                pace = max(configuration.rushPace, fit)
                spread = pace
            } else {
                pace = min(fit, configuration.maxSlow)
                spread = fit
                if isClosed, fit > configuration.maxSlow, advanceSum > 0 {
                    spread = max(configuration.maxSlow, (available - configuration.maxSlow * lastDur) / advanceSum)
                }
            }
            spread = min(spread, configuration.maxSpread)

            var time = windowStart
            for item in position..<runEnd {
                items[item].plannedTime = time
                items[item].pace = pace
                items[item].gap = items[item].adv * spread
                time += items[item].gap
            }
            cursor = time
            position = runEnd
        }

        while position < items.count {
            items[position].plannedTime = nil
            position += 1
        }
    }

    /// Releases everything due at `now`, in index order. Several items can go in one call when their advances are 0.
    public mutating func due(at now: Double) -> [Item] {
        var released: [Item] = []
        while true {
            plan(at: now)
            guard releasedCount < items.count,
                let planned = items[releasedCount].plannedTime,
                planned <= now + PacingConstants.releaseTolerance
            else { break }
            items[releasedCount].releaseTime = now
            released.append(items[releasedCount])
            releasedCount += 1
        }
        return released
    }

    public mutating func nextAt(_ now: Double) -> Double? {
        plan(at: now)
        guard releasedCount < items.count else { return nil }
        return items[releasedCount].plannedTime
    }
}
