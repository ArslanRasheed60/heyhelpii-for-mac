import Foundation

/// Step and time limits of a turn, with the one-time wrap-up messages at 80%.
public struct TurnBudget: Sendable, Equatable {
    public enum Decision: Sendable, Equatable {
        case proceed
        case proceedWithWrapUp(ContextNote)
        case overStepLimit(limit: Int)
        case overWallLimit(seconds: TimeInterval)
    }

    public static let wrapUpFraction = 0.8

    /// Whose words the wrap-up notes use. A job files a report.
    public enum WrapUpCopy: Sendable, Equatable {
        case job
        case drive
        case keepsGoing

        var wrapsUp: Bool { self != .keepsGoing }

        func stepsNote(taken: Int, limit: Int) -> String {
            switch self {
            case .keepsGoing: ""
            case .job:
                "You have used \(taken) of \(limit) steps for this turn. Wrap up now: finish what matters most, check it, and give your final message in the required format."
            case .drive:
                "You have used \(taken) of \(limit) screen steps for this drive. Finish what matters most on screen, then say so in one line and call end_screen_takeover."
            }
        }

        var timeNote: String {
            switch self {
            case .keepsGoing: ""
            case .job: "About 80% of the time for this turn has gone. Wrap up now: finish what matters most and give your final message in the required format."
            case .drive: "About 80% of the time for this drive has gone. Finish what matters most on screen, then say so in one line and call end_screen_takeover."
            }
        }
    }

    public let stepLimit: Int?
    public let wallLimit: TimeInterval?
    public let copy: WrapUpCopy
    public private(set) var stepsTaken = 0
    private var warnedSteps = false
    private var warnedTime = false

    public init(stepLimit: Int?, wallLimit: TimeInterval?, copy: WrapUpCopy = .job) {
        self.stepLimit = stepLimit
        self.wallLimit = wallLimit
        self.copy = copy
    }

    /// Call before each model request.
    public mutating func beginStep(elapsed: TimeInterval) -> Decision {
        if let stepLimit, stepsTaken >= stepLimit { return .overStepLimit(limit: stepLimit) }
        if let wallLimit, elapsed >= wallLimit { return .overWallLimit(seconds: wallLimit) }

        var wrapUps: [String] = []
        if copy.wrapsUp, let stepLimit, !warnedSteps, stepsTaken >= Int((Self.wrapUpFraction * Double(stepLimit)).rounded(.up)) {
            warnedSteps = true
            wrapUps.append(copy.stepsNote(taken: stepsTaken, limit: stepLimit))
        }
        if copy.wrapsUp, let wallLimit, !warnedTime, elapsed >= Self.wrapUpFraction * wallLimit {
            warnedTime = true
            wrapUps.append(copy.timeNote)
        }
        stepsTaken += 1
        return wrapUps.isEmpty ? .proceed : .proceedWithWrapUp(ContextNote(prefix: "[App]", body: wrapUps.joined(separator: " ")))
    }
}

public struct WebSearchBudget: Sendable, Equatable {
    public enum Purpose: String, Sendable {
        case find, verify
    }

    public let total: Int
    public let reservedForVerify: Int
    public let perStep: Int
    public private(set) var used = 0
    public private(set) var usedThisStep = 0

    public init(total: Int = 10, reservedForVerify: Int = 2, perStep: Int = 3) {
        self.total = total
        self.reservedForVerify = reservedForVerify
        self.perStep = perStep
    }

    public mutating func beginStep() {
        usedThisStep = 0
    }

    /// For a client-run search: nil means go ahead, and the search is counted. Otherwise the reason to send back.
    public mutating func admit(purpose: Purpose) -> String? {
        if usedThisStep >= perStep {
            return "At most \(perStep) searches in one step. Read what you already found with fetch_url, or search again next step."
        }
        if used >= total {
            return "This job has spent its whole search budget (\(total) of \(total)). Read pages with fetch_url and wrap up with what you have."
        }
        if purpose == .find, used >= total - reservedForVerify {
            return "No find searches left (\(used) of \(total)). \(total - used) remain for verifying one fact on an official page, or read pages with fetch_url."
        }
        used += 1
        usedThisStep += 1
        return nil
    }

    /// Hosted search carries no purpose and is counted after the fact from the response.
    public mutating func recordHostedSearches(_ count: Int) {
        used += count
        usedThisStep += count
    }

    public var remaining: Int { max(0, total - used) }

    /// `max_uses` for hosted search. It only changes when the budget nears its end, because changing tools invalidates the
    /// prompt cache.
    public var hostedMaxUses: Int? {
        remaining == 0 ? nil : min(perStep, remaining)
    }

    /// A note once only the verify searches are left, since hosted search cannot enforce purpose itself.
    public var verifyOnlyNote: ContextNote? {
        guard remaining > 0, used >= total - reservedForVerify else { return nil }
        return ContextNote(prefix: "[App]", body: "Only \(remaining) search\(remaining == 1 ? "" : "es") left. Use them only to verify a fact on an official page.")
    }

    public static func hostedSearchCount(in blocks: [JSONValue]) -> Int {
        blocks.filter { $0["type"]?.stringValue == "server_tool_use" && $0["name"]?.stringValue == "web_search" }.count
    }
}

public struct SpokenFillers: Sendable, Equatable {
    /// How long a spoken turn waits for its first line, or a running web search, before a filler.
    public static let firstLineWait: TimeInterval = 1.4
    /// How long the first line may then take.
    public static let firstLinePatience: TimeInterval = 90
    public static let firstLinePatienceAfterFiller: TimeInterval = 95
    public static let pacingFillerSpacing: TimeInterval = 180
    public static let pacingFillerDelay: TimeInterval = 4

    public static let waiting = ["One sec.", "Sure, one sec.", "Mm, let me see.", "Okay."]
    public static let webSearch = ["Let me look that up.", "Let me check online.", "Let me search for that."]
    public static let pacing = "Almost there."

    private var counter = 0

    public init() {}

    /// Picked round-robin by one shared counter.
    public mutating func next(searchingTheWeb: Bool) -> String {
        let list = searchingTheWeb ? Self.webSearch : Self.waiting
        defer { counter += 1 }
        return list[counter % list.count]
    }
}

/// The preamble rule for a tool call in a spoken turn.
public enum ToolPreamble {
    /// How recent a deeper hand-off must be for the short word rotation.
    public static let delegationWindow: TimeInterval = 600
    public static let shortWords = ["One sec.", "Mm-hm.", "Okay."]

    public enum Rule: Sendable, Equatable {
        case none
        case word(String)
        case warmBeat
    }

    /// Drawing mode: no preamble. After a recent delegation: two of three turns none, one of three a short word. Otherwise
    /// one warm beat of five words or fewer.
    public static func rule(drawingMode: Bool, secondsSinceDelegation: TimeInterval?, turnCounter: Int) -> Rule {
        if drawingMode { return .none }
        if let seconds = secondsSinceDelegation, seconds < delegationWindow {
            guard turnCounter % 3 == 2 else { return .none }
            return .word(shortWords[(turnCounter / 3) % shortWords.count])
        }
        return .warmBeat
    }
}
