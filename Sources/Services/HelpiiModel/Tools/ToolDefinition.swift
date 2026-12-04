import Foundation

/// One client tool offered to the model.
public struct ToolDefinition: Sendable, Equatable {
    public var name: String
    public var description: String
    public var inputSchema: JSONValue
    /// `strict: true`. The API then guarantees schema-valid arguments, but buffers them.
    public var strict: Bool
    /// `eager_input_streaming: true`. Input streams as generated and is not validated by the API, so the caller
    /// validates it before running the tool.
    public var eagerInputStreaming: Bool
    /// Declared read-only. Reads may run concurrently and sweeps may only use these.
    public var isReadOnly: Bool

    public init(
        name: String, description: String, inputSchema: JSONValue, strict: Bool = false, eagerInputStreaming: Bool = true,
        isReadOnly: Bool = false
    ) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.strict = strict
        // A strict tool's guarantee rests on the buffering eager streaming turns off, so never both.
        self.eagerInputStreaming = strict ? false : eagerInputStreaming
        self.isReadOnly = isReadOnly
    }

    func json(allowStrict: Bool, allowEager: Bool) -> JSONValue {
        var fields: [String: JSONValue] = [
            "name": .string(name),
            "description": .string(description),
            "input_schema": inputSchema,
        ]
        if strict && allowStrict {
            fields["strict"] = true
            fields["input_schema"] = Self.strictWireSchema(inputSchema)
        }
        if eagerInputStreaming && allowEager { fields["eager_input_streaming"] = true }
        return .object(fields)
    }

    /// Keywords the API rejects on a strict tool (a 400 fails the whole turn). As the official SDKs do, they leave the wire copy only;
    /// `ToolCallPolicy` still checks them against `inputSchema` before a tool runs.
    static let keywordsNotAllowedWhenStrict = ["minimum", "maximum", "multipleOf", "minLength", "maxLength", "minItems", "maxItems"]

    static func strictWireSchema(_ schema: JSONValue) -> JSONValue {
        switch schema {
        case .object(let fields):
            return .object(fields.reduce(into: [:]) { result, field in
                // Inside `properties` the keys are parameter names, which may share a keyword's name.
                if field.key == "properties", case .object(let properties) = field.value {
                    result[field.key] = .object(properties.mapValues(strictWireSchema))
                } else if !keywordsNotAllowedWhenStrict.contains(field.key) {
                    result[field.key] = strictWireSchema(field.value)
                }
            })
        case .array(let items):
            return .array(items.map(strictWireSchema))
        default:
            return schema
        }
    }
}

public enum Schema {
    public static func string(_ description: String? = nil, oneOf values: [String]? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["type": "string"]
        if let description { fields["description"] = .string(description) }
        if let values { fields["enum"] = .array(values.map(JSONValue.string)) }
        return .object(fields)
    }

    public static func integer(_ description: String? = nil, minimum: Int? = nil, maximum: Int? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["type": "integer"]
        if let description { fields["description"] = .string(description) }
        if let minimum { fields["minimum"] = .number(Double(minimum)) }
        if let maximum { fields["maximum"] = .number(Double(maximum)) }
        return .object(fields)
    }

    public static func number(_ description: String? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["type": "number"]
        if let description { fields["description"] = .string(description) }
        return .object(fields)
    }

    public static func boolean(_ description: String? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["type": "boolean"]
        if let description { fields["description"] = .string(description) }
        return .object(fields)
    }

    public static func array(_ items: JSONValue, _ description: String? = nil, minItems: Int? = nil, maxItems: Int? = nil) -> JSONValue {
        var fields: [String: JSONValue] = ["type": "array", "items": items]
        if let description { fields["description"] = .string(description) }
        if let minItems { fields["minItems"] = .number(Double(minItems)) }
        if let maxItems { fields["maxItems"] = .number(Double(maxItems)) }
        return .object(fields)
    }

    public static func object(_ properties: [String: JSONValue] = [:], required: [String] = [], description: String? = nil) -> JSONValue {
        var fields: [String: JSONValue] = [
            "type": "object",
            "properties": .object(properties),
            "additionalProperties": false,
        ]
        if !required.isEmpty { fields["required"] = .array(required.map(JSONValue.string)) }
        if let description { fields["description"] = .string(description) }
        return .object(fields)
    }

    /// `type: [T, "null"]`, the shape the job file tools use.
    public static func nullable(_ schema: JSONValue) -> JSONValue {
        guard case .object(var fields) = schema, let type = fields["type"]?.stringValue else { return schema }
        fields["type"] = [.string(type), "null"]
        return .object(fields)
    }
}

/// Checks a parsed tool input against the subset of JSON Schema the lanes and connectors use. With eager input
/// streaming the API does not validate, so this runs before any tool.
public enum ToolInputValidator {
    /// Empty when the input is valid. Each entry names the path and what is wrong.
    public static func problems(in input: JSONValue, schema: JSONValue) -> [String] {
        var problems: [String] = []
        check(input, schema, path: "input", into: &problems)
        return problems
    }

    private static func check(_ value: JSONValue, _ schema: JSONValue, path: String, into problems: inout [String]) {
        guard case .object(let rules) = schema else { return }

        if let options = (rules["anyOf"] ?? rules["oneOf"])?.arrayValue {
            let matches = options.contains { self.problems(in: value, schema: $0).isEmpty }
            if !matches { problems.append("\(path) does not match any allowed shape") }
        }
        if let allowed = rules["enum"]?.arrayValue, !allowed.contains(value) {
            problems.append("\(path) is not one of the allowed values")
        }
        if let constant = rules["const"], constant != value {
            problems.append("\(path) must be \(constant.compactString)")
        }

        let types: [String]
        if let single = rules["type"]?.stringValue {
            types = [single]
        } else {
            types = rules["type"]?.arrayValue?.compactMap(\.stringValue) ?? []
        }
        if !types.isEmpty, !types.contains(where: { matches(value, type: $0) }) {
            problems.append("\(path) should be \(types.joined(separator: " or "))")
            return
        }

        switch value {
        case .string(let text):
            if let minimum = rules["minLength"]?.intValue, text.count < minimum {
                problems.append("\(path) is shorter than \(minimum) characters")
            }
            if let maximum = rules["maxLength"]?.intValue, text.count > maximum {
                problems.append("\(path) is longer than \(maximum) characters")
            }
        case .number(let number):
            if let minimum = rules["minimum"]?.doubleValue, number < minimum {
                problems.append("\(path) is below \(minimum.compactDescription)")
            }
            if let maximum = rules["maximum"]?.doubleValue, number > maximum {
                problems.append("\(path) is above \(maximum.compactDescription)")
            }
        case .array(let elements):
            if let minimum = rules["minItems"]?.intValue, elements.count < minimum {
                problems.append("\(path) needs at least \(minimum) items")
            }
            if let maximum = rules["maxItems"]?.intValue, elements.count > maximum {
                problems.append("\(path) allows at most \(maximum) items")
            }
            if let items = rules["items"] {
                for (index, element) in elements.enumerated() {
                    check(element, items, path: "\(path)[\(index)]", into: &problems)
                }
            }
        case .object(let fields):
            for required in rules["required"]?.arrayValue?.compactMap(\.stringValue) ?? [] where fields[required] == nil {
                problems.append("\(path).\(required) is required")
            }
            let properties = rules["properties"]?.objectValue ?? [:]
            for (name, fieldValue) in fields.sorted(by: { $0.key < $1.key }) {
                if let property = properties[name] {
                    check(fieldValue, property, path: "\(path).\(name)", into: &problems)
                } else if rules["additionalProperties"]?.boolValue == false {
                    problems.append("\(path).\(name) is not an allowed field")
                }
            }
        case .bool, .null:
            break
        }
    }

    private static func matches(_ value: JSONValue, type: String) -> Bool {
        switch (type, value) {
        case ("string", .string), ("boolean", .bool), ("array", .array), ("object", .object), ("number", .number), ("null", .null):
            return true
        case ("integer", .number(let number)):
            return number.rounded() == number
        default:
            return false
        }
    }
}

extension Double {
    var compactDescription: String {
        rounded() == self && abs(self) < 1e15 ? String(Int(self)) : String(self)
    }
}
