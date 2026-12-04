import Foundation

/// Plain RGBA so this layer stays free of SwiftUI.
public struct AnswerColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var opacity: Double

    public init(_ red: Double, _ green: Double, _ blue: Double, opacity: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.opacity = opacity
    }

    public static let clear = AnswerColor(0, 0, 0, opacity: 0)
    public static func ink(_ opacity: Double) -> AnswerColor { AnswerColor(0.17, 0.15, 0.13, opacity: opacity) }
}

extension HelpiiAnswer.Number {
    /// Trend mark of a changed number. Argument order and corrected worse colors.
    public struct Move: Equatable, Sendable {
        public var word: String?
        public var arrow: AnswerColor
        public var pill: AnswerColor
        public var wordColor: AnswerColor
    }

    public var move: Move {
        guard let was else { return Move(word: nil, arrow: .clear, pill: .clear, wordColor: .clear) }
        if value == was { return Move(word: "same", arrow: .ink(0.4), pill: .ink(0.07), wordColor: .ink(0.55)) }
        let neutral = Move(word: nil, arrow: .ink(0.55), pill: .clear, wordColor: .clear)
        guard let better, let now = Self.numeric(value), let before = Self.numeric(was), now != before else { return neutral }
        if (better == "higher") == (before < now) {
            return Move(word: "better", arrow: AnswerColor(0.12, 0.62, 0.29), pill: AnswerColor(0.84, 0.94, 0.86), wordColor: AnswerColor(0.08, 0.48, 0.22))
        }
        return Move(word: "worse", arrow: AnswerColor(0.76, 0.25, 0.05), pill: AnswerColor(0.99, 0.89, 0.83), wordColor: AnswerColor(0.71, 0.25, 0.05))
    }

    /// Lowercase, keep digits, `.` and `-`; suffix k and m multiply.
    public static func numeric(_ text: String) -> Double? {
        let lowered = JobText.trimmed(text).lowercased()
        let kept = lowered.filter { $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }
        guard let value = Double(kept) else { return nil }
        if lowered.hasSuffix("k") { return value * 1000 }
        if lowered.hasSuffix("m") { return value * 1_000_000 }
        return value
    }

    /// `value / of`, clamped to 0...1.
    public var progressFraction: Double? {
        guard let of, let value = Self.numeric(value), let total = Self.numeric(of), total != 0 else { return nil }
        return min(max(value / total, 0), 1)
    }

    public var progressCaption: String? {
        of.map { "of \($0)" }
    }
}

extension HelpiiAnswer {
    /// `Checked ... · next check ...`, only for quiet or changes answers. The app supplies both.
    public func whenLine(checkedAt: Date?, nextCheckAt: Date?, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard quiet == true || numbersLook == .changes else { return "" }
        var parts: [String] = []
        if let checkedAt { parts.append("Checked " + Self.whenText(checkedAt, now: now, calendar: calendar, locale: locale)) }
        if let nextCheckAt, nextCheckAt > now { parts.append("next check " + Self.whenText(nextCheckAt, now: now, calendar: calendar, locale: locale)) }
        let joined = parts.joined(separator: " · ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    public static func whenText(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
        time.timeZone = calendar.timeZone
        let clock = date.formatted(time)
        if calendar.isDate(date, inSameDayAs: now) { return "at \(clock)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "tomorrow \(clock)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "yesterday \(clock)" }
        var style = Date.FormatStyle(locale: locale, calendar: calendar)
        style.timeZone = calendar.timeZone
        if abs(date.timeIntervalSince(now)) >= 518_400 {
            return date.formatted(style.month(.abbreviated).day())
        }
        return "\(date.formatted(style.weekday(.wide))) \(clock)"
    }
}

/// Voice tool `show_result`: validation, result strings and per-turn tallies.
public struct ShowResultTally: Equatable, Sendable {
    public var cardsShownThisTurn: Set<String> = []
    public var cardBlocksShownThisTurn = 0
    public var cardErrorsThisTurn = 0

    public init() {}

    public struct Outcome: Equatable, Sendable {
        public var status: String
        public var message: String?
        public var threadID: String?
        public var answer: HelpiiAnswer?

        public var json: String {
            let value: JobToolValue = message.map { .object(["status": .string(status), "message": .string($0)]) } ?? .object(["status": .string(status)])
            return value.jsonText
        }
    }

    public mutating func handle(argumentsJSON: String, idKey: String = "codexThreadId", jobJustReturned: (String) -> Bool) -> Outcome {
        let dictionary = JobText.jsonObject(argumentsJSON) as? [String: Any]
        guard let id = JobText.nonEmpty(dictionary?[idKey] as? String) else {
            return Outcome(status: "error", message: "Pass the job's \(idKey) to show_result.")
        }
        guard let answer = HelpiiAnswerParser.parse(argumentsJSON) else {
            cardErrorsThisTurn += 1
            return Outcome(status: "error", message: "This card is missing its outcome line.")
        }
        guard jobJustReturned(id) else {
            cardErrorsThisTurn += 1
            return Outcome(status: "error", message: "No job with that \(idKey) has just returned.")
        }
        cardsShownThisTurn.insert(id)
        cardBlocksShownThisTurn += answer.blocks.count
        return Outcome(status: "shown", threadID: id, answer: answer)
    }
}
