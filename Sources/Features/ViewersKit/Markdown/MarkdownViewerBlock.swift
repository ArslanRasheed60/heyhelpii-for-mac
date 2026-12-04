import Foundation

/// One parsed block. Equality and hashing ignore `id`, so two parses of the same text compare equal.
public struct MarkdownViewerBlock: Identifiable, Hashable, Sendable {
    public indirect enum Kind: Hashable, Sendable {
        case heading(level: Int, inlineMarkdown: String)
        case paragraph(inlineMarkdown: String)
        case codeBlock(language: String?, code: String)
        case blockquote(childBlocks: [MarkdownViewerBlock])
        case list(items: [MarkdownViewerListItem])
        case table(headerCells: [String], rows: [[String]])
        case image(alternateText: String, source: String)
        case horizontalRule
    }

    public let id: UUID
    public let kind: Kind

    public init(id: UUID = UUID(), kind: Kind) {
        self.id = id
        self.kind = kind
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.kind == rhs.kind }
    public func hash(into hasher: inout Hasher) { hasher.combine(kind) }
}

public struct MarkdownViewerListItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var indentLevel: Int
    public var ordinalLabel: String?
    public var checkboxState: Bool?
    public var inlineMarkdown: String

    public init(
        id: UUID = UUID(),
        indentLevel: Int,
        ordinalLabel: String? = nil,
        checkboxState: Bool? = nil,
        inlineMarkdown: String
    ) {
        self.id = id
        self.indentLevel = indentLevel
        self.ordinalLabel = ordinalLabel
        self.checkboxState = checkboxState
        self.inlineMarkdown = inlineMarkdown
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.indentLevel == rhs.indentLevel && lhs.ordinalLabel == rhs.ordinalLabel
            && lhs.checkboxState == rhs.checkboxState && lhs.inlineMarkdown == rhs.inlineMarkdown
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(indentLevel)
        hasher.combine(ordinalLabel)
        hasher.combine(checkboxState)
        hasher.combine(inlineMarkdown)
    }
}
