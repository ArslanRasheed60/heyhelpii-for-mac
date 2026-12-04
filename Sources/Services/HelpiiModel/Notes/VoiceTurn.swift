import Foundation

/// One capture of a display. Canvas units equal these pixels.
public struct ScreenAttachment: Sendable, Equatable {
    public var jpegBase64: String
    public var widthInPixels: Int
    public var heightInPixels: Int
    public var displayName: String?
    /// The display holding the cursor goes first and is what the canvas is drawn in.
    public var isPrimary: Bool

    public init(jpegBase64: String, widthInPixels: Int, heightInPixels: Int, displayName: String? = nil, isPrimary: Bool = true) {
        self.jpegBase64 = jpegBase64
        self.widthInPixels = widthInPixels
        self.heightInPixels = heightInPixels
        self.displayName = displayName
        self.isPrimary = isPrimary
    }
}

/// What was highlighted while asking.
public struct HighlightContext: Sendable, Equatable {
    public var gesture: String?
    public var text: String?

    public init(gesture: String? = nil, text: String? = nil) {
        self.gesture = gesture
        self.text = text
    }
}

public struct OpenPageContext: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case webPage
        case document
    }

    public var kind: Kind
    public var title: String
    public var location: String?
    public var accessDenied: Bool
    public var fullTextCaptured: Bool
    /// The document's whole text (60,000 characters at most), whether it was cut, and a PDF's page count.
    public var text: String?
    public var truncated: Bool
    public var pageCount: Int?
    /// The read finished (it did not run out of time); only then is a protected folder remembered as read.
    public var readFinished = true
    /// `active_document.kind`: `pdf`, `text_file` or `file` for a document (`OpenDocumentResult.Kind`), `web_page` for
    /// a page.
    public var documentKind: String?

    public init(
        kind: Kind, title: String, location: String? = nil, accessDenied: Bool = false, fullTextCaptured: Bool = false, text: String? = nil,
        truncated: Bool = false, pageCount: Int? = nil, documentKind: String? = nil
    ) {
        self.kind = kind
        self.title = title
        self.location = location
        self.accessDenied = accessDenied
        self.fullTextCaptured = fullTextCaptured || text != nil
        self.text = text
        self.truncated = truncated
        self.pageCount = pageCount
        self.documentKind = documentKind
    }
}

/// Everything captured for a spoken or typed turn.
public struct VoiceTurnInput: Sendable, Equatable {
    public var words: String
    public var screens: [ScreenAttachment]
    public var frontAppName: String?
    public var frontAppBundleID: String?
    public var highlight: HighlightContext?
    public var page: OpenPageContext?
    /// `state()` from the canvas when a drawing is live, capped by `DrawingStateNote`.
    public var canvasState: String?
    public var surface: InputSurface?
    public var surfaceAgentName: String?
    public var attachedImages: [ScreenAttachment]
    public var attachedFileNames: [String]
    /// The person turned off screen sharing, or a moment that has no screen.
    public var isScreenless: Bool

    public init(
        words: String, screens: [ScreenAttachment] = [], frontAppName: String? = nil, frontAppBundleID: String? = nil,
        highlight: HighlightContext? = nil, page: OpenPageContext? = nil, canvasState: String? = nil, surface: InputSurface? = nil,
        surfaceAgentName: String? = nil, attachedImages: [ScreenAttachment] = [], attachedFileNames: [String] = [], isScreenless: Bool = false
    ) {
        self.words = words
        self.screens = screens
        self.frontAppName = frontAppName
        self.frontAppBundleID = frontAppBundleID
        self.highlight = highlight
        self.page = page
        self.canvasState = canvasState
        self.surface = surface
        self.surfaceAgentName = surfaceAgentName
        self.attachedImages = attachedImages
        self.attachedFileNames = attachedFileNames
        self.isScreenless = isScreenless
    }
}

public enum VoiceTurnRejection: Error, Sendable, Equatable {
    /// A normal turn with no screenshot is dropped and the person is told.
    case screenUnavailable

    public var line: String {
        switch self {
        case .screenUnavailable: return "I lost sight of your screen, so I had no answer. Give it another try in a moment."
        }
    }
}

/// Screens go to Anthropic under the user's key, so the person is told on first use and can turn it off.
public enum ScreenDisclosure {
    public static let seenDefaultsKey = "helpii.screenToAnthropicDisclosure.seen.v1"
    public static let screenSharingEnabledDefaultsKey = "helpii.screenToAnthropic.enabled.v1"

    public static let line =
        "I send a screenshot to the AI provider you chose (Anthropic, OpenAI or Google) with each request, using your API key. You can turn this off in Settings."
}

/// `W` and `H` in the program: the first screenshot's pixels.
public struct CanvasSize: Sendable, Equatable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// What goes into the thread for one voice turn: screens first, then the words, with context in notes.
public struct AssembledVoiceTurn: Sendable, Equatable {
    public var screens: [JSONValue]
    public var blocks: [JSONValue]
    public var notes: [ContextNote]
    public var canvasSize: CanvasSize?
}

public enum VoiceTurnAssembler {
    public static let attachmentsOnlyWords = "Look over the attached files and act on them."
    public static let referenceCanvasWidth = 1280
    /// A drawing's state note is capped here.
    public static let canvasStateCharacterLimit = 12_000

    public static func assemble(_ input: VoiceTurnInput) throws -> AssembledVoiceTurn {
        if input.screens.isEmpty, !input.isScreenless { throw VoiceTurnRejection.screenUnavailable }

        let ordered = input.screens.filter(\.isPrimary) + input.screens.filter { !$0.isPrimary }
        let screens = input.isScreenless ? [] : ordered.map { ContentBlock.image(base64: $0.jpegBase64) }

        var notes: [ContextNote] = []
        if let primary = ordered.first, !input.isScreenless {
            var line = "Canvas W=\(primary.widthInPixels) H=\(primary.heightInPixels), in the pixels of the first screenshot."
            if ordered.count > 1 {
                let names = ordered.enumerated().map { index, screen in
                    "\(index + 1): \(screen.displayName ?? "display") \(screen.widthInPixels)x\(screen.heightInPixels)"
                }
                line += " \(ordered.count) screenshots follow in display order (\(names.joined(separator: ", "))). To draw on another, start with onScreen(n)."
            }
            notes.append(ContextNote(prefix: "[Screen]", body: line))
        }
        if input.isScreenless {
            notes.append(ContextNote(prefix: "[Screen]", body: "No screenshot came with this turn, so you cannot see or point at their screen. Answer in say lines only."))
        }
        if let app = input.frontAppName {
            let bundle = input.frontAppBundleID.map { " (\($0))" } ?? ""
            notes.append(ContextNote(prefix: "[Front app]", body: "\(app)\(bundle)"))
        }
        if let highlight = input.highlight {
            let gesture = highlight.gesture.map { " by \($0)" } ?? ""
            let text = highlight.text.map { ": \($0)" } ?? "."
            notes.append(ContextNote(prefix: "[Highlight]", body: "They marked part of the screen\(gesture) while asking\(text)"))
        }
        if let page = input.page {
            switch page.kind {
            case .webPage:
                notes.append(ContextNote(prefix: "[Page open]", body: [page.title, page.location].compactMap { $0 }.joined(separator: " ")))
            case .document:
                // The brain turn tells a refusal only through `active_document.access_denied`; no text note.
                notes.append(AppMomentNotes.openDocument(name: page.title, fullTextCaptured: !page.accessDenied && page.fullTextCaptured))
            }
            // The `active_document` object, whenever there is a reference.
            if let reference = page.location {
                let kind = page.documentKind ?? (page.kind == .webPage ? "web_page" : "file")
                notes.append(AppMomentNotes.activeDocument(
                    kind: kind, reference: reference, text: page.accessDenied ? nil : page.text, truncated: page.truncated,
                    pageCount: page.pageCount, accessDenied: page.accessDenied))
            }
        }
        if let state = input.canvasState, !state.isEmpty {
            notes.append(ContextNote(prefix: "[On screen now]", body: String(state.prefix(canvasStateCharacterLimit))))
        }
        if let surface = input.surface {
            notes.append(RosterNotes.inputSurface(surface, agentName: input.surfaceAgentName))
        }

        var blocks = input.attachedImages.map { ContentBlock.image(base64: $0.jpegBase64) }
        if !input.attachedFileNames.isEmpty {
            notes.append(AppMomentNotes.attachedFiles(names: input.attachedFileNames, hasMessage: !input.words.isEmpty))
        }
        if !input.words.isEmpty {
            blocks.append(ContentBlock.text(input.words))
        } else if !input.attachedFileNames.isEmpty || !input.attachedImages.isEmpty {
            blocks.append(ContentBlock.text(attachmentsOnlyWords))
        }

        let canvas = input.isScreenless ? nil : ordered.first.map { CanvasSize(width: $0.widthInPixels, height: $0.heightInPixels) }
        return AssembledVoiceTurn(screens: screens, blocks: blocks, notes: notes, canvasSize: canvas)
    }
}

extension ConversationThread {
    /// Appends an assembled turn. Screens keep their own item so an off switch for keeping them in history can drop them.
    public mutating func append(_ turn: AssembledVoiceTurn) {
        appendScreens(turn.screens)
        appendUser(turn.blocks)
        for note in turn.notes { appendNote(note) }
    }
}
