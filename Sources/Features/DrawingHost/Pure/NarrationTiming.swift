import Foundation

/// Exact numbers of the narration driver.
public enum NarrationTiming {
    public static let poll = 0.040
    /// How long a spoken answer may be silent before a short filler. A pause of up to about two seconds reads as
    /// thinking; past that a filler keeps the conversation alive.
    public static let beforeFillerWait = 2.5
    public static let firstLineDeadline = 90.0
    public static let firstLineDeadlineAfterFiller = 95.0
    public static let fillerArrivalWait = 4.0
    public static let firstLineArrivalWait = 20.0
    public static let laterLineArrivalWait = 30.0
    public static let playbackBeganWait = 60.0
    public static let nextLineWait = 10.0
    public static let unfinishedProgramWait = 45.0
    public static let droppedLineCutWindow = 10.0
    public static let firstLineAudioWait = 6.0
    public static let voiceIdleWait = 30.0
    /// More than this many consecutive idle polls means the voice is done (about 240 ms).
    public static let voiceIdlePolls = 5
    public static let afterFinishSleep = 1.2
    public static let continuationSettleWait = 1.15
    public static let reopenSleep = 0.450
    public static let visibilityLogDelay = 1.5
    public static let clickTargetWait = 8.0
    public static let pacingFillerGap = 180.0
    public static let pacingFillerAdds = 4.0

    public static let fillers = ["Mm, let me see.", "One sec."]
    public static let pacingFiller = "Almost there."
    public static let webSearchFillers = ["Let me look that up.", "Let me check online.", "Let me search for that."]

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    public static func estimate(_ text: String) -> Double {
        min(6, max(1.6, 0.8 + 0.28 * Double(wordCount(text))))
    }

    public static func textOnlyReveal(_ text: String) -> Double {
        min(estimate(text) * 0.8, max(0.6, Double(wordCount(text)) * 0.24))
    }

    public static func textOnlyHold(_ text: String) -> Double { estimate(text) + 1.2 }

    /// `rate` defaults to 1.0.
    public static func voiceCaptionReveal(_ text: String, rate: Double = 1) -> Double {
        max(0.8, Double(text.count) / (max(0.5, rate) * 14.5))
    }

    public static func voiceCaptionHold(reveal: Double) -> Double { reveal + 1.0 }
}

public enum NarrationOutcome: String, Sendable, Equatable {
    case droppedBeforeFirstLine = "dropped_before_first_line"
    case stoppedMidway = "stopped_midway"
    case completed
    case targetArmed = "target_armed"
    case failed
    case superseded
}

public enum NarrationFailureLine {
    public static let rateLimited = "That's a lot of asks at once. Wait a minute and try again."
    public static let noDrawing = "Sorry, that drawing didn't work out. Ask me once more."
    public static let noAnswer = "Sorry, no answer came back this time. Ask me once more."
    public static let notThrough = "Sorry, the drawing never arrived. Ask me once more."
    public static let screenChanged = "Your screen moved on before I could draw it. Ask again if you still want it."

    /// When no line could be told. A stale screen says `screenChanged` unless the reason is an app switch or a Space
    /// change, which say nothing. Otherwise, on the one-brain lane: no failure says nothing, a failure
    /// starting "HTTP 429" says `rateLimited`, any other `noAnswer`; on the other lane: no failure says `notThrough`, a
    /// failure `noDrawing`.
    public static func line(failure: String?, isStale: Bool, staleReason: StaleReason?, isBrainTurn: Bool) -> String? {
        if isStale { return staleReason == .appSwitch || staleReason == .spaceChange ? nil : screenChanged }
        if isBrainTurn {
            guard let failure else { return nil }
            return failure.hasPrefix("HTTP 429") ? rateLimited : noAnswer
        }
        return failure == nil ? notThrough : noDrawing
    }
}
