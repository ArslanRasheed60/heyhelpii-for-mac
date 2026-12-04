import Foundation

/// Attribute parsing and the single-line directive header.
public enum InkAttributes {
    /// Strips every trailing `{…}` group. Groups merge; a key from a later (more inward) group never overrides one
    /// already read.
    public static func strip(_ string: String) -> (text: String, attributes: [String: String]) {
        var attributes: [String: String] = [:]
        var text = string
        while true {
            let parsed = parseLastGroup(text)
            guard !parsed.attributes.isEmpty else { break }
            attributes.merge(parsed.attributes) { current, _ in current }
            text = parsed.text
            guard text.hasSuffix("}") else { break }
        }
        return (attributes.isEmpty ? string.inkTrimmedWhitespace : text.inkTrimmedWhitespace, attributes)
    }

    /// Reads attributes from the last `{` when the string ends in `}`.
    public static func parseLastGroup(_ string: String) -> (text: String, attributes: [String: String]) {
        guard string.hasSuffix("}"), let open = string.lastIndex(of: "{") else {
            return (string.inkTrimmedWhitespace, [:])
        }
        let inner = string[string.index(after: open)..<string.index(before: string.endIndex)]
        let attributes = parsePairs(String(inner))
        guard !attributes.isEmpty else { return (string.inkTrimmedWhitespace, [:]) }
        return (String(string[..<open]).inkTrimmedWhitespace, attributes)
    }

    private static let keyTerminators: Set<Character> = ["=", ":", " ", ",", ";"]
    private static let pairSeparators: Set<Character> = [" ", ",", ";", "\t"]
    private static let keyTrim = CharacterSet(charactersIn: "#.")
    private static let closingQuote: [Character: Character] = ["\"": "\"", "'": "'", "\u{201C}": "\u{201D}", "\u{201D}": "\u{201D}"]

    static func parsePairs(_ inner: String) -> [String: String] {
        let characters = Array(inner)
        var attributes: [String: String] = [:]
        var index = 0
        while index < characters.count {
            while index < characters.count, pairSeparators.contains(characters[index]) { index += 1 }
            guard index < characters.count else { break }
            let keyStart = index
            while index < characters.count, !keyTerminators.contains(characters[index]) { index += 1 }
            let key = String(characters[keyStart..<index]).lowercased().trimmingCharacters(in: keyTrim)
            if key.isEmpty {
                if index < characters.count { index += 1 }
                continue
            }
            guard index < characters.count, characters[index] == "=" || characters[index] == ":" else {
                attributes[key] = ""
                continue
            }
            index += 1
            guard index < characters.count else {
                attributes[key] = ""
                break
            }
            if let close = closingQuote[characters[index]] {
                index += 1
                let valueStart = index
                while index < characters.count, characters[index] != close { index += 1 }
                attributes[key] = String(characters[valueStart..<index]).inkTrimmedWhitespace
                if index < characters.count { index += 1 }
            } else {
                let valueStart = index
                while index < characters.count {
                    let character = characters[index]
                    if character == " " || character == ",", startsNewKey(characters, after: index) { break }
                    index += 1
                }
                attributes[key] = String(characters[valueStart..<index]).inkTrimmedWhitespace
            }
        }
        return attributes
    }

    /// True when the text after a space or comma is a letter-first token followed by `=` or `:`.
    private static func startsNewKey(_ characters: [Character], after index: Int) -> Bool {
        var cursor = index + 1
        while cursor < characters.count, characters[cursor] == " " || characters[cursor] == "," { cursor += 1 }
        guard cursor < characters.count, characters[cursor].isLetter else { return false }
        while cursor < characters.count {
            let character = characters[cursor]
            if character == "=" || character == ":" { return true }
            if keyTerminators.contains(character) { return false }
            cursor += 1
        }
        return false
    }
}

/// `name[label]{attrs}` with the header's rules.
public struct InkDirectiveHeader: Sendable, Equatable {
    public var name: String
    public var label: String
    public var attributes: [String: String]

    public init(line: String) {
        let trimmed = line.inkTrimmedWhitespace
        let nameRun = trimmed.prefix(while: { $0.isLetter })
        name = nameRun.lowercased()
        var rest = Substring(trimmed.dropFirst(nameRun.count))
        var rawLabel = ""
        if rest.first == "[" {
            var depth = 0
            var close: Substring.Index?
            var cursor = rest.startIndex
            while cursor < rest.endIndex {
                if rest[cursor] == "[" { depth += 1 }
                if rest[cursor] == "]" {
                    depth -= 1
                    if depth == 0 {
                        close = cursor
                        break
                    }
                }
                cursor = rest.index(after: cursor)
            }
            if let close {
                rawLabel = String(rest[rest.index(after: rest.startIndex)..<close])
                rest = rest[rest.index(after: close)...]
            } else {
                rawLabel = String(rest.dropFirst())
                rest = ""
            }
        }
        let stripped = InkAttributes.strip(String(rest))
        attributes = stripped.attributes
        var chosen = rawLabel.isEmpty ? stripped.text.inkTrimmedWhitespace : rawLabel
        if let brace = chosen.firstIndex(of: "{") {
            chosen = String(chosen[..<brace]).inkTrimmedWhitespace
        }
        label = InkInline.clean(chosen)
    }
}

/// Alias tables for single directives and containers.
public enum InkAliases {
    private static func table(_ pairs: [(InkDocument.Kind, [String])]) -> [String: InkDocument.Kind] {
        var map: [String: InkDocument.Kind] = [:]
        for (kind, names) in pairs {
            for name in names { map[name] = kind }
        }
        return map
    }

    public static let single: [String: InkDocument.Kind] = table([
        (.answer, ["answer"]),
        (.figure, ["figure", "stat", "number", "delta", "kpi", "metric", "change"]),
        (.sticky, ["sticky", "postit"]),
        (.ticket, ["ticket", "pass", "flight"]),
        (.photo, ["photo", "polaroid", "image"]),
        (.place, ["place", "pin", "map"]),
        (.clip, ["clip", "quote", "clipping"]),
        (.file, ["file", "preview"]),
        (.link, ["link", "source"]),
        (.ask, ["ask", "button", "action"]),
        (.question, ["question"]),
        (.note, ["callout", "note", "aside", "margin"]),
        (.spark, ["spark", "sparkline", "trend"]),
        (.status, ["status", "light", "health", "signal"]),
        (.progress, ["progress", "bar", "meter", "goal"]),
        (.tally, ["tally", "count", "counter"]),
        (.streak, ["streak", "habit", "habits"]),
        (.countdown, ["countdown", "deadline", "until", "due"]),
        (.pipeline, ["pipeline", "funnel", "stages"]),
        (.run, ["run", "runline", "edition"]),
        (.quiet, ["quiet", "allquiet", "nochange", "unchanged", "nothing"]),
        (.connect, ["connect", "integration", "connectapp"]),
        (.event, ["event", "calendar", "meeting", "appointment"]),
    ])

    public static let container: [String: InkDocument.Kind] = table([
        (.receipt, ["receipt", "budget", "bill"]),
        (.day, ["day", "schedule", "agenda"]),
        (.letter, ["letter", "draft", "email", "message"]),
        (.drawing, ["sketch", "draw", "drawing", "diagram"]),
        (.chart, ["chart", "graph"]),
        (.sticky, ["sticky", "note"]),
        (.question, ["question", "callout"]),
        (.review, ["review", "approve", "proposed", "confirm", "approval"]),
        (.form, ["form", "fields", "inputs"]),
        (.items, ["items", "rows", "leads"]),
        (.todo, ["todo", "tracker"]),
        (.quiz, ["quiz", "flashcards", "cards", "drill"]),
        (.gallery, ["gallery", "variants"]),
        (.criteria, ["criteria", "filters"]),
        (.pipeline, ["pipeline", "funnel", "stages", "steps"]),
        (.spark, ["spark", "sparkline", "trend"]),
    ])

    /// Containers whose children stay separate blocks tagged `_tiles`.
    public static let tiles: Set<String> = ["tiles", "stats", "strip", "grid", "kpis", "metrics", "dashboard"]

    /// The names the lint message lists as known objects. Own wording of the object list.
    public static let knownObjectNames = [
        "figure", "sticky", "ticket", "receipt", "photo", "place", "day", "letter", "clip", "chart", "file",
        "link", "ask", "question", "note", "review", "tiles", "spark", "status", "progress", "tally", "streak",
        "countdown", "pipeline", "run", "quiet", "form", "connect", "items", "quiz", "todo", "gallery", "event",
        "criteria", "sketch",
    ]
}
