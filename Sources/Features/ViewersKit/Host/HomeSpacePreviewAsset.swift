import AppKit
import Foundation
import PDFKit

public enum HomeSpacePreviewAsset {
    case pdf(PDFDocument)
    case image(NSImage)
    case spreadsheet(SpreadsheetWorkbook)
    case quickLook(String)
}

/// Which view shows a file. Pure extension routing.
public enum HomeSpacePreviewRoute: Equatable, Sendable {
    case markdown, pdf, image, spreadsheet, quickLook

    public static func route(forExtension fileExtension: String) -> HomeSpacePreviewRoute {
        switch fileExtension.lowercased() {
        case "md", "markdown", "mdown", "mkd", "mkdn": .markdown
        case "pdf": .pdf
        case "png", "jpg", "jpeg", "gif", "tiff", "heic", "webp", "bmp", "svg": .image
        case "xlsx", "xlsm", "csv", "tsv": .spreadsheet
        default: .quickLook
        }
    }
}

public enum HomeSpaceDocumentRevision {
    /// Modification date and size, `|` joined. Nil when the file is gone.
    public static func revision(of url: URL, fileManager: FileManager = .default) -> String? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return nil }
        let date = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        return "\(date)|\(size)"
    }
}

/// Keeps the last few decoded assets, reused while the revision matches.
@MainActor
public final class HomeSpaceDocumentAssetCache {
    public static let shared = HomeSpaceDocumentAssetCache()
    public static let countLimit = 3

    private final class Entry {
        let revision: String
        let asset: HomeSpacePreviewAsset
        init(revision: String, asset: HomeSpacePreviewAsset) {
            self.revision = revision
            self.asset = asset
        }
    }

    private let cache: NSCache<NSURL, Entry> = {
        let cache = NSCache<NSURL, Entry>()
        cache.countLimit = countLimit
        return cache
    }()

    public init() {}

    public func asset(for url: URL, revision: String) -> HomeSpacePreviewAsset? {
        guard let entry = cache.object(forKey: url as NSURL), entry.revision == revision else { return nil }
        return entry.asset
    }

    public func store(_ asset: HomeSpacePreviewAsset, for url: URL, revision: String) {
        cache.setObject(Entry(revision: revision, asset: asset), forKey: url as NSURL)
    }
}

/// Live AppKit views kept so reopening a document is instant. Least recently used of three goes.
@MainActor
public final class HomeSpaceNativeDocumentViewCache {
    public static let shared = HomeSpaceNativeDocumentViewCache()
    public static let capacity = 3

    private struct Entry {
        var view: NSView
        var revision: String?
    }

    private var entries: [String: Entry] = [:]
    private var order: [String] = []

    public init() {}

    public func view(forKey key: String, revision: String?) -> NSView? {
        guard let entry = entries[key], entry.revision == revision else { return nil }
        touch(key)
        return entry.view
    }

    public func store(_ view: NSView, forKey key: String, revision: String?) {
        entries[key] = Entry(view: view, revision: revision)
        touch(key)
        while order.count > Self.capacity {
            let oldest = order.removeFirst()
            entries[oldest] = nil
        }
    }

    public var keysOldestFirst: [String] { order }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}

/// Decodes a file off the main thread. Nil means cancelled or undecodable.
public enum HomeSpaceDocumentAssetLoader {
    public static func load(url: URL, revision: String) async -> HomeSpacePreviewAsset? {
        let task = Task.detached(priority: .userInitiated) { () -> SendableAsset? in
            decode(url: url, revision: revision).map(SendableAsset.init)
        }
        let result = await withTaskCancellationHandler(
            operation: { await task.value },
            onCancel: { task.cancel() }
        )
        return Task.isCancelled ? nil : result?.asset
    }

    private struct SendableAsset: @unchecked Sendable {
        var asset: HomeSpacePreviewAsset
    }

    static func decode(url: URL, revision: String) -> HomeSpacePreviewAsset? {
        switch HomeSpacePreviewRoute.route(forExtension: url.pathExtension) {
        case .pdf:
            return PDFDocument(url: url).map(HomeSpacePreviewAsset.pdf)
        case .image:
            return NSImage(contentsOf: url).map(HomeSpacePreviewAsset.image)
        case .spreadsheet:
            do {
                return .spreadsheet(try SpreadsheetReader.read(url: url))
            } catch {
                return .quickLook(revision)
            }
        case .quickLook, .markdown:
            return .quickLook(revision)
        }
    }
}
