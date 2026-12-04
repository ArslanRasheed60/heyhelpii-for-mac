import Foundation
import HomeWindowKit
import Testing
@testable import WorkApp

/// A web page file, a folder, a link or a missing file is kept out of the window's document column and opens in its own
/// app instead; an ordinary existing file opens in the column.
@MainActor @Suite struct DocumentViewerGateTests {
    @Test func webPageFilesOpenOutsideTheViewer() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let folder = h.root.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let page = folder.appendingPathComponent("Report.HTML")
        let notes = folder.appendingPathComponent("notes.md")
        try Data("<p>x</p>".utf8).write(to: page)
        try Data("# x".utf8).write(to: notes)
        let model = h.work.home.model
        var outside: [String] = []
        var opened: [String] = []
        model.openOutside = { outside.append($0) }
        model.documentOpener = { path, _ in opened.append(path) }

        model.requestOpenDocument(path: page.path, threadID: nil)
        model.requestOpenDocument(path: folder.path, threadID: nil)
        model.requestOpenDocument(path: "https://example.com/a", threadID: nil)
        model.requestOpenDocument(path: notes.path, threadID: nil)
        #expect(outside == [page.path, folder.path, "https://example.com/a"])
        #expect(opened == [notes.path])
        #expect(!HomeBridge.opensInDocumentView(page.path, fileExists: HomeBridge.fileExists))
    }
}
