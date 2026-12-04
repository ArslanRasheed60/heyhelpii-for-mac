import Foundation

/// A display number parsed from free text.
public struct InkNumber: Sendable, Equatable, Hashable {
    public var value: Double
    public var prefix: String
    public var suffix: String
    public var decimals: Int
    public var usesGrouping: Bool
    public var scale: Double
    public var showsPlus: Bool

    public static let maximumInputLength = 40

    private static let regex = try! NSRegularExpression(pattern: #"^([+-]?)([^\d+\-.]{0,4}?)([+-]?)(\d[\d,]*(?:\.\d+)?|\.\d+)(.*)$"#)

    public init?(_ text: String) {
        let normalized = text.inkTrimmedWhitespace
            .replacingOccurrences(of: "\u{2212}", with: "-")
            .replacingOccurrences(of: "\u{2013}", with: "-")
        guard !normalized.isEmpty, normalized.count < Self.maximumInputLength + 1,
              let match = Self.regex.firstMatch(in: normalized, range: normalized.inkFullNSRange) else { return nil }
        func group(_ index: Int) -> String {
            Range(match.range(at: index), in: normalized).map { String(normalized[$0]) } ?? ""
        }
        let leadingSign = group(1)
        let currency = group(2)
        let innerSign = group(3)
        let digits = group(4)
        let rest = group(5)
        let sign = leadingSign.isEmpty ? innerSign : leadingSign

        let bare = digits.replacingOccurrences(of: ",", with: "")
        guard let magnitude = Double(bare) else { return nil }

        var scale = 1.0
        let lowered = rest.inkTrimmedWhitespace.lowercased()
        let firstWord = lowered.prefix(while: { $0.isLetter })
        switch firstWord {
        case "k": scale = 1e3
        case "m": scale = 1e6
        case "b", "bn": scale = 1e9
        default: break
        }

        self.value = (sign == "-" ? -magnitude : magnitude) * scale
        self.prefix = currency
        self.suffix = rest
        self.decimals = digits.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        self.usesGrouping = digits.contains(",")
        self.scale = scale
        self.showsPlus = sign == "+"
    }

    /// En_US_POSIX digits, grouping `,` size 3, fixed fraction `decimals`. Scale is undone so `1.2k` writes as `1.2k`.
    public func formatted(_ displayed: Double? = nil) -> String {
        let shown = displayed ?? value
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = usesGrouping
        formatter.groupingSeparator = ","
        formatter.groupingSize = 3
        formatter.decimalSeparator = "."
        formatter.minimumFractionDigits = decimals
        formatter.maximumFractionDigits = decimals
        let magnitude = abs(shown) / scale
        let number = formatter.string(from: NSNumber(value: magnitude)) ?? String(magnitude)
        let sign = shown < 0 ? "-" : (showsPlus ? "+" : "")
        return sign + prefix + number + suffix
    }

    /// Change easing `1-(1-t)^3`.
    public static func changeEasing(_ t: Double) -> Double {
        1 - pow(1 - min(1, max(0, t)), 3)
    }
}

/// Values over time.
public struct InkSeries: Sendable, Equatable {
    public var values: [Double]
    public var numbers: [InkNumber]

    public init(_ text: String) {
        let stripped = text.filter { !"[]()".contains($0) }
        let tokens = stripped
            .replacingOccurrences(of: ", ", with: " ")
            .split(whereSeparator: { $0 == " " || $0 == "," || $0 == "|" || $0 == ";" || $0 == "\t" })
        numbers = tokens.compactMap { InkNumber(String($0)) }
        values = numbers.map(\.value)
    }

    /// Change between two readings: how many points were added at the end and how far the window slid.
    public struct Change: Sendable, Equatable {
        public var added: Int
        public var slid: Int
    }

    public static func change(from old: [Double], to new: [Double]) -> Change {
        guard !old.isEmpty else { return Change(added: new.count, slid: 0) }
        guard old != new else { return Change(added: 0, slid: 0) }
        for slid in 0...old.count {
            let kept = old[slid...]
            if new.count >= kept.count, Array(new.prefix(kept.count)) == Array(kept) {
                return Change(added: new.count - kept.count, slid: slid)
            }
        }
        return Change(added: new.count, slid: old.count)
    }
}

/// Anything unlisted, including empty, is `off`.
public enum InkStatusState: String, Sendable, Equatable, CaseIterable {
    case ok, watch, bad, off

    private static let okWords: Set<String> = ["ok", "okay", "good", "green", "up", "fine", "healthy", "on", "live", "clear", "pass", "passing", "done", "yes", "ready", "paid", "on track", "ontrack", "won", "great", "steady", "normal"]
    private static let watchWords: Set<String> = ["watch", "warn", "warning", "amber", "yellow", "orange", "slow", "pending", "risk", "at risk", "caution", "degraded", "soon", "waiting", "needs", "needs you", "close", "behind", "check", "maybe"]
    private static let badWords: Set<String> = ["bad", "red", "fail", "failing", "failed", "error", "overdue", "broken", "blocked", "critical", "alert", "down", "no", "lost", "missed", "stopped", "off track", "urgent"]

    public init(word: String) {
        let lowered = word.inkTrimmedWhitespace.lowercased()
        if Self.okWords.contains(lowered) { self = .ok }
        else if Self.watchWords.contains(lowered) { self = .watch }
        else if Self.badWords.contains(lowered) { self = .bad }
        else { self = .off }
    }

    public var displayWord: String {
        switch self {
        case .ok: "OK"
        case .watch: "WATCH"
        case .bad: "DOWN"
        case .off: "OFF"
        }
    }
}

public struct InkProgress: Sendable, Equatable {
    public var fraction: Double?
    public var display: String

    public init(block: InkDocument.Block) {
        let value = block.attribute("value", "progress", "percent", "done") ?? ""
        let total = block.attribute("of", "total", "target")
        self.init(value: value, total: total)
    }

    public init(value rawValue: String, total rawTotal: String? = nil) {
        let value = rawValue.inkTrimmedWhitespace
        display = value
        fraction = nil
        if let rawTotal, let of = InkNumber(rawTotal), let done = InkNumber(value), of.value != 0 {
            fraction = done.value / of.value
            display = "\(done.formatted()) / \(of.formatted())"
        } else if let slash = value.firstIndex(of: "/") {
            let left = InkNumber(String(value[..<slash]))
            let right = InkNumber(String(value[value.index(after: slash)...]))
            if let left, let right, right.value != 0 { fraction = left.value / right.value }
        } else if value.hasSuffix("%"), let number = InkNumber(value) {
            fraction = number.value / 100
        } else if let number = InkNumber(value) {
            // Over 1 is a percent.
            fraction = number.value > 1 ? number.value / 100 : number.value
        }
        if let current = fraction { fraction = min(1, max(0, current)) }
    }
}

public enum InkStreakDay: String, Sendable, Equatable, CaseIterable {
    case done, missed, skipped, today, upcoming

    private static let doneWords: Set<String> = ["done", "yes", "y", "x", "\u{2713}", "1", "hit", "did"]
    private static let missedWords: Set<String> = ["missed", "miss", "no", "n", "0"]
    private static let skippedWords: Set<String> = ["skip", "skipped", "rest", "off", "-"]
    private static let todayWords: Set<String> = ["today", "now", "?"]
    private static let upcomingWords: Set<String> = ["upcoming", "later", "_"]

    public init?(word: String) {
        let lowered = word.inkTrimmedWhitespace.lowercased()
        if Self.doneWords.contains(lowered) { self = .done }
        else if Self.missedWords.contains(lowered) { self = .missed }
        else if Self.skippedWords.contains(lowered) { self = .skipped }
        else if Self.todayWords.contains(lowered) { self = .today }
        else if Self.upcomingWords.contains(lowered) { self = .upcoming }
        else { return nil }
    }

    public init?(character: Character) {
        switch character {
        case "x", "X", "\u{2713}", "\u{2714}", "1", "y", "Y", "\u{25CF}", "#", "*", "\u{25A0}", "\u{2588}", "+", "v", "V", "\u{2611}": self = .done
        case ".", "0", "n", "N", "\u{2717}", "\u{00D7}", "o", "O": self = .missed
        case "-", "r", "R", "/": self = .skipped
        case "?", "T": self = .today
        case "_": self = .upcoming
        default: return nil
        }
    }

    /// `days` or `marks` text: words when spaced or comma-separated, else one character per day.
    public static func parse(_ text: String) -> [InkStreakDay] {
        let trimmed = text.inkTrimmedWhitespace
        if trimmed.contains(" ") || trimmed.contains(",") {
            return trimmed.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { InkStreakDay(word: String($0)) }
        }
        if let whole = InkStreakDay(word: trimmed), trimmed.count > 1 { return [whole] }
        return trimmed.compactMap { InkStreakDay(character: $0) }
    }
}

/// The 32 formats, en_US_POSIX, current zone.
public enum InkDates {
    static let formats = [
        "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd h:mm a",
        "yyyy-MM-dd", "MMM d, yyyy h:mm a", "MMM d, yyyy HH:mm", "MMM d yyyy h:mm a", "MMM d, yyyy", "MMM d yyyy",
        "MMMM d, yyyy h:mm a", "MMMM d, yyyy", "d MMM yyyy", "d MMMM yyyy", "yyyy-MM-dd h a", "MMM d, yyyy h a",
        "MMM d, h:mm a", "MMM d h:mm a", "MMM d, HH:mm", "MMM d HH:mm", "MMMM d, h:mm a", "MMMM d h:mm a", "MMMM d HH:mm",
        "MMM d, h a", "MMM d h a", "MMMM d, h a", "MMMM d h a", "MMM d", "MMMM d", "d MMM", "d MMMM",
    ]

    public static let pastLimit: TimeInterval = -5_184_000

    private static let meridiemRegex = try! NSRegularExpression(pattern: #"(\d)\s*([ap])\.?m\.?\b"#, options: [.caseInsensitive])
    private static let weekdayRegex = try! NSRegularExpression(pattern: #"^(?:mon|monday|tue|tues|tuesday|wed|wednesday|thu|thur|thurs|thursday|fri|friday|sat|saturday|sun|sunday)\b,?\s*"#, options: [.caseInsensitive])

    /// Parses a date. A date with no year takes the current year and moves a year forward when it
    /// is over 60 days in the past.
    public static func parse(_ text: String, now: Date, calendar: Calendar = .current) -> Date? {
        var normalized = text.inkTrimmedWhitespace
        guard !normalized.isEmpty else { return nil }
        normalized = weekdayRegex.stringByReplacingMatches(in: normalized, range: normalized.inkFullNSRange, withTemplate: "")
        normalized = meridiemRegex.stringByReplacingMatches(in: normalized, range: normalized.inkFullNSRange, withTemplate: "$1 $2M")
        for (from, to) in [(" am", " AM"), (" pm", " PM"), (" aM", " AM"), (" pM", " PM")] {
            normalized = normalized.replacingOccurrences(of: from, with: to)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.defaultDate = nil
        formatter.isLenient = false
        for format in formats {
            formatter.dateFormat = format
            guard let parsed = formatter.date(from: normalized) else { continue }
            guard !format.contains("yyyy") else { return parsed }
            var components = calendar.dateComponents([.month, .day, .hour, .minute], from: parsed)
            components.year = calendar.component(.year, from: now)
            guard var dated = calendar.date(from: components) else { return parsed }
            if dated.timeIntervalSince(now) < pastLimit, let next = calendar.date(byAdding: .year, value: 1, to: dated) {
                dated = next
            }
            return dated
        }
        return nil
    }
}

/// What a countdown shows.
public struct InkRemaining: Sendable, Equatable {
    public var big: String
    public var unit: String
    public var isPast: Bool
    public var isClose: Bool

    public init(to target: Date, now: Date, calendar: Calendar = .current) {
        let interval = target.timeIntervalSince(now)
        isPast = interval < 0
        isClose = !isPast && interval < 86_400
        if interval >= 0 {
            if interval < 3_600 {
                let minutes = Int((interval / 60).rounded(.up))
                big = String(minutes)
                unit = minutes == 1 ? "min" : "mins"
            } else if interval < 86_400 {
                let hours = Int((interval / 3_600).rounded(.up))
                big = String(hours)
                unit = hours == 1 ? "hour" : "hours"
            } else {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: target)).day ?? 0
                big = String(days)
                unit = days == 1 ? "day" : "days"
            }
        } else {
            let ago = -interval
            if ago < 3_600 {
                big = String(Int(ago / 60))
                unit = "min ago"
            } else if ago < 86_400 {
                let hours = Int(ago / 3_600)
                big = String(hours)
                unit = hours == 1 ? "hour ago" : "hours ago"
            } else {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: target), to: calendar.startOfDay(for: now)).day ?? 0
                big = String(days)
                unit = days == 1 ? "day ago" : "days ago"
            }
        }
    }
}

/// Stages from `steps`/`stages`/`values` or items, split on `>`, `|`, `;`, `, `.
public struct InkPipeline: Sendable, Equatable {
    public struct Stage: Sendable, Equatable {
        public var name: String
        public var value: String?
        public var mark: InkDocument.Mark?
    }

    public var stages: [Stage]

    public init(block: InkDocument.Block) {
        if !block.items.isEmpty {
            stages = block.items.map { Stage(name: $0.text, value: $0.detail, mark: $0.mark) }
            return
        }
        let source = block.attribute("steps", "stages", "values") ?? ""
        let normalized = source
            .replacingOccurrences(of: ", ", with: ">")
            .replacingOccurrences(of: "|", with: ">")
            .replacingOccurrences(of: ";", with: ">")
        stages = normalized.split(separator: ">").map { part in
            let text = String(part).inkTrimmedWhitespace
            if let colon = text.range(of: ":") {
                return Stage(name: String(text[..<colon.lowerBound]).inkTrimmedWhitespace,
                             value: String(text[colon.upperBound...]).inkTrimmedWhitespace, mark: nil)
            }
            return Stage(name: text, value: nil, mark: nil)
        }.filter { !$0.name.isEmpty }
    }
}

/// `run`, `n`, `number`, `edition`; `at`, `next`, `date`; `note` in extras.
public struct InkRunLine: Sendable, Equatable {
    public var number: Int?
    public var at: String?
    public var next: String?
    public var note: String?
    public var extras: [String: String]

    public init(block: InkDocument.Block) {
        let raw = block.attribute("run", "n", "number", "edition")
        number = raw.flatMap { InkNumber($0).map { Int($0.value) } }
        at = block.attribute("at", "date")
        next = block.attribute("next")
        note = block.attribute("note")
        var rest = block.attributes.filter { !$0.key.hasPrefix("_") }
        for key in ["run", "n", "number", "edition", "at", "date", "next", "note"] { rest[key] = nil }
        extras = rest
    }

    /// Display form `EEE MMM d`.
    public static func displayDate(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE MMM d"
        return formatter.string(from: date)
    }
}

/// `HelpiiInkDayLabel{weekday, month, day, caption}` for a `:::day` tile.
public struct InkDayLabel: Sendable, Equatable {
    public var weekday: String?
    public var month: String?
    public var day: String?
    public var caption: String?

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sun", "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat"]
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"]

    public init(label: String) {
        var rest: [String] = []
        for token in label.split(separator: " ") {
            let bare = token.trimmingCharacters(in: CharacterSet(charactersIn: ",.")).lowercased()
            if weekday == nil, Self.weekdays.contains(bare) {
                weekday = String(bare.prefix(3)).uppercased()
            } else if month == nil, Self.months.contains(bare) {
                month = String(bare.prefix(3)).capitalized
            } else if day == nil, let number = Int(bare.trimmingCharacters(in: .letters)), (1...31).contains(number) {
                day = String(number)
            } else {
                rest.append(String(token))
            }
        }
        caption = rest.isEmpty ? nil : rest.joined(separator: " ")
    }
}
