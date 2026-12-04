import CoreGraphics
import Foundation

/// What the end of an answer does with a recording.
public enum LessonEndOfAnswerDecision: Sendable, Equatable {
    case nothing
    case keepInChat
    case offerSave

    public var minimumLines: Int? {
        switch self {
        case .nothing: nil
        case .keepInChat: HelpiiLessonRecorder.keepInChatMinimumLines
        case .offerSave: HelpiiLessonRecorder.offerSaveMinimumLines
        }
    }

    public static func decide(
        flags: LessonFeatureFlags,
        hasRecorder: Bool,
        screenChanged: Bool,
        canvasIsStale: Bool,
        spokenLineCount: Int,
        drawsPicture: Bool,
        programNamesItself: @autoclosure () -> Bool
    ) -> LessonEndOfAnswerDecision {
        guard hasRecorder, !screenChanged, !canvasIsStale else { return .nothing }
        if flags.keepsDrawingsInChat, spokenLineCount > 0, drawsPicture {
            return .keepInChat
        }
        if flags.offersSave, spokenLineCount > 2, programNamesItself() {
            return .offerSave
        }
        return .nothing
    }
}

/// The canvas as the end of an answer sees it. `ScreenDrawingCanvas` lives in another package.
@MainActor
public protocol LessonAnswerCanvas: AnyObject {
    var isStale: Bool { get }
    var answerScreenChangeReason: String? { get }
    /// `liveDrawing.drawsPicture`, false with no live drawing.
    var liveDrawingDrawsPicture: Bool { get }
    var liveDrawingFrame: CGRect? { get }
    var isDrawingOnScreen: Bool { get }
    var isDrawingFadedAway: Bool { get }
    var onScreenDrawingHandle: String? { get set }
    /// Raised around the final picture so card handles and zoom hold still.
    func setStreamingNarration(_ isStreaming: Bool)
    /// Pen and caption away, 80 ms, then the canvas window composited over this screenshot. nil when the window can't
    /// be captured.
    func captureFinalPicture(screenJPEG: Data) async -> CGImage?
    func cancelLingerClear()
}

/// Gets a `[helpii drawing]` line into the model's context and files a saved drawing in the chat.
@MainActor
public protocol LessonAnswerHost: AnyObject {
    func injectIntoModelContext(_ line: String)
    /// A `HeyHelpiiChatHandOff` of kind `drawing` carrying `lessonID`.
    func insertChatDrawing(lessonID: UUID, title: String)
    var isDrawnTourRunning: Bool { get }
}

@MainActor
public final class LessonAnswerFinisher {
    private let flags: LessonFeatureFlags
    private let canvas: any LessonAnswerCanvas
    private let host: any LessonAnswerHost
    private let recents: HelpiiRecentDrawings
    private let store: HelpiiLessonStore
    private let offer: any LessonSaveOfferShowing
    public private(set) var savingTask: Task<Void, Never>?

    public init(
        flags: LessonFeatureFlags,
        canvas: any LessonAnswerCanvas,
        host: any LessonAnswerHost,
        recents: HelpiiRecentDrawings,
        store: HelpiiLessonStore,
        offer: any LessonSaveOfferShowing
    ) {
        self.flags = flags
        self.canvas = canvas
        self.host = host
        self.recents = recents
        self.store = store
        self.offer = offer
    }

    public static func contextLine(title: String, handle: String) -> String {
        "[helpii drawing] \"\(title)\" may be saved to the user's Drawings on request (drawing id: \(handle))."
    }

    /// Call when the answer ends with its drawing kept (the clear flag off).
    public func answerEnded(recorder: HelpiiLessonRecorder?, spokenLines: [String]) async {
        let decision = LessonEndOfAnswerDecision.decide(
            flags: flags,
            hasRecorder: recorder != nil,
            screenChanged: canvas.answerScreenChangeReason != nil,
            canvasIsStale: canvas.isStale,
            spokenLineCount: spokenLines.count,
            drawsPicture: canvas.liveDrawingDrawsPicture,
            programNamesItself: LessonTitle.programNamesItself(recorder?.program ?? "")
        )
        if let recorder, let minimumLines = decision.minimumLines {
            await record(recorder, decision: decision, spokenLines: spokenLines, minimumLines: minimumLines)
        }
        showClearOnlyOfferIfDue()
        canvas.cancelLingerClear()
    }

    private func record(
        _ recorder: HelpiiLessonRecorder,
        decision: LessonEndOfAnswerDecision,
        spokenLines: [String],
        minimumLines: Int
    ) async {
        canvas.setStreamingNarration(true)
        let picture = await canvas.captureFinalPicture(screenJPEG: recorder.screenJPEG)
        canvas.setStreamingNarration(false)
        guard let draft = recorder.finish(spokenLines: spokenLines, poster: picture, minimumLines: minimumLines),
              !canvas.isStale
        else { return }

        let entry = recents.remember(draft: draft, finalFrame: picture, displayFrame: recorder.displayFrame)
        switch decision {
        case .keepInChat:
            let handle = entry.handle
            savingTask = Task { [store, recents, host] in
                guard let stored = await store.save(draft) else { return }
                recents.markSaved(handle: handle, stored: stored)
                host.insertChatDrawing(lessonID: stored.id, title: stored.lesson.title)
            }
        case .offerSave:
            canvas.onScreenDrawingHandle = entry.handle
            offer.show(displayFrame: recorder.displayFrame, entry: entry)
            host.injectIntoModelContext(Self.contextLine(title: draft.title, handle: entry.handle))
        case .nothing:
            break
        }
    }

    /// The handle test is what keeps it from replacing a Save offer.
    private func showClearOnlyOfferIfDue() {
        guard canvas.onScreenDrawingHandle == nil,
              canvas.isDrawingOnScreen,
              !canvas.isDrawingFadedAway,
              !host.isDrawnTourRunning,
              let frame = canvas.liveDrawingFrame
        else { return }
        offer.show(displayFrame: frame, entry: nil)
    }
}
