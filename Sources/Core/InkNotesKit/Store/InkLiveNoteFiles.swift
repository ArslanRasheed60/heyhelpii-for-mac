import Combine
import Foundation

/// A repeating timer the store can be given, so tests drive passes by hand.
public protocol InkRepeatingTimer: AnyObject {
    func invalidate()
}

public protocol InkTimerScheduling: Sendable {
    func schedule(every interval: TimeInterval, action: @escaping @Sendable () -> Void) -> any InkRepeatingTimer
}

public struct InkDispatchTimerScheduler: InkTimerScheduling {
    public init() {}

    public func schedule(every interval: TimeInterval, action: @escaping @Sendable () -> Void) -> any InkRepeatingTimer {
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + interval, repeating: interval)
        source.setEventHandler(handler: action)
        source.resume()
        return DispatchTimerBox(source: source)
    }

    private final class DispatchTimerBox: InkRepeatingTimer {
        let source: any DispatchSourceTimer

        init(source: any DispatchSourceTimer) {
            self.source = source
        }

        func invalidate() { source.cancel() }
        deinit { source.cancel() }
    }
}

/// Polls note files, forwards saved text, debounces streamed text.
@MainActor
public final class InkLiveNoteFiles: ObservableObject {
    public static let pollInterval = 0.5
    public static let streamDebounce = 0.12

    public struct Note: Sendable, Equatable {
        public var text: String
        public var isBeingWritten: Bool
        public var savedAt: Date?

        public init(text: String, isBeingWritten: Bool, savedAt: Date?) {
            self.text = text
            self.isBeingWritten = isBeingWritten
            self.savedAt = savedAt
        }
    }

    private struct FileStat: Equatable {
        var modifiedAt: Date
        var size: Int
    }

    @Published public private(set) var notes: [String: Note] = [:]
    private var savedTexts: [String: String] = [:]
    private var savedStats: [String: FileStat] = [:]
    private var paths: [String: String] = [:]
    private var shownCounts: [String: Int] = [:]
    private var pendingStreamedTexts: [String: String] = [:]
    private var streamPublishScheduled = false
    private var pollTimer: (any InkRepeatingTimer)?
    private let scheduler: any InkTimerScheduling

    /// Saved text on its way to the note store.
    public var onSaved: (_ noteID: String, _ path: String, _ text: String) -> Void = { _, _, _ in }
    /// Streamed text on its way to the note store as a partial version.
    public var onStreamed: (_ noteID: String, _ path: String, _ text: String) -> Void = { _, _, _ in }

    public init(scheduler: any InkTimerScheduling = InkDispatchTimerScheduler()) {
        self.scheduler = scheduler
    }

    /// Start showing a note file.
    public func watch(noteID: String, path: String) {
        paths[noteID] = path
        shownCounts[noteID, default: 0] += 1
        if pollTimer == nil {
            pollTimer = scheduler.schedule(every: Self.pollInterval) { [weak self] in
                Task { @MainActor in self?.poll() }
            }
        }
        poll(noteID: noteID)
    }

    public func unwatch(noteID: String) {
        guard let count = shownCounts[noteID] else { return }
        if count > 1 {
            shownCounts[noteID] = count - 1
            return
        }
        shownCounts[noteID] = nil
        paths[noteID] = nil
        if paths.isEmpty {
            pollTimer?.invalidate()
            pollTimer = nil
        }
    }

    /// Forgets a file, for a fresh page.
    public func forget(noteID: String) {
        notes[noteID] = nil
        savedTexts[noteID] = nil
        savedStats[noteID] = nil
        pendingStreamedTexts[noteID] = nil
    }

    public func poll() {
        for noteID in paths.keys { poll(noteID: noteID) }
    }

    private func poll(noteID: String) {
        guard let path = paths[noteID] else { return }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.intValue else {
            // A saved note whose file disappeared clears the note.
            if savedTexts[noteID] != nil { forget(noteID: noteID) }
            return
        }
        let stat = FileStat(modifiedAt: modified, size: size)
        guard stat != savedStats[noteID] else { return }
        savedStats[noteID] = stat
        guard size <= InkDocumentLimits.maxNoteBytes,
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        savedTexts[noteID] = text
        notes[noteID] = Note(text: text, isBeingWritten: false, savedAt: modified)
        onSaved(noteID, path, text)
    }

    /// An `apply_patch` still streaming. Publishes at most every 0.12 s.
    public func streamed(noteID: String, text: String) {
        pendingStreamedTexts[noteID] = text
        guard !streamPublishScheduled else { return }
        streamPublishScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.streamDebounce) { [weak self] in
            MainActor.assumeIsolated { self?.publishStreamed() }
        }
    }

    /// Publishes pending streamed text now. The debounce calls this; tests may too.
    public func publishStreamed() {
        streamPublishScheduled = false
        let pending = pendingStreamedTexts
        pendingStreamedTexts = [:]
        for (noteID, text) in pending {
            notes[noteID] = Note(text: text, isBeingWritten: true, savedAt: notes[noteID]?.savedAt)
            if let path = paths[noteID] { onStreamed(noteID, path, text) }
        }
    }

    public func savedText(for noteID: String) -> String? { savedTexts[noteID] }
}
