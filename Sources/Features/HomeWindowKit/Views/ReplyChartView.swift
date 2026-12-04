import AppKit
import Charts
import HelpiiDesign
import SwiftUI

struct HomeSpaceReplyChartView: View {
    typealias Metrics = HomeSpaceReplyChartMetrics

    var chart: HeyHelpiiReplyChart

    static let accent = Color(.sRGB, red: Metrics.accent.red, green: Metrics.accent.green, blue: Metrics.accent.blue, opacity: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
            if chart.title != nil || chart.caption != nil {
                VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
                    if let title = chart.title {
                        Text(title).font(.system(size: Metrics.titleSize, weight: .semibold)).foregroundStyle(WindowInk.primary)
                    }
                    if let caption = chart.caption {
                        Text(caption).font(.system(size: Metrics.captionSize)).foregroundStyle(WindowInk.secondary)
                    }
                }
            }
            switch chart.kind {
            case .bars: HomeSpaceReplyChartBars(chart: chart)
            case .line: HomeSpaceReplyChartLine(chart: chart)
            }
        }
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, Metrics.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous).fill(HomeSpaceWindowTheme.Token.surfaceD35L255.color))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous).stroke(HomeSpaceWindowTheme.Token.surfaceD65L214.color, lineWidth: Metrics.strokeWidth))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(chart.title ?? "Chart")
    }
}

/// One row per point, label, bar and value; the label and value columns are as wide as their widest text.
struct HomeSpaceReplyChartBars: View {
    typealias Metrics = HomeSpaceReplyChartMetrics

    var chart: HeyHelpiiReplyChart

    static func textWidth(_ text: String, size: Double) -> Double {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width
    }

    static func labelWidth(_ chart: HeyHelpiiReplyChart) -> Double {
        Metrics.columnWidth(widest: chart.points.map { textWidth($0.label, size: Metrics.barLabelSize) }.max(), fallback: Metrics.barLabelFallbackWidth,
                            extra: Metrics.barLabelExtraWidth, limit: Metrics.barLabelMaxWidth)
    }

    static func valueWidth(_ chart: HeyHelpiiReplyChart) -> Double {
        Metrics.columnWidth(widest: chart.points.map { textWidth($0.valueText, size: Metrics.barValueSize) }.max(), fallback: Metrics.barValueFallbackWidth,
                            extra: Metrics.barValueExtraWidth, limit: Metrics.barValueMaxWidth)
    }

    /// With no highlight every bar is the blue at 0.85; with one, the highlighted bars are the full blue and the rest a
    /// faint grey.
    static func barColor(_ point: HeyHelpiiReplyChart.Point, hasHighlight: Bool) -> Color {
        guard hasHighlight else { return HomeSpaceReplyChartView.accent.opacity(Metrics.barPlainOpacity) }
        return point.isHighlighted ? HomeSpaceReplyChartView.accent : WindowInk.secondary.opacity(Metrics.barDimmedOpacity)
    }

    var body: some View {
        let maximum = chart.barScaleMaximum
        let labelWidth = Self.labelWidth(chart)
        let valueWidth = Self.valueWidth(chart)
        let hasHighlight = chart.hasHighlight
        VStack(alignment: .leading, spacing: Metrics.barRowSpacing) {
            ForEach(Array(chart.points.enumerated()), id: \.offset) { _, point in
                HStack(spacing: Metrics.barColumnSpacing) {
                    Text(point.label)
                        .font(.system(size: Metrics.barLabelSize, weight: point.isHighlighted ? .semibold : .regular))
                        .foregroundStyle(point.isHighlighted ? WindowInk.primary : WindowInk.secondary)
                        .lineLimit(1)
                        .frame(width: labelWidth, alignment: .leading)
                    GeometryReader { proxy in
                        HStack(spacing: Metrics.barValueSpacing) {
                            RoundedRectangle(cornerRadius: Metrics.barCornerRadius, style: .continuous)
                                .fill(Self.barColor(point, hasHighlight: hasHighlight))
                                .frame(width: Metrics.barWidth(available: proxy.size.width, valueColumn: valueWidth, value: point.value, maximum: maximum), height: Metrics.barHeight)
                            Text(point.valueText)
                                .font(.system(size: Metrics.barValueSize, weight: .semibold))
                                .foregroundStyle(point.isHighlighted || !hasHighlight ? WindowInk.primary : WindowInk.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                    .frame(height: Metrics.barRowHeight)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(point.label): \(point.valueText)")
            }
        }
    }
}

/// A line with a soft fill under it and a dot on every point; the highlighted points and the last wear a larger dot and
/// their value.
struct HomeSpaceReplyChartLine: View {
    typealias Metrics = HomeSpaceReplyChartMetrics

    var chart: HeyHelpiiReplyChart

    var body: some View {
        let accent = HomeSpaceReplyChartView.accent
        let emphasised = chart.emphasisedIndexes
        let top = HeyHelpiiReplyChart.niceMaximum(chart.points.map(\.value).max() ?? 0)
        Chart {
            ForEach(Array(chart.points.enumerated()), id: \.offset) { index, point in
                AreaMark(x: .value("Label", point.label), y: .value("Value", point.value))
                    .foregroundStyle(LinearGradient(colors: [accent.opacity(Metrics.areaTopOpacity), accent.opacity(Metrics.areaBottomOpacity)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Label", point.label), y: .value("Value", point.value))
                    .foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: Metrics.lineWidth, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Label", point.label), y: .value("Value", point.value))
                    .foregroundStyle(accent)
                    .symbolSize(emphasised.contains(index) ? Metrics.emphasisedPointSize : Metrics.pointSize)
                    .annotation(position: .top, spacing: Metrics.annotationSpacing) {
                        if emphasised.contains(index) {
                            Text(point.valueText)
                                .font(.system(size: Metrics.annotationSize, weight: .semibold))
                                .foregroundStyle(WindowInk.primary)
                        }
                    }
            }
        }
        .chartXAxis {
            AxisMarks { _ in
                AxisValueLabel()
                    .font(.system(size: Metrics.axisLabelSize))
                    .foregroundStyle(WindowInk.secondary)
            }
        }
        .chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: Metrics.yAxisDesiredCount)) { _ in
                AxisGridLine().foregroundStyle(WindowInk.secondary.opacity(Metrics.gridOpacity))
                AxisValueLabel()
                    .font(.system(size: Metrics.axisLabelSize))
                    .foregroundStyle(WindowInk.secondary)
            }
        }
        .frame(height: Metrics.lineHeight)
    }
}
