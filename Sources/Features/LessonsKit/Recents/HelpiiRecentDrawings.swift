import CoreGraphics
import Foundation

/// A saved lesson's journey to the screen's edge: which lesson and which picture.
public struct HelpiiLessonPrintJob: @unchecked Sendable {
    public var stored: StoredHelpiiLesson
    public var finalFrame: CGImage?

    public init(stored: StoredHelpiiLesson, finalFrame: CGImage?) {
        self.stored = stored
        self.finalFrame = finalFrame
    }
}

/// Drawings told this session that can still be saved. In memory only, the last five.
@MainActor
public final class HelpiiRecentDrawings {
    public static let maximumEntries = 5

    public struct Entry: @unchecked Sendable {
        public var handle: String
        public var draft: HelpiiLessonDraft
        public var finalFrame: CGImage?
        public var displayFrame: CGRect
        public var saved: StoredHelpiiLesson?

        public init(handle: String, draft: HelpiiLessonDraft, finalFrame: CGImage?, displayFrame: CGRect, saved: StoredHelpiiLesson? = nil) {
            self.handle = handle
            self.draft = draft
            self.finalFrame = finalFrame
            self.displayFrame = displayFrame
            self.saved = saved
        }
    }

    public private(set) var entries: [Entry] = []
    private let randomValue: () -> UInt16

    public init(randomValue: @escaping () -> UInt16 = { UInt16.random(in: UInt16.min...UInt16.max) }) {
        self.randomValue = randomValue
    }

    /// A fresh `%04x` handle, redrawn while taken. Oldest entries fall off past five.
    @discardableResult
    public func remember(draft: HelpiiLessonDraft, finalFrame: CGImage?, displayFrame: CGRect) -> Entry {
        var handle = Self.handle(from: randomValue())
        while entries.contains(where: { $0.handle == handle }) {
            handle = Self.handle(from: randomValue())
        }
        let entry = Entry(handle: handle, draft: draft, finalFrame: finalFrame, displayFrame: displayFrame)
        entries.append(entry)
        if entries.count > Self.maximumEntries {
            entries.removeFirst(entries.count - Self.maximumEntries)
        }
        return entry
    }

    /// Nil or blank means the latest. Anything else is matched on the handle only: titles don't count.
    public func find(_ reference: String?) -> Entry? {
        let wanted = reference?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard !wanted.isEmpty else { return entries.last }
        return entries.last { $0.handle == wanted }
    }

    public func markSaved(handle: String, stored: StoredHelpiiLesson) {
        guard let index = entries.firstIndex(where: { $0.handle == handle }) else { return }
        entries[index].saved = stored
    }

    public static func handle(from value: UInt16) -> String {
        String(format: "%04x", Int(value))
    }
}
