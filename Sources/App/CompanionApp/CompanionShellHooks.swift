import HelpiiModel
import CoreGraphics
import Foundation
import LessonsKit
import VoiceKit

/// What other features decide about the Companion's own paths. The shell fills these; each stays nil in a build with no onboarding or lessons.
@MainActor
public final class CompanionShellHooks {
    /// A voice turn listed the key's models; the job lane takes the list so its first job need not list them again.
    public var modelsDiscovered: ((_ models: [ModelInfo], _ keyFingerprint: String) -> Void)?
    /// Tour gates, `OnboardingTourController.pushToTalkStart` and friends. False refuses the press.
    public var voicePressAllowed: (() -> Bool)?
    /// The tour is running: the voice session is not opened ahead.
    public var isTourActive: (() -> Bool)?
    /// True when the tour consumed this release: the scripted steps, whose turn must not run.
    public var voiceReleaseConsumed: ((_ heldFor: TimeInterval) -> Bool)?
    public var textOpenAllowed: (() -> Bool)?
    public var dictationAllowed: (() -> Bool)?
    /// The tour's note for this turn, read as each turn is assembled.
    public var turnNote: ((CompanionTurnNoteContext) -> ContextNote?)?
    /// `[About the user]` while the tour runs.
    public var aboutTheUserNote: (() -> ContextNote?)?
    /// Tour lock: a tool's whole answer while the tour holds the tools, nil to run it.
    public var toolLockResult: (() -> String?)?
    /// A transcript the interview page takes instead of a turn. True when it took it.
    public var takeVoiceAnswer: ((String) -> Bool)?
    /// The typed answer's picture row (`notchTextResponseGalleryImages`).
    public var showTypedAnswerImages: (([CompanionPhotoHit]) -> Void)?
    /// At a voice press: the key of the Home window chat the pointer is over, when that chat is an agent's; nil
    /// otherwise.
    public var windowDirectVoiceKey: (() -> String?)?
    /// The spoken words go to that chat instead of a voice turn. True when they were sent.
    public var sendVoiceToWindowChat: ((_ key: String, _ transcript: String) -> Bool)?
    /// `tourjob`, `tourtuck`, `tourasks`, `tournotch`, `tourfade` marks, with their payloads.
    public var tourMark: ((_ role: String, _ payload: String?) -> Void)?
    /// The `text` chat record of something a drawing typed or copied. Nil app when it went to the clipboard.
    public var drawingTextDelivered: ((_ text: String, _ app: String?, _ wasCopied: Bool) -> Void)?
    /// The onboarding drive demo answers Escape as a take-over does.
    public var isDriveDemoRunning: (() -> Bool)?
    public var escapeDriveDemo: (() -> Void)?
    /// When set, these notices have a surface of their own, so the cursor bubble stays out of it.
    public var microphoneNoticeChanged: ((MicrophoneTroubleNotice?) -> Void)?
    public var silentNoticeChanged: ((SilentSpeakerNotice?) -> Void)?
    /// A finished job's bubble with its own lifetime. Without it the cue sets the state's bubble.
    public var finishedCueBubble: ((String) -> Void)?
    /// A recorder for this answer when Work's lesson flags ask for one.
    public var lessonRecorderForTurn: ((_ question: String, _ screenJPEG: Data, _ canvasWidth: Int, _ canvasHeight: Int, _ displayFrame: CGRect) -> HelpiiLessonRecorder?)?

    /// The silent speaker check is skipped while it holds.
    public var isNewHelpiiInterviewActive: (() -> Bool)?
    /// A voice tool started (its name and raw input), or nil names when the label goes. The shell turns it into the notch's status label.
    public var voiceToolStatusChanged: ((_ tool: String?, _ inputJSON: String?) -> Void)?
    /// The turn waits for the open document's text (true) or stopped waiting (false). The notch shows "Reading your
    /// document…".
    public var readingDocumentStatus: ((_ reading: Bool) -> Void)?
    /// False when it is suppressed.
    public var presentDocumentAccessDenied: ((_ filePath: String) -> Bool)?
    /// Whether the notch chat session is open, and closing it with the `drawing_caption` reason.
    public var isNotchChatSessionOpen: (() -> Bool)?
    public var closeNotchChatForDrawingCaption: (() -> Void)?
    /// One status of the turn's stream state: `tool:<name>`, `tool_done:<name>`, `searching`, or nil when a new turn
    /// starts. The shell keeps the state and writes its label.
    public var toolStreamStatus: ((_ status: String?) -> Void)?
    /// Whether the person can already see this job's reply: the job card up, not tucked.
    public var isJobVisiblyDelivered: ((_ jobID: String) -> Bool)?
    /// The notch's document tab is selected: an artifact that opened by itself is already seen.
    public var isNotchDocumentTabSelected: (() -> Bool)?

    public init() {}
}

/// What the turn knew when its tour note is read. The ink is gone by then (the annotation is cancelled first), so its centre comes here.
public struct CompanionTurnNoteContext: Equatable {
    /// The middle of the box around every point of every stroke, global AppKit points. Nil with no ink or a typed turn.
    public var inkCenter: CGPoint?
    /// The cursor screen's capture: its display (global points) and the image's pixel size.
    public var displayFrame: CGRect?
    public var imagePixelSize: CGSize?

    public init(inkCenter: CGPoint? = nil, displayFrame: CGRect? = nil, imagePixelSize: CGSize? = nil) {
        self.inkCenter = inkCenter
        self.displayFrame = displayFrame
        self.imagePixelSize = imagePixelSize
    }
}
