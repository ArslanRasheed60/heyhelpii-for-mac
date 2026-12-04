import AppKit
import Testing
@testable import HomeWindowKit

/// `HomeSpaceWebPageSnapshotter` and its use for thumbnails.
@MainActor
@Suite(.serialized) struct WebPageSnapshotTests {
    typealias Snapshotter = HomeSpaceWebPageSnapshotter

    @Test func onlyWebPageFilesAreSnapshot() {
        for path in ["/a/page.html", "/a/PAGE.HTM", "/a/doc.xhtml"] { #expect(Snapshotter.isWebPage(path: path)) }
        for path in ["/a/page.pdf", "/a/html", "/a/page.html.txt", "/a/page.md"] { #expect(!Snapshotter.isWebPage(path: path)) }
    }

    @Test func theNumbersAreFixed() {
        #expect(Snapshotter.pageSize == CGSize(width: 1280, height: 800))
        #expect(Snapshotter.snapshotWidth(scale: 2) == 360)
        #expect(Snapshotter.snapshotWidth(scale: 1) == 720)
        #expect(Snapshotter.snapshotWidth(scale: 0) == 360)
        #expect(Snapshotter.settleNanoseconds == 600_000_000 && Snapshotter.navigationTimeoutNanoseconds == 8_000_000_000)
    }

    @Test func aWebPageFilesThumbnailIsItsSnapshotAndQuickLookIsTheFallback() async {
        let loader = HeyHelpiiThumbnailLoader()
        let picture = NSImage(size: NSSize(width: 360, height: 225))
        let asked = Asked()
        loader.webPageSnapshot = { url, scale in
            await asked.add("\(url.path)@\(scale)")
            return url.lastPathComponent == "good.html" ? picture : nil
        }
        #expect(await loader.thumbnail(path: "/tmp/heyhelpii-none/good.html", scale: 2) === picture)
        // Cached: the page is not photographed twice.
        #expect(await loader.thumbnail(path: "/tmp/heyhelpii-none/good.html", scale: 2) === picture)
        // A page that gives no picture falls back to Quick Look, which has nothing for a missing file.
        #expect(await loader.thumbnail(path: "/tmp/heyhelpii-none/bad.html", scale: 2) == nil)
        #expect(await asked.all == ["/tmp/heyhelpii-none/good.html@2.0", "/tmp/heyhelpii-none/bad.html@2.0"])
    }

    /// The real thing: a page is loaded in the hidden web view and photographed at 720 pixels wide.
    @Test(.timeLimit(.minutes(1))) func aRealPageIsPhotographed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("heyhelpii-web-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("page.html")
        try "<html><body style='margin:0;background:#c81e1e'><h1 style='color:white'>Hello</h1></body></html>".write(to: file, atomically: true, encoding: .utf8)
        let image = try #require(await Snapshotter().snapshot(fileURL: file, scale: 2))
        let bitmap = try #require(image.representations.compactMap { $0 as? NSBitmapImageRep }.first ?? image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        #expect(bitmap.pixelsWide == 720)
        #expect(bitmap.pixelsHigh == 450)
        // The page's own red background, not a blank sheet.
        let colour = try #require(bitmap.colorAt(x: 700, y: 440)?.usingColorSpace(.sRGB))
        #expect(colour.redComponent > 0.6 && colour.greenComponent < 0.3 && colour.blueComponent < 0.3)
    }
}

private actor Asked {
    var all: [String] = []
    func add(_ item: String) { all.append(item) }
}
