import AppKit
import CoreGraphics

/// Word flow and sizes of `CursorMessageBubbleView`. The measure is injected so the rule is testable.
public struct BubbleTextLayout: Sendable, Equatable {
    public static let fontSize: CGFloat = 11
    public static let lineHeight: CGFloat = 15
    public static let wordGap: CGFloat = 3
    public static let lineGap: CGFloat = 1
    public static let defaultMaximumTextWidth: CGFloat = 300
    public static let horizontalPadding: CGFloat = 8

    public struct Word: Sendable, Equatable, Identifiable {
        /// The word's position in the text, stable as more text streams in.
        public var id: Int
        public var text: String
        public var width: CGFloat
    }

    public struct Line: Sendable, Equatable, Identifiable {
        public var id: Int
        public var words: [Word]
        public var width: CGFloat
    }

    public var lines: [Line]
    public var textSize: CGSize

    /// A word stays on the line while `lineWidth + 3 + word ≤ maximumTextWidth`. Widths round up.
    public init(text: String, maximumTextWidth: CGFloat, measure: (String) -> CGFloat) {
        let words = Self.split(text)
        var lines: [Line] = []
        var current: [Word] = []
        var lineWidth: CGFloat = 0
        for (index, word) in words.enumerated() {
            let width = measure(word).rounded(.up)
            let measured = Word(id: index, text: word, width: width)
            if current.isEmpty {
                current = [measured]
                lineWidth = width
            } else if lineWidth + Self.wordGap + width <= maximumTextWidth {
                current.append(measured)
                lineWidth += Self.wordGap + width
            } else {
                lines.append(Line(id: lines.count, words: current, width: lineWidth))
                current = [measured]
                lineWidth = width
            }
        }
        if !current.isEmpty { lines.append(Line(id: lines.count, words: current, width: lineWidth)) }
        self.lines = lines
        textSize = Self.textSize(lines: lines, maximumTextWidth: maximumTextWidth)
    }

    /// The system font at size 11, medium, measured with `sizeWithAttributes`.
    public init(text: String, maximumTextWidth: CGFloat = defaultMaximumTextWidth) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: Self.fontSize, weight: .medium)
        ]
        self.init(text: text, maximumTextWidth: maximumTextWidth) {
            ($0 as NSString).size(withAttributes: attributes).width
        }
    }

    public static func split(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Empty text is width 1, height 15. Otherwise `max(1, min(maxWidth, widest))` by `max(1, lines·15 + (lines−1)·1)`.
    static func textSize(lines: [Line], maximumTextWidth: CGFloat) -> CGSize {
        guard !lines.isEmpty else { return CGSize(width: 1, height: lineHeight) }
        let widest = lines.map(\.width).max() ?? 0
        let count = CGFloat(lines.count)
        return CGSize(
            width: max(1, min(maximumTextWidth, widest)),
            height: max(1, count * lineHeight + (count - 1) * lineGap))
    }

    /// `text + 16` by `text + verticalPadding·2`.
    public func bubbleSize(verticalPadding: CGFloat) -> CGSize {
        CGSize(
            width: textSize.width + 2 * Self.horizontalPadding,
            height: textSize.height + 2 * verticalPadding)
    }
}

/// The arguments of each use of the bubble.
public struct CursorBubbleStyle: Sendable, Equatable {
    public var maximumTextWidth: CGFloat
    public var verticalPadding: CGFloat
    public var cornerRadius: CGFloat
    public var shadowOpacity: Double
    public var shadowRadius: CGFloat
    public var animateSizeChanges: Bool

    public init(
        maximumTextWidth: CGFloat, verticalPadding: CGFloat, cornerRadius: CGFloat, shadowOpacity: Double,
        shadowRadius: CGFloat, animateSizeChanges: Bool
    ) {
        self.maximumTextWidth = maximumTextWidth
        self.verticalPadding = verticalPadding
        self.cornerRadius = cornerRadius
        self.shadowOpacity = shadowOpacity
        self.shadowRadius = shadowRadius
        self.animateSizeChanges = animateSizeChanges
    }

    public static let streamed = CursorBubbleStyle(
        maximumTextWidth: 300, verticalPadding: 4, cornerRadius: 6, shadowOpacity: 0.5, shadowRadius: 6,
        animateSizeChanges: true)
    public static let permissionCoach = CursorBubbleStyle(
        maximumTextWidth: 300, verticalPadding: 5, cornerRadius: 7, shadowOpacity: 0.4, shadowRadius: 10,
        animateSizeChanges: false)

    /// The frame the prompt and streamed bubbles sit in, and the offset of its centre from the placement origin.
    public static let stageFrame = CGSize(width: 316, height: 180)
    public static let stageCenterOffset = CGVector(dx: 158, dy: 90)
}
