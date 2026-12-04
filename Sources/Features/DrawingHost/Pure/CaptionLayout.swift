import CoreGraphics
import Foundation

/// Numbers and rules of the live caption.
public enum CaptionLayout {
    public static let bottomOffset: CGFloat = 48
    public static let maxWidthCap: CGFloat = 780
    public static let maxWidthFraction: CGFloat = 0.7
    public static let paddingH: CGFloat = 22
    public static let paddingV: CGFloat = 13
    public static let fontSize: CGFloat = 18
    public static let lineSpacing: CGFloat = 4
    public static let cornerCap: CGFloat = 18
    public static let minimumReveal = 0.3
    public static let restartDelay = 0.084
    public static let firstFadeIn = 0.26
    public static let oldWordsFadeOut = 0.14
    public static let newWordsFadeIn = 0.22
    public static let hideFade = 0.208
    public static let wordFade = 0.32
    public static let minimumHold = 1.5
    public static let riseFrom: CGFloat = -8
    public static let baseWordsAlpha: Float = 0.34
    public static let springStiffness: CGFloat = 280
    public static let springDamping: CGFloat = 26
    public static let plateAlpha: CGFloat = 0.82
    public static let borderAlpha: CGFloat = 0.11
    public static let shadowAlpha: Float = 0.32
    public static let shadowRadius: CGFloat = 16
    public static let shadowOffset = CGSize(width: 0, height: -6)
    public static let maskInsetX: CGFloat = -2
    public static let maskInsetY: CGFloat = -3

    public static func maxWidth(panelWidth: CGFloat) -> CGFloat { min(maxWidthCap, panelWidth * maxWidthFraction) }
    public static func cornerRadius(height: CGFloat) -> CGFloat { min(cornerCap, height / 2) }
    public static func plateSize(used: CGSize) -> CGSize {
        CGSize(width: ceil(used.width) + paddingH * 2, height: ceil(used.height) + paddingV * 2)
    }

    /// Each `\S+` word begins at `(cumulative / total) × reveal`, `total = Σ(length + 1)`.
    public static func wordStarts(text: String, reveal: Double) -> [(range: NSRange, start: Double)] {
        let regex = try! NSRegularExpression(pattern: #"\S+"#)
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        let total = matches.reduce(0) { $0 + $1.range.length + 1 }
        var cumulative = 0
        return matches.map { match in
            defer { cumulative += match.range.length + 1 }
            return (match.range, total == 0 ? 0 : Double(cumulative) / Double(total) * reveal)
        }
    }
}
