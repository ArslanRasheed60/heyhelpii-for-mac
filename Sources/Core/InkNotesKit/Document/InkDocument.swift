import Foundation

/// A parsed `note.md`: a title and pages of blocks.
public struct InkDocument: Sendable, Equatable, Hashable, Codable {
    public var title: String?
    public var pages: [Page]

    public init(title: String? = nil, pages: [Page] = []) {
        self.title = title
        self.pages = pages
    }

    public var isEmpty: Bool { title == nil && pages.allSatisfy { $0.blocks.isEmpty } }

    public struct Page: Sendable, Equatable, Hashable, Codable {
        public var name: String
        public var isBoard: Bool
        public var blocks: [Block]

        public init(name: String, isBoard: Bool = false, blocks: [Block] = []) {
            self.name = name
            self.isBoard = isBoard
            self.blocks = blocks
        }
    }

    public struct Block: Sendable, Equatable, Hashable, Codable {
        public var kind: Kind
        public var text: String
        public var attributes: [String: String]
        public var items: [Item]
        public var columns: [String]

        public init(kind: Kind, text: String = "", attributes: [String: String] = [:], items: [Item] = [], columns: [String] = []) {
            self.kind = kind
            self.text = text
            self.attributes = attributes
            self.items = items
            self.columns = columns
        }

        public subscript(attribute key: String) -> String? { attributes[key] }

        /// First non-empty attribute among `keys`.
        public func attribute(_ keys: String...) -> String? {
            for key in keys {
                if let value = attributes[key], !value.isEmpty { return value }
            }
            return nil
        }
    }

    public struct Item: Sendable, Equatable, Hashable, Codable {
        public var text: String
        public var detail: String?
        public var cells: [String]
        public var mark: Mark?
        public var isChecked: Bool?
        public var url: String?
        public var number: Int?

        public init(text: String, detail: String? = nil, cells: [String] = [], mark: Mark? = nil, isChecked: Bool? = nil, url: String? = nil, number: Int? = nil) {
            self.text = text
            self.detail = detail
            self.cells = cells
            self.mark = mark
            self.isChecked = isChecked
            self.url = url
            self.number = number
        }
    }

    /// `out`, `ruled-out`, `ruledout`, `no` and `skip` all parse to `gone`.
    public enum Mark: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
        case new, needs, done, pick, now, gone
    }

    /// Raw values are the names used in the note language.
    public enum Kind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
        case heading, paragraph, answer, quote, list, checklist, numbered, table, code, rule
        case figure, sticky, ticket, receipt, photo, place, day, letter, clip, file, link, ask
        case question, chart, note, spark, status, progress, tally, streak, countdown, pipeline
        case run, quiet, review, tiles, form, connect, items, quiz, todo, gallery, event, criteria
        case drawing, unknown

        public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    }
}

public enum InkDocumentLimits {
    public static let maxPages = 10
    public static let maxBlocksPerPage = 30
    public static let maxListItems = 40
    public static let maxTableRows = 40
    public static let defaultFirstPageName = "In short"
    public static let maxNoteBytes = 524_288
}
