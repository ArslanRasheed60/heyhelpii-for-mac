import Foundation

enum JS {
    static func round(_ x: Double) -> Double {
        guard x.isFinite else { return x }
        let floor = x.rounded(.down)
        return x - floor >= 0.5 ? floor + 1 : floor
    }

    private static let powersOfTen: [Double] = [1, 10, 100, 1_000, 10_000, 100_000, 1_000_000, 10_000_000, 100_000_000, 1_000_000_000, 10_000_000_000]

    /// The integer `n` that `toFixed` picks for |x|: nearest to the exact value of x·10^digits, a tie going up.
    private static func fixedMagnitude(_ x: Double, _ digits: Int) -> Double {
        let scale = powersOfTen[digits]
        let magnitude = abs(x)
        let product = magnitude * scale
        let error = (-product).addingProduct(magnitude, scale)
        var integer = product.rounded(.down)
        let fraction = product - integer
        if fraction > 0.5 || (fraction == 0.5 && error >= 0) { integer += 1 }
        return integer
    }

    /// The numeric value of `x.toFixed(digits)`.
    static func fixed(_ x: Double, _ digits: Int) -> Double {
        guard x.isFinite else { return x }
        let value = fixedMagnitude(x, digits) / powersOfTen[digits]
        return x < 0 ? -value : value
    }

    static func fixedString(_ x: Double, _ digits: Int) -> String {
        guard x.isFinite, abs(x) < 1e21 else { return string(x) }
        let magnitude = fixedMagnitude(x, digits)
        var body: String
        if magnitude < 9e15 {
            body = String(Int64(magnitude))
        } else {
            body = string(magnitude)
        }
        if digits > 0 {
            if body.count <= digits { body = String(repeating: "0", count: digits - body.count + 1) + body }
            let split = body.index(body.endIndex, offsetBy: -digits)
            body = body[..<split] + "." + body[split...]
        }
        return (x < 0 ? "-" : "") + body
    }

    /// `String(x)` for a number: shortest round-trip digits, laid out by the ECMAScript rule.
    static func string(_ x: Double) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x < 0 ? "-Infinity" : "Infinity" }
        if x == 0 { return "0" }
        let sign = x < 0 ? "-" : ""
        let parts = "\(abs(x))".split(separator: "e", omittingEmptySubsequences: false)
        let mantissa = parts[0]
        let exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let pieces = mantissa.split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(pieces[0])
        let fraction = pieces.count > 1 ? String(pieces[1]) : ""
        var digits = whole + fraction
        var point = whole.count + exponent
        while digits.hasPrefix("0"), digits.count > 1 {
            digits.removeFirst()
            point -= 1
        }
        while digits.hasSuffix("0"), digits.count > 1 { digits.removeLast() }
        let count = digits.count
        if count <= point, point <= 21 {
            return sign + digits + String(repeating: "0", count: point - count)
        }
        if point > 0, point <= 21 {
            let split = digits.index(digits.startIndex, offsetBy: point)
            return sign + digits[..<split] + "." + digits[split...]
        }
        if point > -6, point <= 0 {
            return sign + "0." + String(repeating: "0", count: -point) + digits
        }
        let power = point - 1
        let powerText = (power < 0 ? "-" : "+") + String(abs(power))
        if count == 1 { return sign + digits + "e" + powerText }
        let split = digits.index(after: digits.startIndex)
        return sign + digits[..<split] + "." + digits[split...] + "e" + powerText
    }

    /// `s.length`: UTF-16 code units.
    static func length(_ s: String) -> Int { s.utf16.count }

    /// `s.slice(0, n)` on UTF-16 code units.
    static func prefix(_ s: String, _ n: Int) -> String {
        if s.utf16.count <= n { return s }
        return String(decoding: Array(s.utf16.prefix(Swift.max(0, n))), as: UTF16.self)
    }

    /// The whitespace set of `trim()` and `\s`.
    static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        default: return false
        }
    }

    static func trim(_ s: String) -> String {
        let scalars = Array(s.unicodeScalars)
        var start = 0
        var end = scalars.count
        while start < end, isWhitespace(scalars[start]) { start += 1 }
        while end > start, isWhitespace(scalars[end - 1]) { end -= 1 }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars[start..<end])
        return String(view)
    }

    static func collapseWhitespace(_ s: String) -> String {
        var view = String.UnicodeScalarView()
        var inRun = false
        for scalar in s.unicodeScalars {
            if isWhitespace(scalar) {
                if !inRun { view.append(" ") }
                inRun = true
            } else {
                view.append(scalar)
                inRun = false
            }
        }
        return trim(String(view))
    }

    /// Whitespace collapsed, then past `n` units keeps `n−1` and adds an ellipsis.
    static func clip(_ s: String, _ n: Int) -> String {
        let collapsed = collapseWhitespace(s)
        return length(collapsed) > n ? prefix(collapsed, n - 1) + "…" : collapsed
    }

    /// The numbers `/-?\d*\.?\d+/g` finds in path data.
    static func numbers(in text: String) -> [Double] {
        let bytes = Array(text.utf8)
        var out: [Double] = []
        var i = 0
        let isDigit: (UInt8) -> Bool = { $0 >= 48 && $0 <= 57 }
        while i < bytes.count {
            var j = i
            if bytes[j] == 45 { j += 1 }
            let digitsStart = j
            while j < bytes.count, isDigit(bytes[j]) { j += 1 }
            var end = -1
            if j < bytes.count - 1, bytes[j] == 46, isDigit(bytes[j + 1]) {
                j += 1
                while j < bytes.count, isDigit(bytes[j]) { j += 1 }
                end = j
            } else if j > digitsStart {
                end = j
            }
            if end > 0 {
                let token = String(decoding: bytes[i..<end], as: UTF8.self)
                out.append(Double(token) ?? 0)
                i = end
            } else {
                i += 1
            }
        }
        return out
    }

    /// `/[a-z]/.test(d.replace(/e-/g, ''))`: path data a plain number scan cannot read as absolute points.
    static func hasLowercaseCommands(_ d: String) -> Bool {
        d.replacingOccurrences(of: "e-", with: "").utf8.contains { $0 >= 97 && $0 <= 122 }
    }
}

extension Array {
    func stableSorted(by key: (Element) -> Double) -> [Element] {
        enumerated()
            .map { (offset: $0.offset, element: $0.element, key: key($0.element)) }
            .sorted { lhs, rhs in lhs.key != rhs.key ? lhs.key < rhs.key : lhs.offset < rhs.offset }
            .map(\.element)
    }
}

extension Optional where Wrapped == Double {
    /// The value when it is truthy in JavaScript (`x || fallback`).
    var truthy: Double? {
        guard let value = self, value != 0, !value.isNaN else { return nil }
        return value
    }
}

extension Optional where Wrapped == String {
    /// The value when it is truthy in JavaScript (`x || fallback`).
    var truthy: String? {
        guard let value = self, !value.isEmpty else { return nil }
        return value
    }
}
