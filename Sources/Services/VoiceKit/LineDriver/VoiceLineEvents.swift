import Foundation

/// What a canvas must accept from the voice. `DrawingPacing.DrawingSession` has exactly these methods, so `extension
/// DrawingSession: VoiceLineClock {}` conforms with no code.
public protocol VoiceLineClock {
    @discardableResult mutating func line(_ k: Int) -> Bool
    @discardableResult mutating func lineLength(_ k: Int, _ seconds: Double) -> Bool
    @discardableResult mutating func finish() -> Bool
}

public enum VoiceLineEvent: Sendable, Equatable {
    case line(Int)
    case lineLength(Int, Double)
    case finish

    public func apply<Clock: VoiceLineClock>(to clock: inout Clock) {
        switch self {
        case .line(let k): clock.line(k)
        case .lineLength(let k, let seconds): clock.lineLength(k, seconds)
        case .finish: clock.finish()
        }
    }
}

public enum ScreenDrawingNarrationOutcome: Sendable, Equatable {
    case droppedBeforeFirstLine(reason: String)
    case stoppedMidway(reason: String)
    case completed
    case targetArmed
    case failed
    case superseded
}

/// Where a note goes: a `[helpii drawing]` system item on the voice client, or an `[App]` item on the brain thread.
public enum VoiceNarrationNote: Sendable, Equatable {
    case contextNote(String)
    case brainThreadNote(String)
}

/// Why a drawing went stale, from the canvas event.
public enum ScreenChangeReason {
    public static func phrase(forEvent event: String) -> String {
        switch event {
        case "click": "the user clicked"
        case "scroll": "the user scrolled"
        case "app switch": "the user switched apps"
        case "space change": "the user switched Spaces"
        case "window moved": "the window under it moved"
        case "window closed": "the window under it closed"
        case "another window in front": "another window was placed over it"
        default: "the screen changed"
        }
    }
}

/// The conversation notes for each outcome, so the model knows what was said.
public enum NarrationNotes {
    public static func completed(spoken: [String]) -> String {
        "[helpii drawing] You drew this on the user's screen and said: \"\(spoken.joined(separator: " "))\" It's finished; only repeat it if asked. The drawing remains visible until it's cleared or the screen changes, so they may ask for edits."
    }

    public static func droppedBeforeFirstLine(reason: String, remaining: String) -> String {
        let tail = remaining.isEmpty ? "" : " Its words would have been: \"\(remaining)\""
        return "[helpii drawing] The drawing never started because \(reason), so nothing was said.\(tail)"
    }

    public static func stoppedMidway(spoken: [String], reason: String, keptCards: Bool, remaining: String) -> String {
        let fate = keptCards ? "its marks were removed from the screen (its cards remain)." : "the whole drawing was removed."
        let tail = remaining.isEmpty ? "" : " It still had to say: \"\(remaining)\""
        return "[helpii drawing] While drawing on the user's screen you said: \"\(spoken.joined(separator: " "))\" It halted at that point because \(reason), and \(fate)\(tail) If the user wants you to continue, route it to the drawing lane so the remainder is drawn over the current screen."
    }

    public static func brainThreadStopped(spoken: [String], reason: String, remaining: String) -> String {
        let place = spoken.isEmpty ? "before any words" : "after \"\(spoken.joined(separator: " "))\""
        let tail = remaining.isEmpty ? "" : " It still had to say: \"\(remaining)\""
        return "[App] Your previous answer was cut short \(place) because \(reason).\(tail) If they want you to carry on, pick up from what their screen shows now."
    }
}

/// The filler lists, as data. Picked round robin by a counter that outlives one narration.
public enum VoiceFillerLines {
    public static let general = ["One sec.", "Sure, one sec.", "Mm, let me see.", "Okay."]
    public static let almostThere = "Almost there."
    public static let webSearch = ["Let me look that up.", "Let me check online.", "Let me search for that."]
    /// "Almost there." at most this often.
    public static let almostThereMinimumSpacing: TimeInterval = 180
}

public struct VoiceFillerState: Sendable, Equatable {
    public private(set) var generalCount = 0
    public private(set) var webSearchCount = 0
    public var lastAlmostThereAt: TimeInterval?

    public init() {}

    public mutating func nextGeneral() -> String {
        defer { generalCount += 1 }
        return VoiceFillerLines.general[generalCount % VoiceFillerLines.general.count]
    }

    public mutating func nextWebSearch() -> String {
        defer { webSearchCount += 1 }
        return VoiceFillerLines.webSearch[webSearchCount % VoiceFillerLines.webSearch.count]
    }
}

/// A line handed early must not talk over a stopped drawing: the next playback-began within 10 s interrupts.
public struct DroppedLineCut: Sendable, Equatable {
    public static let deadlineSeconds = 10.0

    public private(set) var generation: Int?
    public private(set) var deadline: TimeInterval = 0

    public init() {}

    public mutating func arm(generation: Int, now: TimeInterval) {
        self.generation = generation
        deadline = now + Self.deadlineSeconds
    }

    /// Consumes the cut. `true` means interrupt now.
    public mutating func consume(generation current: Int, now: TimeInterval) -> Bool {
        guard let generation = self.generation else { return false }
        self.generation = nil
        return generation == current && now < deadline
    }
}

/// One spoken response that narrates several beats, with the drawing kept in step.
public struct WalkthroughSync: Sendable, Equatable {
    public let beatFractions: [Double]
    public let drawLeadFraction: Double
    public private(set) var playbackFraction = 0.0
    public private(set) var isFinished = false

    public init(beatFractions: [Double], drawLead: Double) {
        self.beatFractions = beatFractions
        drawLeadFraction = max(0, drawLead)
    }

    /// Clamps to 0–1 and only moves forward.
    public mutating func update(playbackFraction fraction: Double) {
        playbackFraction = max(playbackFraction, min(1, max(0, fraction)))
    }

    public mutating func finish() {
        isFinished = true
    }

    /// A waiter for beat `index` is released once playback reaches its fraction, less the draw lead.
    public func hasReached(beat index: Int) -> Bool {
        guard beatFractions.indices.contains(index) else { return isFinished }
        return isFinished || playbackFraction >= beatFractions[index] - drawLeadFraction
    }
}
