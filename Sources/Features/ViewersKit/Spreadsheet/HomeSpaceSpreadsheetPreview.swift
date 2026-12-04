import AppKit
import HelpiiDesign
import SwiftUI

@MainActor
public final class SpreadsheetViewerState: ObservableObject {
    @Published public var selectedSheetIndex: Int
    @Published public var summary = SpreadsheetSelectionSummary()

    public init(workbook: SpreadsheetWorkbook) {
        selectedSheetIndex = Self.initialIndex(workbook)
    }

    public static func initialIndex(_ workbook: SpreadsheetWorkbook) -> Int {
        max(0, min(workbook.initialSheetIndex, workbook.sheets.count - 1))
    }
}

struct SpreadsheetGridRepresentable: NSViewRepresentable {
    var sheet: SpreadsheetSheet
    var identity: String
    var onSelectionChange: (SpreadsheetSelectionSummary) -> Void
    var onOpenHyperlink: (String) -> Void

    func makeNSView(context: Context) -> SpreadsheetGridView { SpreadsheetGridView(frame: .zero) }

    func updateNSView(_ view: SpreadsheetGridView, context: Context) {
        view.onSelectionChange = { summary in
            DispatchQueue.main.async { onSelectionChange(summary) }
        }
        view.onOpenHyperlink = onOpenHyperlink
        view.load(sheet: sheet, identity: identity)
    }
}

/// Always light, whatever the app's appearance.
public struct HomeSpaceSpreadsheetPreview: View {
    private enum Palette {
        static let dividers = Color(.sRGB, red: 0.882, green: 0.89, blue: 0.882)
        static let bottomBar = Color(.sRGB, red: 0.973, green: 0.976, blue: 0.98)
        static let formulaText = Color(.sRGB, red: 0.122, green: 0.122, blue: 0.122)
        static let statisticsText = Color(.sRGB, red: 0.267, green: 0.278, blue: 0.275)
        static let fx = Color(.sRGB, red: 0.459, green: 0.467, blue: 0.459)
        static let selectedTabFill = Color(.sRGB, red: 0.882, green: 0.914, blue: 0.969)
        static let selectedTabText = Color(.sRGB, red: 0.043, green: 0.341, blue: 0.816)
        static let link = Color(.sRGB, red: 0.067, green: 0.333, blue: 0.8)
    }

    public let workbook: SpreadsheetWorkbook
    public var workbookIdentity: String
    public var openURL: (URL) -> Void
    @StateObject private var state: SpreadsheetViewerState

    public init(
        workbook: SpreadsheetWorkbook,
        workbookIdentity: String,
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.workbook = workbook
        self.workbookIdentity = workbookIdentity
        self.openURL = openURL
        _state = StateObject(wrappedValue: SpreadsheetViewerState(workbook: workbook))
    }

    public var body: some View {
        VStack(spacing: 0) {
            formulaBar
            Palette.dividers.frame(height: 1)
            if workbook.sheets.indices.contains(state.selectedSheetIndex) {
                SpreadsheetGridRepresentable(
                    sheet: workbook.sheets[state.selectedSheetIndex],
                    identity: "\(workbookIdentity)#\(state.selectedSheetIndex)",
                    onSelectionChange: { state.summary = $0 },
                    onOpenHyperlink: open
                )
            }
            Palette.dividers.frame(height: 1)
            bottomBar
        }
        .background(Palette.bottomBar)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
        )
        .padding(10)
        .environment(\.colorScheme, .light)
    }

    /// Opens through `URL(string:)`.
    private func open(_ link: String) {
        if let url = URL(string: link) { openURL(url) }
    }

    private var formulaBar: some View {
        HStack(spacing: 0) {
            Text(state.summary.nameBoxText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.formulaText)
                .lineLimit(1)
                .frame(width: 64, alignment: .leading)
                .padding(.horizontal, 12)
            Palette.dividers.frame(width: 1, height: 18)
            Text("fx")
                .font(.system(size: 12.5, weight: .medium, design: .serif).italic())
                .foregroundStyle(Palette.fx)
                .padding(.horizontal, 10)
            Text(state.summary.formulaBarText.replacingOccurrences(of: "\n", with: " "))
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.formulaText)
                .lineLimit(1)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(state.summary.formulaBarText)
            if let link = state.summary.hyperlink {
                SpreadsheetLinkButton(link: link, action: { open(link) })
                    .padding(.trailing, 8)
            }
        }
        .frame(height: 32)
        .background(Color.white)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(workbook.sheets.indices, id: \.self) { index in
                        SpreadsheetSheetTab(
                            name: workbook.sheets[index].name,
                            isSelected: index == state.selectedSheetIndex,
                            action: { state.selectedSheetIndex = index }
                        )
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(maxWidth: .infinity)
            if let statistics = state.summary.statistics {
                Text(statistics)
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Palette.statisticsText)
                    .lineLimit(1)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.dividers, lineWidth: 1))
                    .padding(.trailing, 8)
            }
        }
        .frame(height: 38)
        .background(Palette.bottomBar)
    }
}

struct SpreadsheetLinkButton: View {
    var link: String
    var action: () -> Void
    @ViewState private var isHovered = false

    /// URL host, or `Open link`.
    static func label(for link: String) -> String {
        URL(string: link)?.host ?? "Open link"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.right.square").font(.system(size: 11, weight: .medium))
                Text(Self.label(for: link)).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(Color(.sRGB, red: 0.067, green: 0.333, blue: 0.8))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(.sRGB, red: 0.882, green: 0.914, blue: 0.969).opacity(isHovered ? 1 : 0.6))
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(URL(string: link)?.absoluteString ?? link)
    }
}

struct SpreadsheetSheetTab: View {
    var name: String
    var isSelected: Bool
    var action: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(name)
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(
                    isSelected
                        ? Color(.sRGB, red: 0.043, green: 0.341, blue: 0.816)
                        : Color(.sRGB, red: 0.267, green: 0.278, blue: 0.275)
                )
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(
                        isSelected
                            ? Color(.sRGB, red: 0.882, green: 0.914, blue: 0.969)
                            : (isHovered ? Color.black.opacity(0.05) : Color.clear)
                    )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
