import Foundation

public struct HeyHelpiiWindowSendPlan: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case companion
        case helpii(slug: String, name: String)
        case job(id: String, name: String)
    }

    public enum Input: String, Sendable {
        case typed, voice

        var directSource: String { self == .typed ? "typed_direct" : "voice_direct" }
    }

    public var text: String
    public var files: [String]
    public var target: Target
    public var input: Input
    /// `nil` for the main thread turn, which is a normal companion turn.
    public var source: String?
    public var identifier: String?
    public var appNote: String?

    public init?(rawText: String, files: [String], target: Target, input: Input) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !files.isEmpty else { return nil }
        text = trimmed
        self.files = files
        self.target = target
        self.input = input
        switch target {
        case .companion:
            source = nil
            identifier = nil
            appNote = "The user \(input.rawValue) this to you in your conversation, from the HeyHelpii window."
        case .helpii(let slug, let name):
            source = input.directSource
            identifier = "helpii_slug: \(slug)"
            appNote = Self.directNote(input: input, agent: name, files: files.count, text: trimmed)
        case .job(let id, let name):
            source = input.directSource
            identifier = "job_id: \(id)"
            appNote = Self.directNote(input: input, agent: "the job \"\(name)\"", files: files.count, text: trimmed)
        }
    }

    private static func directNote(input: Input, agent: String, files: Int, text: String) -> String {
        let attachment = files == 0 ? "" : " (with \(files) file\(files == 1 ? "" : "s"))"
        return "[App] From the HeyHelpii window, the user \(input.rawValue) a message directly to \(agent)\(attachment), "
            + "which HeyHelpii forwarded unchanged: \"\(text)\". It is not yours to answer; that agent handles it."
    }
}
