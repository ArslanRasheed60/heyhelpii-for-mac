import Foundation

enum InkTables {
    static func block(lines: [String]) -> InkDocument.Block {
        let rows = lines.map(splitRow).filter { !isSeparator($0) }
        guard let header = rows.first else { return InkDocument.Block(kind: .table) }
        let columns = header.map(InkInline.clean)
        let items = rows.dropFirst().prefix(InkDocumentLimits.maxTableRows).map(item)
        return InkDocument.Block(kind: .table, items: Array(items), columns: columns)
    }

    static func splitRow(_ line: String) -> [String] {
        var row = line.inkTrimmedWhitespace
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|") { row.removeLast() }
        return row.components(separatedBy: "|").map(\.inkTrimmedWhitespace)
    }

    /// A row of only dashes, colons and spaces.
    static func isSeparator(_ cells: [String]) -> Bool {
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let bare = cell.replacingOccurrences(of: " ", with: "")
            return !bare.isEmpty && bare.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    private static func item(cells rawCells: [String]) -> InkDocument.Item {
        var cells = rawCells
        var mark: InkDocument.Mark?
        // The row's mark: strip it from whichever cell carries it, last first.
        if let last = cells.indices.last {
            let stripped = InkListItems.strippingTrailingMarks(cells[last])
            if stripped.mark != nil {
                mark = stripped.mark
                cells[last] = stripped.text.inkTrimmedWhitespace
            }
        }
        if mark == nil {
            for index in cells.indices {
                let stripped = InkListItems.strippingTrailingMarks(cells[index])
                if stripped.mark != nil {
                    mark = stripped.mark
                    cells[index] = stripped.text.inkTrimmedWhitespace
                    break
                }
            }
        }
        // `**cell**` as the whole first cell, or a star, flags the pick.
        if let first = cells.first {
            let isWhollyBold = first.hasPrefix("**") && first.hasSuffix("**") && first.count > 4
            if mark == nil, isWhollyBold || first.contains("\u{2605}") { mark = .pick }
        }
        // `~~cell~~` strikes the row.
        if mark == nil, cells.contains(where: { $0.hasPrefix("~~") && $0.hasSuffix("~~") && $0.count > 4 }) {
            mark = .gone
        }
        let cleaned = cells.map(InkInline.clean)
        return InkDocument.Item(text: cleaned.joined(separator: " \u{00B7} "), cells: cleaned, mark: mark)
    }
}
