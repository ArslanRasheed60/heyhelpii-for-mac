import Foundation

/// The `:::sketch` grammar.
public struct InkSketchModel: Sendable, Equatable {
    public static let canvasWidth = 380.0
    public static let defaultHeight = 160.0
    public static let heightRange = 50.0...320.0

    public enum Color: String, Sendable, Equatable, CaseIterable {
        case ink, blue, red, green, orange, purple, pink, yellow, gray

        /// `ink` and `black` follow the page's ink.
        public var hex: UInt32? {
            switch self {
            case .ink: nil
            case .blue: 0x2F6FD6
            case .red: 0xD84A44
            case .green: 0x2E9A5E
            case .orange: 0xE2782C
            case .purple: 0x7E57C8
            case .pink: 0xD9508F
            case .yellow: 0xC99A06
            case .gray: 0x80848C
            }
        }

        init?(word: String) {
            switch word {
            case "black", "ink": self = .ink
            case "blue": self = .blue
            case "red": self = .red
            case "green": self = .green
            case "orange": self = .orange
            case "purple": self = .purple
            case "pink": self = .pink
            case "yellow": self = .yellow
            case "gray", "grey": self = .gray
            default: return nil
            }
        }
    }

    public enum Size: Sendable, Equatable {
        case small, normal, big
    }

    public struct Point: Sendable, Equatable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public enum Geometry: Sendable, Equatable {
        case box(x: Double, y: Double, width: Double, height: Double)
        case circle(x: Double, y: Double, radius: Double)
        case line(from: Point, to: Point)
        case arrow(from: Point, to: Point)
        case path([Point])
        case text(x: Double, y: Double)
        case icon(x: Double, y: Double, name: String, size: Double)
        case dot(x: Double, y: Double)
        case badge(x: Double, y: Double)
    }

    public struct Shape: Sendable, Equatable {
        public var geometry: Geometry
        public var label: String?
        public var color: Color?
        public var isFilled = false
        public var isDashed = false
        public var isCurved = false
        public var size = Size.normal

        public init(geometry: Geometry) {
            self.geometry = geometry
        }
    }

    public var height: Double
    public var caption: String
    public var shapes: [Shape]

    public init(block: InkDocument.Block) {
        let raw = block.attribute("h", "height").flatMap(Double.init) ?? Self.defaultHeight
        height = min(Self.heightRange.upperBound, max(Self.heightRange.lowerBound, raw))
        caption = block.attribute("caption") ?? ""
        shapes = block.text.components(separatedBy: "\n").compactMap(Self.parse(line:))
    }

    /// Whether a block is a sketch: `lang=sketch`.
    public static func isSketch(_ block: InkDocument.Block) -> Bool {
        block.kind == .drawing
    }

    /// One shape per line: the name, numbers first, then in any order a quoted label, a color, flags.
    public static func parse(line raw: String) -> Shape? {
        let tokens = tokenize(raw.inkTrimmedWhitespace)
        guard let first = tokens.first, case .word(let name) = first else { return nil }
        var numbers: [Double] = []
        var pairs: [Point] = []
        var rest = tokens.dropFirst()
        while case .word(let word)? = rest.first {
            if let value = Double(word) {
                numbers.append(value)
            } else if let point = pointPair(word) {
                pairs.append(point)
            } else {
                break
            }
            rest = rest.dropFirst()
        }

        let geometry: Geometry
        var iconName: String?
        var iconSize = 24.0
        switch name.lowercased() {
        case "box", "rect", "rectangle":
            guard numbers.count >= 4 else { return nil }
            geometry = .box(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        case "circle", "oval", "ring":
            guard numbers.count >= 3 else { return nil }
            geometry = .circle(x: numbers[0], y: numbers[1], radius: numbers[2])
        case "line":
            guard numbers.count >= 4 else { return nil }
            geometry = .line(from: Point(x: numbers[0], y: numbers[1]), to: Point(x: numbers[2], y: numbers[3]))
        case "arrow":
            guard numbers.count >= 4 else { return nil }
            geometry = .arrow(from: Point(x: numbers[0], y: numbers[1]), to: Point(x: numbers[2], y: numbers[3]))
        case "path", "poly", "polyline", "curve":
            guard pairs.count >= 2 else { return nil }
            geometry = .path(pairs)
        case "text", "label", "write":
            guard numbers.count >= 2 else { return nil }
            geometry = .text(x: numbers[0], y: numbers[1])
        case "icon", "symbol":
            guard numbers.count >= 2 else { return nil }
            if case .word(let symbol)? = rest.first {
                iconName = symbol
                rest = rest.dropFirst()
            }
            if case .word(let size)? = rest.first, let value = Double(size) {
                iconSize = min(64, max(10, value))
                rest = rest.dropFirst()
            }
            guard let iconName else { return nil }
            geometry = .icon(x: numbers[0], y: numbers[1], name: iconName, size: iconSize)
        case "dot", "point":
            guard numbers.count >= 2 else { return nil }
            geometry = .dot(x: numbers[0], y: numbers[1])
        case "num", "number", "badge":
            guard numbers.count >= 2 else { return nil }
            geometry = .badge(x: numbers[0], y: numbers[1])
        default:
            return nil
        }

        var shape = Shape(geometry: geometry)
        for token in rest {
            switch token {
            case .quoted(let text):
                shape.label = text
            case .word(let word):
                let lowered = word.lowercased()
                if let color = Color(word: lowered) {
                    shape.color = color
                    continue
                }
                switch lowered {
                case "fill", "filled", "fillin": shape.isFilled = true
                case "dashed", "dash", "dotted": shape.isDashed = true
                case "curve", "curved", "bend", "bent": shape.isCurved = true
                case "big", "large", "bold": shape.size = .big
                case "small", "tiny": shape.size = .small
                default: break
                }
            }
        }
        return shape
    }

    private enum Token: Equatable {
        case word(String)
        case quoted(String)
    }

    private static func tokenize(_ line: String) -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var closing: Character?
        for character in line {
            if let target = closing {
                if character == target {
                    tokens.append(.quoted(current))
                    current = ""
                    closing = nil
                } else {
                    current.append(character)
                }
                continue
            }
            switch character {
            case "\"":
                if !current.isEmpty { tokens.append(.word(current)); current = "" }
                closing = "\""
            case "\u{201C}":
                if !current.isEmpty { tokens.append(.word(current)); current = "" }
                closing = "\u{201D}"
            case " ", "\t":
                if !current.isEmpty { tokens.append(.word(current)); current = "" }
            default:
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(closing == nil ? .word(current) : .quoted(current)) }
        return tokens
    }

    private static func pointPair(_ word: String) -> Point? {
        let parts = word.split(separator: ",")
        guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) else { return nil }
        return Point(x: x, y: y)
    }
}

/// Seeded xorshift, so a sketch wobbles the same way every time.
public struct InkSketchRandom: Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    /// `/ 9007199254740992`, the kit's scale to [0, 1).
    public mutating func next() -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Double(state >> 11) / 9_007_199_254_740_992
    }

    public mutating func wobble(_ amount: Double) -> Double {
        (next() * 2 - 1) * amount
    }

    /// A stable seed from text.
    public static func seed(for text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }
}
