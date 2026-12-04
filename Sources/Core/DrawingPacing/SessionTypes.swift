/// A mark coming off the card: the pen runs backwards over its strokes and everything else fades, then it is removed.
/// Runs on `AnimationCurve.editMotion`.
public struct EraseMotion: Sendable, Equatable {
    public var index: Int
    public var delay: Double
    public var duration: Double
    /// The mark has pen strokes to run back over.
    public var runsPenBack: Bool
    /// The mark has something else to fade: a wash, a dot, words.
    public var fades: Bool

    public init(index: Int, delay: Double, duration: Double, runsPenBack: Bool, fades: Bool) {
        self.index = index
        self.delay = delay
        self.duration = duration
        self.runsPenBack = runsPenBack
        self.fades = fades
    }
}

/// How an edit mark ran on the card.
public struct EditExecution: Sendable, Equatable {
    /// Seconds from release to the edit's start.
    public var delay: Double
    public var pace: Double
    public var took: Double

    public init(delay: Double, pace: Double, took: Double) {
        self.delay = delay
        self.pace = pace
        self.took = took
    }
}

/// A mark the pacer let go: everything a painter needs.
public struct MarkRelease: Sendable, Equatable {
    public var index: Int
    public var mark: PacedMark
    public var releaseTime: Double
    /// `p`, frozen at release.
    public var pace: Double
    /// Frozen at release.
    public var gap: Double
    /// The pacer's owner: a line, or `DrawingPacer.noLine`. See `BeatRule` for the other rule.
    public var line: Int?
    public var flight: Double
    /// `nil` when an earlier edit erased the mark before it was drawn. Nothing is painted, yet buttons and sounds still
    /// see the release.
    public var schedule: PaintedSchedule?
    /// `max(0, startsIn(i))`, or the fallback for marks with nothing painted.
    public var soundDelay: Double
    public var soundDuration: Double
    public var edit: EditExecution?
}

/// What the session asks the host to do. Drain these after every call.
public enum DrawingSessionEffect: Sendable, Equatable {
    case release(MarkRelease)
    /// `HOST.buttonReady`: the button may appear after `delay` seconds.
    case buttonReady(mark: Int, delay: Double)
    case erase([EraseMotion])
    /// The debug subtitle, or `nil` to take it down.
    case caption(SubtitleCaption?)
    /// Take everything off the screen at once, with no erase animation.
    case clearCanvas
    case finished
}

public struct StreamOptions: Sendable, Equatable {
    /// The canvas width and height in canvas units: the screenshot, about 1280 wide.
    public var w: Double
    public var h: Double
    /// The drawing's width on the display, in points.
    public var width: Double
    public var subtitles: Bool
    public var ink: String?

    public init(w: Double, h: Double, width: Double, subtitles: Bool = false, ink: String? = nil) {
        self.w = w
        self.h = h
        self.width = width
        self.subtitles = subtitles
        self.ink = ink
    }
}

/// The state of a session.
public enum DrawingSessionState: Sendable, Equatable {
    case idle
    case open
    case programDone
    case finished
    case wholeCard
}

public struct ContinuationResult: Sendable, Equatable {
    public var firstLine: Int
    /// Marks on the card now, whether or not their ink has started.
    public var marks: Int
    /// The program that stays on the card, without the pieces, ending in `__turn(n, keep);`.
    public var code: String
    public var keep: Int
    public var turn: Int
    /// The index of the next mark. The turn mark itself takes this one, so new marks start one after it.
    public var start: Int
    /// Marks that have really been released, for a replay record. Without it, a later `__turn` that reuses an old `keep`
    /// would lose them.
    public var releasedIndices: [Int]
}

public struct KeepNotesResult: Sendable, Equatable, Codable {
    public var kept: Int
    public var dropped: Int

    public init(kept: Int, dropped: Int) {
        self.kept = kept
        self.dropped = dropped
    }
}

public struct DropPointingResult: Sendable, Equatable, Codable {
    public var dropped: Int
    public var left: Int

    public init(dropped: Int, left: Int) {
        self.dropped = dropped
        self.left = left
    }
}

/// `state()` for the model: the card description is built elsewhere, from these settings.
public struct CardStateRequest: Sendable, Equatable {
    public var drawnOnly = true
    public var maxCharacters = 12000
    /// A continued drawing reads as finished: the host asks right after `continueStream`, before the new turn draws.
    public var reportsFinished: Bool
}

public struct StreamLog: Sendable, Equatable {
    public struct LineEntry: Sendable, Equatable {
        public var k: Int
        public var text: String
        public var arrive: Double
        public var step: Int
        public var turn: Int?
        public var start: Double?
        public var end: Double?
    }

    public struct MarkEntry: Sendable, Equatable {
        public var i: Int
        public var arrive: Double
        public var isTurn: Bool
        public var step: Int?
        public var dur: Double
        public var adv: Double
        public var releaseTime: Double?
        public var pace: Double?
        public var line: Int?
        public var dropped = false
    }

    public var lines: [LineEntry] = []
    public var marks: [MarkEntry] = []
    public var mode: ProgramRunner.Mode?
}

/// Errors and warnings the session collected on the way.
public struct SessionReport: Sendable, Equatable {
    public var errors: [String] = []
    public var warnings: [String] = []
}
