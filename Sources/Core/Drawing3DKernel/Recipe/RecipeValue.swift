/// A value as a drawing program hands it to `part()`, or as a recipe's JSON carries it to the kernel.
///
/// A key missing from an object plays the role of JavaScript's `undefined`. `.number` may hold a non-finite value
/// until a finite check rejects it, the same way the engine sees `NaN`.
public enum RecipeValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([RecipeValue])
    case object([String: RecipeValue])
}

extension RecipeValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: RecipeValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, RecipeValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}

extension RecipeValue {
    public init(_ vector: SIMD3<Double>) { self = .array([.number(vector.x), .number(vector.y), .number(vector.z)]) }

    public var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    public var boolValue: Bool? { if case .bool(let value) = self { return value }; return nil }
    public var arrayValue: [RecipeValue]? { if case .array(let value) = self { return value }; return nil }
    public var objectValue: [String: RecipeValue]? { if case .object(let value) = self { return value }; return nil }

    /// A finite number and nothing else, so strings never coerce: `fin` in the engine, `num` in the kernel.
    public var finiteNumber: Double? {
        if case .number(let value) = self, value.isFinite { return value }
        return nil
    }

    /// `v3` in the engine: an array of at least three entries whose first three are finite numbers.
    public var vector3: SIMD3<Double>? {
        guard case .array(let items) = self, items.count >= 3,
              let x = items[0].finiteNumber, let y = items[1].finiteNumber, let z = items[2].finiteNumber else { return nil }
        return SIMD3(x, y, z)
    }

    /// JavaScript truthiness.
    public var isTruthy: Bool {
        switch self {
        case .null: return false
        case .bool(let value): return value
        case .number(let value): return value != 0 && !value.isNaN
        case .string(let value): return !value.isEmpty
        case .array, .object: return true
        }
    }

    /// A property read. Only objects carry the keys this package looks up.
    public subscript(key: String) -> RecipeValue? { objectValue?[key] }

    var jsNumber: Double {
        switch self {
        case .null: return 0
        case .bool(let value): return value ? 1 : 0
        case .number(let value): return value
        case .string(let value): return jsStringToNumber(value)
        case .array, .object: return jsStringToNumber(jsString)
        }
    }

    /// JavaScript `ToString`.
    var jsString: String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return jsNumberString(value)
        case .string(let value): return value
        case .array(let items):
            return items.map { $0 == .null ? "" : $0.jsString }.joined(separator: ",")
        case .object: return "[object Object]"
        }
    }
}

// MARK: - Canonical recipe JSON

extension RecipeValue {
    /// `canonical3`: numbers to 4 decimals, non-finite and non-JSON values gone. `nil` is JavaScript's `undefined`,
    /// which vanishes from an object and becomes `null` inside an array.
    public func canonicalized() -> RecipeValue? {
        switch self {
        case .array(let items):
            return .array(items.map { $0.canonicalized() ?? .null })
        case .object(let fields):
            var kept: [String: RecipeValue] = [:]
            for (key, value) in fields {
                if let canonical = value.canonicalized() { kept[key] = canonical }
            }
            return .object(kept)
        case .number(let value):
            return value.isFinite ? .number(jsRound(value * 1e4) / 1e4) : nil
        case .string, .bool:
            return self
        case .null:
            return nil
        }
    }

    /// `JSON.stringify(canonical3(self))`, the kernel's cache key and input.
    public var canonicalJSON: String {
        var out = ""
        (canonicalized() ?? .null).writeJSON(into: &out)
        return out
    }

    /// `JSON.stringify`, with keys in the order a JavaScript object built from sorted keys enumerates them.
    public var jsonText: String {
        var out = ""
        writeJSON(into: &out)
        return out
    }

    private func writeJSON(into out: inout String) {
        switch self {
        case .null:
            out += "null"
        case .bool(let value):
            out += value ? "true" : "false"
        case .number(let value):
            out += value.isFinite ? jsNumberString(value) : "null"
        case .string(let value):
            writeJSONString(value, into: &out)
        case .array(let items):
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                item.writeJSON(into: &out)
            }
            out += "]"
        case .object(let fields):
            out += "{"
            for (index, key) in jsEnumerationOrder(fields.keys).enumerated() {
                if index > 0 { out += "," }
                writeJSONString(key, into: &out)
                out += ":"
                fields[key]!.writeJSON(into: &out)
            }
            out += "}"
        }
    }
}

/// Keys as JavaScript enumerates an object they were inserted into in sorted order: array-index keys ascending first,
/// then the rest by UTF-16 code unit.
private func jsEnumerationOrder(_ keys: Dictionary<String, RecipeValue>.Keys) -> [String] {
    var indexKeys: [(UInt32, String)] = []
    var others: [String] = []
    for key in keys {
        if let index = jsArrayIndex(key) { indexKeys.append((index, key)) } else { others.append(key) }
    }
    indexKeys.sort { $0.0 < $1.0 }
    others.sort { $0.utf16.lexicographicallyPrecedes($1.utf16) }
    return indexKeys.map(\.1) + others
}

private func jsArrayIndex(_ key: String) -> UInt32? {
    guard let value = UInt32(key), value != UInt32.max, String(value) == key else { return nil }
    return value
}

private func writeJSONString(_ value: String, into out: inout String) {
    out += "\""
    for scalar in value.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\u{08}": out += "\\b"
        case "\u{0C}": out += "\\f"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default:
            if scalar.value < 0x20 {
                let digits = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    out += "\""
}

/// `String(number)`: ECMAScript's Number-to-String over the shortest round-trip digits Swift already produces.
func jsNumberString(_ value: Double) -> String {
    if value.isNaN { return "NaN" }
    if value == 0 { return "0" }
    if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }

    let text = abs(value).description
    var mantissa = Substring(text)
    var exponent = 0
    if let marker = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
        mantissa = text[..<marker]
        exponent = Int(text[text.index(after: marker)...]) ?? 0
    }
    var whole = mantissa
    var fraction = Substring("")
    if let dot = mantissa.firstIndex(of: ".") {
        whole = mantissa[..<dot]
        fraction = mantissa[mantissa.index(after: dot)...]
    }
    var digits = Array(whole + fraction)
    var point = whole.count + exponent
    while digits.first == "0" {
        digits.removeFirst()
        point -= 1
    }
    while digits.last == "0" { digits.removeLast() }

    let count = digits.count
    let body: String
    if count <= point && point <= 21 {
        body = String(digits) + String(repeating: "0", count: point - count)
    } else if 0 < point && point <= 21 {
        body = String(digits[..<point]) + "." + String(digits[point...])
    } else if -6 < point && point <= 0 {
        body = "0." + String(repeating: "0", count: -point) + String(digits)
    } else {
        let power = point - 1
        let sign = power < 0 ? "-" : "+"
        let lead = count == 1 ? String(digits) : String(digits[0]) + "." + String(digits[1...])
        body = lead + "e" + sign + String(abs(power))
    }
    return value < 0 ? "-" + body : body
}

// MARK: - JavaScript string helpers

private func isJSWhitespace(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
    default: return false
    }
}

func jsTrimmed(_ text: String) -> String {
    var scalars = Substring(text).unicodeScalars
    while let first = scalars.first, isJSWhitespace(first) { scalars.removeFirst() }
    while let last = scalars.last, isJSWhitespace(last) { scalars.removeLast() }
    return String(Substring(scalars))
}

/// `text.slice(0, count)`, counted in UTF-16 code units.
func jsPrefix(_ text: String, _ count: Int) -> String {
    guard text.utf16.count > count else { return text }
    return String(decoding: text.utf16.prefix(count), as: UTF16.self)
}

/// `/[\s_-]+/g` removed, as `normColor` does before its table lookup.
func jsRemovingSpacesAndDashes(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for scalar in text.unicodeScalars where !isJSWhitespace(scalar) && scalar != "_" && scalar != "-" {
        out.append(scalar)
    }
    return String(out)
}

/// JavaScript's string-to-number conversion: whitespace trimmed, empty is 0, anything malformed is `NaN`.
func jsStringToNumber(_ text: String) -> Double {
    let trimmed = jsTrimmed(text)
    if trimmed.isEmpty { return 0 }
    switch trimmed {
    case "Infinity", "+Infinity": return .infinity
    case "-Infinity": return -.infinity
    default: break
    }
    let bytes = Array(trimmed.utf8)
    if bytes.count > 2, bytes[0] == 0x30 {
        let radix: Int?
        switch bytes[1] {
        case 0x78, 0x58: radix = 16
        case 0x6F, 0x4F: radix = 8
        case 0x62, 0x42: radix = 2
        default: radix = nil
        }
        if let radix {
            var total = 0.0
            for byte in bytes[2...] {
                guard let digit = Character(Unicode.Scalar(byte)).hexDigitValue, digit < radix else { return .nan }
                total = total * Double(radix) + Double(digit)
            }
            return total
        }
    }
    return isDecimalLiteral(bytes) ? parseDecimal(trimmed) : .nan
}

private func isDecimalLiteral(_ bytes: [UInt8]) -> Bool {
    var index = 0
    func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }
    if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
    var wholeDigits = 0
    while index < bytes.count, isDigit(bytes[index]) {
        index += 1
        wholeDigits += 1
    }
    var fractionDigits = 0
    if index < bytes.count, bytes[index] == 0x2E {
        index += 1
        while index < bytes.count, isDigit(bytes[index]) {
            index += 1
            fractionDigits += 1
        }
    }
    guard wholeDigits + fractionDigits > 0 else { return false }
    if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
        index += 1
        if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
        var exponentDigits = 0
        while index < bytes.count, isDigit(bytes[index]) {
            index += 1
            exponentDigits += 1
        }
        guard exponentDigits > 0 else { return false }
    }
    return index == bytes.count
}

/// A validated decimal literal to the nearest double. A lone trailing or leading dot is normalized for Swift's parser,
/// and overflow lands on infinity as JavaScript's does.
func parseDecimal(_ literal: String) -> Double {
    if let value = Double(literal) { return value }
    var normalized = literal
    if let dot = normalized.firstIndex(of: ".") {
        let next = normalized.index(after: dot)
        if next == normalized.endIndex || !(normalized[next].isNumber) {
            normalized.insert("0", at: next)
        }
    }
    if let value = Double(normalized) { return value }
    return literal.hasPrefix("-") ? -.infinity : .infinity
}

// MARK: - JSON.parse

public struct RecipeJSONError: Error, Equatable, CustomStringConvertible {
    public let description: String
}

extension RecipeValue {
    /// `JSON.parse`. The kernel's recipes arrive this way; numbers beyond range become infinite as in JavaScript.
    public init(parsingJSON text: String) throws {
        var scanner = JSONScanner(bytes: Array(text.utf8))
        self = try scanner.parseDocument()
    }
}

private struct JSONScanner {
    let bytes: [UInt8]
    var index = 0
    var depth = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func parseDocument() throws -> RecipeValue {
        let value = try parseValue()
        skipWhitespace()
        guard index == bytes.count else { throw failure("unexpected trailing text") }
        return value
    }

    func failure(_ message: String) -> RecipeJSONError {
        RecipeJSONError(description: "\(message) at byte \(index)")
    }

    mutating func skipWhitespace() {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x09, 0x0A, 0x0D: index += 1
            default: return
            }
        }
    }

    mutating func parseValue() throws -> RecipeValue {
        skipWhitespace()
        guard index < bytes.count else { throw failure("unexpected end of JSON") }
        switch bytes[index] {
        case 0x7B: return try parseObject()
        case 0x5B: return try parseArray()
        case 0x22: return .string(try parseString())
        case 0x74: try expect("true"); return .bool(true)
        case 0x66: try expect("false"); return .bool(false)
        case 0x6E: try expect("null"); return .null
        default: return .number(try parseNumber())
        }
    }

    mutating func expect(_ word: StaticString) throws {
        let count = word.utf8CodeUnitCount
        guard index + count <= bytes.count else { throw failure("unexpected end of JSON") }
        let matches = word.withUTF8Buffer { buffer in
            buffer.elementsEqual(bytes[index..<(index + count)])
        }
        guard matches else { throw failure("unexpected token") }
        index += count
    }

    mutating func parseObject() throws -> RecipeValue {
        depth += 1
        defer { depth -= 1 }
        guard depth < 2048 else { throw failure("JSON nested too deeply") }
        index += 1
        var fields: [String: RecipeValue] = [:]
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x7D {
            index += 1
            return .object(fields)
        }
        while true {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x22 else { throw failure("expected a property name") }
            let key = try parseString()
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x3A else { throw failure("expected ':'") }
            index += 1
            fields[key] = try parseValue()
            skipWhitespace()
            guard index < bytes.count else { throw failure("unexpected end of JSON") }
            if bytes[index] == 0x2C {
                index += 1
            } else if bytes[index] == 0x7D {
                index += 1
                return .object(fields)
            } else {
                throw failure("expected ',' or '}'")
            }
        }
    }

    mutating func parseArray() throws -> RecipeValue {
        depth += 1
        defer { depth -= 1 }
        guard depth < 2048 else { throw failure("JSON nested too deeply") }
        index += 1
        var items: [RecipeValue] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x5D {
            index += 1
            return .array(items)
        }
        while true {
            items.append(try parseValue())
            skipWhitespace()
            guard index < bytes.count else { throw failure("unexpected end of JSON") }
            if bytes[index] == 0x2C {
                index += 1
            } else if bytes[index] == 0x5D {
                index += 1
                return .array(items)
            } else {
                throw failure("expected ',' or ']'")
            }
        }
    }

    mutating func parseString() throws -> String {
        index += 1
        var units: [UInt16] = []
        var run: [UInt8] = []
        func flush(_ run: inout [UInt8], _ units: inout [UInt16]) {
            guard !run.isEmpty else { return }
            units.append(contentsOf: String(decoding: run, as: UTF8.self).utf16)
            run.removeAll(keepingCapacity: true)
        }
        while true {
            guard index < bytes.count else { throw failure("unterminated string") }
            let byte = bytes[index]
            if byte == 0x22 {
                index += 1
                flush(&run, &units)
                return String(decoding: units, as: UTF16.self)
            }
            guard byte >= 0x20 else { throw failure("control character in string") }
            if byte != 0x5C {
                run.append(byte)
                index += 1
                continue
            }
            flush(&run, &units)
            index += 1
            guard index < bytes.count else { throw failure("unterminated string") }
            let escape = bytes[index]
            index += 1
            switch escape {
            case 0x22: units.append(0x22)
            case 0x5C: units.append(0x5C)
            case 0x2F: units.append(0x2F)
            case 0x62: units.append(0x08)
            case 0x66: units.append(0x0C)
            case 0x6E: units.append(0x0A)
            case 0x72: units.append(0x0D)
            case 0x74: units.append(0x09)
            case 0x75:
                guard index + 4 <= bytes.count else { throw failure("bad unicode escape") }
                var unit: UInt16 = 0
                for byte in bytes[index..<(index + 4)] {
                    guard let digit = Character(Unicode.Scalar(byte)).hexDigitValue else {
                        throw failure("bad unicode escape")
                    }
                    unit = unit * 16 + UInt16(digit)
                }
                index += 4
                units.append(unit)
            default:
                throw failure("bad escape")
            }
        }
    }

    mutating func parseNumber() throws -> Double {
        let start = index
        func isDigit(_ i: Int) -> Bool { i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 }
        if index < bytes.count, bytes[index] == 0x2D { index += 1 }
        guard isDigit(index) else { throw failure("unexpected token") }
        if bytes[index] == 0x30 {
            index += 1
        } else {
            while isDigit(index) { index += 1 }
        }
        if index < bytes.count, bytes[index] == 0x2E {
            index += 1
            guard isDigit(index) else { throw failure("bad number") }
            while isDigit(index) { index += 1 }
        }
        if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
            index += 1
            if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
            guard isDigit(index) else { throw failure("bad number") }
            while isDigit(index) { index += 1 }
        }
        return parseDecimal(String(decoding: bytes[start..<index], as: UTF8.self))
    }
}
