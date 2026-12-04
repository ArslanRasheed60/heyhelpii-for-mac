enum JSNumeric {
    /// `Number.prototype.toFixed`, read back as a number.
    static func fixed(_ value: Double, places: Int) -> Double {
        guard value.isFinite else { return value }
        var scale = 1.0
        for _ in 0..<places { scale *= 10 }
        let magnitude = abs(value)
        var whole = (magnitude * scale).rounded(.down)
        var remainder = (-whole).addingProduct(magnitude, scale)
        if remainder < 0 {
            whole -= 1
            remainder += 1
        }
        if remainder >= 0.5 { whole += 1 }
        let result = whole / scale
        return value < 0 ? -result : result
    }
}

enum JSText {
    /// The class `\s` matches in JavaScript.
    static func isWhitespace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
            return true
        default:
            return false
        }
    }

    static func isBlank(_ text: String) -> Bool {
        text.utf16.allSatisfy(isWhitespace)
    }

    /// Whitespace-separated non-empty tokens.
    static func wordCount(_ text: String) -> Int {
        var count = 0
        var inWord = false
        for unit in text.utf16 {
            if isWhitespace(unit) {
                inWord = false
            } else if !inWord {
                inWord = true
                count += 1
            }
        }
        return count
    }

    /// The first `count` UTF-16 units of `text`. Statement ends always sit just after an ASCII character,
    /// so this never cuts a surrogate pair.
    static func prefix(_ text: String, utf16 count: Int) -> String {
        let units = text.utf16
        guard count < units.count else { return text }
        return String(text[..<units.index(units.startIndex, offsetBy: max(0, count))])
    }

    static func suffix(_ text: String, afterUTF16 count: Int) -> String {
        let units = text.utf16
        guard count < units.count else { return "" }
        return String(text[units.index(units.startIndex, offsetBy: max(0, count))...])
    }

    /// `String.prototype.startsWith`. Swift's `hasPrefix` compares by character and would disagree when the
    /// appended text begins with a combining mark.
    static func hasPrefix(_ text: String, _ prefix: String) -> Bool {
        text.utf16.starts(with: prefix.utf16)
    }
}
