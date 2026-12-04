import CoreGraphics
import Foundation

/// A value as a drawing program holds it: what crosses from JavaScript into a mark option or an action payload.
public enum MarkValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([MarkValue])
    case object(MarkOptions)
}

extension MarkValue {
    /// JavaScript truthiness.
    public var isTruthy: Bool {
        switch self {
        case .null: return false
        case .bool(let b): return b
        case .number(let n): return n != 0 && !n.isNaN
        case .string(let s): return !s.isEmpty
        case .array, .object: return true
        }
    }

    public var isNull: Bool { if case .null = self { return true } else { return false } }

    /// The value of unary plus, or nil when that is NaN.
    public var numberValue: Double? {
        switch self {
        case .null: return 0
        case .bool(let b): return b ? 1 : 0
        case .number(let n): return n.isNaN ? nil : n
        case .string(let s):
            let trimmed = JS.trim(s)
            return trimmed.isEmpty ? 0 : Double(trimmed)
        case .array(let a):
            if a.isEmpty { return 0 }
            return a.count == 1 ? a[0].numberValue : nil
        case .object: return nil
        }
    }

    /// The number when the value is one (`typeof v === 'number'`).
    public var asNumber: Double? { if case .number(let n) = self { return n } else { return nil } }

    /// The text when the value is a string (`typeof v === 'string'`).
    public var asString: String? { if case .string(let s) = self { return s } else { return nil } }

    public var asArray: [MarkValue]? { if case .array(let a) = self { return a } else { return nil } }
    public var asObject: MarkOptions? { if case .object(let o) = self { return o } else { return nil } }

    public var stringValue: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return JS.string(n)
        case .string(let s): return s
        case .array(let a): return a.map { $0.isNull ? "" : $0.stringValue }.joined(separator: ",")
        case .object: return "[object Object]"
        }
    }

    /// `[x, y]` as a point.
    public var asPoint: CGPoint? {
        guard let a = asArray, a.count >= 2, let x = a[0].numberValue, let y = a[1].numberValue else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// `JSON.stringify(v)`, object keys in insertion order.
    public var jsonString: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return n.isFinite ? JS.string(n) : "null"
        case .string(let s): return MarkValue.quoted(s)
        case .array(let a): return "[" + a.map(\.jsonString).joined(separator: ",") + "]"
        case .object(let o):
            return "{" + o.fields.map { MarkValue.quoted($0.key) + ":" + $0.value.jsonString }.joined(separator: ",") + "}"
        }
    }

    private static func quoted(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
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
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    /// Converts what `JSValue.toObject()` or `JSONSerialization` hands over. Dictionary keys are sorted, since those
    /// containers have already lost the object's insertion order.
    public init(any value: Any?) {
        guard let value, !(value is NSNull) else {
            self = .null
            return
        }
        switch value {
        case let v as MarkValue:
            self = v
        case let n as NSNumber:
            if String(cString: n.objCType) == "c", n === (kCFBooleanTrue as NSNumber) || n === (kCFBooleanFalse as NSNumber) {
                self = .bool(n.boolValue)
            } else {
                self = .number(n.doubleValue)
            }
        case let s as String:
            self = .string(s)
        case let a as [Any]:
            self = .array(a.map { MarkValue(any: $0) })
        case let o as [String: Any]:
            var options = MarkOptions()
            for key in o.keys.sorted() { options[key] = MarkValue(any: o[key]) }
            self = .object(options)
        default:
            self = .null
        }
    }

    public init(_ point: CGPoint) { self = .array([.number(Double(point.x)), .number(Double(point.y))]) }
    public init(_ numbers: [Double]) { self = .array(numbers.map { .number($0) }) }
}

extension MarkValue: ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: MarkValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, MarkValue)...) {
        var options = MarkOptions()
        for (key, value) in elements { options[key] = value }
        self = .object(options)
    }
}

extension MarkValue: Codable {
    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: AnyKey.self) {
            var options = MarkOptions()
            for key in keyed.allKeys.sorted(by: { $0.stringValue < $1.stringValue }) {
                options[key.stringValue] = try keyed.decode(MarkValue.self, forKey: key)
            }
            self = .object(options)
            return
        }
        if var list = try? decoder.unkeyedContainer() {
            var out: [MarkValue] = []
            while !list.isAtEnd { out.append(try list.decode(MarkValue.self)) }
            self = .array(out)
            return
        }
        let single = try decoder.singleValueContainer()
        if single.decodeNil() {
            self = .null
        } else if let b = try? single.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? single.decode(Double.self) {
            self = .number(n)
        } else {
            self = .string(try single.decode(String.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .null:
            var c = encoder.singleValueContainer()
            try c.encodeNil()
        case .bool(let b):
            var c = encoder.singleValueContainer()
            try c.encode(b)
        case .number(let n):
            var c = encoder.singleValueContainer()
            try c.encode(n)
        case .string(let s):
            var c = encoder.singleValueContainer()
            try c.encode(s)
        case .array(let a):
            var c = encoder.unkeyedContainer()
            for v in a { try c.encode(v) }
        case .object(let o):
            var c = encoder.container(keyedBy: AnyKey.self)
            for field in o.fields { try c.encode(field.value, forKey: AnyKey(stringValue: field.key)) }
        }
    }
}

/// The options object a program passes to a mark or a piece. Keys keep their insertion order, like a JavaScript object.
public struct MarkOptions: Sendable, Hashable, Codable, ExpressibleByDictionaryLiteral {
    public struct Field: Sendable, Hashable {
        public let key: String
        public var value: MarkValue
    }

    public private(set) var fields: [Field] = []

    public init() {}

    public init(dictionaryLiteral elements: (String, MarkValue)...) {
        for (key, value) in elements { self[key] = value }
    }

    public init(from decoder: Decoder) throws {
        guard case .object(let options) = try MarkValue(from: decoder) else { return }
        self = options
    }

    public func encode(to encoder: Encoder) throws { try MarkValue.object(self).encode(to: encoder) }

    /// Reads a key, or assigns it in place the way `o.key = value` does. Assigning nil deletes the key.
    public subscript(key: String) -> MarkValue? {
        get { fields.first { $0.key == key }?.value }
        set {
            if let newValue {
                if let index = fields.firstIndex(where: { $0.key == key }) {
                    fields[index].value = newValue
                } else {
                    fields.append(Field(key: key, value: newValue))
                }
            } else {
                fields.removeAll { $0.key == key }
            }
        }
    }

    public var isEmpty: Bool { fields.isEmpty }

    public func merging(_ other: MarkOptions) -> MarkOptions {
        var out = self
        for field in other.fields { out[field.key] = field.value }
        return out
    }

    /// `(o.key || …)` as a number, coerced with unary plus.
    public func truthyNumber(_ key: String) -> Double? {
        guard let value = self[key], value.isTruthy else { return nil }
        return value.numberValue
    }

    public func number(_ key: String) -> Double? { self[key]?.asNumber }

    /// `(o.key || …)` as text.
    public func truthyString(_ key: String) -> String? {
        guard let value = self[key], value.isTruthy else { return nil }
        return value.stringValue
    }

    /// `o.key ?? …`: nil for a missing or null value.
    public func present(_ key: String) -> MarkValue? {
        guard let value = self[key], !value.isNull else { return nil }
        return value
    }

    public func isTruthy(_ key: String) -> Bool { self[key]?.isTruthy ?? false }
}
