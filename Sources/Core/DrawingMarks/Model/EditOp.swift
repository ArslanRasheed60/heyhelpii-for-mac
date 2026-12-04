import Foundation

/// What an edit changes: part ids (`p3`, `'p3,p5'`), mark ids (`m12`, `m12-m15`), or a list of those.
public enum EditTarget: Sendable, Hashable, Codable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByArrayLiteral {
    case single(String)
    case list([String])

    public init(stringLiteral value: String) { self = .single(value) }
    /// A number `n` means `p{n}`.
    public init(integerLiteral value: Int) { self = .single("p\(value)") }
    public init(arrayLiteral elements: String...) { self = .list(elements) }

    /// `ids(id)`: arrays map per item, a number names a part, anything else is its string.
    public init(value: MarkValue?) {
        switch value ?? .null {
        case .array(let items):
            self = .list(items.map { item in
                if case .number(let n) = item { return "p" + JS.string(n) }
                return item.stringValue
            })
        case .number(let n): self = .single("p" + JS.string(n))
        case .null: self = .single("")
        case let other: self = .single(other.stringValue)
        }
    }

    /// `!op.id`: an empty string names nothing.
    var isMissing: Bool { if case .single(let s) = self { return s.isEmpty } else { return false } }

    var tokens: [String] {
        switch self {
        case .list(let items): return items
        case .single(let text):
            var out: [String] = []
            var current = String.UnicodeScalarView()
            for scalar in text.unicodeScalars {
                if JS.isWhitespace(scalar) || scalar == "," {
                    if !current.isEmpty { out.append(String(current)) }
                    current = String.UnicodeScalarView()
                } else {
                    current.append(scalar)
                }
            }
            if !current.isEmpty { out.append(String(current)) }
            return out
        }
    }

    /// `JSON.stringify(op.id)`, as the error text quotes it.
    var quoted: String {
        switch self {
        case .single(let s): return MarkValue.string(s).jsonString
        case .list(let items): return MarkValue.array(items.map { .string($0) }).jsonString
        }
    }
}

public enum EditKind: String, Sendable, Hashable, Codable {
    case erase, recolor, restyle, move, moveTo, scale, highlight, startOver
    /// Written by the canvas when a drawing continues in a new turn, never by the model.
    case turn
}

/// An edit mark's `op`. `options` holds every other key the program passed (`color`, `fill`, `line`, `tone`, `font`,
/// `style`, `size`, `width`, `weight`, `dash`, `brush`).
public struct EditOp: Sendable, Hashable, Codable {
    public var kind: EditKind
    public var target: EditTarget?
    public var options: MarkOptions = MarkOptions()
    public var dx: Double?
    public var dy: Double?
    public var x: Double?
    public var y: Double?
    public var k: Double?
    public var turn: Int?
    public var keep: Int?

    public init(kind: EditKind, target: EditTarget? = nil, options: MarkOptions = MarkOptions()) {
        self.kind = kind
        self.target = target
        self.options = options
    }
}
