import AppKit
import Foundation
import PDFKit
import Testing

@testable import SystemContext

@Suite(.serialized) struct OpenDocumentTextTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("opendoc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func theCapTrimsAndCutsAtSixtyThousand() {
        #expect(OpenDocumentText.cap("  \n ").text == nil)
        #expect(OpenDocumentText.cap("  hi \n") == ("hi", false))
        let long = OpenDocumentText.cap(String(repeating: "a", count: 60_001))
        #expect(long.text?.count == 60_000 && long.truncated)
    }

    @Test func theTypeSetsAreFixed() {
        #expect(OpenDocumentText.richExtensions == ["docx", "doc", "rtf", "rtfd", "odt"])
        for ext in ["log", "env", "toml", "yaml", "csv", "tsv", "txt", "md", "json", "swift"] { #expect(OpenDocumentText.isTextEligible(extension: ext), "\(ext)") }
        #expect(!OpenDocumentText.isTextEligible(extension: "png"))
        #expect(OpenDocumentText.isReadable(extension: "PDF") && OpenDocumentText.isReadable(extension: "docx") && !OpenDocumentText.isReadable(extension: "zip"))
    }

    @Test func refusalsAreTheThreeErrors() {
        #expect(OpenDocumentText.isAccessDenied(NSError(domain: NSCocoaErrorDomain, code: 257)))
        #expect(OpenDocumentText.isAccessDenied(NSError(domain: NSCocoaErrorDomain, code: 260, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: 13)])))
        #expect(!OpenDocumentText.isAccessDenied(NSError(domain: NSCocoaErrorDomain, code: 260)))
    }

    @Test func plainRichAndPDFFilesAreRead() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("server.log")
        try "line one\nline two\n".write(to: log, atomically: true, encoding: .utf8)
        #expect(await OpenDocumentText.read(url: log) == OpenDocumentResult(kind: .textFile, path: log.path, text: "line one\nline two"))

        let rtf = dir.appendingPathComponent("note.rtf")
        let attributed = NSAttributedString(string: "Rich words")
        let data = try attributed.data(from: NSRange(location: 0, length: attributed.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try data.write(to: rtf)
        #expect(await OpenDocumentText.read(url: rtf).text == "Rich words")

        let pdfURL = dir.appendingPathComponent("doc.pdf")
        let pdf = PDFDocument()
        for word in ["first", "second"] {
            let image = NSImage(size: NSSize(width: 200, height: 100))
            image.lockFocus()
            (word as NSString).draw(at: .init(x: 10, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 20)])
            image.unlockFocus()
            if let page = PDFPage(image: image) { pdf.insert(page, at: pdf.pageCount) }
        }
        pdf.write(to: pdfURL)
        let read = await OpenDocumentText.read(url: pdfURL)
        #expect(read.kind == .pdf && read.pageCount == 2)

        let image = dir.appendingPathComponent("photo.png")
        try Data([0x89, 0x50]).write(to: image)
        #expect(await OpenDocumentText.read(url: image) == OpenDocumentResult(kind: .file, path: image.path))
    }

    @Test func aLargeFileIsReadUpToTwoMegabytesAndMendedAtACutCharacter() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let big = dir.appendingPathComponent("big.log")
        var bytes = Data(repeating: 0x61, count: 1_999_999)
        bytes.append(contentsOf: Array("é".utf8))  // the cut falls inside this character
        bytes.append(Data(repeating: 0x62, count: 10))
        try bytes.write(to: big)
        let read = await OpenDocumentText.read(url: big)
        #expect(read.truncated)
        #expect(read.text?.count == 60_000)
        #expect(OpenDocumentText.decodeDroppingPartialTail(Data([0x61, 0xC3])) == "a")
    }
}
