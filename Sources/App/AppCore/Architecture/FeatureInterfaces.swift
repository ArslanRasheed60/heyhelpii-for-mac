import HelpiiModel
import EdgeDeckKit
import Foundation
import LessonsKit
import NotchChatUI
import SettingsKit
import TakeoverKit

/// A job start from any feature. Starting is immediate with a visible cancel window. Where a job's turn came from and
/// whether a live screenshot goes with it: `source != routine && !hudFollowUp && include_screenshot != false`.
public struct JobScreenshotRule: Equatable, Sendable {
    /// Plus `extraEffort` (the keep-going launch).
    public enum Source: String, Equatable, Sendable { case voice, text, suggestedAction, proactiveSuggestion, retry, routine, extraEffort }

    public var source: Source
    /// Typed in a job's chat, Home, the notch or a card: the person is already there, so no screen goes with it.
    public var isHUDFollowUp: Bool
    /// `sessions_spawn` / `sessions_send`'s `include_screenshot`: only an explicit false keeps the screen out.
    public var includeScreenshot: Bool?

    public init(source: Source, isHUDFollowUp: Bool = false, includeScreenshot: Bool? = nil) {
        self.source = source
        self.isHUDFollowUp = isHUDFollowUp
        self.includeScreenshot = includeScreenshot
    }

    public var captures: Bool { source != .routine && !isHUDFollowUp && includeScreenshot != false }
    /// The job prompt's line when no screenshot came: launched in the background (routine, keep-going), or from a chat.
    public var isBackground: Bool { source == .routine || source == .extraEffort }

    public static func voice(includeScreenshot: Bool?) -> Self { .init(source: .voice, includeScreenshot: includeScreenshot) }
    /// Typed into a chat or card: never a screenshot.
    public static let typed = Self(source: .text, isHUDFollowUp: true)
    public static let routine = Self(source: .routine)
    /// A launch that takes no screenshot (the default; onboarding, research).
    public static let none = Self(source: .text, includeScreenshot: false)
}

public struct JobStartRequest: Equatable, Sendable {
    public var title: String
    public var prompt: String
    public var agentSlug: String?
    /// Continue this conversation. Nil makes a new one.
    public var threadKey: String?
    /// Added to the first turn. The marked screen from a voice hand-off.
    public var attachments: [URL] = []
    /// What the person sees as the ask, when it differs from `prompt`.
    public var visibleAsk: String?
    /// Screenshots that came with the launch (the marked screen of a highlight); with none, the rule may take a live
    /// one.
    public var screenshots: [URL] = []
    public var screenshotRule: JobScreenshotRule = .none

    public init(title: String, prompt: String, agentSlug: String? = nil, threadKey: String? = nil) {
        self.title = title
        self.prompt = prompt
        self.agentSlug = agentSlug
        self.threadKey = threadKey
    }
}

/// Implemented by `WorkApp`. Used by Companion and Surfaces.
@MainActor
public protocol WorkInterface: AnyObject {
    /// Surfaces: backs the edge deck. JobsKit stays out of Surfaces' imports.
    var edgeShelfWork: any EdgeShelfWork { get }
    /// Surfaces: backs the notch's live work rows.
    var notchLiveWork: any NotchLiveWorkProviding { get }
    /// Companion: tools Work owns (jobs, routines, skills), named as the model sees them.
    var toolDefinitions: [ToolDefinition] { get }
    /// Companion: runs one of `toolDefinitions` after validation, inside `TurnHooks.execute`. Work asks `ApprovalCenter` itself
    /// for external actions. Nil means not one of Work's tools.
    func execute(_ call: StreamedToolCall, threadKey: String?) async -> ToolRunResult?
    @discardableResult
    func startJob(_ request: JobStartRequest) async -> String?
    /// Surfaces: an answer tap, retry or follow-up on a job card.
    func followUp(jobID: String, text: String)
    /// Marks seen. Hovering must never call this (EdgeDeckKit).
    func markSeen(jobID: String)
    func openHomeWindow(key: String?)
    /// `sourceRect` is what the opening flight starts from.
    func openHomeWindow(key: String?, sourceRect: CGRect?)
    /// A saved drawing from the notch's hand-off row. False when it couldn't start.
    @discardableResult
    func replayDrawing(lessonID: String, onWhiteBoard: Bool) -> Bool
    func openSettings(section: SettingsSection?)
    /// Opens a file in the Home window or the notch's Document tab; false when it isn't a file those can show.
    @discardableResult
    func routeDocument(path: String, key: String?, threadID: String?) -> Bool
    /// `NotchAgentPeekFileIndex.refresh`, from the notch peek and its hover dwell.
    func refreshAgentFileIndex()
    /// Show me on a finished job's card.
    func showMe(jobID: String)
    /// Companion: the `<active_skills>` block for the voice brain's instructions, or nil with none active.
    var voiceSkillCatalog: String? { get }
    /// Companion: `[Your Helpiis]`, `[Your jobs]`, `[Your routines]`, in that order.
    var voiceRosterNotes: [ContextNote] { get }
    /// Surfaces: the first-run setup pages act through the same models as Settings > API Keys and Voice, so the two
    /// always agree. Nil where there are no Settings to share.
    var modelKeyCard: KeyRingCardModel? { get }
    var voiceKeyCard: KeyRingCardModel? { get }
    var voiceSettingsModel: VoiceSettingsModel? { get }
}

public extension WorkInterface {
    var voiceSkillCatalog: String? { nil }
    func showMe(jobID: String) {}
    func openHomeWindow(key: String?, sourceRect: CGRect?) { openHomeWindow(key: key) }
    @discardableResult
    func replayDrawing(lessonID: String, onWhiteBoard: Bool) -> Bool { false }
    var voiceRosterNotes: [ContextNote] { [] }
    @discardableResult
    func routeDocument(path: String, key: String?, threadID: String?) -> Bool { false }
    func refreshAgentFileIndex() {}
    var modelKeyCard: KeyRingCardModel? { nil }
    var voiceKeyCard: KeyRingCardModel? { nil }
    var voiceSettingsModel: VoiceSettingsModel? { nil }
}

/// Implemented by `CompanionApp`. Used by Surfaces and Work.
@MainActor
public protocol CompanionInterface: AnyObject {
    /// Surfaces: notch composer and chat submit. Work: Home window send on the main thread.
    func submitText(_ text: String, attachments: [URL], threadKey: String?)
    /// Surfaces: a detached cursor click, or the onboarding tour, starts and ends capture.
    func beginVoiceCapture(source: VoiceCaptureOrigin)
    func endVoiceCapture()
    func interrupt()
    /// Speak one fixed line outside a turn: announcements, the tour.
    func speak(_ line: String)
    /// The rest of the typed answer shows as captions.
    func foldTypedAnswerToCaptions()
    /// Surfaces: the typed answer was closed; an answer still coming stops.
    func dismissTypedResponse()
    /// Surfaces: `CompanionManager._isAlwaysOnVoiceModeEnabled`, read by the notch strip's label.
    var isAlwaysOnVoiceModeEnabled: Bool { get }
    /// Work (SettingsKit voice and microphone pages).
    var voiceSettingsServices: any VoiceSettingsServices { get }
    var microphoneSettingsServices: any MicrophoneSettingsServices { get }
    /// Work (LessonsKit). The drawing engine and pen wrappers come from the Companion's drawing stack.
    var lessonPlaybackFactory: any LessonPlaybackFactory { get }
    var lessonReplaySurface: any LessonReplaySurface { get }
    var lessonAnswerCanvas: any LessonAnswerCanvas { get }
    /// Work: Show me on a finished job; the voice presents the `[Job result]` message as an app turn.
    func presentJobResult(_ message: String)
}

public extension CompanionInterface {
    func presentJobResult(_ message: String) {}
    func foldTypedAnswerToCaptions() {}
    func dismissTypedResponse() {}
    var isAlwaysOnVoiceModeEnabled: Bool { false }
}

public enum VoiceCaptureOrigin: Equatable, Sendable {
    case detachedCursorClick, inlineAgentFollowUp, onboarding
}

/// A short notice for the notch or the cursor bubble.
public struct SurfaceNotice: Equatable, Sendable {
    public var text: String
    public var duration: TimeInterval?

    public init(text: String, duration: TimeInterval? = nil) {
        self.text = text
        self.duration = duration
    }
}

/// Implemented by `SurfacesApp`. Used by Companion and Work.
@MainActor
public protocol SurfacesInterface: AnyObject {
    func showNotice(_ notice: SurfaceNotice)
    /// Companion: `GuidanceHost.guidedTargetDidChange` and pointing. Global AppKit points. Nil clears.
    func setGuidedTarget(id: UUID?, screenLocation: CGPoint?, radius: CGFloat, elementFrame: CGRect?, label: String?)
    /// The element a reply pointed at (`detectedElementScreenLocation`, frame, arrival text). Nil clears all three.
    func setDetectedElement(screenLocation: CGPoint?, displayFrame: CGRect?, bubbleText: String?)
    /// The region a reply highlighted (`annotationHighlightDisplayFrame` and label; global AppKit points) on the
    /// display whose frame is given. The cursor sweeps it while the dashed box shows, for 2 s. Nil clears it.
    func setAnnotationHighlight(globalRect: CGRect?, label: String?, displayFrame: CGRect?)
    /// The previous shape stays drawn. A nil kind clears every shape.
    func setAnnotationShape(kind: String?, globalPoints: [CGPoint], label: String?, displayFrame: CGRect?)
    /// Companion: the drawn target's hold and the display it is on (`shouldHoldAnnotationVisuals`,
    /// `activeAnnotationDisplayFrame`), which the cursor reads: hidden on other displays and parked at the mark instead
    /// of returning. Global AppKit points.
    func setAnnotationHold(held: Bool?, displayFrame: CGRect??)
    /// Companion: `TakeOverHost` and the drive overlay yield to the system picker through this.
    var systemPickerYield: any SystemPickerYielding { get }
    /// Work (SettingsKit cursor page).
    var cursorSettingsServices: any CursorSettingsServices { get }
    /// Work (LessonsKit offer placement).
    var lessonNotchSurfaces: any LessonNotchSurfaces { get }
    /// Work, a card's "open in chat": the notch opens on its Chat tab and jumps to the job's row. False when the chat
    /// has no row for the job.
    func showJobInNotchChat(jobID: String) -> Bool
    /// Work, a deck card's open: the job's full report in the notch, when it came back with one.
    func showJobReportInNotch(jobID: String) -> Bool
}

public extension SurfacesInterface {
    /// Global AppKit points. The cursor flies there and points.
    func setDetectedElement(screenLocation: CGPoint?, displayFrame: CGRect?, bubbleText: String?) {}
    func setAnnotationHighlight(globalRect: CGRect?, label: String?, displayFrame: CGRect?) {}
    func setAnnotationShape(kind: String?, globalPoints: [CGPoint], label: String?, displayFrame: CGRect?) {}
    func showJobInNotchChat(jobID: String) -> Bool { false }
    func showJobReportInNotch(jobID: String) -> Bool { false }
}

/// Where each feature publishes the interface the others call. A feature never imports another feature: it asks here, and
/// gets nil while that feature is not there. Interfaces are held weakly, because `AppContainer` owns the features.
@MainActor
public final class FeatureRegistry {
    private final class Slot {
        weak var provider: AnyObject?
    }

    private var slots: [ObjectIdentifier: Slot] = [:]

    public init() {}

    /// Publishes `provider` as the implementation of `interface`. Nil withdraws it.
    public func provide<Interface>(_ interface: Interface.Type, by provider: AnyObject?) {
        let key = ObjectIdentifier(interface)
        guard let provider else {
            slots[key] = nil
            return
        }
        let slot = slots[key] ?? Slot()
        slot.provider = provider
        slots[key] = slot
    }

    /// The feature that provides `interface`, if one is registered and still alive.
    public func resolve<Interface>(_ interface: Interface.Type) -> Interface? {
        slots[ObjectIdentifier(interface)]?.provider as? Interface
    }

    // The app's three built-in interfaces, by name.

    public var work: (any WorkInterface)? {
        get { resolve((any WorkInterface).self) }
        set { provide((any WorkInterface).self, by: newValue) }
    }

    public var companion: (any CompanionInterface)? {
        get { resolve((any CompanionInterface).self) }
        set { provide((any CompanionInterface).self, by: newValue) }
    }

    public var surfaces: (any SurfacesInterface)? {
        get { resolve((any SurfacesInterface).self) }
        set { provide((any SurfacesInterface).self, by: newValue) }
    }
}

/// The `sessions_spawn` input key the voice lane adds for a marked screen. Never in the tool's schema.
public enum CompanionHighlightInput {
    public static let imagePath = "_handed_off_highlight_image"
    /// The files a typed turn came with, as an array of paths.
    public static let attachmentPaths = "_handed_off_attachments"
    /// The file or page open on screen, as the line a new job gets after its task.
    public static let openContext = "_handed_off_open_context"
    /// What the person said or typed this turn (empty for a turn the app started), and whether it was typed.
    public static let turnWords = "_handed_off_turn_words"
    public static let turnTyped = "_handed_off_turn_typed"
}
