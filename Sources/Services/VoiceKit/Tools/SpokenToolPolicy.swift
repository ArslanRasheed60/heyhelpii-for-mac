import Foundation

/// A tool call as the stream reveals it.
public struct SpokenToolCall: Sendable, Equatable {
    public var callID: String
    public var name: String
    public var arguments: String
    public var isAsync: Bool

    public init(callID: String, name: String, arguments: String = "{}", isAsync: Bool = false) {
        self.callID = callID
        self.name = name
        self.arguments = arguments
        self.isAsync = isAsync
    }
}

/// The name sets behind `OneBrainToolRunner`, as data.
public struct SpokenToolPolicy: Sendable, Equatable {
    public var readOnly: Set<String>
    public var opens: Set<String>
    /// Screen take-over tools. They never start from the stream.
    public var neverEager: Set<String>
    /// Runs even after the user moved on.
    public var exemptFromMovedOn: Set<String>
    public var requiresApproval: Set<String>

    public init(
        readOnly: Set<String>, opens: Set<String>, neverEager: Set<String>, exemptFromMovedOn: Set<String>,
        requiresApproval: Set<String> = []
    ) {
        self.readOnly = readOnly
        self.opens = opens
        self.neverEager = neverEager
        self.exemptFromMovedOn = exemptFromMovedOn
        self.requiresApproval = requiresApproval
    }

    public static let standard = SpokenToolPolicy(
        readOnly: [
            "file_read", "file_list", "helpii_memory", "session_status", "helpii_artifacts",
            "google_calendar_find_events", "find_jobs",
        ],
        opens: ["open_url", "open_artifact", "reveal_artifact", "open_agent_dashboard", "play_on_spotify"],
        neverEager: ["offer_screen_takeover", "start_screen_takeover", "end_screen_takeover"],
        exemptFromMovedOn: ["show_result"])

    /// The approval set holds commands and external actions.
    public static let guarded = SpokenToolPolicy(
        readOnly: ["read_file", "list_files", "read_agent_memory", "read_job", "find_jobs"],
        opens: [],
        neverEager: ["desktop_action"],
        exemptFromMovedOn: ["show_explanation_card"],
        requiresApproval: ["run_command", "bash", "desktop_action"])

    public func isReadOnly(_ name: String) -> Bool { readOnly.contains(name) }
    public func isOpen(_ name: String) -> Bool { opens.contains(name) }

    /// As the stream reveals a call: take-over tools wait, approvals wait, and an opening `isAsync` call waits while
    /// the answer points at the screen, because it would move what the answer points at.
    public func startsEagerly(_ call: SpokenToolCall, latestAnswerPointsAtScreen: Bool) -> Bool {
        if neverEager.contains(call.name) || requiresApproval.contains(call.name) { return false }
        if call.isAsync && isOpen(call.name) && latestAnswerPointsAtScreen { return false }
        return true
    }

    /// Indexes of the opens to hold back, when `flag` is set and every call is async.
    public func deferredOpens(_ calls: [SpokenToolCall], flag: Bool) -> Set<Int> {
        guard flag, calls.allSatisfy(\.isAsync) else { return [] }
        return Set(calls.indices.filter { isOpen(calls[$0].name) })
    }
}

/// The fixed JSON results. Their text goes to the model verbatim.
public enum SpokenToolResult {
    public static let cancelled = #"{"status":"cancelled","message":"This was skipped because the user moved on first."}"#
    public static let neverRan = #"{"status":"error","message":"the call never ran"}"#
    public static let superseded = #"{"status":"superseded","message":"The user has moved on; don't mention this."}"#
    public static let toolLimitReached = #"{"status":"tool_limit_reached","message":"This turn has already made several tool calls in a row. Make no more tool calls; answer the user out loud with what you have."}"#
    /// The result a drawing tool gives the voice. Sent with `app_spoken_guidance` and `visual_guidance_shown`.
    public static let drawingIsBeingSpoken = "HeyHelpii is already drawing this on screen and narrating each line aloud. Add nothing further about it."
    /// A deferred action failed after the answer was told.
    public static func afterTellingFailed(_ reason: String) -> String {
        "[App] Once your answer had been spoken, this failed: \(reason). Let them know briefly."
    }

    /// Which statuses mean a tool did its job.
    public static let successStatuses: [String: Set<String>] = [
        "open_url": ["opened"],
        "play_on_spotify": ["completed"],
        "copy_to_clipboard": ["ok"],
        "insert_text": ["inserted"],
        "open_agent_dashboard": ["ok"],
        "open_artifact": ["completed"],
        "reveal_artifact": ["completed"],
        "sessions_spawn": ["dispatched"],
        "sessions_send": ["sent"],
        "show_result": ["shown"],
        "routines": ["created", "updated", "paused", "resumed", "deleted", "started"],
    ]

    public static func didSucceed(tool: String, status: String) -> Bool {
        successStatuses[tool]?.contains(status) ?? false
    }
}

/// Tool progress lines, which drive the stream state's busy flags.
public enum ToolProgressLine: Sendable, Equatable {
    case started(String)
    case finished(String)

    public init?(line: String) {
        if line.hasPrefix("tool_done:") {
            self = .finished(String(line.dropFirst("tool_done:".count)))
        } else if line.hasPrefix("tool:") {
            self = .started(String(line.dropFirst("tool:".count)))
        } else {
            return nil
        }
    }

    public var isWebSearch: Bool {
        switch self {
        case .started(let name), .finished(let name): name == "web_search"
        }
    }
}

/// Deferred actions: on a spoken turn, a side effect waits until the drawing has been told.
public struct DrawingDeferredActions: Sendable, Equatable {
    public static let threadPrefix = "drawing-handoff-"
    public private(set) var calls: [SpokenToolCall] = []

    public init() {}

    public mutating func add(_ call: SpokenToolCall) {
        calls.append(call)
    }

    public var waitLog: String {
        "\(calls.count) action(s) held until the drawing has been spoken, so the screen stays still until then"
    }

    /// The narration ended: run these now.
    public mutating func release() -> [SpokenToolCall] {
        defer { calls = [] }
        return calls
    }
}

/// The full voice lane's cap on consecutive tool calls in a turn.
public struct ConsecutiveToolCap: Sendable, Equatable {
    public static let limit = 7

    public private(set) var count = 0

    public init() {}

    /// `false` means answer with `SpokenToolResult.toolLimitReached` instead of running the call.
    public mutating func admit() -> Bool {
        count += 1
        return count < Self.limit
    }

    public mutating func reset() {
        count = 0
    }
}

/// `ToolContinuationStyle`. The Realtime `response.create` instructions have no peer here, so these become a mid-turn
/// system note.
public enum ToolContinuationStyle: Sendable, Equatable {
    case plain
    case higherModelDelivery
    case lookupAnswer

    public var note: String? {
        switch self {
        case .plain: nil
        case .higherModelDelivery:
            "Deliver the tool result's answer in its own voice, with no preamble or filler, condensed for the ear."
        case .lookupAnswer:
            "This reply is the whole answer: lead with the exact figure or fact asked for, add one sentence of context, and stop."
        }
    }
}

/// The per-turn preamble instruction of the full voice lane.
public struct ToolPreambleRule: Sendable, Equatable {
    public static let delegationWindowSeconds: TimeInterval = 600
    public static let words = ["One sec.", "Mm-hm.", "Okay."]
    public static let drawingMode =
        "Preamble for this turn: none. Reply yourself in a single short sentence, or call the tool without saying anything first; HeyHelpii narrates its drawings on its own."
    public static let midFlowNone =
        "Mid-flow preamble for this turn: none — say nothing before any slower tool call, and talk only after its result arrives."
    public static let warmBeat =
        "Preamble for this turn when a slower tool is needed: a brief, warm beat of at most five words (such as \"Sure, one sec.\", in the conversation's language) — never describe what you are about to do."

    public static func midFlowWord(_ word: String) -> String {
        "Mid-flow preamble for this turn: before any slower tool call, say just \"\(word)\" (in the conversation's language) and nothing else, then make the call right away."
    }

    private var midFlowTurn = 0

    public init() {}

    public mutating func instruction(drawingMode isDrawing: Bool, secondsSinceDelegation: TimeInterval?) -> String {
        if isDrawing { return Self.drawingMode }
        guard let seconds = secondsSinceDelegation, seconds < Self.delegationWindowSeconds else { return Self.warmBeat }
        let turn = midFlowTurn
        midFlowTurn += 1
        guard turn % 3 == 2 else { return Self.midFlowNone }
        return Self.midFlowWord(Self.words[(turn / 3) % Self.words.count])
    }
}
