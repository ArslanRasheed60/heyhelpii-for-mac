import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers

/// What was read of the open file.
public struct OpenDocumentResult: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case pdf
        case textFile = "text_file"
        case file
    }

    public var kind: Kind
    public var path: String
    public var text: String?
    public var truncated: Bool
    public var pageCount: Int?
    public var accessDenied: Bool

    public init(kind: Kind, path: String, text: String? = nil, truncated: Bool = false, pageCount: Int? = nil, accessDenied: Bool = false) {
        self.kind = kind
        self.path = path
        self.text = text
        self.truncated = truncated
        self.pageCount = pageCount
        self.accessDenied = accessDenied
    }
}

public enum OpenDocumentText {
    public static let characterLimit = 60_000
    public static let plainByteLimit = 2_000_000
    public static let richExtensions: Set<String> = ["docx", "doc", "rtf", "rtfd", "odt"]
    public static let plainExtensions: Set<String> = ["log", "env", "conf", "cfg", "ini", "toml", "yaml", "yml", "csv", "tsv"]

    /// Trimmed; empty is nothing; over 60,000 characters the first 60,000, marked truncated.
    public static func cap(_ text: String) -> (text: String?, truncated: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, false) }
        guard trimmed.count > characterLimit else { return (trimmed, false) }
        return (String(trimmed.prefix(characterLimit)), true)
    }

    public static func isTextEligible(extension ext: String) -> Bool {
        let lowered = ext.lowercased()
        if plainExtensions.contains(lowered) { return true }
        return UTType(filenameExtension: lowered)?.conforms(to: .text) ?? false
    }

    /// A kind the reader can take text from.
    public static func isReadable(extension ext: String) -> Bool {
        let lowered = ext.lowercased()
        return lowered == "pdf" || richExtensions.contains(lowered) || isTextEligible(extension: lowered)
    }

    /// Cocoa 257, or an underlying POSIX EPERM (1) or EACCES (13), is a refusal of the folder.
    public static func isAccessDenied(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain, [1, 13].contains(underlying.code) {
            return true
        }
        return false
    }

    /// For a file: the access probe, then PDF, rich text, plain text, else the file alone.
    public static func read(url: URL) async -> OpenDocumentResult { readNow(url: url) }

    /// The same read, on the caller's thread.
    public static func readNow(url: URL) -> OpenDocumentResult {
        let path = url.path
        let ext = url.pathExtension.lowercased()
        do {
            let handle = try FileHandle(forReadingFrom: url)
            try? handle.close()
        } catch {
            if isAccessDenied(error) { return OpenDocumentResult(kind: ext == "pdf" ? .pdf : .file, path: path, accessDenied: true) }
        }
        if ext == "pdf" { return readPDF(url: url) }
        if richExtensions.contains(ext) {
            guard let attributed = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) else {
                return OpenDocumentResult(kind: .textFile, path: path)
            }
            let capped = cap(attributed.string)
            return OpenDocumentResult(kind: .textFile, path: path, text: capped.text, truncated: capped.truncated)
        }
        if isTextEligible(extension: ext) { return readPlain(url: url) }
        return OpenDocumentResult(kind: .file, path: path)
    }

    /// Page by page until more than 59,999 characters are in, skipping empty pages.
    static func readPDF(url: URL) -> OpenDocumentResult {
        guard let document = PDFDocument(url: url), !document.isLocked else { return OpenDocumentResult(kind: .pdf, path: url.path) }
        var text = ""
        var stoppedEarly = false
        for index in 0..<document.pageCount {
            if Task.isCancelled { break }
            if text.count > characterLimit - 1 {
                stoppedEarly = true
                break
            }
            if let page = document.page(at: index)?.string, !page.isEmpty { text += page + "\n" }
        }
        let capped = cap(text)
        return OpenDocumentResult(kind: .pdf, path: url.path, text: capped.text, truncated: capped.truncated || stoppedEarly, pageCount: document.pageCount)
    }

    /// UTF-8 only; past 2,000,000 bytes the first 2,000,000, retried without up to three trailing bytes.
    static func readPlain(url: URL) -> OpenDocumentResult {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        if size <= plainByteLimit {
            guard let whole = try? String(contentsOf: url, encoding: .utf8) else { return OpenDocumentResult(kind: .textFile, path: url.path) }
            let capped = cap(whole)
            return OpenDocumentResult(kind: .textFile, path: url.path, text: capped.text, truncated: capped.truncated)
        }
        guard let handle = try? FileHandle(forReadingFrom: url), let data = try? handle.read(upToCount: plainByteLimit) else {
            return OpenDocumentResult(kind: .textFile, path: url.path, truncated: true)
        }
        try? handle.close()
        let decoded = decodeDroppingPartialTail(data)
        let capped: (text: String?, truncated: Bool) = decoded.map(cap) ?? (nil, false)
        return OpenDocumentResult(kind: .textFile, path: url.path, text: capped.text, truncated: true)
    }

    /// A cut through a multi-byte character is mended by dropping one, two or three bytes.
    public static func decodeDroppingPartialTail(_ data: Data) -> String? {
        for drop in 0...3 where data.count >= drop {
            if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
        }
        return nil
    }
}
