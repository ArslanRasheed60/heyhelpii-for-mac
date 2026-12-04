import HelpiiDesign
import AppKit
import Foundation
import SwiftUI

/// One-shot main-thread timers, injected so tests control time.
@MainActor
public protocol NotchChatScheduling: AnyObject {
    @discardableResult func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> NotchChatScheduledWork
}

public final class NotchChatScheduledWork {
    public private(set) var isCancelled = false
    public init() {}
    public func cancel() { isCancelled = true }
}

@MainActor
public final class NotchChatMainScheduler: NotchChatScheduling {
    public init() {}

    @discardableResult
    public func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> NotchChatScheduledWork {
        let work = NotchChatScheduledWork()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            if !work.isCancelled { action() }
        }
        return work
    }
}

/// Everything the takeover composer and the response surface ask of `CompanionManager` and `NotchPresenter`.
@MainActor
public protocol NotchTextComposerHost: AnyObject {
    func submitText(_ text: String, attachments: [URL], context: NotchTextComposerContext)
    /// Sets `isAwaitingExplicitAgentFollowUpSubmission`.
    func markAwaitingExplicitAgentFollowUp()
    /// Reasons `text_response_close_button`, `text_input_field_escape`.
    func dismissComposer(reason: String, context: NotchTextComposerContext)
    /// Follow-up: `textComposerDismissIsFromSubmit`; takeover: presenter.
    func composerDidSubmit(context: NotchTextComposerContext)
    func setExtraLineCount(_ count: Int, context: NotchTextComposerContext)
    func setAttachmentCount(_ count: Int, context: NotchTextComposerContext)
    func setComposerSuspended(_ suspended: Bool)
}

/// Everything chat surfaces ask of the app. All side effects go through here.
@MainActor
public protocol NotchChatServices: AnyObject {
    func openChatSessionIfNeeded(via: NotchChatSessionOpenVia)
    func submitChat(text: String, attachments: [URL])
    /// `note` is the context note.
    func submitFollowUp(entry: HeyHelpiiChatHandOff, text: String, attachments: [URL], note: String)
    func loadEarlierPage()
    func retryLoadingConversation()
    func openAgent(for entry: HeyHelpiiChatHandOff)
    func open(url: URL)
    /// An artifact in a chat: the notch's document tab, or the default app when the file can't show there.
    func openDocument(path: String, threadID: String?)
    func revealInFinder(url: URL)
    func copyToClipboard(_ text: String)
    /// `expand_to_window` with `from`; `key` names the work to open, nil for the main thread.
    func expandToWindow(from: String, key: String?)
    func replayDrawing(lessonID: String, onWhiteBoard: Bool)
    func removeHandOff(_ entry: HeyHelpiiChatHandOff)
    func actionSummary(for message: HeyHelpiiConversationMessage) -> String?
    func telemetry(_ event: String, _ properties: [String: String])
    /// Follow-ups shown under a reply (finished work, last entry of its thread).
    func followUps(for entry: HeyHelpiiChatHandOff) -> [String]
}

/// Live work data (`HelpiiInkNoteStore`, `HelpiiLiveSteps`, `HelpiiJobStore`) belongs to JobsKit and InkNotesKit.
/// `HelpiiNoteChip` without its paper stock.
public struct NotchHandOffChip: Equatable, Sendable {
    public var symbolName: String
    public var seed: Int
    public var size: CGFloat
    /// The paper stock's fill and pen ink.
    public var fill: HelpiiColorValue
    public var ink: HelpiiColorValue

    public init(symbolName: String, seed: Int, size: CGFloat, fill: HelpiiColorValue = .white, ink: HelpiiColorValue = .black) {
        self.symbolName = symbolName
        self.seed = seed
        self.size = size
        self.fill = fill
        self.ink = ink
    }
}

public struct NotchLiveWorkStep: Equatable, Sendable, Identifiable {
    public var text: String
    public var isDone: Bool
    public var isCurrent: Bool
    public var id: String { text }

    public init(text: String, isDone: Bool, isCurrent: Bool) {
        self.text = text
        self.isDone = isDone
        self.isCurrent = isCurrent
    }
}

@MainActor
public protocol NotchLiveWorkProviding: AnyObject {
    func steps(for key: String) -> [NotchLiveWorkStep]
    func avatar(for entry: HeyHelpiiChatHandOff) -> Image?
    func displayName(for entry: HeyHelpiiChatHandOff) -> String?
    func favicon(forHost host: String) -> Image?
    func poster(forLessonID id: String) -> NSImage?
    func durationText(forLessonID id: String) -> String?
    func drawingFileURL(forLessonID id: String) -> URL?
    func chips(for entry: HeyHelpiiChatHandOff) -> [NotchHandOffChip]
    /// The work's own note chip at `size`, for the row's face; nil when the job or Helpii can't be found.
    func faceChip(for entry: HeyHelpiiChatHandOff, size: CGFloat) -> NotchHandOffChip?
    /// Whether the work is queued or working now, for the row's pencil.
    func isWorking(for entry: HeyHelpiiChatHandOff) -> Bool
    /// A drawing row's laptop screen at the notch's size; nil when the drawing is gone.
    func drawingScreen(for entry: HeyHelpiiChatHandOff, play: @escaping (Bool) -> Void, remove: @escaping () -> Void) -> AnyView?
}

public extension NotchLiveWorkProviding {
    func faceChip(for entry: HeyHelpiiChatHandOff, size: CGFloat) -> NotchHandOffChip? { nil }
    func isWorking(for entry: HeyHelpiiChatHandOff) -> Bool { true }
    func drawingScreen(for entry: HeyHelpiiChatHandOff, play: @escaping (Bool) -> Void, remove: @escaping () -> Void) -> AnyView? { nil }
}

public enum NotchThumbnailLoader {
    /// Off-main load at a max side; non-images fall back to the file's icon.
    public static func thumbnail(for url: URL, maxSide: CGFloat) -> NSImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

public enum NotchClipboardImageAttachments {
    public static func fileName(epochMilliseconds: Int64, ext: String, index: Int = 0) -> String {
        // One is added past the first so several images in one millisecond do not collide.
        index == 0 ? "helpii-paste-\(epochMilliseconds).\(ext)" : "helpii-paste-\(epochMilliseconds)-\(index).\(ext)"
    }

    public static func writeImages(from pasteboard: NSPasteboard, directory: URL, now: Date) -> [URL] {
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")
        var urls: [URL] = []
        if let gif = pasteboard.data(forType: gifType) {
            let url = directory.appendingPathComponent(fileName(epochMilliseconds: ms, ext: "gif"))
            if (try? gif.write(to: url)) != nil { urls.append(url) }
            return urls
        }
        let images = pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage] ?? []
        for (index, image) in images.enumerated() {
            guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else { continue }
            let url = directory.appendingPathComponent(fileName(epochMilliseconds: ms, ext: "png", index: index))
            if (try? png.write(to: url)) != nil { urls.append(url) }
        }
        return urls
    }
}

/// Line count through a private layout manager: padding 0, untracked width, greatest-finite height.
public enum NotchComposerLineMeasurer {
    public static func lineHeight(font: NSFont = .systemFont(ofSize: 13)) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: font)
    }

    public static func lines(of draft: String, width: CGFloat, font: NSFont = .systemFont(ofSize: 13)) -> Int {
        guard let text = NotchTextComposerMetrics.measuredText(for: draft) else { return 1 }
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        var count = 0
        var index = 0
        let glyphs = manager.numberOfGlyphs
        while index < glyphs {
            var range = NSRange()
            manager.lineFragmentRect(forGlyphAt: index, effectiveRange: &range)
            count += 1
            index = NSMaxRange(range)
        }
        return max(1, count)
    }
}

public extension NotchLiveWorkProviding {
    /// No chips unless the provider gives some.
    func chips(for entry: HeyHelpiiChatHandOff) -> [NotchHandOffChip] { [] }
}

public extension NotchChatServices {
    func followUps(for entry: HeyHelpiiChatHandOff) -> [String] { entry.kind == .cameBack && entry.outcome == .finished ? entry.followUps ?? [] : [] }
}
