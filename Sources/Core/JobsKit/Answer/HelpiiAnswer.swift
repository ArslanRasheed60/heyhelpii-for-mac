import Foundation

/// Structured result card data. Codable keys equal field names, including `line`.
public struct HelpiiAnswer: Codable, Equatable, Sendable {
    public struct Number: Codable, Equatable, Sendable {
        public var value: String
        public var label: String?
        public var was: String?
        public var of: String?
        public var better: String?

        public init(value: String, label: String? = nil, was: String? = nil, of: String? = nil, better: String? = nil) {
            self.value = value
            self.label = label
            self.was = was
            self.of = of
            self.better = better
        }
    }

    public struct Row: Codable, Equatable, Sendable {
        public var text: String
        public var detail: String?

        public init(text: String, detail: String? = nil) {
            self.text = text
            self.detail = detail
        }
    }

    public struct DoneRow: Codable, Equatable, Sendable {
        public var did: String
        public var what: String?
        public var link: String?

        public init(did: String, what: String? = nil, link: String? = nil) {
            self.did = did
            self.what = what
            self.link = link
        }
    }

    public struct Draft: Codable, Equatable, Sendable {
        public var text: String
        public var to: String?

        public init(text: String, to: String? = nil) {
            self.text = text
            self.to = to
        }
    }

    public struct Choice: Codable, Equatable, Sendable {
        public var answer: String?
        public var detail: String?
        public var file: String?

        public init(answer: String? = nil, detail: String? = nil, file: String? = nil) {
            self.answer = answer
            self.detail = detail
            self.file = file
        }
    }

    public struct Next: Codable, Equatable, Sendable {
        public var label: String
        public var open: String

        public init(label: String, open: String) {
            self.label = label
            self.open = open
        }
    }

    public enum NumbersLook: String, Sendable { case hero, tiles, changes, progress }
    public enum Block: String, Sendable { case numbers, list, done, draft, ask }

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

    public init(line: String, numbers: [Number]? = nil, list: [Row]? = nil, ranked: Bool? = nil, done: [DoneRow]? = nil, draft: Draft? = nil, ask: [Choice]? = nil, note: String? = nil, next: Next? = nil, quiet: Bool? = nil) {
        self.line = line
        self.numbers = numbers
        self.list = list
        self.ranked = ranked
        self.done = done
        self.draft = draft
        self.ask = ask
        self.note = note
        self.next = next
        self.quiet = quiet
    }

    /// `was` wins over `of`.
    public var numbersLook: NumbersLook? {
        guard let numbers, !numbers.isEmpty else { return nil }
        if numbers.contains(where: { $0.was != nil }) { return .changes }
        if numbers.contains(where: { $0.of != nil }) { return .progress }
        return numbers.count == 1 ? .hero : .tiles
    }

    /// At most two blocks.
    public var blocks: [Block] {
        if quiet == true { return [] }
        var all: [Block] = []
        if numbers?.isEmpty == false { all.append(.numbers) }
        if list?.isEmpty == false { all.append(.list) }
        if done?.isEmpty == false { all.append(.done) }
        if draft != nil { all.append(.draft) }
        if ask?.isEmpty == false { all.append(.ask) }
        guard all.count > 2 else { return all }
        if all.contains(.ask) { return [all[0], .ask] }
        if all.contains(.draft) { return [all[0], .draft] }
        return Array(all.prefix(2))
    }

    /// JSON given to the voice model: `line` renamed to `outcome`, sorted keys, unescaped slashes.
    public func hostJSON() -> String? {
        guard let data = try? JSONEncoder().encode(self),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        object["line"] = nil
        object["outcome"] = line
        guard let out = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(data: out, encoding: .utf8)
    }

    /// Follow-up text sent when the user taps a choice.
    public static func choiceFollowUp(answer: String, file: String? = nil) -> String {
        var text = "To answer your question, the user picked \"\(answer)\" on the job's card."
        if let file { text += " The file they picked: \(file)" }
        return text
    }
}

/// Parser limits, not prompt limits.
public enum HelpiiAnswerLimits {
    public static let line = 220
    public static let numbers = 3
    public static let list = 4
    public static let done = 3
    public static let draftText = 8000
    public static let draftTo = 40
    public static let fileChoices = 3
    public static let textChoices = 4
    public static let note = 100
    public static let nextLabel = 26
    public static let numberValue = 12
    public static let numberLabel = 32
    public static let numberWas = 12
    public static let numberOf = 12
    public static let rowText = 56
    public static let rowDetail = 24
    public static let doneDid = 60
    public static let doneWhat = 32
    public static let choiceAnswer = 40
    public static let choiceDetail = 24
    static let hardSanitizeLimit = 10_000
}

public enum HelpiiAnswerParser {
    public static func parse(_ raw: String?) -> HelpiiAnswer? {
        guard let raw else { return nil }
        var text = JobText.trimmed(raw)
        if text.isEmpty { return nil }
        if text.hasPrefix("```") {
            var lines = text.components(separatedBy: "\n")
            lines.removeFirst()
            var rest = lines.joined(separator: "\n")
            if let fence = rest.range(of: "```") { rest = String(rest[..<fence.lowerBound]) }
            text = JobText.trimmed(rest)
        }
        if text.hasPrefix("{"),
           let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
           let dictionary = JobText.jsonObject(String(text[open...close])) as? [String: Any] {
            return parse(dictionary: dictionary)
        }
        let line = sanitize(text, limit: HelpiiAnswerLimits.line)
        if line.isEmpty || line.contains("{") { return nil }
        return HelpiiAnswer(line: line)
    }

    public static func parse(dictionary d: [String: Any]) -> HelpiiAnswer? {
        let line = sanitize(coerce(d["outcome"] ?? d["line"]), limit: HelpiiAnswerLimits.line)
        if line.isEmpty { return nil }
        var answer = HelpiiAnswer(line: line)
        answer.numbers = mapped(d["numbers"], limit: HelpiiAnswerLimits.numbers, number)
        answer.list = mapped(d["list"], limit: HelpiiAnswerLimits.list, row)
        if answer.list != nil, isTrue(d["ranked"]) { answer.ranked = true }
        answer.done = mapped(d["done"], limit: HelpiiAnswerLimits.done, doneRow)
        answer.draft = draft(d["draft"])
        answer.ask = choices(d["ask"])
        answer.note = soft(d["note"], HelpiiAnswerLimits.note)
        answer.next = next(d["next"])
        if isTrue(d["quiet"]) { answer.quiet = true }
        return answer
    }

    // MARK: Helpers

    /// A string, or a non-boolean number's text.
    static func coerce(_ value: Any?) -> String? {
        switch value {
        case let string as String: return string
        case let number as NSNumber:
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? nil : number.stringValue
        default: return nil
        }
    }

    static func isTrue(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }

    public static func sanitize(_ value: String?, limit: Int) -> String {
        var text = (value ?? "").replacingOccurrences(of: "\n", with: " ")
        text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        text = JobText.trimmed(text)
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        guard text.count > limit else { return text }
        var cut = String(text.prefix(limit))
        if let space = cut.lastIndex(of: " ") { cut = String(cut[..<space]) }
        return JobText.trimmed(cut) + "…"
    }

    /// Overlong text is truncated with an ellipsis.
    static func soft(_ value: Any?, _ limit: Int) -> String? {
        let text = sanitize(coerce(value), limit: limit)
        return text.isEmpty ? nil : text
    }

    /// Overlong text is dropped.
    static func hard(_ value: Any?, _ limit: Int) -> String? {
        let text = sanitize(coerce(value), limit: HelpiiAnswerLimits.hardSanitizeLimit)
        return text.isEmpty || text.count > limit ? nil : text
    }

    public static func normalizedLink(_ value: Any?) -> String? {
        guard let text = JobText.nonEmpty(coerce(value)) else { return nil }
        let lowered = text.lowercased()
        if lowered.hasPrefix("https://") || lowered.hasPrefix("http://") { return text }
        let expanded = (text as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? expanded : nil
    }

    private static func mapped<T>(_ value: Any?, limit: Int, _ transform: (Any) -> T?) -> [T]? {
        guard let array = value as? [Any] else { return nil }
        let items = array.compactMap(transform)
        return items.isEmpty ? nil : Array(items.prefix(limit))
    }

    private static func number(_ element: Any) -> HelpiiAnswer.Number? {
        guard let d = element as? [String: Any] else {
            return hard(element, HelpiiAnswerLimits.numberValue).map { HelpiiAnswer.Number(value: $0) }
        }
        guard let value = hard(d["value"], HelpiiAnswerLimits.numberValue) else { return nil }
        let better = coerce(d["better"])?.lowercased()
        return HelpiiAnswer.Number(
            value: value,
            label: soft(d["label"], HelpiiAnswerLimits.numberLabel),
            was: hard(d["was"], HelpiiAnswerLimits.numberWas),
            of: hard(d["of"], HelpiiAnswerLimits.numberOf),
            better: better == "higher" || better == "lower" ? better : nil
        )
    }

    private static func row(_ element: Any) -> HelpiiAnswer.Row? {
        guard let d = element as? [String: Any] else {
            return hard(element, HelpiiAnswerLimits.rowText).map { HelpiiAnswer.Row(text: $0) }
        }
        guard let text = hard(d["text"], HelpiiAnswerLimits.rowText) else { return nil }
        return HelpiiAnswer.Row(text: text, detail: hard(d["detail"], HelpiiAnswerLimits.rowDetail))
    }

    private static func doneRow(_ element: Any) -> HelpiiAnswer.DoneRow? {
        guard let d = element as? [String: Any] else {
            return hard(element, HelpiiAnswerLimits.doneDid).map { HelpiiAnswer.DoneRow(did: $0) }
        }
        guard let did = hard(d["did"] ?? d["text"], HelpiiAnswerLimits.doneDid) else { return nil }
        return HelpiiAnswer.DoneRow(did: did, what: hard(d["what"], HelpiiAnswerLimits.doneWhat), link: normalizedLink(d["link"]))
    }

    private static func draft(_ value: Any?) -> HelpiiAnswer.Draft? {
        if let d = value as? [String: Any], let raw = d["text"] {
            let text = JobText.capped(JobText.trimmed(coerce(raw) ?? ""), HelpiiAnswerLimits.draftText)
            return text.isEmpty ? nil : HelpiiAnswer.Draft(text: text, to: soft(d["to"], HelpiiAnswerLimits.draftTo))
        }
        guard let string = value as? String else { return nil }
        let text = JobText.capped(JobText.trimmed(string), HelpiiAnswerLimits.draftText)
        return text.isEmpty ? nil : HelpiiAnswer.Draft(text: text)
    }

    private static func choice(_ element: Any) -> HelpiiAnswer.Choice? {
        guard let d = element as? [String: Any] else {
            return hard(element, HelpiiAnswerLimits.choiceAnswer).map { HelpiiAnswer.Choice(answer: $0) }
        }
        if let file = normalizedLink(d["file"]), !file.lowercased().hasPrefix("http") {
            return HelpiiAnswer.Choice(answer: hard(d["answer"], HelpiiAnswerLimits.choiceAnswer), detail: hard(d["detail"], HelpiiAnswerLimits.choiceDetail), file: file)
        }
        guard let answer = hard(d["answer"] ?? d["text"], HelpiiAnswerLimits.choiceAnswer) else { return nil }
        return HelpiiAnswer.Choice(answer: answer, detail: hard(d["detail"], HelpiiAnswerLimits.choiceDetail))
    }

    private static func choices(_ value: Any?) -> [HelpiiAnswer.Choice]? {
        guard let array = value as? [Any] else { return nil }
        let all = array.compactMap(choice)
        let files = all.filter { $0.file != nil }
        if files.count >= 2 { return Array(files.prefix(HelpiiAnswerLimits.fileChoices)) }
        let plain = all.filter { $0.file == nil }
        if plain.count >= 2 { return Array(plain.prefix(HelpiiAnswerLimits.textChoices)) }
        return nil
    }

    private static func next(_ value: Any?) -> HelpiiAnswer.Next? {
        guard let d = value as? [String: Any],
              let label = hard(d["label"], HelpiiAnswerLimits.nextLabel),
              let open = normalizedLink(d["open"] ?? d["link"]) else { return nil }
        return HelpiiAnswer.Next(label: label, open: open)
    }
}
