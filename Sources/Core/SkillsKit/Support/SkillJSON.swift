import Foundation

/// A JSON value: tool schemas and research content blocks.
public enum SkillJSON: Codable, Equatable, Sendable {
    case object([String: SkillJSON])
    case array([SkillJSON])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let decoded = try? value.decode(Bool.self) {
            self = .bool(decoded)
        } else if let decoded = try? value.decode(Double.self) {
            self = .number(decoded)
        } else if let decoded = try? value.decode(String.self) {
            self = .string(decoded)
        } else if let decoded = try? value.decode([SkillJSON].self) {
            self = .array(decoded)
        } else {
            self = .object(try value.decode([String: SkillJSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .object(let fields): try value.encode(fields)
        case .array(let items): try value.encode(items)
        case .string(let text): try value.encode(text)
        case .number(let number): try value.encode(number)
        case .bool(let flag): try value.encode(flag)
        case .null: try value.encodeNil()
        }
    }

    public subscript(_ key: String) -> SkillJSON? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    public var string: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    public var array: [SkillJSON]? {
        if case .array(let items) = self { return items }
        return nil
    }

    public var bool: Bool? {
        if case .bool(let flag) = self { return flag }
        return nil
    }

    public var number: Double? {
        if case .number(let number) = self { return number }
        return nil
    }

    public var object: [String: SkillJSON]? {
        if case .object(let fields) = self { return fields }
        return nil
    }

    public var jsonString: String {
        String(data: jsonData, encoding: .utf8) ?? "null"
    }

    /// Stable key order, so fingerprints and tests do not depend on dictionary order.
    public var jsonData: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }

    public static func parse(_ data: Data) throws -> SkillJSON {
        try JSONDecoder().decode(SkillJSON.self, from: data)
    }
}
