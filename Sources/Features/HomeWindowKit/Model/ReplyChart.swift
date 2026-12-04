import Foundation

/// `HomeSpaceReplyChart { kind, title, caption, points }`, made from a code block labelled `chart`.
public struct HeyHelpiiReplyChart: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable { case bars, line }

    public struct Point: Equatable, Sendable {
        public var label: String
        public var value: Double
        public var valueText: String
        public var isHighlighted: Bool

        public init(label: String, value: Double, valueText: String, isHighlighted: Bool = false) {
            self.label = label
            self.value = value
            self.valueText = valueText
            self.isHighlighted = isHighlighted
        }
    }

    public var kind: Kind
    public var title: String?
    public var caption: String?
    public var points: [Point]

    public init(kind: Kind = .bars, title: String? = nil, caption: String? = nil, points: [Point]) {
        self.kind = kind
        self.title = title
        self.caption = caption
        self.points = points
    }

    public static let titleLimit = 60
    public static let captionLimit = 80
    public static let labelLimit = 24
    public static let valueTextLimit = 12
    public static let pointCounts = 2...12

    /// Each line is `key: value` (split at the first `: `, else at the last `:`). `title`, `caption` (or `unit`, which
    /// lands in the caption too) and `type` (a value starting with `line` draws a line, anything else bars) set the
    /// chart; any other line is a point when its value reads as a number. A value ending in `✓` or `*` is highlighted.
    /// Fewer than 2 or more than 12 points is no chart.
    public static func parse(lines: [String]) -> HeyHelpiiReplyChart? {
        var chart = HeyHelpiiReplyChart(points: [])
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, let separator = line.range(of: ": ") ?? line.range(of: ":", options: .backwards) else { continue }
            let key = line[..<separator.lowerBound].trimmingCharacters(in: .whitespaces)
            var value = line[separator.upperBound...].trimmingCharacters(in: .whitespaces)
            switch key.lowercased() {
            case "title":
                chart.title = value.isEmpty ? nil : String(value.prefix(titleLimit))
            case "caption", "unit":
                chart.caption = value.isEmpty ? nil : String(value.prefix(captionLimit))
            case "type":
                chart.kind = value.lowercased().hasPrefix("line") ? .line : .bars
            default:
                let isHighlighted = value.hasSuffix("✓") || value.hasSuffix("*")
                if isHighlighted { value = String(value.dropLast()).trimmingCharacters(in: .whitespaces) }
                guard !key.isEmpty, let number = number(value) else { continue }
                chart.points.append(Point(label: String(key.prefix(labelLimit)), value: number, valueText: String(value.prefix(valueTextLimit)), isHighlighted: isHighlighted))
            }
        }
        return pointCounts.contains(chart.points.count) ? chart : nil
    }

    /// Exact: lowercase, drop commas, keep only `0123456789.-kmb`, then a trailing `k`, `m` or `b` multiplies by a
    /// thousand, a million or a billion.
    public static func number(_ text: String) -> Double? {
        var digits = text.lowercased().replacingOccurrences(of: ",", with: "").filter { "0123456789.-kmb".contains($0) }
        var multiplier = 1.0
        if digits.hasSuffix("k") {
            multiplier = 1_000
            digits.removeLast()
        } else if digits.hasSuffix("m") {
            multiplier = 1_000_000
            digits.removeLast()
        } else if digits.hasSuffix("b") {
            multiplier = 1_000_000_000
            digits.removeLast()
        }
        guard let value = Double(digits), value.isFinite else { return nil }
        return value * multiplier
    }

    public var hasHighlight: Bool { points.contains(where: \.isHighlighted) }

    /// The largest value, never below 1e-06; 1 when there are no points.
    public var barScaleMaximum: Double { max(points.map(\.value).max() ?? 1, 1e-06) }

    /// The line chart's points that wear a large dot and their value: the highlighted ones and the last.
    public var emphasisedIndexes: Set<Int> {
        Set(points.indices.filter { points[$0].isHighlighted } + [points.count - 1])
    }

    /// Exact: the top of the line chart's scale, the first of 1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10 times the value's
    /// power of ten that clears the value by 8 percent.
    public static func niceMaximum(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let magnitude = pow(10, floor(log10(value)))
        for step in [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10] where step * magnitude >= value * 1.08 {
            return step * magnitude
        }
        return magnitude * 10
    }
}

/// `HomeSpaceReplyChartView`'s numbers.
public enum HomeSpaceReplyChartMetrics {
    public static let sectionSpacing: Double = 10
    public static let horizontalPadding: Double = 13
    public static let verticalPadding: Double = 12
    public static let cornerRadius: Double = 9
    public static let strokeWidth: Double = 1
    public static let headerSpacing: Double = 2
    public static let titleSize: Double = 13
    public static let captionSize: Double = 11.5
    /// The chart's blue, the same in light and dark.
    public static let accent: (red: Double, green: Double, blue: Double) = (0.25, 0.62, 1.0)

    public static let barRowSpacing: Double = 7
    public static let barColumnSpacing: Double = 9
    public static let barLabelSize: Double = 12
    public static let barLabelMaxWidth: Double = 160
    public static let barLabelFallbackWidth: Double = 40
    public static let barLabelExtraWidth: Double = 4
    public static let barValueSize: Double = 11.5
    public static let barValueMaxWidth: Double = 80
    public static let barValueFallbackWidth: Double = 30
    public static let barValueExtraWidth: Double = 6
    public static let barRowHeight: Double = 18
    public static let barHeight: Double = 14
    public static let barCornerRadius: Double = 4
    public static let barMinWidth: Double = 4
    public static let barValueSpacing: Double = 6
    public static let barPlainOpacity = 0.85
    public static let barDimmedOpacity = 0.35

    public static let lineHeight: Double = 150
    public static let lineWidth: Double = 2.2
    public static let areaTopOpacity = 0.28
    public static let areaBottomOpacity = 0.02
    public static let pointSize: Double = 22
    public static let emphasisedPointSize: Double = 52
    public static let annotationSpacing: Double = 4
    public static let annotationSize: Double = 11
    public static let axisLabelSize: Double = 10
    public static let gridOpacity = 0.18
    public static let yAxisDesiredCount = 3

    public static func columnWidth(widest: Double?, fallback: Double, extra: Double, limit: Double) -> Double {
        min(limit, (widest ?? fallback).rounded(.up) + extra)
    }

    /// The bar takes its share of what the value column leaves, never under 4 pt.
    public static func barWidth(available: Double, valueColumn: Double, value: Double, maximum: Double) -> Double {
        max(barMinWidth, (available - valueColumn) * (max(0, value) / maximum))
    }
}
