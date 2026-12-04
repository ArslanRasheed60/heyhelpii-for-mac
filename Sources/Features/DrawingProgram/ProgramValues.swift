import Drawing3DKernel
import DrawingMarks
import Foundation

/// The wire format between the prelude and Swift. Object keys keep their order, which `JSONSerialization` would lose.
enum ProgramWire {
    struct Malformed: Error {}

    static func parse(_ text: String) throws -> MarkValue {
        var reader = Reader(units: Array(text.utf8))
        let value = try reader.value()
        reader.skipSpace()
        guard reader.index == reader.units.count else { throw Malformed() }
        return value
    }

    private struct Reader {
        let units: [UInt8]
        var index = 0

        mutating func skipSpace() {
            while index < units.count, [0x20, 0x09, 0x0A, 0x0D].contains(units[index]) { index += 1 }
        }

        private mutating func take(_ word: StaticString) -> Bool {
            let count = word.utf8CodeUnitCount
            guard index + count <= units.count else { return false }
            let matches = word.withUTF8Buffer { buffer in units[index..<(index + count)].elementsEqual(buffer) }
            if matches { index += count }
            return matches
        }

        mutating func value() throws -> MarkValue {
            skipSpace()
            guard index < units.count else { throw Malformed() }
            switch units[index] {
            case UInt8(ascii: "{"): return try object()
            case UInt8(ascii: "["): return try array()
            case UInt8(ascii: "\""): return .string(try string())
            default: break
            }
            if take("null") { return .null }
            if take("true") { return .bool(true) }
            if take("false") { return .bool(false) }
            if take("NaN") { return .number(.nan) }
            if take("Infinity") { return .number(.infinity) }
            if take("-Infinity") { return .number(-.infinity) }
            return try number()
        }

        private mutating func number() throws -> MarkValue {
            let start = index
            while index < units.count, "+-.eE0123456789".utf8.contains(units[index]) { index += 1 }
            guard index > start, let number = Double(String(decoding: units[start..<index], as: UTF8.self)) else { throw Malformed() }
            return .number(number)
        }

        private mutating func array() throws -> MarkValue {
            index += 1
            var items: [MarkValue] = []
            skipSpace()
            if index < units.count, units[index] == UInt8(ascii: "]") {
                index += 1
                return .array(items)
            }
            while true {
                items.append(try value())
                skipSpace()
                guard index < units.count else { throw Malformed() }
                let unit = units[index]
                index += 1
                if unit == UInt8(ascii: "]") { return .array(items) }
                guard unit == UInt8(ascii: ",") else { throw Malformed() }
            }
        }

        private mutating func object() throws -> MarkValue {
            index += 1
            var options = MarkOptions()
            skipSpace()
            if index < units.count, units[index] == UInt8(ascii: "}") {
                index += 1
                return .object(options)
            }
            while true {
                skipSpace()
                let key = try string()
                skipSpace()
                guard index < units.count, units[index] == UInt8(ascii: ":") else { throw Malformed() }
                index += 1
                options[key] = try value()
                skipSpace()
                guard index < units.count else { throw Malformed() }
                let unit = units[index]
                index += 1
                if unit == UInt8(ascii: "}") { return .object(options) }
                guard unit == UInt8(ascii: ",") else { throw Malformed() }
            }
        }

        private mutating func string() throws -> String {
            guard index < units.count, units[index] == UInt8(ascii: "\"") else { throw Malformed() }
            index += 1
            var out: [UInt8] = []
            var utf16: [UInt16] = []
            func flush() {
                guard !utf16.isEmpty else { return }
                out.append(contentsOf: String(decoding: utf16, as: UTF16.self).utf8)
                utf16 = []
            }
            while index < units.count {
                let unit = units[index]
                index += 1
                if unit == UInt8(ascii: "\"") {
                    flush()
                    return String(decoding: out, as: UTF8.self)
                }
                guard unit == UInt8(ascii: "\\") else {
                    flush()
                    out.append(unit)
                    continue
                }
                guard index < units.count else { throw Malformed() }
                let escape = units[index]
                index += 1
                if escape == UInt8(ascii: "u") {
                    guard index + 4 <= units.count,
                          let code = UInt16(String(decoding: units[index..<(index + 4)], as: UTF8.self), radix: 16) else { throw Malformed() }
                    index += 4
                    utf16.append(code)
                    continue
                }
                flush()
                switch escape {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                default: out.append(escape)
                }
            }
            throw Malformed()
        }
    }
}

extension MarkValue {
    /// The kernel's value type. Its objects have no key order, which `readout` compensates for by taking pairs.
    var recipeValue: RecipeValue {
        switch self {
        case .null: return .null
        case .bool(let value): return .bool(value)
        case .number(let value): return .number(value)
        case .string(let value): return .string(value)
        case .array(let items): return .array(items.map(\.recipeValue))
        case .object(let options):
            var out: [String: RecipeValue] = [:]
            for field in options.fields { out[field.key] = field.value.recipeValue }
            return .object(out)
        }
    }

    var recipeOptions: [String: RecipeValue] {
        if case .object(let options) = recipeValue { return options }
        return [:]
    }

    init(_ recipe: RecipeValue) {
        switch recipe {
        case .null: self = .null
        case .bool(let value): self = .bool(value)
        case .number(let value): self = .number(value)
        case .string(let value): self = .string(value)
        case .array(let items): self = .array(items.map { MarkValue($0) })
        case .object(let object):
            var options = MarkOptions()
            for key in object.keys.sorted() { options[key] = MarkValue(object[key]!) }
            self = .object(options)
        }
    }

    init(_ vector: SIMD3<Double>) { self = MarkValue([vector.x, vector.y, vector.z]) }
}
