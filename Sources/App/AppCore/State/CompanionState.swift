import Combine
import CursorMotionKit
import Foundation

/// What the voice lane knows and the cursor and notch show. Companion writes; Surfaces reads and maps it onto
/// `CompanionCursorModel.mutate` and `NotchCompanionSnapshot`. Fields a surface alone owns stay in that surface's own state.
@MainActor
public final class CompanionState: ObservableObject {
    @Published public var voiceState: CompanionVoiceState = .idle
    @Published public var recordingSource: RecordingStartSource = .hotkey
    /// 0...1, for the listening bars and the cursor's level. Companion throttles it.
    @Published public var audioLevel: Double = 0
    /// Text reply path, as `NotchCompanionSnapshot` names it.
    @Published public var isTextResponseInProgress = false
    @Published public var textResponseStreamingText = ""
    @Published public var textResponseHasFinishedStreaming = false
    /// The streamed cursor bubble.
    @Published public var cursorBubbleText = ""
    @Published public var showsCursorBubble = false
    /// `isSecureCommerceCompatibilityModeActive`, `isSystemCaptureCompatibilityModeActive`, from `CompatibilityModes`.
    @Published public var isSecureCommerceCompatibilityModeActive = false
    @Published public var isSystemCaptureCompatibilityModeActive = false
    @Published public var isTakeOverActive = false
    /// A drawing is on screen.
    @Published public var isCanvasPresented = false
    /// Quiet context from `QuietContextMonitor`. Quiet never stops work (system-context).
    @Published public var isQuiet = false

    /// Moves on when a press or an interrupt begins a new turn. `TurnHooks.isCurrent` and `DrawingStreamDriver.isAlive` compare it.
    @Published public private(set) var turnGeneration = 0
    /// Moves on each time the voice lane saves a conversation, so the chat surfaces reload what they show.
    @Published public private(set) var conversationRevision = 0

    public init() {}

    @discardableResult
    public func beginTurn() -> Int {
        turnGeneration += 1
        return turnGeneration
    }

    public func noteConversationSaved() { conversationRevision += 1 }

    public func isCurrent(turn generation: Int) -> Bool {
        generation == turnGeneration
    }

    public var isCompatibilityModeActive: Bool {
        isSecureCommerceCompatibilityModeActive || isSystemCaptureCompatibilityModeActive
    }
}
