import Foundation

/// The tool name to status label table. Literals end in U+2026 unless noted.
public enum NotchToolStatus {
    public static let fallbackLabel = "Working…"
    public static let readingDocumentLabel = "Reading your document…"

    /// Chain order matters: the first match wins.
    public static let orderedLabels: [(tool: String, label: String)] = [
        ("send_to_higher_model", "Thinking deeper"), // ASCII, no ellipsis
        ("tutorial_draw_on_screen", "Drawing on your screen…"),
        ("web_search", "Searching the web…"),
        ("save_memory", "Saving to memory…"),
        ("insert_text", "Typing it in…"),
        ("capture_screen", "Looking at your screen…"),
        ("play_on_spotify", "Playing on Spotify…"),
        ("open_url", "Opening link…"),
        ("copy_to_clipboard", "Copying to clipboard…"),
        ("open_agent_dashboard", "Opening Home…"),
        ("sessions_answer_request", "Answering request…"),
        ("routines", "Updating your routines…"),
        ("skip_onboarding_interview", "Skipping the interview…"),
        ("helpii_memory", "Checking memory…"),
        ("helpii_artifacts", "Checking its files…"),
        ("find_jobs", "Looking through earlier work…"),
        ("save_drawing", "Saving the drawing…"),
        ("runtime_status", "Checking status…"),
        ("sessions_spawn", "Starting agent…"),
        ("session_status", "Checking agents…"),
        ("sessions_send", "Sending to agent…"),
        ("sessions_interrupt", "Stopping agent…"),
        ("sessions_yield", "Checking agent…"),
        ("open_artifact", "Opening artifact…"),
        ("shell_exec", "Running command…"),
        ("file_read", "Reading file…"),
        ("file_write", "Writing file…"),
        ("file_list", "Listing files…"),
    ]

    /// Its owner is the proactive subsystem.
    public static func label(
        forTool tool: String,
        inputJSON: String = "{}",
        taskIsSuggestionAction: (_ task: String) -> Bool = { _ in false }
    ) -> String {
        if tool == "sessions_spawn",
           let task = spawnTask(fromJSON: inputJSON),
           taskIsSuggestionAction(task) {
            return "Next suggestion…"
        }
        return orderedLabels.first { $0.tool == tool }?.label ?? fallbackLabel
    }

    private static func spawnTask(fromJSON json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["task"] as? String
    }

    /// Picks the stream state's label: the web search first, then the running tool through the table with input `{}`.
    public static func streamLabel(
        isWebSearchActive: Bool,
        toolName: String?
    ) -> String? {
        if isWebSearchActive { return "Searching the web…" }
        return toolName.map { label(forTool: $0) }
    }
}

/// The status part of the drawing stream state (`isSearchingTheWeb`, `runningToolName`) and its status callback. The voice
/// tool wrapper sends `tool:<name>` before a tool and `tool_done:<name>` after it; the reply stream sends `searching`.
public struct NotchToolStatusStreamState: Equatable, Sendable {
    public static let searching = "searching"

    public private(set) var isSearchingTheWeb = false
    public private(set) var runningToolName: String?

    public init() {}

    public mutating func apply(status: String) {
        if status.hasPrefix("tool:") {
            runningToolName = String(status.dropFirst("tool:".count))
            return
        }
        if status.hasPrefix("tool_done:") {
            if runningToolName == String(status.dropFirst("tool_done:".count)) { runningToolName = nil }
            return
        }
        isSearchingTheWeb = status == Self.searching
    }

    /// Over this state.
    public var label: String? {
        NotchToolStatus.streamLabel(isWebSearchActive: isSearchingTheWeb, toolName: runningToolName)
    }
}

/// `_notchActivityCustomStatusLabel` and its writers. Not a timer: the only clear tied to time is the voice state
/// changing.
public struct NotchActivityStatusLabel: Equatable, Sendable {
    public private(set) var label: String?
    public var showAgentLiveActivityStates = false
    private var labelSavedForDocument: String??

    public init() {}

    public mutating func voiceStateChanged(to state: NotchVoiceState) {
        if state != .processing, label != nil { label = nil }
    }

    public mutating func setToolLabel(_ newLabel: String?) {
        label = newLabel
    }

    /// While the open document's text isn't ready, the label it had is kept and "Reading your document…" shows.
    public mutating func beginReadingDocument() {
        labelSavedForDocument = .some(label)
        label = NotchToolStatus.readingDocumentLabel
    }

    public mutating func endReadingDocument() {
        guard case .some(let saved) = labelSavedForDocument else { return }
        labelSavedForDocument = .none
        if label == NotchToolStatus.readingDocumentLabel { label = saved }
    }

    public mutating func setAgentTaskLabel(_ newLabel: String?, taskID: String, leadingTaskID: String?) {
        if !showAgentLiveActivityStates, newLabel != nil { return }
        if taskID == leadingTaskID { label = newLabel }
    }
}

/// Stream rules of.
public enum NotchToolStatusStream {
    /// What a stream event asks for. `writesLabel` is false when the label already matches.
    public struct VoiceLaneDecision: Equatable, Sendable {
        public var forcesProcessing: Bool
        public var writesLabel: Bool

        public init(forcesProcessing: Bool, writesLabel: Bool) {
            self.forcesProcessing = forcesProcessing
            self.writesLabel = writesLabel
        }
    }

    /// Voice lane.
    public static func voiceLane(
        voiceState: NotchVoiceState,
        sessionBlocks: Bool,
        currentLabel: String?,
        label: String?
    ) -> VoiceLaneDecision? {
        if voiceState == .listening || sessionBlocks { return nil }
        return VoiceLaneDecision(forcesProcessing: voiceState != .processing, writesLabel: label != currentLabel)
    }

    /// Text lane: the typed route at resolver priority 5. Set only while nothing has streamed yet.
    public static func textLaneAllowsLabel(
        isStopped: Bool,
        collectionIsEmpty: Bool,
        responseInProgress: Bool,
        streamingTextIsEmpty: Bool
    ) -> Bool {
        !isStopped && collectionIsEmpty && responseInProgress && streamingTextIsEmpty
    }
}
