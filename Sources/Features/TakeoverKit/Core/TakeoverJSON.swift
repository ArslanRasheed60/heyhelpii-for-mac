import Foundation

/// A Sendable JSON value.
public enum TakeoverJSON: Sendable, Equatable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([TakeoverJSON])
    case object([String: TakeoverJSON])
}

public typealias TakeoverJSONObject = [String: TakeoverJSON]

extension TakeoverJSON {
    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// Numbers and booleans, the same values an `NSNumber` cast accepts. A numeric string is not a number.
    public var doubleValue: Double? {
        switch self {
        case .number(let value): value
        case .bool(let value): value ? 1 : 0
        default: nil
        }
    }

    public var intValue: Int? {
        guard let value = doubleValue, value.isFinite, abs(value) < 9e15 else { return nil }
        return Int(value)
    }

    public var arrayValue: [TakeoverJSON]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: TakeoverJSONObject? {
        if case .object(let value) = self { return value }
        return nil
    }

    /// Builds from `JSONSerialization` output. Values that are not JSON become `.null`.
    public init(foundation value: Any?) {
        switch value {
        case nil, is NSNull:
            self = .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            self = .array(array.map(TakeoverJSON.init(foundation:)))
        case let object as [String: Any]:
            self = .object(object.mapValues(TakeoverJSON.init(foundation:)))
        default:
            self = .null
        }
    }

    /// The `JSONSerialization` form of this value.
    public var foundationValue: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .number(let value): value
        case .string(let value): value
        case .array(let value): value.map(\.foundationValue)
        case .object(let value): value.mapValues(\.foundationValue)
        }
    }
}

extension TakeoverJSON: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral,
    ExpressibleByIntegerLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral
{
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(arrayLiteral elements: TakeoverJSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, TakeoverJSON)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
    public init(nilLiteral: ()) { self = .null }
}

extension TakeoverJSON: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([TakeoverJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode(TakeoverJSONObject.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
