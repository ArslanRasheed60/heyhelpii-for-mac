import CoreGraphics
import Foundation

/// The canvas as a save sees it.
@MainActor
public protocol LessonSaveCanvas: AnyObject {
    var onScreenDrawingHandle: String? { get }
    /// The job the next printing clear will run. Setting it also starts preparing ahead.
    func setLessonAwaitingPrint(_ job: HelpiiLessonPrintJob?)
    /// With a job waiting and the panel up, this starts the print with `usesWarp: fade`.
    func clear(fade: Bool, printLesson: Bool)
}

@MainActor
public protocol LessonPrinting: AnyObject {
    func print(_ job: HelpiiLessonPrintJob, on screen: LessonScreen, usesWarp: Bool)
}

/// Saves a remembered drawing and sends the polaroid on its way.
@MainActor
public final class HelpiiDrawingSaver {
    public enum Outcome: Sendable, Equatable {
        case saved(title: String)
        case alreadySaved(title: String)
        case notFound
        case failed
    }

    private let recents: HelpiiRecentDrawings
    private let store: HelpiiLessonStore
    private let canvas: any LessonSaveCanvas
    private let offer: any LessonSaveOfferShowing
    private let printer: any LessonPrinting
    private let screens: any LessonScreenProviding

    public init(
        recents: HelpiiRecentDrawings,
        store: HelpiiLessonStore,
        canvas: any LessonSaveCanvas,
        offer: any LessonSaveOfferShowing,
        printer: any LessonPrinting,
        screens: any LessonScreenProviding
    ) {
        self.recents = recents
        self.store = store
        self.canvas = canvas
        self.offer = offer
        self.printer = printer
        self.screens = screens
    }

    public func save(_ reference: String?) async -> Outcome {
        guard let entry = recents.find(reference) else { return .notFound }
        if entry.saved != nil {
            return .alreadySaved(title: entry.draft.title)
        }
        offer.dismiss(handle: entry.handle)
        guard let stored = await store.save(entry.draft) else { return .failed }
        recents.markSaved(handle: entry.handle, stored: stored)

        let job = HelpiiLessonPrintJob(stored: stored, finalFrame: entry.finalFrame)
        if canvas.onScreenDrawingHandle == entry.handle {
            // The drawing is still up, so the print runs as it leaves.
            canvas.setLessonAwaitingPrint(job)
            canvas.clear(fade: true, printLesson: true)
        } else if let screen = screens.screenContainingMouseOrMain {
            printer.print(job, on: screen, usesWarp: false)
        }
        return .saved(title: entry.draft.title)
    }
}

/// The model's `save_drawing` tool. Reachable with the flags off, where recents stay empty and it answers `not_found`.
public enum SaveDrawingTool {
    public static let name = "save_drawing"
    public static let argumentKey = "drawing"

    public static let savedMessage = "It is now in the user's Drawings in Home."
    public static let alreadySavedMessage = "The user's Drawings already hold that drawing."
    public static let notFoundMessage = "Nothing recent to save: only explanations drawn during this session can be saved."
    public static let failedMessage = "Saving the drawing failed."

    /// The optional handle from the call's JSON. Anything malformed counts as no handle, which means the latest.
    public static func drawingReference(fromArguments arguments: Data?) -> String? {
        guard let arguments,
              let object = try? JSONSerialization.jsonObject(with: arguments) as? [String: Any]
        else { return nil }
        return object[argumentKey] as? String
    }

    public static func resultFields(_ outcome: HelpiiDrawingSaver.Outcome) -> [String: String] {
        switch outcome {
        case let .saved(title):
            ["status": "saved", "title": title, "message": savedMessage]
        case let .alreadySaved(title):
            ["status": "already_saved", "title": title, "message": alreadySavedMessage]
        case .notFound:
            ["status": "not_found", "message": notFoundMessage]
        case .failed:
            ["status": "failed", "message": failedMessage]
        }
    }

    public static func resultJSON(_ outcome: HelpiiDrawingSaver.Outcome) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: resultFields(outcome), options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    @MainActor
    public static func run(arguments: Data?, saver: HelpiiDrawingSaver) async -> String {
        resultJSON(await saver.save(drawingReference(fromArguments: arguments)))
    }
}
