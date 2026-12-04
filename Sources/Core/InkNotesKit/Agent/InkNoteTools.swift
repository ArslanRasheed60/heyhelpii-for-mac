import Foundation

public enum InkNoteTools {
    public struct Definition: Sendable, Equatable {
        public var name: String
        public var description: String
        /// JSON schema of the input, as JSON text.
        public var inputSchema: String
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case edit(String)

        public var description: String {
            switch self {
            case .edit(let message): message
            }
        }
    }

    static func schema(_ properties: [(String, String)], required: [String]) -> String {
        let fields = properties.map { name, text in "\"\(name)\":{\"type\":\"string\",\"description\":\(json(text))}" }.joined(separator: ",")
        let list = required.map { "\"\($0)\"" }.joined(separator: ",")
        return "{\"type\":\"object\",\"properties\":{\(fields)},\"required\":[\(list)],\"additionalProperties\":false}"
    }

    static func json(_ text: String) -> String {
        String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }

    public static let definitions: [Definition] = [
        Definition(
            name: "note_add",
            description: "Add markdown to the note: after a page heading (= at the end of that page; a missing page is made), after an exact line (a table row \u{2192} a new row under it), or after \"\" (= the end of the note).",
            inputSchema: schema([("after", "a page heading such as \"## Compare\", an exact line from the note, or \"\" to add at the end"), ("md", "markdown to insert, written in the note language")], required: ["after", "md"])),
        Definition(
            name: "note_replace", description: "Swap an exact part of the note (a line, a cell, a number) for new text.",
            inputSchema: schema([("find", "exact text now in the note"), ("md", "what replaces it")], required: ["find", "md"])),
        Definition(
            name: "note_remove",
            description: "Remove a line. Given a why: the option is ruled out, struck through with the reason beneath it. With no why: the line is dropped (the page strikes it out).",
            inputSchema: schema([("find", "the line to remove, or part of it"), ("why", "why it is ruled out (optional)")], required: ["find"])),
        Definition(
            name: "note_tick", description: "Check off a plan box, and optionally mark the one you are on now.",
            inputSchema: schema([("item", "the plan box (its words)"), ("next", "the box you're on now (optional)")], required: ["item"])),
        Definition(
            name: "note_answer", description: "Write the answer line that sits atop the first page: > line {big note}.",
            inputSchema: schema(
                [("line", "the answer in one short line"), ("big", "the single key number or name, fewer than 12 characters (optional)"),
                 ("aside", "a brief side remark in Helpii's blue (optional)")], required: ["line"])),
        Definition(
            name: "note",
            description: "Write all of note.md in one go (replacing the previous version): use it for a page not yet started, or when the job has moved on to something different. Once a page holds your work, change it with the small edits, which keep the lines the user saw being written.",
            inputSchema: schema([("md", "the full note: markdown using Helpii paper objects")], required: ["md"])),
    ]

    public static let names: Set<String> = Set(definitions.map(\.name))

    /// The note a tool call leaves (for a preview while it streams). `note` is the whole `md`; an edit that fails throws its error.
    public static func apply(tool: String, arguments: [String: String], to text: String?) throws -> String {
        if tool == "note" { return arguments["md"] ?? "" }
        let outcome = NoteEditor.edit(text ?? "", tool: tool, arguments: arguments)
        if let error = outcome.error { throw Failure.edit(error) }
        return outcome.md
    }
}
