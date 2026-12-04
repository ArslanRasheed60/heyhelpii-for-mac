import CoreGraphics
import Foundation

public enum NotchMeasuredFontWeight: Hashable, Sendable {
    case regular
    case semibold
}

/// System fonts the size formulas name. The app maps these to `NSFont.systemFont(ofSize:weight:)`.
public struct NotchMeasuredFont: Hashable, Sendable {
    public var size: CGFloat
    public var weight: NotchMeasuredFontWeight

    public init(size: CGFloat, weight: NotchMeasuredFontWeight) {
        self.size = size
        self.weight = weight
    }

    /// Compact label and its metric font.
    public static let compactLabel = NotchMeasuredFont(size: 11, weight: .semibold)
    /// `NSLayoutManager.defaultLineHeight` of system 13.
    public static let composer = NotchMeasuredFont(size: 13, weight: .regular)
    public static let updateCardTitle = NotchMeasuredFont(size: 14, weight: .semibold)
    public static let updateCardBody = NotchMeasuredFont(size: 11, weight: .regular)
    /// Drive consent line and goal.
    public static let driveConsentLine = NotchMeasuredFont(size: 14, weight: .semibold)
    public static let driveConsentGoal = NotchMeasuredFont(size: 11, weight: .regular)
}

public struct NotchFontMetrics: Hashable, Sendable {
    public var ascender: CGFloat
    public var descender: CGFloat
    public var leading: CGFloat

    public init(ascender: CGFloat, descender: CGFloat, leading: CGFloat) {
        self.ascender = ascender
        self.descender = descender
        self.leading = leading
    }
}

/// Text measurement the app supplies through AppKit. The rounding rules stay in this package.
public protocol NotchTextMeasuring: Sendable {
    /// Unrounded single line width.
    func width(of text: String, font: NotchMeasuredFont) -> CGFloat
    /// `boundingRect(with: (width, .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])` height.
    func boundingHeight(of text: String, font: NotchMeasuredFont, constrainedToWidth width: CGFloat) -> CGFloat
    func defaultLineHeight(of font: NotchMeasuredFont) -> CGFloat
    func metrics(of font: NotchMeasuredFont) -> NotchFontMetrics
}

public extension NotchTextMeasuring {
    /// `label + "..."` in 11 semibold, rounded up. The dots are a margin; the drawn text has none.
    func compactLabelWidth(_ label: String) -> CGFloat {
        ceil(width(of: label + "...", font: .compactLabel))
    }

    func lineHeight(of font: NotchMeasuredFont) -> CGFloat {
        let metrics = metrics(of: font)
        return ceil(metrics.ascender - metrics.descender + metrics.leading)
    }
}

/// Input for the update card height. Body text selection belongs to the card surface.
public struct NotchUpdateCardSizing: Equatable, Sendable {
    public var kind: HelpiiNotchUpdateKind
    public var bodyText: String?
    public var hasPreview: Bool

    public init(kind: HelpiiNotchUpdateKind, bodyText: String?, hasPreview: Bool) {
        self.kind = kind
        self.bodyText = bodyText
        self.hasPreview = hasPreview
    }

    public func block(measuring: some NotchTextMeasuring) -> CGFloat {
        guard let bodyText, !bodyText.isEmpty else { return 78 }
        let isDone = kind == .done
        let textWidth: CGFloat = isDone && hasPreview ? 312 : 458 // 524 − 2·12 − 42, then − 132 − 14
        let bodyLineHeight = measuring.lineHeight(of: .updateCardBody)
        let measuredHeight = measuring.boundingHeight(of: bodyText, font: .updateCardBody, constrainedToWidth: textWidth)
        let measuredLines = Int((measuredHeight / bodyLineHeight).rounded(.toNearestOrAwayFromZero))
        let lines = min(isDone ? 3 : 4, measuredLines)
        let textBlock = measuring.lineHeight(of: .updateCardTitle) + 3 + bodyLineHeight * CGFloat(lines)
        return ceil(ceil(max(32, textBlock)) + 9 + 34)
    }

    public func cardHeight(hardwareTopInset top: CGFloat, measuring: some NotchTextMeasuring) -> CGFloat {
        max(top, 30) + 4 + block(measuring: measuring) + 20
    }
}

public struct NotchDriveConsentSizing: Equatable, Sendable {
    public static let defaultTitle = "Want me to do it?"

    /// The line, else nil for "Want me to do it?".
    public var line: String?
    /// The goal as the card shows it; nil when the card leaves it out (no goal, or it repeats the line).
    public var goal: String?
    public var note: String?
    /// An "always" button makes the card wider.
    public var hasAlways: Bool

    public init(line: String? = nil, goal: String? = nil, note: String? = nil, hasAlways: Bool = false) {
        self.line = line
        self.goal = goal
        self.note = note
        self.hasAlways = hasAlways
    }

    public static let none = NotchDriveConsentSizing()

    /// `max(500, notch + 300)`, or `max(600, notch + 400)` with an "always" button.
    public func width(closedWidth: CGFloat) -> CGFloat {
        hasAlways ? max(600, closedWidth + 400) : max(500, closedWidth + 300)
    }

    /// The text's height in `width`, at least one line and at most `lines` of the font's default line height.
    static func textHeight(_ text: String, font: NotchMeasuredFont, width: CGFloat, lines: Int, measuring: some NotchTextMeasuring) -> CGFloat {
        let lineHeight = measuring.defaultLineHeight(of: font)
        let measured = ceil(measuring.boundingHeight(of: text, font: font, constrainedToWidth: max(1, width)))
        return min(max(measured, lineHeight), lineHeight * CGFloat(lines))
    }

    /// The caller adds the hardware top inset. Text is `surfaceWidth − 48 − 42` wide, the title 48 narrower for its stamp; the
    /// block is the title, then the goal and the note 3 below each when present: `12 + max(32, block) + 12 + 34 + 20`.
    public func height(surfaceWidth: CGFloat, measuring: some NotchTextMeasuring) -> CGFloat {
        let textWidth = surfaceWidth - 48 - 42
        var block = Self.textHeight(line ?? Self.defaultTitle, font: .driveConsentLine, width: textWidth - 48, lines: 2, measuring: measuring)
        if let goal, !goal.isEmpty {
            block += 3 + Self.textHeight(goal, font: .driveConsentGoal, width: textWidth, lines: 2, measuring: measuring)
        }
        if let note, !note.isEmpty {
            block += 3 + Self.textHeight(note, font: .driveConsentGoal, width: textWidth, lines: 2, measuring: measuring)
        }
        return 12 + max(32, block) + 12 + 34 + 20
    }
}
