import Foundation

/// A job's final message split into what the person reads and the blocks the host acts on.
public struct FinalMessage: Sendable, Equatable {
    /// A step only the person can do.
    public struct WaitFor: Sendable, Equatable {
        public var step: String
        public var page: String?
        public var doneWhenURLContains: String?
    }

    public var body: String
    public var summary: String?
    public var doneTitle: String?
    public var artifacts: [String]
    public var nextActions: [String]
    public var answer: HelpiiAnswer?
    public var learned: [String]
    public var routine: JSONValue?
    public var computerUseRequest: String?
    public var waitFor: WaitFor?

    public static let artifactLimit = 8
    public static let nextActionLimit = 3
    public static let nextActionCharacterLimit = 45
    public static let learnedLimit = 3

    private static let tags = ["SUMMARY", "NEXT_ACTIONS", "DONE_TITLE", "ARTIFACTS", "ROUTINE", "COMPUTER_USE_REQUEST", "WAIT_FOR", "LEARNED", "ANSWER"]

    public init(parsing text: String) {
        let normalized = Self.normalizingTags(in: text)
        var values: [String: String] = [:]
        var visible = normalized
        for tag in Self.tags {
            let pattern = "(?s)<\(tag)>(.*?)</\(tag)>"
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let source = visible as NSString
            if let match = regex.firstMatch(in: visible, range: NSRange(location: 0, length: source.length)) {
                values[tag] = source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            visible = regex.stringByReplacingMatches(in: visible, range: NSRange(location: 0, length: source.length), withTemplate: "")
        }

        body = visible.trimmingCharacters(in: .whitespacesAndNewlines)
        answer = values["ANSWER"].flatMap(HelpiiAnswer.init(parsing:))
        summary = values["SUMMARY"].flatMap { $0.isEmpty ? nil : $0 } ?? answer?.line
        doneTitle = values["DONE_TITLE"].flatMap { $0.isEmpty ? nil : $0 }
        artifacts = Self.lines(values["ARTIFACTS"], limit: Self.artifactLimit)
        nextActions = Self.lines(values["NEXT_ACTIONS"], limit: Self.nextActionLimit).filter { $0.count < Self.nextActionCharacterLimit }
        learned = Self.lines(values["LEARNED"], limit: Self.learnedLimit)
        routine = values["ROUTINE"].flatMap { try? JSONValue.parse($0) }
        computerUseRequest = values["COMPUTER_USE_REQUEST"]
        waitFor = values["WAIT_FOR"].flatMap(Self.waitFor(parsing:))
    }

    /// The tag regex tolerates inner spaces.
    private static func normalizingTags(in text: String) -> String {
        let pattern = #"<\s*(/?)\s*(SUMMARY|NEXT_ACTIONS|DONE_TITLE|ARTIFACTS|ROUTINE|COMPUTER_USE_REQUEST|WAIT_FOR|LEARNED|ANSWER)\s*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "<$1$2>")
    }

    /// Each non-empty line, without list markers, up to the limit.
    private static func lines(_ text: String?, limit: Int) -> [String] {
        guard let text else { return [] }
        let lines = text.split(whereSeparator: \.isNewline).map { line -> String in
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            for marker in ["- ", "* ", "• "] where trimmed.hasPrefix(marker) {
                trimmed = String(trimmed.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            }
            return trimmed
        }
        return Array(lines.filter { !$0.isEmpty }.prefix(limit))
    }

    /// JSON with caps, or unparseable text becomes the step alone.
    private static func waitFor(parsing payload: String) -> WaitFor? {
        guard !payload.isEmpty else { return nil }
        if let json = try? JSONValue.parse(payload), let step = json["step"]?.stringValue {
            return WaitFor(
                step: String(step.prefix(160)),
                page: json["page"]?.stringValue.map { String($0.prefix(600)) },
                doneWhenURLContains: json["done_when_url_contains"]?.stringValue.map { String($0.prefix(200)) }
            )
        }
        return WaitFor(step: String(payload.prefix(160)), page: nil, doneWhenURLContains: nil)
    }
}

/// The result card's data, parsed with the host's limits, which are looser than what the prompt asks for.
public struct HelpiiAnswer: Sendable, Equatable {
    public struct Number: Sendable, Equatable {
        public var value: String
        public var label: String?
        public var was: String?
        public var of: String?
        public var better: String?
    }

    public struct Row: Sendable, Equatable {
        public var text: String
        public var detail: String?
    }

    public struct DoneRow: Sendable, Equatable {
        public var did: String
        public var what: String?
        public var link: String?
    }

    public struct Draft: Sendable, Equatable {
        public var text: String
        public var to: String?
    }

    public struct Choice: Sendable, Equatable {
        public var answer: String
        public var detail: String?
        public var file: String?
    }

    public struct Next: Sendable, Equatable {
        public var label: String
        public var open: String
    }

    public var line: String
    public var numbers: [Number]?
    public var list: [Row]?
    public var ranked: Bool?
    public var done: [DoneRow]?
    public var draft: Draft?
    public var ask: [Choice]?
    public var note: String?
    public var next: Next?
    public var quiet: Bool?

    /// Plain text with no JSON is accepted as the line, unless it contains `{`.
    public init?(parsing raw: String?) {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("```") {
            let withoutFirstLine = text.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            let cut = withoutFirstLine.range(of: "```").map { String(withoutFirstLine[..<$0.lowerBound]) } ?? withoutFirstLine
            text = cut.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var fields: [String: JSONValue]?
        if text.hasPrefix("{"), let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") {
            fields = (try? JSONValue.parse(String(text[start...end])))?.objectValue
        }

        guard let fields else {
            let line = Self.sanitize(text, limit: 220)
            guard !line.isEmpty, !line.contains("{") else { return nil }
            self.line = line
            return
        }

        let line = Self.sanitize(Self.coerced(fields["outcome"] ?? fields["line"]), limit: 220)
        guard !line.isEmpty else { return nil }
        self.line = line

        numbers = Self.mapped(fields["numbers"], limit: 3, Self.number)
        list = Self.mapped(fields["list"], limit: 4, Self.row)
        if list != nil, fields["ranked"]?.boolValue == true { ranked = true }
        done = Self.mapped(fields["done"], limit: 3, Self.doneRow)
        draft = Self.draft(fields["draft"])
        ask = Self.choices(fields["ask"])
        note = Self.soft(fields["note"], limit: 100)
        next = Self.next(fields["next"])
        if fields["quiet"]?.boolValue == true { quiet = true }
    }

    // MARK: Field mappers.

    private static func mapped<T>(_ value: JSONValue?, limit: Int, _ transform: (JSONValue) -> T?) -> [T]? {
        guard let items = value?.arrayValue else { return nil }
        let result = Array(items.compactMap(transform).prefix(limit))
        return result.isEmpty ? nil : result
    }

    private static func field(_ element: JSONValue, _ key: String) -> JSONValue? {
        if element.objectValue != nil { return element[key] }
        return nil
    }

    private static func primary(_ element: JSONValue, _ key: String) -> JSONValue? {
        element.objectValue != nil ? element[key] : element
    }

    private static func number(_ element: JSONValue) -> Number? {
        guard let value = hard(primary(element, "value"), limit: 12) else { return nil }
        let better = field(element, "better")?.stringValue?.lowercased()
        return Number(
            value: value,
            label: soft(field(element, "label"), limit: 32),
            was: hard(field(element, "was"), limit: 12),
            of: hard(field(element, "of"), limit: 12),
            better: better == "higher" || better == "lower" ? better : nil
        )
    }

    private static func row(_ element: JSONValue) -> Row? {
        guard let text = hard(primary(element, "text"), limit: 56) else { return nil }
        return Row(text: text, detail: hard(field(element, "detail"), limit: 24))
    }

    private static func doneRow(_ element: JSONValue) -> DoneRow? {
        let source = element.objectValue != nil ? (element["did"] ?? element["text"]) : element
        guard let did = hard(source, limit: 60) else { return nil }
        return DoneRow(did: did, what: hard(field(element, "what"), limit: 32), link: normalizedLink(field(element, "link")?.stringValue))
    }

    private static func draft(_ value: JSONValue?) -> Draft? {
        guard let value else { return nil }
        if value.objectValue != nil, let text = value["text"]?.stringValue {
            let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8000))
            return trimmed.isEmpty ? nil : Draft(text: trimmed, to: soft(value["to"], limit: 40))
        }
        guard let text = value.stringValue else { return nil }
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8000))
        return trimmed.isEmpty ? nil : Draft(text: trimmed, to: nil)
    }

    private static func choices(_ value: JSONValue?) -> [Choice]? {
        guard let items = value?.arrayValue else { return nil }
        let all = items.compactMap(choice)
        let files = all.filter { $0.file != nil }
        if files.count >= 2 { return Array(files.prefix(3)) }
        let plain = all.filter { $0.file == nil }
        return plain.count >= 2 ? Array(plain.prefix(4)) : nil
    }

    private static func choice(_ element: JSONValue) -> Choice? {
        if let file = normalizedLink(field(element, "file")?.stringValue), !file.lowercased().hasPrefix("http"),
            let answer = hard(field(element, "answer"), limit: 40)
        {
            return Choice(answer: answer, detail: hard(field(element, "detail"), limit: 24), file: file)
        }
        let source = element.objectValue != nil ? (element["answer"] ?? element["text"]) : element
        guard let answer = hard(source, limit: 40) else { return nil }
        return Choice(answer: answer, detail: hard(field(element, "detail"), limit: 24), file: nil)
    }

    private static func next(_ value: JSONValue?) -> Next? {
        guard let value, value.objectValue != nil, let label = hard(value["label"], limit: 26),
            let open = normalizedLink((value["open"] ?? value["link"])?.stringValue)
        else { return nil }
        return Next(label: label, open: open)
    }

    // MARK: Helpers.

    private static func coerced(_ value: JSONValue?) -> String? {
        switch value {
        case .string(let text): return text
        case .number(let number): return number.compactDescription
        default: return nil
        }
    }

    static func sanitize(_ raw: String?, limit: Int) -> String {
        guard var text = raw else { return "" }
        text = text.replacingOccurrences(of: "\n", with: " ")
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        guard text.count > limit else { return text }
        var cut = String(text.prefix(limit))
        if let space = cut.lastIndex(of: " ") { cut = String(cut[..<space]) }
        return cut.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// Overlong text is truncated with an ellipsis.
    private static func soft(_ value: JSONValue?, limit: Int) -> String? {
        let text = sanitize(coerced(value), limit: limit)
        return text.isEmpty ? nil : text
    }

    /// Overlong text is dropped.
    private static func hard(_ value: JSONValue?, limit: Int) -> String? {
        let text = sanitize(coerced(value), limit: 10_000)
        return text.isEmpty || text.count > limit ? nil : text
    }

    static func normalizedLink(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("https://") || lowered.hasPrefix("http://") { return trimmed }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? expanded : nil
    }
}
