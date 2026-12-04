import Foundation
import JobsKit

public extension HelpiiStickyHeaderState {
    var plainLabel: String {
        switch self {
        case .queued: "Queued"
        case .working: "Working"
        case .needsYou: "Needs you"
        case .failed: "Failed"
        case .stopped: "Interrupted"
        case .new: "New"
        case .done: "Done"
        case .idle: "Idle"
        case .pinning: "Pinning"
        case .suggested: "Ready to start"
        }
    }

    var coverLabel: String {
        switch self {
        case .failed: "Didn't finish"
        case .new: "Ready to view"
        case .idle: "No work yet"
        default: plainLabel
        }
    }

    var coverSymbol: String? {
        switch self {
        case .needsYou: "hand.raised.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .stopped: "stop.circle.fill"
        case .done: "checkmark.circle.fill"
        case .pinning: "pin.fill"
        case .new, .suggested: "sparkles"
        case .queued, .working, .idle: nil
        }
    }
}

/// Text fit tables, first entry tried first.
public enum ArcTextFit {
    public struct Body: Equatable, Sendable {
        public var title: CGFloat, body: CGFloat, spacing: CGFloat
    }

    public struct Cover: Equatable, Sendable {
        public var state: CGFloat, title: CGFloat
    }

    public static let body: [Body] = [(30, 20, 14), (28, 19, 12), (26, 18, 11), (24, 17, 10), (22, 16, 9), (20, 15, 8), (19, 14, 7)]
        .map { Body(title: $0.0, body: $0.1, spacing: $0.2) }
    public static let sixStep: [CGFloat] = [30, 28, 26, 24, 22, 20]
    public static let cover: [Cover] = [(50, 38), (48, 35), (46, 32), (44, 29), (40, 27), (38, 25), (36, 23), (34, 21)]
        .map { Cover(state: $0.0, title: $0.1) }

    /// State 9 (suggested) fits by the equal six-step table, every other state by the cover table.
    public static func coverTable(for state: HelpiiStickyHeaderState) -> [Cover] {
        state == .suggested ? sixStep.map { Cover(state: $0, title: $0) } : cover
    }
}

public enum HelpiiCardFooterRequest: Equatable, Sendable {
    public enum StopKind: Equatable, Sendable { case stoppedByYou, stoppedBeforeFinish, cutOff, restarted }

    case computerUse(reason: String?)
    case userStep(step: String)
    case failed(reason: String?)
    case stopped(StopKind)
    case ready(ReadyOutput)
    case extraUsage

    public var title: String {
        switch self {
        case .computerUse: "One step on your Mac"
        case .extraUsage: "Needs more agent messages"
        case .userStep: "Your turn"
        case .failed: "Didn't finish"
        case .stopped: "Interrupted"
        case .ready(let output): output.copy.title
        }
    }

    public var symbol: String {
        switch self {
        case .computerUse: "cursorarrow.click.2"
        case .extraUsage: "bolt.fill"
        case .userStep: "hand.point.up.left.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .stopped: "stop.fill"
        case .ready(let output): output.copy.symbol
        }
    }

    /// userStep `#E8930C`, stopped the card ink (0.11, 0.118, 0.141) at 0.45, ready its own; computerUse, failed and extraUsage the
    /// default (0.85, 0.33, 0.24).
    public var accentHex: String? {
        switch self {
        case .userStep: "#E8930C"
        case .stopped: "#1C1E24"
        case .ready(let output): output.copy.tintHex
        case .computerUse, .failed, .extraUsage: "#D9543D"
        }
    }

    /// The accent's opacity: 0.45 for stopped.
    public var accentOpacity: Double {
        if case .stopped = self { return 0.45 }
        return 1
    }

    public var detail: String {
        switch self {
        case .computerUse(let reason): reason ?? "HeyHelpii can do this on your screen."
        case .extraUsage: "This one's big. Let it keep going?"
        case .userStep(let step): step
        case .failed(let reason): reason ?? "Something went wrong."
        case .stopped(.stoppedByYou): "Stopped by you."
        case .stopped(.stoppedBeforeFinish): "Stopped before it finished."
        case .stopped(.cutOff): "Cut off before it finished."
        case .stopped(.restarted): ArcCopy.restarted
        case .ready(let output): output.copy.detail
        }
    }

    public struct Button: Equatable, Sendable {
        public var title: String
        public var symbol: String?
        /// Blue (`HelpiiGelButton` appearance 0) or white (1).
        public var isPrimary: Bool
        public init(_ title: String, symbol: String? = nil, isPrimary: Bool = true) {
            self.title = title
            self.symbol = symbol
            self.isPrimary = isPrimary
        }
    }

    /// Each request's buttons: labels, symbols and whether blue or white.
    public var buttons: [Button] {
        switch self {
        case .computerUse: [Button("Let HeyHelpii drive"), Button("Not now", isPrimary: false)]
        case .extraUsage: [Button("Always approve", symbol: "infinity"), Button("Approve once", isPrimary: false)]
        case .userStep: [Button("I'm done", symbol: "checkmark")]
        case .failed, .stopped: [Button("Retry", symbol: "arrow.clockwise")]
        case .ready(let output): [Button(output.copy.button, symbol: output.copy.symbol)]
        }
    }

    /// A job's ready card adds "Show me" after its open button.
    public func buttons(isJob: Bool) -> [Button] {
        if case .ready = self, isJob { return buttons + [Button(ArcCopy.showMe, isPrimary: false)] }
        if case .userStep = self, !isJob { return [] }
        return buttons
    }
}

/// `extra_usage_always_approve`, set by "Always approve".
public let extraUsageAlwaysApproveKey = "extra_usage_always_approve"

public enum ArcFileKind: String, CaseIterable, Sendable {
    case pdf = "PDF", webPage = "Web page", spreadsheet = "Spreadsheet", document = "Document", markdown = "Markdown", text = "Text", slides = "Slides", image = "Image", video = "Video", audio = "Audio", folder = "Folder"

    public var openLabel: String {
        switch self {
        case .pdf: "Open PDF"
        case .webPage: "Open page"
        case .spreadsheet: "Open sheet"
        case .document, .markdown, .text: "Open doc"
        case .slides: "Open slides"
        case .image: "Open image"
        case .video: "Play video"
        case .audio: "Play audio"
        case .folder: "Open folder"
        }
    }

    public static func classify(path: String, isDirectory: Bool = false) -> ArcFileKind? {
        if isDirectory { return .folder }
        switch (path as NSString).pathExtension.lowercased() {
        case "pdf": return .pdf
        case "html", "htm": return .webPage
        case "xlsx", "xls", "csv", "tsv", "numbers": return .spreadsheet
        case "doc", "docx", "pages", "rtf": return .document
        case "md", "markdown": return .markdown
        case "txt": return .text
        case "ppt", "pptx", "key": return .slides
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "svg": return .image
        case "mp4", "mov", "m4v", "webm": return .video
        case "mp3", "m4a", "wav", "aiff": return .audio
        default: return nil
        }
    }
}

public enum ReadyOutput: Equatable, Sendable {
    case link(url: String)
    case file(path: String, isDirectory: Bool)
    case files(count: Int)
    case nothing

    public struct Copy: Equatable, Sendable {
        public var title, detail, button, symbol: String
        public var tintHex: String?
    }

    public var copy: Copy {
        switch self {
        case .link(let url):
            return Copy(title: HelpiiLinkName(urlString: url)?.readyTitle ?? "Your link is ready", detail: "", button: Self.linkButton(url), symbol: "arrow.up.right", tintHex: "#3B82F6")
        case .file(let path, let isDirectory):
            let kind = ArcFileKind.classify(path: path, isDirectory: isDirectory)
            let name = (path as NSString).lastPathComponent
            return Copy(
                title: kind.map { "Your \($0.rawValue.lowercased()) is ready" } ?? "Your file",
                detail: name,
                button: kind?.openLabel ?? "Open",
                symbol: "arrow.up.right",
                tintHex: "#3B82F6"
            )
        case .files(let count):
            return Copy(title: "\(count) files are ready", detail: "", button: "Open", symbol: "doc.on.doc.fill", tintHex: "#3B82F6")
        case .nothing:
            return Copy(title: "Done", detail: "", button: "Open", symbol: "checkmark", tintHex: "#22A06B")
        }
    }

    public static func linkButton(_ url: String) -> String { HelpiiLinkName(urlString: url)?.buttonTitle ?? "Open link" }

    /// Analytics `output_kind`.
    public var analyticsKind: String {
        switch self {
        case .link: "link"
        case .file: "file"
        case .files: "several"
        case .nothing: "nothing"
        }
    }
}

public enum ArcCopy {
    public static let expandHelp = "Open in the HeyHelpii window"
    public static let removeLive = "Stop and remove from the dock"
    public static let removeIdle = "Remove from the dock"
    public static let stopHelp = "Stop this task"
    public static let stopBody = "You can retry it later."
    public static let nothingRunning = "Nothing running"
    public static let pinning = "Pinning…"
    public static let gettingStarted = "Getting started…"
    public static let checked = "Checked"
    public static let restarted = "This stopped when HeyHelpii restarted."
    public static let tourFooter = "Once the tour ends, start it from your notch"
    public static let startNow = "Start now"
    public static let fullReport = "Full report"
    public static let showMe = "Show me"
    public static let showInChat = "Show in chat"
    public static let typeAnswer = "Type an answer"
    public static let copy = "Copy"
    public static let copyAgain = "Copy again"
    public static let runItNow = "Run it now"
    public static let listening = "Listening… let go to send"
    public static let sending = "Sending"

    public static func holdToFollowUp(keys: String) -> String { "Hold \(keys) to follow up" }
    public static func stepsLabel(done: Int, total: Int) -> String { "\(done) of \(total) steps" }
    public static func compactSteps(done: Int, total: Int) -> String { "\(done)/\(total)" }
    public static func removeHelp(isLive: Bool) -> String { isLive ? removeLive : removeIdle }
}

public struct ArcNextStep: Equatable, Sendable {
    public enum Kind: String, Sendable { case typeAnswer = "type_answer", copy, nextLink = "next_link", nextFile = "next_file", openOutput = "open_output", runNow = "run_now" }

    public var kind: Kind
    public var title: String
    public var symbol: String

    public init(kind: Kind, title: String, symbol: String) {
        self.kind = kind
        self.title = title
        self.symbol = symbol
    }

    public static func choose(next: (label: String, open: String)?, hasDraft: Bool, isDraftCopied: Bool, hasAsk: Bool) -> ArcNextStep? {
        if let next {
            let isLink = next.open.lowercased().hasPrefix("http")
            return ArcNextStep(kind: isLink ? .nextLink : .nextFile, title: next.label, symbol: "arrow.up.right")
        }
        if hasDraft { return ArcNextStep(kind: .copy, title: isDraftCopied ? ArcCopy.copyAgain : ArcCopy.copy, symbol: "doc.on.doc") }
        if hasAsk { return ArcNextStep(kind: .typeAnswer, title: ArcCopy.typeAnswer, symbol: "keyboard") }
        return nil
    }

    /// Properties of analytics `next_step`.
    public func analytics(output: ReadyOutput?, isRepeat: Bool) -> [String: String] {
        ["kind": kind.rawValue, "output_kind": output?.analyticsKind ?? "nothing", "is_repeat": isRepeat ? "true" : "false"]
    }
}

public enum HoldFollowUpState: Equatable, Sendable {
    case idle(keys: String), listening, sending

    public var label: String {
        switch self {
        case .idle(let keys): ArcCopy.holdToFollowUp(keys: keys)
        case .listening: ArcCopy.listening
        case .sending: ArcCopy.sending
        }
    }
}
