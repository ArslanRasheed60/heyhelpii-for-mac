import AppKit
import Foundation

/// Downloads a remote image named in a document. Without a loader remote images stay on their text fallback.
public protocol MarkdownRemoteImageLoading: Sendable {
    func image(for source: String) async -> NSImage?
}

public struct URLSessionMarkdownRemoteImageLoader: MarkdownRemoteImageLoading {
    public init() {}

    public func image(for source: String) async -> NSImage? {
        guard let url = URL(string: source),
              let (data, _) = try? await URLSession.shared.data(from: url)
        else { return nil }
        return NSImage(data: data)
    }
}

/// Loads, parses and renders one file. Cached by URL through `shared(for:)`.
@MainActor
public final class MarkdownViewerDocumentModel: ObservableObject {
    public static let loadFailureMessage = "This document couldn’t be loaded."
    public static let cacheLimit = 3

    public struct PreparedDocument {
        public var source: String
        public var renderResult: MarkdownViewerTextRenderer.RenderResult
    }

    private struct Prepared: @unchecked Sendable {
        var document: PreparedDocument
    }

    public let fileURL: URL
    @Published public private(set) var preparedDocument: PreparedDocument?
    @Published public private(set) var loadingError: String?

    private let remoteImageLoader: (any MarkdownRemoteImageLoading)?
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = UUID()
    private var fullyLoadedSource: String?

    public init(fileURL: URL, remoteImageLoader: (any MarkdownRemoteImageLoading)? = nil) {
        self.fileURL = fileURL
        self.remoteImageLoader = remoteImageLoader
    }

    deinit { loadTask?.cancel() }

    private static let cache: NSCache<NSURL, MarkdownViewerDocumentModel> = {
        let cache = NSCache<NSURL, MarkdownViewerDocumentModel>()
        cache.countLimit = cacheLimit
        return cache
    }()

    public static func shared(
        for url: URL,
        remoteImageLoader: (any MarkdownRemoteImageLoading)? = nil
    ) -> MarkdownViewerDocumentModel {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let model = MarkdownViewerDocumentModel(fileURL: url, remoteImageLoader: remoteImageLoader)
        cache.setObject(model, forKey: url as NSURL)
        return model
    }

    public func load() {
        loadTask?.cancel()
        let generation = UUID()
        loadGeneration = generation
        fullyLoadedSource = nil
        loadingError = nil
        let known = preparedDocument?.source
        let url = fileURL
        let loader = remoteImageLoader
        loadTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () throws -> Prepared? in
                try Self.prepare(url: url, knownSource: known, loadedImages: [:])
            }
            do {
                guard let prepared = try await withTaskCancellationHandler(
                    operation: { try await worker.value },
                    onCancel: { worker.cancel() }
                ) else {
                    self?.fullyLoadedSource = known
                    return
                }
                guard let self, self.loadGeneration == generation else { return }
                self.preparedDocument = prepared.document
                let sources = prepared.document.renderResult.remoteImageSourcesToLoad
                guard let loader, !sources.isEmpty else {
                    self.fullyLoadedSource = prepared.document.source
                    return
                }
                await self.loadRemoteImages(sources, source: prepared.document.source,
                                            loader: loader, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.loadGeneration == generation else { return }
                self.loadingError = Self.loadFailureMessage
            }
        }
    }

    public func cancel() {
        loadTask?.cancel()
        loadTask = nil
    }

    private func loadRemoteImages(
        _ sources: [String],
        source: String,
        loader: any MarkdownRemoteImageLoading,
        generation: UUID
    ) async {
        let url = fileURL
        let worker = Task.detached(priority: .utility) { () -> Prepared in
            var images: [String: NSImage] = [:]
            for item in sources {
                if Task.isCancelled { break }
                if let image = await loader.image(for: item) { images[item] = image }
            }
            let blocks = MarkdownViewerParser.parse(source)
            let result = MarkdownViewerTextRenderer.render(
                blocks, baseDirectory: url.deletingLastPathComponent(), loadedImages: images
            )
            return Prepared(document: PreparedDocument(source: source, renderResult: result))
        }
        let prepared = await withTaskCancellationHandler(
            operation: { await worker.value },
            onCancel: { worker.cancel() }
        )
        guard !Task.isCancelled, loadGeneration == generation else { return }
        preparedDocument = prepared.document
        fullyLoadedSource = source
    }

    private nonisolated static func prepare(
        url: URL,
        knownSource: String?,
        loadedImages: [String: NSImage]
    ) throws -> Prepared? {
        let source = try String(contentsOf: url, encoding: .utf8)
        try Task.checkCancellation()
        if source == knownSource { return nil }
        let blocks = MarkdownViewerParser.parse(source)
        try Task.checkCancellation()
        let result = MarkdownViewerTextRenderer.render(
            blocks, baseDirectory: url.deletingLastPathComponent(), loadedImages: loadedImages
        )
        return Prepared(document: PreparedDocument(source: source, renderResult: result))
    }
}

/// Reloads a document when its file changes.
public final class MarkdownViewerFileWatcher {
    public static let reloadDebounce: TimeInterval = 0.15
    public static let rearmDelay: TimeInterval = 0.2

    public let watchedFileURL: URL
    private let onFileChanged: () -> Void
    private let queue: DispatchQueue
    private var dispatchSource: DispatchSourceFileSystemObject?
    private var pendingReloadWorkItem: DispatchWorkItem?

    public init(fileURL: URL, queue: DispatchQueue = .main, onFileChanged: @escaping () -> Void) {
        watchedFileURL = fileURL
        self.queue = queue
        self.onFileChanged = onFileChanged
        queue.async { [weak self] in self?.arm() }
    }

    deinit {
        pendingReloadWorkItem?.cancel()
        dispatchSource?.cancel()
    }

    private func arm() {
        dispatchSource?.cancel()
        dispatchSource = nil
        let descriptor = open(watchedFileURL.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .delete, .rename],
            queue: queue
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            self.handle(source.data)
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        dispatchSource = source
    }

    private func handle(_ event: DispatchSource.FileSystemEvent) {
        if event.contains(.delete) || event.contains(.rename) {
            dispatchSource?.cancel()
            dispatchSource = nil
            queue.asyncAfter(deadline: .now() + Self.rearmDelay) { [weak self] in self?.arm() }
        }
        pendingReloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.onFileChanged() }
        pendingReloadWorkItem = item
        queue.asyncAfter(deadline: .now() + Self.reloadDebounce, execute: item)
    }
}
