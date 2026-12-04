import CoreGraphics
import Foundation

public struct ActionButton: Sendable, Hashable {
    public enum Action: Sendable, Hashable {
        case open(URL)
        case copy(String)
        case ask(String)
        /// `handOff` payloads are arbitrary JSON objects.
        case handOff(Data)
        case startSuggestion(UUID)
        case link(URL)
        case dismiss

        public var logName: String {
            switch self {
            case .open: return "open"
            case .copy: return "copy"
            case .ask: return "ask"
            case .handOff: return "handoff"
            case .startSuggestion: return "suggestion"
            case .link: return "link"
            case .dismiss: return "dismiss"
            }
        }

        public var systemImage: String {
            switch self {
            case .open, .link: return "arrow.up.right"
            case .copy: return "doc.on.doc"
            case .ask: return "bubble.left"
            case .handOff, .startSuggestion: return "arrow.right.circle"
            case .dismiss: return "xmark"
            }
        }

        public var isLink: Bool { if case .link = self { return true } else { return false } }
        public var isAsk: Bool { if case .ask = self { return true } else { return false } }
    }

    public static let askTitleLimit = 60
    public static let titleLimit = 40

    public var title: String
    public var action: Action

    public init(title: String, action: Action) {
        self.title = title
        self.action = action
    }

    /// Parses a button mark's payload `{text, kind, value}`. `suggestionCards` is the `ScreenDrawingSuggestionCards` registry, keys trimmed and lowercased.
    public init?(payload: Data, suggestionCards: [String: UUID] = [:]) {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let rawText = object["text"] as? String, let kind = object["kind"] as? String else { return nil }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let value = object["value"]
        let action: Action
        switch kind {
        case "open":
            guard let s = value as? String, let url = ActionButton.webURL(s) else { return nil }
            action = .open(url)
        case "copy":
            guard let s = value as? String, !s.isEmpty else { return nil }
            action = .copy(s)
        case "ask":
            guard let s = value as? String, !s.isEmpty else { return nil }
            action = .ask(s)
        case "handoff":
            guard let d = value as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) else { return nil }
            action = .handOff(data)
        case "card":
            guard let s = value as? String, let id = suggestionCards[s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] else { return nil }
            action = .startSuggestion(id)
        default:
            return nil
        }
        self.init(title: ActionButton.limited(text, to: action.isAsk ? ActionButton.askTitleLimit : ActionButton.titleLimit), action: action)
    }

    /// `https` or `http` with a host; the scheme is lowercased first.
    static func webURL(_ s: String) -> URL? {
        guard var parts = URLComponents(string: s), let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = scheme
        return parts.url
    }

    /// Longer than `limit`: take `limit−1` chars, cut at the last space if any, trim whitespace and punctuation, append `…`.
    public static func limited(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        var head = String(text.prefix(limit - 1))
        if let space = head.lastIndex(of: " ") { head = String(head[..<space]) }
        return head.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)) + "…"
    }
}

/// Numbers of the panel.
public enum ActionButtonLayout {
    /// The pale tint for a cursor colour: red, gold, green.
    public static func cursorTintHex(cursorHex: String?) -> String? {
        switch (cursorHex ?? "#3380FF").uppercased() {
        case "#FF4C4C": return "#FFB8B0"
        case "#D4A017": return "#FFDF8A"
        case "#26C281": return "#C9F0CF"
        default: return nil
        }
    }


    public static let appearDuration = 0.25
    public static let retireDuration = 0.3
    public static let visibilityDuration = 0.2
    public static let askRetireDelay = 0.12
    public static let askChimeVolume = 0.5
    public static let copiedDuration = 1.6
    public static let fallbackLevel = 999
    public static let cornerRadius: CGFloat = 17
    public static let minimumHeight: CGFloat = 34
    public static let handOffTintHex = "#FFC58A"
    public static let linkUnderlineAlpha = 0.9
    /// Link underline height.
    public static let defaultLinkUnderlineHeight: CGFloat = 1

    /// Non-link: `(fitting.w + 12, fitting.h + 12)`; an empty fitting estimates `7.5·count + 64` by 36.
    public static func panelSize(fitting: CGSize, titleCount: Int) -> CGSize {
        if fitting.width <= 0 || fitting.height <= 0 { return CGSize(width: 7.5 * Double(titleCount) + 64, height: 36) }
        return CGSize(width: fitting.width + 12, height: fitting.height + 12)
    }

    /// Link: `max(12, box.w·ppu + 4) × max(12, box.h·ppu + 4)`.
    public static func linkPanelSize(box: CGSize, pointsPerUnit ppu: Double) -> CGSize {
        CGSize(width: Swift.max(12, box.width * ppu + 4), height: Swift.max(12, box.height * ppu + 4))
    }

    /// Centre on the canvas rect's centre, origin clamped so the panel keeps a 4 pt margin inside the display.
    public static func panelOrigin(box: CGRect, size: CGSize, mapping: CanvasScreenMapping) -> CGPoint {
        let c = mapping.screenPoint(CGPoint(x: box.midX, y: box.midY))
        let d = mapping.displayFrame
        let x = clamp(c.x - size.width / 2, d.minX + 4, d.maxX - 4 - size.width)
        let y = clamp(c.y - size.height / 2, d.minY + 4, d.maxY - 4 - size.height)
        return CGPoint(x: x, y: y)
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { Swift.max(lo, Swift.min(hi, v)) }
}

/// The press state of one button: what the view shows.
public struct ActionButtonState: Sendable, Hashable {
    public var button: ActionButton
    public var didCopy = false
    public var didRunOnce = false
    public var isFinishedAsk = false

    public init(button: ActionButton) { self.button = button }

    /// `Asked` for ask, `On it` for hand-offs and suggestions; others keep the title.
    public var finishedTitle: String? {
        switch button.action {
        case .ask: return "Asked"
        case .handOff, .startSuggestion: return "On it"
        default: return nil
        }
    }

    public var isFinished: Bool { isFinishedAsk || (didRunOnce && finishedTitle != nil) }

    public var shownTitle: String {
        if didCopy { return "Copied" }
        if isFinished, let t = finishedTitle { return t }
        return button.title
    }

    public var shownImage: String { didCopy ? "checkmark" : button.action.systemImage }
    public var isDisabled: Bool { isFinished }
    public var usesHandOffTint: Bool { if case .handOff = button.action { return true } else { return false } }
}

/// `SingleUsePressLatch`: the first press only.
public final class SingleUsePressLatch: @unchecked Sendable {
    public private(set) var hasBeenClaimed = false
    private let onPressed: () -> Void

    public init(onPressed: @escaping () -> Void) { self.onPressed = onPressed }

    @discardableResult
    public func claim() -> Bool {
        if hasBeenClaimed { return false }
        hasBeenClaimed = true
        onPressed()
        return true
    }
}
