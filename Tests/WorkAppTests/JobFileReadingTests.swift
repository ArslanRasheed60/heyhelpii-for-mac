import AppKit
import Foundation
import Testing
@testable import WorkApp

/// A job's file tool reads Word and rich text like the open document's reader, strips a web page file to its text, and
/// cuts at the limit with "…".
@Suite struct JobFileReadingTests {
    @Test func wordRichTextAndWebPagesAreRead() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jobfiles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let styled = NSAttributedString(string: "Quarterly report\nSales rose.")
        let docx = dir.appendingPathComponent("report.docx")
        try styled.data(from: NSRange(location: 0, length: styled.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]).write(to: docx)
        let rtf = dir.appendingPathComponent("notes.rtf")
        try styled.data(from: NSRange(location: 0, length: styled.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: rtf)
        let html = dir.appendingPathComponent("page.html")
        try "<html><style>p{}</style><p>Hello &amp; welcome</p></html>".write(to: html, atomically: true, encoding: .utf8)
        let long = dir.appendingPathComponent("long.txt")
        try String(repeating: "a", count: 30).write(to: long, atomically: true, encoding: .utf8)

        #expect(HelpiiArtifactsTool.readText(path: docx.path, limit: 12_000)?.text == "Quarterly report\nSales rose.")
        #expect(HelpiiArtifactsTool.readText(path: rtf.path, limit: 12_000)?.text == "Quarterly report\nSales rose.")
        #expect(HelpiiArtifactsTool.readText(path: html.path, limit: 12_000)?.text == "Hello & welcome")
        let cut = try #require(HelpiiArtifactsTool.readText(path: long.path, limit: 10))
        #expect(cut.text == String(repeating: "a", count: 10) + "…" && cut.truncated)
        #expect(HelpiiArtifactsTool.readText(path: dir.appendingPathComponent("missing.txt").path, limit: 10) == nil)
    }
}
