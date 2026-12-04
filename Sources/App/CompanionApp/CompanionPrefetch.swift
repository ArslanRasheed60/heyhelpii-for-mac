import HelpiiModel
import Foundation
import AppCore

/// The tour finale's prefetch: the drawing is written before Show me, and held (`commitGate`) until the turn adopts it.
/// Here the voice lane's first answer is fetched with the thread, notes and screen the turn would send, and the
/// adopting turn plays it instead of asking again; one that failed or was discarded leaves the turn to ask fresh. Here
/// the turn waits for the whole first answer, and the page context and the tour's turn note are left out of the fetched
/// request.
@MainActor public final class CompanionTurnPrefetch {
    public let words: String
    let task: Task<PrefetchedResponse?, Never>
    public private(set) var isDiscarded = false

    init(words: String, task: Task<PrefetchedResponse?, Never>) {
        self.words = words
        self.task = task
    }

    /// The held answer is dropped and its request cancelled.
    public func discard() {
        isDiscarded = true
        task.cancel()
    }

    /// The held answer, once fetched; nil when it failed or was discarded.
    func answer() async -> PrefetchedResponse? {
        guard !isDiscarded else { return nil }
        let value = await task.value
        return isDiscarded ? nil : value
    }
}

extension CompanionFeature {
    /// Fetches the first answer of an app turn that `runAppTurn(…, prefetch:)` will adopt. `notes` are the ones the caller adds right
    /// before that turn; the notes already waiting are read, not taken.
    public func prefetchAppTurn(words: String, notes: [ContextNote]) -> CompanionTurnPrefetch {
        let waiting = pendingNotes + notes
        let task = Task { [weak self] () -> PrefetchedResponse? in
            guard let self else { return nil }
            return await fetchFirstAnswer(words: words, notes: waiting)
        }
        return CompanionTurnPrefetch(words: words, task: task)
    }

    private func fetchFirstAnswer(words: String, notes: [ContextNote]) async -> PrefetchedResponse? {
        guard let key = try? environment.keys.currentKey() else { return nil }
        let sharing = screenSharingEnabled
        let captures = sharing ? await capture.captureAllOrEmpty(highResolution: false) : []
        let front = system.frontmostApplication()
        let input = VoiceTurnInput(
            words: words, screens: captures.map(Self.attachment), frontAppName: front.name, frontAppBundleID: front.bundleID, highlight: nil, page: nil,
            canvasState: engine?.stateText(), surface: nil, attachedImages: [], attachedFileNames: [], isScreenless: !sharing)
        let record = loadRecord(threadKey: nil)
        var thread = record.thread
        for note in notes { thread.appendNote(note) }
        guard let item = try? VoiceTurnAssembler.assemble(input) else { return nil }
        thread.append(item)
        var configuration = voiceConfiguration()
        guard var model = try? await resolveModel(key: key) else { return nil }
        if let chosen = DeveloperThreadModel.model(thread: record.threadKey, defaults: environment.defaults, available: discoveredModels) { model = chosen }
        if let effort = DeveloperThreadModel.effort(thread: record.threadKey, defaults: environment.defaults) { configuration.effort = effort }
        guard !Task.isCancelled else { return nil }
        return try? await turnRunner.prefetchFirstResponse(configuration: configuration, model: model, key: key, thread: thread)
    }
}
