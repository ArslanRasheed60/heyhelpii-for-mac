import Foundation

/// Per-character pen weights and backlog speed.
public enum InkPenTiming {
    public static let epsilon = 0.001          // throughout
    public static let minStep = 1e-06

    // Rates, weighted characters per second.
    public static let titleRate = 24.0
    public static let pageNameRate = 24.0
    public static let cellRate = 80.0
    public static let itemRate = 48.0
    public static let detailRate = 86.4

    /// Block text rate by kind.
    public static func blockRate(_ kind: InkDocument.Kind) -> Double {
        switch kind {
        case .heading, .answer: 31.2
        case .paragraph, .quote: 62.4
        case .code, .letter: 115.2
        default: 48
        }
    }

    public static let leadIn = 0.35
    public static let blockGap = 0.3
    public static let landWindow = 0.45
    public static let farJump = 0.8  // The hop to a distant block in an edit
    public static let valueChangeGap = 0.45  // A changed big or value
    public static let tailExtension = 0.6
    public static let fadeSpeedCap = 1.6
    public static let continuingEditLimit = 600.0

    /// Weight of a character. Space 0.8, ordinary 1, markers 0..
    public static func weight(_ character: Character) -> Double {
        if InkInlineMarker.all.contains(character) { return 0 }
        return character == " " ? 0.8 : 1
    }

    /// Extra weight after a character.
    public static func pause(after character: Character, next: Character?, previous: Character?) -> Double {
        switch character {
        case ",", ";", ":":
            return 3.5
        case ".":
            if let previous, let next, previous.isNumber, next.isNumber { return 0 }
            if next == "." || previous == "." { return 0 }
            return 6
        case "!", "?", "\u{2026}":
            return 6
        case "\u{2014}", "\u{2013}":
            return 2.5
        case "\n":
            return 4
        default:
            return 0
        }
    }

    /// Total weighted characters in `text`.
    public static func weightedLength(_ text: String) -> Double {
        cumulativeWeights(text).last ?? 0
    }

    /// Cumulative weight before each character, then the total.
    public static func cumulativeWeights(_ text: String) -> [Double] {
        let characters = Array(text)
        var cumulative = [0.0]
        cumulative.reserveCapacity(characters.count + 1)
        var total = 0.0
        for index in characters.indices {
            total += weight(characters[index])
            total += pause(after: characters[index],
                           next: index + 1 < characters.count ? characters[index + 1] : nil,
                           previous: index > 0 ? characters[index - 1] : nil)
            cumulative.append(total)
        }
        return cumulative
    }

    /// How many characters show at `fraction` of the writing window.
    public static func charactersWritten(_ text: String, fraction: Double) -> Int {
        if fraction >= 1 { return text.count }
        if fraction <= 0 { return 0 }
        let cumulative = cumulativeWeights(text)
        guard let total = cumulative.last, total > 0 else { return text.count }
        let target = fraction * total
        // The character being written counts as shown.
        for index in 1..<cumulative.count where cumulative[index] > target {
            return index
        }
        return text.count
    }

    public static func backlogSpeed(backlog: Double, pending: Double) -> Double {
        let backlogScale = max(0, backlog - 4) / 6 + 1
        var compressed = pending
        if pending > 12 {
            compressed = log((pending - 12) / 8 + 1) * 8 + 12
        }
        let compressionRatio = compressed > 0 ? pending / compressed : 1
        return min(2.5, max(1, backlogScale, compressionRatio))
    }

    /// Compression of a span over 1.5 s.
    public static func spanSpeed(_ span: Double) -> Double {
        guard span > 1.5 else { return 1 }
        let compressed = log(span - 1.5 + 1) + 1.5
        return min(2.5, max(1, span / compressed))
    }

    /// Characters per time for `min(0.8, max(0.3, chars/90))`: seconds to strike a whole line.
    public static func strikeDuration(characters: Int) -> Double {
        min(0.8, max(0.3, Double(characters) / 90))
    }

    /// `min(1, n/6 + 0.3) * 0.3`: seconds to strike a word on an edit.
    public static func wordStrikeDuration(characters: Int) -> Double {
        min(1, Double(characters) / 6 + 0.3) * 0.3
    }

    public static func lineSimilarity(_ first: String, _ second: String) -> Double {
        if first == second { return 1 }
        let left = Set(lineTokens(first))
        let right = Set(lineTokens(second))
        if left.isEmpty, right.isEmpty { return 0 }
        let union = left.union(right).count
        return union == 0 ? 0 : Double(left.intersection(right).count) / Double(union)
    }

    /// Lowercased, split on spaces, markers removed.
    public static func lineTokens(_ text: String) -> [String] {
        InkInlineMarker.strip(text).lowercased().split(separator: " ").map(String.init)
    }

    /// Lines are the same line when the similarity is over 0.5..
    public static func isSameLine(_ first: String, _ second: String) -> Bool {
        lineSimilarity(first, second) > 0.5
    }
}
