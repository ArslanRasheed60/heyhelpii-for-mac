import AppKit
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import ViewersKit

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ViewersKit-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func animatedGIF(frames: Int) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames, nil))
    let context = try #require(CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    for frame in 0..<frames {
        // Frames must differ or ImageIO merges them.
        context.setFillColor(red: CGFloat(frame) / CGFloat(max(frames, 1)), green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    }
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

@Suite struct RoutingTests {
    @Test(arguments: [
        ("md", HomeSpacePreviewRoute.markdown), ("MARKDOWN", .markdown), ("mdown", .markdown), ("mkd", .markdown),
        ("mkdn", .markdown), ("pdf", .pdf), ("PNG", .image), ("jpeg", .image), ("svg", .image), ("webp", .image),
        ("xlsx", .spreadsheet), ("xlsm", .spreadsheet), ("csv", .spreadsheet), ("TSV", .spreadsheet),
        ("docx", .quickLook), ("", .quickLook),
    ])
    func route(fileExtension: String, expected: HomeSpacePreviewRoute) {
        #expect(HomeSpacePreviewRoute.route(forExtension: fileExtension) == expected)
    }

    @Test func revisionChangesWithContent() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("a.txt")
        try "one".write(to: file, atomically: true, encoding: .utf8)
        let first = try #require(HomeSpaceDocumentRevision.revision(of: file))
        try "three".write(to: file, atomically: true, encoding: .utf8)
        #expect(first != HomeSpaceDocumentRevision.revision(of: file))
        #expect(HomeSpaceDocumentRevision.revision(of: directory.appendingPathComponent("no")) == nil)
    }

    @Test func badSpreadsheetFallsThroughToQuickLook() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("bad.xlsx")
        try "nope".write(to: file, atomically: true, encoding: .utf8)
        guard case .quickLook("r1")? = HomeSpaceDocumentAssetLoader.decode(url: file, revision: "r1") else {
            Issue.record("expected Quick Look")
            return
        }
    }

    @Test func decodesSpreadsheetAndImageAndOther() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let csv = directory.appendingPathComponent("a.csv")
        try "1,2".write(to: csv, atomically: true, encoding: .utf8)
        guard case .spreadsheet(let book)? = HomeSpaceDocumentAssetLoader.decode(url: csv, revision: "r") else {
            Issue.record("expected spreadsheet")
            return
        }
        #expect(book.sheets[0].cellsByRow[0]?[1]?.numericValue == 2)

        let gif = directory.appendingPathComponent("a.gif")
        try animatedGIF(frames: 2).write(to: gif)
        guard case .image? = HomeSpaceDocumentAssetLoader.decode(url: gif, revision: "r") else {
            Issue.record("expected image")
            return
        }

        let other = directory.appendingPathComponent("a.bin")
        try "x".write(to: other, atomically: true, encoding: .utf8)
        guard case .quickLook("r")? = HomeSpaceDocumentAssetLoader.decode(url: other, revision: "r") else {
            Issue.record("expected Quick Look")
            return
        }
    }
}

@Suite @MainActor struct AnimatedImageTests {
    @Test func animatedDetection() throws {
        let multi = try #require(NSImage(data: try animatedGIF(frames: 3)))
        #expect(DocumentAnimatedImageSupport.isAnimated(multi))
        let single = try #require(NSImage(data: try animatedGIF(frames: 1)))
        #expect(!DocumentAnimatedImageSupport.isAnimated(single))
    }

    @Test func policyRequiresEveryCondition() {
        let policy = DocumentAnimatedImageSupport.shouldAnimate
        #expect(policy(true, true, true, true, false, false))
        #expect(!policy(false, true, true, true, false, false))
        #expect(!policy(true, false, true, true, false, false))
        #expect(!policy(true, true, false, true, false, false))
        #expect(!policy(true, true, true, false, false, false))
        #expect(!policy(true, true, true, true, true, false))
        #expect(!policy(true, true, true, true, false, true))
    }

    @Test func viewConfigurationAndWindowlessPlayback() throws {
        let view = DocumentAnimatedImageView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        #expect(!view.isEditable)
        #expect(!view.allowsCutCopyPaste)
        #expect(view.imageScaling == .scaleProportionallyUpOrDown)
        #expect(view.imageAlignment == .alignCenter)
        #expect(view.hitTest(.zero) == nil)
        view.sourceImage = try #require(NSImage(data: try animatedGIF(frames: 2)))
        #expect(!view.animates) // no window
    }

    @Test func renderedAnimatedImageGetsItsOwnCellAndView() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try animatedGIF(frames: 2).write(to: directory.appendingPathComponent("a.gif"))
        let result = MarkdownViewerTextRenderer.render(
            MarkdownViewerParser.parse("![x](a.gif)"), baseDirectory: directory
        )
        #expect(result.attributedText.attribute(.markdownViewerAnimatedImage, at: 0, effectiveRange: nil) != nil)
        let view = MarkdownViewerSelectableTextView()
        view.configureForPage()
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.setDocument(result.attributedText)
        let images = view.subviews.compactMap { $0 as? DocumentAnimatedImageView }
        #expect(images.count == 1)
        view.embeddedImagesActive = false
        #expect(images[0].playbackAllowed == false)
    }

    @Test func pdfConfiguration() {
        let view = PDFView()
        HomeSpacePDFPreview.configure(view)
        #expect(view.displayMode == .singlePageContinuous)
        #expect(view.displayDirection == .vertical)
        #expect(view.autoScales)
        #expect(view.displaysPageBreaks)
    }

    @Test func assetCacheHonoursRevision() {
        let cache = HomeSpaceDocumentAssetCache()
        let url = URL(fileURLWithPath: "/tmp/x")
        cache.store(.quickLook("1"), for: url, revision: "1")
        #expect(cache.asset(for: url, revision: "2") == nil)
        #expect(cache.asset(for: url, revision: "1") != nil)
    }
}

@Suite @MainActor struct MarkdownDocumentModelTests {
    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test func loadsAndReloadsAndReportsFailure() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("a.md")
        try "# One".write(to: file, atomically: true, encoding: .utf8)
        let model = MarkdownViewerDocumentModel(fileURL: file)
        model.load()
        await waitUntil { model.preparedDocument != nil }
        #expect(model.preparedDocument?.source == "# One")

        try "# Two".write(to: file, atomically: true, encoding: .utf8)
        model.load()
        await waitUntil { model.preparedDocument?.source == "# Two" }
        #expect(model.preparedDocument?.renderResult.attributedText.string.contains("Two") == true)

        try FileManager.default.removeItem(at: file)
        model.load()
        await waitUntil { model.loadingError != nil }
        #expect(model.loadingError == "This document couldn’t be loaded.")
    }

    private struct FakeLoader: MarkdownRemoteImageLoading {
        func image(for source: String) async -> NSImage? {
            NSImage(size: NSSize(width: 4, height: 4), flipped: false) { _ in
                NSColor.red.setFill()
                NSBezierPath(rect: NSRect(x: 0, y: 0, width: 4, height: 4)).fill()
                return true
            }
        }
    }

    @Test func remoteImagesRerenderOnlyWithALoader() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("a.md")
        try "![x](https://example.com/a.png)".write(to: file, atomically: true, encoding: .utf8)

        let bare = MarkdownViewerDocumentModel(fileURL: file)
        bare.load()
        await waitUntil { bare.preparedDocument != nil }
        #expect(bare.preparedDocument?.renderResult.attributedText.string.contains("🖼") == true)

        let loaded = MarkdownViewerDocumentModel(fileURL: file, remoteImageLoader: FakeLoader())
        loaded.load()
        await waitUntil {
            loaded.preparedDocument?.renderResult.attributedText.string.contains("\u{FFFC}") == true
        }
        #expect(loaded.preparedDocument?.renderResult.attributedText.string.contains("\u{FFFC}") == true)
    }

    @Test func sharedCacheReturnsTheSameModel() {
        let url = URL(fileURLWithPath: "/tmp/shared-\(UUID()).md")
        #expect(MarkdownViewerDocumentModel.shared(for: url) === MarkdownViewerDocumentModel.shared(for: url))
    }
}

@Suite struct FileWatcherTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func increment() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<300 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test func debouncesWritesAndSurvivesAtomicReplace() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("a.md")
        try "1".write(to: file, atomically: false, encoding: .utf8)
        let counter = Counter()
        let queue = DispatchQueue(label: "watcher-test")
        let watcher = MarkdownViewerFileWatcher(fileURL: file, queue: queue) { counter.increment() }
        queue.sync {}

        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("a".utf8))
        try handle.write(contentsOf: Data("b".utf8))
        try handle.close()
        await wait { counter.value >= 1 }
        #expect(counter.value == 1)

        try "2".write(to: file, atomically: true, encoding: .utf8) // rename over the file
        await wait { counter.value >= 2 }
        #expect(counter.value >= 2)
        try await Task.sleep(nanoseconds: 300_000_000)
        let settled = counter.value
        let again = try FileHandle(forWritingTo: file)
        try again.seekToEnd()
        try again.write(contentsOf: Data("c".utf8))
        try again.close()
        await wait { counter.value > settled }
        #expect(counter.value > settled) // re-armed after the rename
        withExtendedLifetime(watcher) {}
    }
}

/// The citation and entity marker cleaner, on worked examples from its control flow.
@Suite struct ModelCitationCleanerTests {
    @Test func markersAndTurnLinksAreCleaned() {
        let s = "\u{E200}", e = "\u{E201}", p = "\u{E202}"
        #expect(ModelCitationCleaner.clean("Hello \(s)cite\(p)turn0search0\(e).") == "Hello.")
        #expect(ModelCitationCleaner.clean("Meet \(s)entity\(p)[\"people\",\"Ada Lovelace\"]\(e) today") == "Meet Ada Lovelace today")
        #expect(ModelCitationCleaner.clean("[Apple](turn0search3) rocks") == "Apple rocks")
        #expect(ModelCitationCleaner.clean("Paris is big citeturn0search0turn1news2.") == "Paris is big.")
        #expect(ModelCitationCleaner.clean("Hi \(s)entity\(p)[\"x\",\"y\"] tail") == "Hi ")
        #expect(ModelCitationCleaner.clean("a\(e)b\(p)c\u{E2FF}d") == "abcd")
        #expect(ModelCitationCleaner.clean("x  \(s)entity\(p)[\"p\",\"   \"]\(e)!") == "x!")
        #expect(ModelCitationCleaner.clean("Done \(s)\(e)!") == "Done!")
        #expect(ModelCitationCleaner.clean("I return to cite it") == "I return to cite it")
    }
}
