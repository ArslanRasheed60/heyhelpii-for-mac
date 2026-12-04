import AppKit
import SwiftUI

/// `HomeSpaceCoworkTurnFooter { duration, finishedAt, copyText, debugCostText }`: the turn's length and finish time in
/// tertiary 11 with tabular digits, a copy button (`doc.on.doc`, a tick for 1.4 s), and an optional cost line. The Home
/// window's conversation and the notch's full report both end a turn with it.
public struct HomeSpaceCoworkTurnFooter: View {
    public static let copiedSeconds = 1.4

    let durationText: String?
    let finishedAt: Date?
    let copyText: String
    let calendar: Calendar
    let debugCostText: String?
    let onCopy: () -> Void

    @ViewState private var didCopy = false

    public init(durationText: String?, finishedAt: Date?, copyText: String, calendar: Calendar = .current, debugCostText: String? = nil, onCopy: @escaping () -> Void = {}) {
        self.durationText = durationText
        self.finishedAt = finishedAt
        self.copyText = copyText
        self.calendar = calendar
        self.debugCostText = debugCostText
        self.onCopy = onCopy
    }

    /// The length, then the finish time (short), joined by " · ".
    public static func summary(durationText: String?, finishedAt: Date?, calendar: Calendar) -> String {
        var parts: [String] = []
        if let durationText { parts.append(durationText) }
        if let finishedAt {
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            parts.append(finishedAt.formatted(style))
        }
        return parts.joined(separator: " · ")
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(Self.summary(durationText: durationText, finishedAt: finishedAt, calendar: calendar))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(HomeSpaceWindowTheme.tertiaryText)
                    .textSelection(.enabled)
                Button(action: copy) {
                    Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(HomeSpaceWindowTheme.secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let debugCostText {
                Text(debugCostText).font(.system(size: 11)).foregroundStyle(HomeSpaceWindowTheme.tertiaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copyText, forType: .string)
        onCopy()
        didCopy = true
        Task {
            try? await Task.sleep(nanoseconds: UInt64(Self.copiedSeconds * 1_000_000_000))
            didCopy = false
        }
    }
}
