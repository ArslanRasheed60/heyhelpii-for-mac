import Foundation

/// A window of pen time, in seconds on the note's clock.
public typealias InkTimeRange = ClosedRange<Double>

/// The timeline of a note: a pure function of its versions.
public struct InkLiveNote: Sendable, Equatable {
    public var title: Words?
    public var pages: [Page] = []
    public var versionCount = 0
    public var penFreeAt: Double = 0
    public var editStarts: [Double] = []
    public var lastVersionAt: Double?
    public var lastVersionWasEdit = false
    public var lastVersionWasPartial = false
    public var versionArrivals: [Double] = []
    public var focusKnownSince: [FocusKnown] = []
    public var penLastPage: Int?
    public var penLastBlock: Int?

    public init() {}

    public struct FocusKnown: Sendable, Equatable {
        public var from: Double
        public var since: Double
        public init(from: Double, since: Double) {
            self.from = from
            self.since = since
        }
    }

    public struct Page: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: Words
        public var isBoard: Bool
        public var blocks: [Block]
        public var landsAt: Double

        public init(id: String, name: Words, isBoard: Bool, blocks: [Block], landsAt: Double) {
            self.id = id
            self.name = name
            self.isBoard = isBoard
            self.blocks = blocks
            self.landsAt = landsAt
        }
    }

    public struct Stamp<Value: Sendable & Equatable>: Sendable, Equatable {
        public var at: Double
        public var value: Value
        public var edit: Int?

        public init(at: Double, value: Value, edit: Int?) {
            self.at = at
            self.value = value
            self.edit = edit
        }
    }

    public struct Block: Sendable, Equatable, Identifiable {
        public var id: String
        public var stamps: [Stamp<InkDocument.Block>]
        public var words: Words
        public var items: [Item]
        public var landsAt: Double
        public var goneAt: Double?
        public var vanishesAt: Double?
        public var bornInEdit: Int?
        public var goneInEdit: Int?
        public var isPreview = false
        public var penArrivals: [Double] = []
        public var numberShownSince: Double?
        public var numberLineWrittenAt: Double?

        public init(id: String, stamps: [Stamp<InkDocument.Block>], words: Words, items: [Item], landsAt: Double) {
            self.id = id
            self.stamps = stamps
            self.words = words
            self.items = items
            self.landsAt = landsAt
        }

        /// The newest document value.
        public var current: InkDocument.Block { stamps.last!.value }
        public var kind: InkDocument.Kind { current.kind }

        /// The value showing at `clock`: the last stamp at or before it, or the first.
        public func stamp(at clock: Double) -> Stamp<InkDocument.Block> {
            stamps.last(where: { $0.at <= clock + InkPenTiming.epsilon }) ?? stamps[0]
        }

        public func document(at clock: Double) -> InkDocument.Block {
            var value = stamp(at: clock).value
            guard InkLiveNote.changeMemoryKinds.contains(value.kind),
                  let index = stamps.lastIndex(where: { $0.at <= clock + InkPenTiming.epsilon }), index > 0 else { return value }
            let newest = stamps[index]
            let previous = stamps[index - 1]
            var changed = false
            for (key, newValue) in newest.value.attributes where !key.hasPrefix("_") {
                let oldValue = previous.value.attributes[key]
                guard oldValue != newValue else { continue }
                if let oldValue { value.attributes["_prev_" + key] = oldValue }
                changed = true
            }
            if changed {
                value.attributes["_changed_at"] = String(newest.at)
                if let edit = newest.edit { value.attributes["_changed_edit"] = String(edit) }
            }
            let newNumber = newest.value.attribute("big", "value")
            let oldNumber = previous.value.attribute("big", "value")
            if newNumber != oldNumber, let oldNumber { value.attributes["_was"] = oldNumber }
            return value
        }

        public func isGone(at clock: Double) -> Bool {
            if let vanishesAt, clock >= vanishesAt { return true }
            return false
        }
    }

    /// Kinds with number memory: the dashboard tile set plus figure and answer.
    public static let changeMemoryKinds: Set<InkDocument.Kind> = [.figure, .spark, .status, .progress, .tally, .streak, .countdown, .answer]

    public struct Item: Sendable, Equatable, Identifiable {
        public var id: String
        public var stamps: [Stamp<InkDocument.Item>]
        public var words: Words
        public var cells: [Words]
        public var detail: Words?
        public var landsAt: Double
        public var goneAt: Double?
        public var vanishesAt: Double?
        public var goneInEdit: Int?
        public var isPreview = false

        public init(id: String, stamps: [Stamp<InkDocument.Item>], words: Words, cells: [Words], detail: Words?, landsAt: Double) {
            self.id = id
            self.stamps = stamps
            self.words = words
            self.cells = cells
            self.detail = detail
            self.landsAt = landsAt
        }

        public var current: InkDocument.Item { stamps.last!.value }

        public func stamp(at clock: Double) -> Stamp<InkDocument.Item> {
            stamps.last(where: { $0.at <= clock + InkPenTiming.epsilon }) ?? stamps[0]
        }
    }

    /// Text with time-stamped segments.
    public struct Words: Sendable, Equatable {
        public var segments: [Segment]
        public var asOf: Double?
        public var reservedUntil: Double?

        public init(segments: [Segment] = [], asOf: Double? = nil, reservedUntil: Double? = nil) {
            self.segments = segments
            self.asOf = asOf
            self.reservedUntil = reservedUntil
        }

        /// Live text with markers.
        public var text: String { segments.filter(\.isLive).map(\.text).joined() }
        public var isEmpty: Bool { segments.isEmpty }

        /// True while any segment's writing or striking window is still ahead of `clock`.
        public func isMoving(at clock: Double) -> Bool {
            segments.contains { segment in
                (segment.written.map { clock < $0.upperBound } ?? false)
                    || (segment.struck.map { clock < $0.upperBound } ?? false)
            }
        }

        /// The last time any pen work on these words finishes.
        public var settlesAt: Double? {
            segments.compactMap { segment -> Double? in
                [segment.written?.upperBound, segment.struck?.upperBound, segment.vanishesAt].compactMap { $0 }.max()
            }.max()
        }

        public var firstWrittenAt: Double? { segments.compactMap { $0.written?.lowerBound }.min() }
    }

    public struct Segment: Sendable, Equatable {
        public var text: String
        public var written: InkTimeRange?
        public var struck: InkTimeRange?
        public var vanishesAt: Double?
        public var edit: Int?
        public var struckInEdit: Int?
        public var isPreview: Bool

        public init(text: String, written: InkTimeRange? = nil, struck: InkTimeRange? = nil, vanishesAt: Double? = nil, edit: Int? = nil, struckInEdit: Int? = nil, isPreview: Bool = false) {
            self.text = text
            self.written = written
            self.struck = struck
            self.vanishesAt = vanishesAt
            self.edit = edit
            self.struckInEdit = struckInEdit
            self.isPreview = isPreview
        }

        public var isLive: Bool { struck == nil && vanishesAt == nil }

        /// Characters the pen has reached by `clock`.
        public func charactersWritten(at clock: Double) -> Int {
            guard let written else { return text.count }
            let span = written.upperBound - written.lowerBound
            guard span > 0 else { return clock >= written.lowerBound ? text.count : 0 }
            return InkPenTiming.charactersWritten(text, fraction: (clock - written.lowerBound) / span)
        }
    }

    public struct PenFocus: Sendable, Equatable {
        public var at: Double
        public var until: Double
        public var placeID: String
        public var itemID: String?
        public var knownSince: Double
        public var isLanding: Bool

        public init(at: Double, until: Double, placeID: String, itemID: String? = nil, knownSince: Double, isLanding: Bool) {
            self.at = at
            self.until = until
            self.placeID = placeID
            self.itemID = itemID
            self.knownSince = knownSince
            self.isLanding = isLanding
        }
    }
}

/// When the pen is busy, and when it arrives somewhere.
public struct InkPenSchedule: Sendable, Equatable {
    public var busy: [InkTimeRange]
    public var arrivals: [Double]

    public init(busy: [InkTimeRange] = [], arrivals: [Double] = []) {
        self.busy = busy
        self.arrivals = arrivals
    }

    public func isBusy(at clock: Double) -> Bool {
        busy.contains { $0.contains(clock) }
    }
}

/// A row's state on the clock.
public struct InkRowMotion: Sendable, Equatable {
    public enum State: Sendable, Equatable { case settled, moving, notYet }

    public var windows: [InkTimeRange]

    public init(windows: [InkTimeRange]) {
        self.windows = windows
    }

    public func state(at clock: Double) -> State {
        guard let first = windows.map(\.lowerBound).min(), let last = windows.map(\.upperBound).max() else { return .settled }
        if clock < first { return .notYet }
        return clock >= last ? .settled : .moving
    }
}

/// A clock for the live engine and store: seconds on the same base as version timestamps.
public protocol InkClock: Sendable {
    func now() -> Double
}

public struct InkSystemClock: InkClock {
    public init() {}
    public func now() -> Double { Date().timeIntervalSince1970 }
}
