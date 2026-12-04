import Foundation

/// Text shaping before insertion.
public enum DictationTextRules {
    /// Scripts written without spaces between words.
    public static let noTrailingSpaceRanges: [ClosedRange<UInt32>] = [
        0xE00...0xE7F, // Thai
        0xE80...0xEFF, // Lao
        0x1000...0x109F, // Myanmar
        0x1780...0x17FF, // Khmer
        0x3000...0x303F, // CJK symbols
        0x3040...0x30FF, // Hiragana, Katakana
        0x3400...0x4DBF, // CJK extension A
        0x4E00...0x9FFF, // CJK unified
        0xF900...0xFAFF, // CJK compatibility
        0xFF00...0xFFEF, // Fullwidth forms
    ]

    public static func collapseNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ")
    }

    /// False when the last letter-like scalar is in one of the ranges. Spaces and punctuation are skipped first, so a
    /// sentence ending in `。` still counts as Chinese. Text with nothing but spaces and punctuation gets a space.
    public static func wantsTrailingSpace(after text: String) -> Bool {
        let skipped = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        guard let last = text.unicodeScalars.last(where: { !skipped.contains($0) }) else { return true }
        return !noTrailingSpaceRanges.contains { $0.contains(last.value) }
    }

    /// `AXDescription` and `AXTitle` match with `localizedCaseInsensitiveContains`.
    public static func isTerminalTarget(bundleIdentifier: String?, element: any DictationAXElement) -> Bool {
        if DictationAppLists.isTerminal(bundleIdentifier: bundleIdentifier) { return true }
        return [DictationAXAttribute.description, DictationAXAttribute.title].contains { attribute in
            element.stringValue(attribute)?.localizedCaseInsensitiveContains("terminal") == true
        }
    }
}
