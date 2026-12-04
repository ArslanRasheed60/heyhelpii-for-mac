import Foundation

public enum SpreadsheetNumberFormat {
    static let literalMarker: Character = "\u{01}"
    static let elapsedMarker: Character = "\u{02}"

    /// Any other id has no code.
    public static func builtInCode(_ id: Int) -> String? {
        switch id {
        case 0: "General"
        case 1: "0"
        case 2: "0.00"
        case 3: "#,##0"
        case 4: "#,##0.00"
        case 5: "$#,##0;($#,##0)"
        case 6: "$#,##0;[Red]($#,##0)"
        case 7: "$#,##0.00;($#,##0.00)"
        case 8: "$#,##0.00;[Red]($#,##0.00)"
        case 9: "0%"
        case 10: "0.00%"
        case 11: "0.00E+00"
        case 12: "# ?/?"
        case 13: "# ??/??"
        case 14: "m/d/yyyy"
        case 15: "d-mmm-yy"
        case 16: "d-mmm"
        case 17: "mmm-yy"
        case 18: "h:mm AM/PM"
        case 19: "h:mm:ss AM/PM"
        case 20: "h:mm"
        case 21: "h:mm:ss"
        case 22: "m/d/yyyy h:mm"
        case 37: "#,##0 ;(#,##0)"
        case 38: "#,##0 ;[Red](#,##0)"
        case 39: "#,##0.00;(#,##0.00)"
        case 40: "#,##0.00;[Red](#,##0.00)"
        case 44: "$#,##0.00"
        case 45: "mm:ss"
        case 46: "[h]:mm:ss"
        case 47: "mm:ss.0"
        case 48: "##0.0E+0"
        case 49: "@"
        default: nil
        }
    }

    public static func format(_ value: Double, code: String) -> String {
        guard value.isFinite else { return "#NUM!" }
        let sections = splitSections(code)
        var section = sections.first ?? "General"
        var effective = value
        var isSeparateNegativeSection = false
        if value < 0, sections.count >= 2 {
            section = sections[1]
            effective = abs(value)
            isSeparateNegativeSection = true
        } else if value == 0, sections.count >= 3 {
            section = sections[2]
        }

        let cleaned = cleanSection(section)
        let plain = cleaned.trimmingCharacters(in: .whitespaces)
        if plain.isEmpty || plain == "@" || plain.caseInsensitiveCompare("General") == .orderedSame {
            return general(value)
        }
        if isDateSection(cleaned) {
            return formatDate(effective, section: cleaned)
        }
        // Anything else formats as a number.
        let number = formatNumber(effective, section: cleaned)
        if value < 0, !isSeparateNegativeSection, !number.hasPrefix("-") {
            return "-" + number
        }
        return number
    }

    /// Whether an xf's format code shows a date, so 1904 offsets apply.
    public static func isDateFormat(_ code: String) -> Bool {
        let lowered = code.lowercased()
        if lowered == "general" { return false }
        var output = ""
        var inQuote = false
        var inBracket = false
        for character in lowered {
            if inQuote {
                if character == "\"" { inQuote = false }
            } else if inBracket {
                if character == "]" { inBracket = false }
            } else if character == "\"" {
                inQuote = true
            } else if character == "[" {
                inBracket = true
            } else {
                output.append(character)
            }
        }
        guard output.contains(where: { "ydhm".contains($0) }) else { return false }
        return !output.contains("0") && !output.contains("#")
    }

    // MARK: Sections

    static func splitSections(_ code: String) -> [String] {
        var sections: [String] = []
        var current = ""
        var inQuote = false
        var escaped = false
        for character in code {
            if escaped {
                current.append(character)
                escaped = false
            } else if character == "\\" {
                current.append(character)
                escaped = true
            } else if character == "\"" {
                inQuote.toggle()
                current.append(character)
            } else if character == ";", !inQuote {
                sections.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        sections.append(current)
        return sections
    }

    static func cleanSection(_ section: String) -> String {
        var output = ""
        let characters = Array(section)
        var index = 0
        func literal(_ character: Character) {
            output.append(literalMarker)
            output.append(character)
        }
        while index < characters.count {
            let character = characters[index]
            switch character {
            case "[":
                var end = index + 1
                while end < characters.count, characters[end] != "]" { end += 1 }
                let content = String(characters[(index + 1)..<min(end, characters.count)])
                if content.hasPrefix("$") {
                    content.dropFirst().prefix { $0 != "-" }.forEach(literal)
                } else if !content.isEmpty, content.allSatisfy({ "hmsHMS".contains($0) }) {
                    output.append(elapsedMarker)
                    output.append(content.lowercased())
                }
                index = end + 1
            case "\"":
                var end = index + 1
                while end < characters.count, characters[end] != "\"" {
                    literal(characters[end])
                    end += 1
                }
                index = end + 1
            case "\\":
                if index + 1 < characters.count { literal(characters[index + 1]) }
                index += 2
            case "_", "*":
                index += 2
            default:
                output.append(character)
                index += 1
            }
        }
        return output
    }

    /// Date section test over cleaned tokens.
    static func isDateSection(_ cleaned: String) -> Bool {
        var skip = false
        var sawMonthOrMinute = false
        var sawDigitPlaceholder = false
        for character in cleaned {
            if skip {
                skip = false
                continue
            }
            if character == literalMarker {
                skip = true
                continue
            }
            if character == elapsedMarker { return true }
            let lower = Character(character.lowercased())
            if "ydhs".contains(lower) { return true }
            if lower == "m" { sawMonthOrMinute = true }
            if lower == "0" || lower == "#" { sawDigitPlaceholder = true }
        }
        return sawMonthOrMinute && !sawDigitPlaceholder
    }

    // MARK: General

    public static func general(_ value: Double) -> String {
        if value == value.rounded(.towardZero), abs(value) < 1e15 {
            return String(Int64(value))
        }
        if abs(value) >= 1e11 || abs(value) < 1e-9 {
            let text = String(format: "%.5E", value)
            return text.replacingOccurrences(of: #"\.?0+E"#, with: "E", options: .regularExpression)
        }
        var text = String(format: "%.10g", value)
        if text.contains("."), !text.contains("e") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text
    }

    // MARK: Dates

    private enum DateToken: Equatable {
        case literal(Character)
        case elapsed(String)
        case run(Character, Int)
        case amPm
        case other(Character)
    }

    private static func dateTokens(_ cleaned: String) -> [DateToken] {
        let characters = Array(cleaned)
        var tokens: [DateToken] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == literalMarker {
                if index + 1 < characters.count { tokens.append(.literal(characters[index + 1])) }
                index += 2
            } else if character == elapsedMarker {
                var end = index + 1
                while end < characters.count, "hms".contains(characters[end]) { end += 1 }
                tokens.append(.elapsed(String(characters[(index + 1)..<end])))
                index = end
            } else if "ydhms0".contains(Character(character.lowercased())) {
                let lower = Character(character.lowercased())
                var end = index + 1
                while end < characters.count, Character(characters[end].lowercased()) == lower { end += 1 }
                tokens.append(.run(lower, end - index))
                index = end
            } else {
                let rest = String(characters[index...]).lowercased()
                if rest.hasPrefix("am/pm") {
                    tokens.append(.amPm)
                    index += 5
                } else if rest.hasPrefix("a/p") {
                    tokens.append(.amPm)
                    index += 3
                } else {
                    tokens.append(.other(character))
                    index += 1
                }
            }
        }
        return tokens
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }

    private static let dateEpochOffset: TimeInterval = -2_209_161_600

    private static func formatDate(_ value: Double, section: String) -> String {
        let tokens = dateTokens(section)
        let hasElapsed = tokens.contains { if case .elapsed = $0 { true } else { false } }
        if hasElapsed, value < 0 { return "-" + formatDate(-value, section: section) }

        let seconds = (value * 86400).rounded(.toNearestOrAwayFromZero)
        let hasAmPm = tokens.contains(.amPm)
        var pattern = ""
        // Adjacent literals share one quoted run: separate runs would read `''` as an apostrophe.
        var pendingLiteral = ""
        func flushLiteral() {
            if !pendingLiteral.isEmpty { pattern += quoted(pendingLiteral) }
            pendingLiteral = ""
        }
        for (index, token) in tokens.enumerated() {
            switch token {
            case .literal(let character), .other(let character):
                pendingLiteral.append(character)
                continue
            case .elapsed, .amPm, .run:
                break
            }
            if case .elapsed = token {} else { flushLiteral() }
            switch token {
            case .literal, .other:
                break
            case .elapsed(let letters):
                let divisor: Double = switch letters.first {
                case "h": 3600
                case "m": 60
                default: 1
                }
                let text = String(Int64((seconds / divisor).rounded(.down)))
                pendingLiteral += String(repeating: "0", count: max(0, letters.count - text.count)) + text
            case .amPm:
                pattern += "a"
            case .run(let letter, let length):
                switch letter {
                case "y": pattern += length < 3 ? "yy" : "yyyy"
                case "d":
                    let day: String = switch length {
                    case 1: "d"
                    case 2: "dd"
                    case 3: "EEE"
                    default: "EEEE"
                    }
                    pattern += day
                case "h":
                    let symbol = hasAmPm ? "h" : "H"
                    pattern += length >= 2 ? symbol + symbol : symbol
                case "s": pattern += length >= 2 ? "ss" : "s"
                case "0": pattern += String(repeating: "S", count: length)
                default:
                    if isMinute(tokens: tokens, at: index) {
                        pattern += length >= 2 ? "mm" : "m"
                    } else {
                        let month: String = switch length {
                        case 1: "M"
                        case 2: "MM"
                        case 3: "MMM"
                        case 5: "MMMMM"
                        default: "MMMM"
                        }
                        pattern += month
                    }
                }
            }
        }
        flushLiteral()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.amSymbol = "AM"
        formatter.pmSymbol = "PM"
        formatter.dateFormat = pattern
        return formatter.string(from: Date(timeIntervalSince1970: dateEpochOffset + seconds))
    }

    /// `m` is a minute when the nearest earlier `ydhms` run is `h` or the nearest later one is `s`.
    private static func isMinute(tokens: [DateToken], at index: Int) -> Bool {
        func dateLetter(_ token: DateToken) -> Character? {
            if case .run(let letter, _) = token, "ydhms".contains(letter) { return letter }
            return nil
        }
        let previous = tokens[..<index].reversed().lazy.compactMap(dateLetter).first
        let next = tokens[(index + 1)...].lazy.compactMap(dateLetter).first
        return previous == "h" || next == "s"
    }

    // MARK: Numbers

    private struct NumberToken {
        var character: Character
        var isLiteral: Bool
        var isPlaceholder: Bool { !isLiteral && "0#?".contains(character) }
    }

    private static func formatNumber(_ input: Double, section: String) -> String {
        var tokens: [NumberToken] = []
        var nextIsLiteral = false
        for character in section {
            if nextIsLiteral {
                tokens.append(NumberToken(character: character, isLiteral: true))
                nextIsLiteral = false
            } else if character == literalMarker {
                nextIsLiteral = true
            } else {
                tokens.append(NumberToken(character: character, isLiteral: false))
            }
        }

        guard var first = tokens.firstIndex(where: \.isPlaceholder),
              var last = tokens.lastIndex(where: \.isPlaceholder)
        else {
            return String(tokens.map(\.character)) + general(input)
        }
        if first > 0, !tokens[first - 1].isLiteral, tokens[first - 1].character == "." { first -= 1 }
        while last + 1 < tokens.count, !tokens[last + 1].isLiteral, tokens[last + 1].character == "," { last += 1 }

        let prefix = tokens[..<first]
        let suffix = tokens[(last + 1)...]
        var value = input
        let percents = (prefix + suffix).filter { !$0.isLiteral && $0.character == "%" }.count
        value *= pow(100, Double(percents))

        var body = String(tokens[first...last].map(\.character))
        while body.hasSuffix(",") {
            body.removeLast()
            value /= 1000
        }

        let number: String
        if let exponent = body.firstIndex(where: { $0 == "E" || $0 == "e" }) {
            let mantissa = body[..<exponent]
            let digits = mantissa.firstIndex(of: ".").map { mantissa.distance(from: $0, to: mantissa.endIndex) - 1 } ?? 0
            number = String(format: "%.\(digits)E", value)
        } else {
            let parts = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            let integer = parts.first.map(String.init) ?? ""
            let fraction = parts.count > 1 ? String(parts[1]) : ""
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.numberStyle = .decimal
            formatter.usesGroupingSeparator = body.contains(",")
            formatter.groupingSeparator = ","
            formatter.groupingSize = 3
            formatter.decimalSeparator = "."
            formatter.roundingMode = .halfUp
            formatter.minimumFractionDigits = fraction.filter { $0 == "0" }.count
            formatter.maximumFractionDigits = fraction.filter { "0#?".contains($0) }.count
            formatter.minimumIntegerDigits = integer.filter { $0 == "0" }.count
            number = formatter.string(from: NSNumber(value: value)) ?? general(value)
        }
        return String(prefix.map(\.character)) + number + String(suffix.map(\.character))
    }
}
