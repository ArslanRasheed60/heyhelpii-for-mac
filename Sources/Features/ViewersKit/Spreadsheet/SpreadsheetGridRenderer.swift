import AppKit
import HelpiiDesign

/// Fonts and text attributes.
final class SpreadsheetTextAttributes {
    private var fonts: [String: NSFont] = [:]

    func font(for style: SpreadsheetCellStyle) -> NSFont {
        let key = "\(style.fontSize)|\(style.isBold)|\(style.isItalic)"
        if let cached = fonts[key] { return cached }
        var font = NSFont.systemFont(ofSize: style.fontSize, weight: style.isBold ? .semibold : .regular)
        if style.isItalic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        fonts[key] = font
        return font
    }

    func attributes(for style: SpreadsheetCellStyle, hasHyperlink: Bool, wrapping: Bool) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 1
        paragraph.alignment = switch style.horizontalAlignment {
        case .center: .center
        case .right: .right
        default: .left
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(for: style),
            .foregroundColor: (style.textColor?.nsColor)
                ?? (hasHyperlink ? SpreadsheetPalette.hyperlinkText : SpreadsheetPalette.cellText),
            .paragraphStyle: paragraph,
        ]
        if style.isUnderlined || hasHyperlink { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.isStruckThrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }
}

public struct AppKitSpreadsheetTextMeasure: SpreadsheetTextMeasuring {
    private let attributes = SpreadsheetTextAttributes()

    public init() {}

    public func wrappedHeight(of text: String, style: SpreadsheetCellStyle, width: CGFloat, maximumHeight: CGFloat) -> CGFloat {
        (text as NSString).boundingRect(
            with: NSSize(width: width, height: maximumHeight),
            options: .usesLineFragmentOrigin,
            attributes: attributes.attributes(for: style, hasHyperlink: false, wrapping: true)
        ).height
    }

    public func singleLineWidth(of text: String, style: SpreadsheetCellStyle) -> CGFloat {
        let single = text.replacingOccurrences(of: "\n", with: " ")
        return ceil((single as NSString).size(withAttributes: [.font: attributes.font(for: style)]).width)
    }
}

enum SpreadsheetPalette {
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
    static let background = rgb(1, 1, 1)
    static let gridLine = rgb(0.886, 0.89, 0.89)
    static let headerFill = rgb(0.973, 0.976, 0.98)
    static let headerText = rgb(0.267, 0.278, 0.275)
    static let headerSeparator = rgb(0.769, 0.78, 0.773)
    static let headerSelectedFill = rgb(0.827, 0.89, 0.992)
    static let headerSelectedText = rgb(0.016, 0.118, 0.286)
    static let headerWholeFill = rgb(0.043, 0.341, 0.816)
    static let selectionBorder = rgb(0.102, 0.451, 0.91)
    static let selectionFill = rgb(0.055, 0.396, 0.922, 0.09)
    static let frozenDivider = rgb(0.737, 0.757, 0.776)
    static let hyperlinkText = rgb(0.067, 0.333, 0.8)
    static let cellText = rgb(0.12, 0.12, 0.12)
}

/// Pure placement of a single line of cell text.
public enum SpreadsheetTextPlacement {
    public static func effectiveAlignment(
        _ alignment: SpreadsheetCellStyle.HorizontalAlignment,
        kind: SpreadsheetCell.Kind
    ) -> SpreadsheetCellStyle.HorizontalAlignment {
        guard alignment == .general else { return alignment }
        return switch kind {
        case .text: .left
        case .number: .right
        case .boolean, .error: .center
        }
    }

    public static func singleLineOrigin(
        rect: CGRect,
        textWidth: CGFloat,
        lineHeight: CGFloat,
        indent: CGFloat,
        horizontal: SpreadsheetCellStyle.HorizontalAlignment,
        vertical: SpreadsheetCellStyle.VerticalAlignment
    ) -> CGPoint {
        let x: CGFloat = switch horizontal {
        case .center: rect.midX - textWidth / 2
        case .right: rect.maxX - 4 - textWidth - indent
        default: rect.minX + 4 + indent
        }
        let y: CGFloat = switch vertical {
        case .top: rect.minY + 3
        case .center: rect.minY + (rect.height - lineHeight) / 2
        case .bottom: rect.maxY - 4 - lineHeight
        }
        return CGPoint(x: x, y: y.rounded())
    }

    public static func wrappedOrigin(
        rect: CGRect,
        measuredHeight: CGFloat,
        indent: CGFloat,
        vertical: SpreadsheetCellStyle.VerticalAlignment
    ) -> CGPoint {
        let y: CGFloat = switch vertical {
        case .top: rect.minY + 2
        case .center: rect.minY + max(2, (rect.height - measuredHeight) / 2)
        case .bottom: max(rect.minY + 2, rect.maxY - 3 - measuredHeight)
        }
        return CGPoint(x: rect.minX + 4 + indent, y: y)
    }

    /// Fill handle: 6 x 6 at `(maxX - 4, maxY - 4)` of the range rect.
    public static func fillHandle(rangeRect: CGRect) -> CGRect {
        CGRect(x: rangeRect.maxX - 4, y: rangeRect.maxY - 4, width: 6, height: 6)
    }
}

/// Draws panes. Coordinates are pane coordinates in a flipped view.
final class SpreadsheetGridRenderer {
    var layout: SpreadsheetGridLayout {
        didSet { mergeIndicesByRow = Self.mergeIndices(layout.sheet) }
    }
    var selection: SpreadsheetSelection?
    private let attributes = SpreadsheetTextAttributes()
    private var mergeIndicesByRow: [Int: [Int]]
    private var singleLineTextCache: [String: CGFloat] = [:]
    private var wrappedHeightCache: [String: CGFloat] = [:]

    init(layout: SpreadsheetGridLayout) {
        self.layout = layout
        mergeIndicesByRow = Self.mergeIndices(layout.sheet)
    }

    private static func mergeIndices(_ sheet: SpreadsheetSheet) -> [Int: [Int]] {
        var output: [Int: [Int]] = [:]
        for (index, merge) in sheet.mergedRanges.enumerated() {
            for row in merge.firstRow...merge.lastRow { output[row, default: []].append(index) }
        }
        return output
    }

    private func merge(row: Int, column: Int) -> SpreadsheetCellRange? {
        for index in mergeIndicesByRow[row] ?? [] {
            let merge = layout.sheet.mergedRanges[index]
            if (merge.firstColumn...merge.lastColumn).contains(column) { return merge }
        }
        return nil
    }

    // MARK: Pane

    func draw(pane: SpreadsheetPaneGeometry, dirtyRect: CGRect) {
        let bounds = CGRect(origin: .zero, size: pane.frame.size)
        SpreadsheetPalette.background.setFill()
        dirtyRect.fill()

        let cellArea = CGRect(
            x: pane.rowHeaderWidth,
            y: pane.columnHeaderHeight,
            width: max(0, bounds.width - pane.rowHeaderWidth),
            height: max(0, bounds.height - pane.columnHeaderHeight)
        )
        if let context = NSGraphicsContext.current, !pane.rowDomain.isEmpty, !pane.columnDomain.isEmpty {
            context.saveGraphicsState()
            NSBezierPath(rect: cellArea).setClip()
            drawGrid(pane: pane, cellArea: cellArea)
            context.restoreGraphicsState()
        }
        if pane.columnHeaderHeight > 0 { drawColumnHeaders(pane: pane, bounds: bounds) }
        if pane.rowHeaderWidth > 0 { drawRowHeaders(pane: pane, bounds: bounds) }
        drawFrozenDividers(pane: pane, bounds: bounds)
    }

    private func visibleColumns(pane: SpreadsheetPaneGeometry, cellArea: CGRect) -> Range<Int> {
        let low = SpreadsheetGridLayout.index(of: cellArea.minX - pane.cellOffset.x, offsets: layout.columnOffsets)
        let high = SpreadsheetGridLayout.index(of: cellArea.maxX - pane.cellOffset.x, offsets: layout.columnOffsets) + 1
        let lower = max(low, pane.columnDomain.lowerBound)
        return lower..<max(lower, min(high, pane.columnDomain.upperBound))
    }

    private func visibleRows(pane: SpreadsheetPaneGeometry, cellArea: CGRect) -> Range<Int> {
        let low = SpreadsheetGridLayout.index(of: cellArea.minY - pane.cellOffset.y, offsets: layout.rowOffsets)
        let high = SpreadsheetGridLayout.index(of: cellArea.maxY - pane.cellOffset.y, offsets: layout.rowOffsets) + 1
        let lower = max(low, pane.rowDomain.lowerBound)
        return lower..<max(lower, min(high, pane.rowDomain.upperBound))
    }

    private func rect(_ row: Int, _ column: Int, _ pane: SpreadsheetPaneGeometry) -> CGRect {
        layout.cellRect(row: row, column: column).offsetBy(dx: pane.cellOffset.x, dy: pane.cellOffset.y)
    }

    private func drawGrid(pane: SpreadsheetPaneGeometry, cellArea: CGRect) {
        let sheet = layout.sheet
        let columns = visibleColumns(pane: pane, cellArea: cellArea)
        let rows = visibleRows(pane: pane, cellArea: cellArea)
        let origin = pane.cellOffset

        if sheet.showsGridLines {
            let path = NSBezierPath()
            path.lineWidth = 1
            for column in columns where layout.columnWidths[column] > 0 {
                let x = origin.x + layout.columnOffsets[column + 1] - 0.5
                path.move(to: CGPoint(x: x, y: cellArea.minY))
                path.line(to: CGPoint(x: x, y: cellArea.maxY))
            }
            for row in rows where layout.rowHeights[row] > 0 {
                let y = origin.y + layout.rowOffsets[row + 1] - 0.5
                path.move(to: CGPoint(x: cellArea.minX, y: y))
                path.line(to: CGPoint(x: cellArea.maxX, y: y))
            }
            SpreadsheetPalette.gridLine.setStroke()
            path.stroke()
        }

        for row in rows {
            guard let cells = sheet.cellsByRow[row] else { continue }
            for column in columns {
                guard let cell = cells[column], merge(row: row, column: column) == nil,
                      let fill = sheet.style(for: cell).fillColor
                else { continue }
                fill.nsColor.setFill()
                rect(row, column, pane).fill()
            }
        }

        let visibleRange = SpreadsheetCellRange(
            firstRow: rows.lowerBound,
            firstColumn: columns.lowerBound,
            lastRow: max(rows.lowerBound, rows.upperBound - 1),
            lastColumn: max(columns.lowerBound, columns.upperBound - 1)
        )
        let visibleMerges = sheet.mergedRanges.filter { $0.intersects(visibleRange) }
        for merged in visibleMerges {
            var mergedRect = layout.rangeRect(merged).offsetBy(dx: origin.x, dy: origin.y)
            let first = sheet.cellsByRow[merged.firstRow]?[merged.firstColumn]
            (first.flatMap { sheet.style(for: $0).fillColor?.nsColor } ?? SpreadsheetPalette.background).setFill()
            if sheet.showsGridLines {
                mergedRect.size.width -= 1
                mergedRect.size.height -= 1
            }
            mergedRect.fill()
        }

        for row in rows {
            guard let cells = sheet.cellsByRow[row] else { continue }
            for column in columns {
                guard let cell = cells[column], !cell.displayText.isEmpty, merge(row: row, column: column) == nil else {
                    continue
                }
                drawText(rect: rect(row, column, pane), cell: cell, row: row, column: column,
                         pane: pane, allowOverflow: true)
            }
        }
        for merged in visibleMerges {
            guard let cell = sheet.cellsByRow[merged.firstRow]?[merged.firstColumn], !cell.displayText.isEmpty else {
                continue
            }
            drawText(rect: layout.rangeRect(merged).offsetBy(dx: origin.x, dy: origin.y), cell: cell,
                     row: merged.firstRow, column: merged.firstColumn, pane: pane, allowOverflow: false)
        }

        for row in rows {
            guard let cells = sheet.cellsByRow[row] else { continue }
            for column in columns {
                guard let cell = cells[column] else { continue }
                drawBorders(style: sheet.style(for: cell), rect: rect(row, column, pane))
            }
        }
        drawSelection(pane: pane)
    }

    private func drawText(
        rect: CGRect,
        cell: SpreadsheetCell,
        row: Int,
        column: Int,
        pane: SpreadsheetPaneGeometry,
        allowOverflow: Bool
    ) {
        guard rect.height > 0 else { return }
        let sheet = layout.sheet
        let style = sheet.style(for: cell)
        let address = SpreadsheetCellAddress(row: row, column: column)
        let hasLink = sheet.hyperlinks[address] != nil
        let indent = CGFloat(style.indentLevel) * SpreadsheetGridLayout.indentPerLevel
        let alignment = SpreadsheetTextPlacement.effectiveAlignment(style.horizontalAlignment, kind: cell.kind)
        let drawAttributes = attributes.attributes(for: style, hasHyperlink: hasLink, wrapping: style.wrapsText)
        guard let context = NSGraphicsContext.current else { return }

        if style.wrapsText {
            let width = rect.width - 8 - indent
            let key = "\(style.fontSize)|\(style.isBold)|\(style.isItalic)|\(width)|\(cell.displayText)"
            let height: CGFloat
            if let cached = wrappedHeightCache[key] {
                height = cached
            } else {
                height = (cell.displayText as NSString).boundingRect(
                    with: NSSize(width: width, height: 10_000),
                    options: .usesLineFragmentOrigin,
                    attributes: drawAttributes
                ).height
                wrappedHeightCache[key] = height
            }
            let origin = SpreadsheetTextPlacement.wrappedOrigin(
                rect: rect, measuredHeight: height, indent: indent, vertical: style.verticalAlignment
            )
            context.saveGraphicsState()
            NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1)).addClip()
            (cell.displayText as NSString).draw(
                with: CGRect(origin: origin, size: CGSize(width: width, height: height)),
                options: .usesLineFragmentOrigin,
                attributes: drawAttributes
            )
            context.restoreGraphicsState()
            return
        }

        let text = cell.displayText.replacingOccurrences(of: "\n", with: " ")
        let font = attributes.font(for: style)
        let cacheKey = "\(font.pointSize)|\(style.isBold)|\(style.isItalic)|\(text)"
        let textWidth: CGFloat
        if let cached = singleLineTextCache[cacheKey] {
            textWidth = cached
        } else {
            textWidth = ceil((text as NSString).size(withAttributes: drawAttributes).width)
            singleLineTextCache[cacheKey] = textWidth
        }
        let lineHeight = ceil(font.ascender - font.descender)
        let origin = SpreadsheetTextPlacement.singleLineOrigin(
            rect: rect, textWidth: textWidth, lineHeight: lineHeight, indent: indent,
            horizontal: alignment, vertical: style.verticalAlignment
        )

        var clip = rect
        if allowOverflow, alignment == .left, textWidth + 8 + indent > rect.width {
            var excess = textWidth + 8 + indent - rect.width
            var next = column + 1
            while excess > 0, next < layout.columnCount, merge(row: row, column: next) == nil {
                if let neighbor = sheet.cellsByRow[row]?[next], !neighbor.displayText.isEmpty { break }
                let neighborRect = self.rect(row, next, pane)
                let fill = sheet.cellsByRow[row]?[next].flatMap { sheet.style(for: $0).fillColor?.nsColor }
                (fill ?? SpreadsheetPalette.background).setFill()
                CGRect(
                    x: neighborRect.minX - 1,
                    y: neighborRect.minY,
                    width: neighborRect.width,
                    height: neighborRect.height - (sheet.showsGridLines ? 1 : 0)
                ).fill()
                clip = clip.union(neighborRect)
                excess -= neighborRect.width
                next += 1
            }
        }
        context.saveGraphicsState()
        NSBezierPath(rect: clip.insetBy(dx: 1, dy: 0)).addClip()
        (text as NSString).draw(at: origin, withAttributes: drawAttributes)
        context.restoreGraphicsState()
    }

    private func drawBorders(style: SpreadsheetCellStyle, rect: CGRect) {
        let minX = rect.minX - 0.5
        let maxX = rect.maxX - 0.5
        let minY = rect.minY - 0.5
        let maxY = rect.maxY - 0.5
        stroke(style.topBorder, from: CGPoint(x: minX, y: minY), to: CGPoint(x: maxX, y: minY))
        stroke(style.bottomBorder, from: CGPoint(x: minX, y: maxY), to: CGPoint(x: maxX, y: maxY))
        stroke(style.leftBorder, from: CGPoint(x: minX, y: minY), to: CGPoint(x: minX, y: maxY))
        stroke(style.rightBorder, from: CGPoint(x: maxX, y: minY), to: CGPoint(x: maxX, y: maxY))
    }

    private func stroke(_ edge: SpreadsheetBorderEdge?, from: CGPoint, to: CGPoint) {
        guard let edge else { return }
        let path = NSBezierPath()
        path.move(to: from)
        path.line(to: to)
        path.lineWidth = edge.width
        if edge.isDashed { path.setLineDash([3, 2], count: 2, phase: 0) }
        edge.color.nsColor.setStroke()
        path.stroke()
    }

    private func drawSelection(pane: SpreadsheetPaneGeometry) {
        guard let selection, let context = NSGraphicsContext.current else { return }
        let sheet = layout.sheet
        let offset = pane.cellOffset
        let anchorRange = sheet.mergedRange(containing: selection.anchor)
            ?? SpreadsheetCellRange(selection.anchor, selection.anchor)
        let anchorRect = layout.rangeRect(anchorRange).offsetBy(dx: offset.x, dy: offset.y)
        let rangeRect = layout.rangeRect(selection.range).offsetBy(dx: offset.x, dy: offset.y)

        if selection.range != anchorRange {
            context.saveGraphicsState()
            let clip = NSBezierPath(rect: rangeRect)
            clip.append(NSBezierPath(rect: anchorRect))
            clip.windingRule = .evenOdd
            clip.addClip()
            SpreadsheetPalette.selectionFill.setFill()
            rangeRect.fill(using: .sourceOver)
            context.restoreGraphicsState()

            let inner = NSBezierPath(rect: anchorRect.insetBy(dx: 0.5, dy: 0.5).offsetBy(dx: -0.5, dy: -0.5))
            inner.lineWidth = 1
            SpreadsheetPalette.selectionBorder.setStroke()
            inner.stroke()
        }

        let outer = NSBezierPath(rect: rangeRect.offsetBy(dx: -0.5, dy: -0.5))
        outer.lineWidth = 2
        SpreadsheetPalette.selectionBorder.setStroke()
        outer.stroke()

        let handle = SpreadsheetTextPlacement.fillHandle(rangeRect: rangeRect)
        SpreadsheetPalette.background.setFill()
        handle.insetBy(dx: -1, dy: -1).fill()
        SpreadsheetPalette.selectionBorder.setFill()
        handle.fill()
    }

    // MARK: Headers

    private func drawColumnHeaders(pane: SpreadsheetPaneGeometry, bounds: CGRect) {
        let strip = CGRect(x: pane.rowHeaderWidth, y: 0, width: max(0, bounds.width - pane.rowHeaderWidth),
                           height: pane.columnHeaderHeight)
        drawCornerIfNeeded(pane: pane)
        SpreadsheetPalette.headerFill.setFill()
        strip.fill()
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        NSBezierPath(rect: strip).addClip()
        let columns = visibleColumns(pane: pane, cellArea: strip)
        for column in columns where layout.columnWidths[column] > 0 {
            let cell = CGRect(x: layout.columnOffsets[column] + pane.cellOffset.x, y: 0,
                              width: layout.columnWidths[column], height: strip.height)
            drawHeaderCell(cell, label: SpreadsheetAddressText.columnName(column), state: headerState(column: column))
            SpreadsheetPalette.headerSeparator.setFill()
            CGRect(x: cell.maxX - 1, y: 0, width: 1, height: strip.height).fill()
        }
        SpreadsheetPalette.headerSeparator.setFill()
        CGRect(x: strip.minX, y: strip.maxY - 1, width: strip.width, height: 1).fill()
        if let selection {
            let span = layout.rangeRect(selection.range).offsetBy(dx: pane.cellOffset.x, dy: 0)
            SpreadsheetPalette.selectionBorder.setFill()
            CGRect(x: span.minX, y: strip.maxY - 2, width: span.width, height: 2).fill()
        }
        context.restoreGraphicsState()
    }

    private func drawRowHeaders(pane: SpreadsheetPaneGeometry, bounds: CGRect) {
        let strip = CGRect(x: 0, y: pane.columnHeaderHeight, width: pane.rowHeaderWidth,
                           height: max(0, bounds.height - pane.columnHeaderHeight))
        SpreadsheetPalette.headerFill.setFill()
        strip.fill()
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        NSBezierPath(rect: strip).addClip()
        let rows = visibleRows(pane: pane, cellArea: strip)
        for row in rows where layout.rowHeights[row] > 0 {
            let cell = CGRect(x: 0, y: layout.rowOffsets[row] + pane.cellOffset.y,
                              width: strip.width, height: layout.rowHeights[row])
            drawHeaderCell(cell, label: String(row + 1), state: headerState(row: row))
            SpreadsheetPalette.headerSeparator.setFill()
            CGRect(x: 0, y: cell.maxY - 1, width: strip.width, height: 1).fill()
        }
        SpreadsheetPalette.headerSeparator.setFill()
        CGRect(x: strip.maxX - 1, y: strip.minY, width: 1, height: strip.height).fill()
        if let selection {
            let span = layout.rangeRect(selection.range).offsetBy(dx: 0, dy: pane.cellOffset.y)
            SpreadsheetPalette.selectionBorder.setFill()
            CGRect(x: strip.maxX - 2, y: span.minY, width: 2, height: span.height).fill()
        }
        context.restoreGraphicsState()
    }

    private func drawCornerIfNeeded(pane: SpreadsheetPaneGeometry) {
        guard pane.rowHeaderWidth > 0 else { return }
        let corner = CGRect(x: 0, y: 0, width: pane.rowHeaderWidth, height: pane.columnHeaderHeight)
        SpreadsheetPalette.headerFill.setFill()
        corner.fill()
        SpreadsheetPalette.headerSeparator.setFill()
        CGRect(x: corner.maxX - 1, y: 0, width: 1, height: corner.height).fill()
        CGRect(x: 0, y: corner.maxY - 1, width: corner.width, height: 1).fill()
    }

    enum HeaderState { case normal, inRange, whole }

    private func headerState(column: Int) -> HeaderState {
        guard let range = selection?.range, (range.firstColumn...range.lastColumn).contains(column) else {
            return .normal
        }
        return range.firstRow == 0 && range.lastRow >= layout.rowCount - 1 ? .whole : .inRange
    }

    private func headerState(row: Int) -> HeaderState {
        guard let range = selection?.range, (range.firstRow...range.lastRow).contains(row) else { return .normal }
        return range.firstColumn == 0 && range.lastColumn >= layout.columnCount - 1 ? .whole : .inRange
    }

    private func drawHeaderCell(_ rect: CGRect, label: String, state: HeaderState) {
        let color: NSColor
        let weight: NSFont.Weight
        switch state {
        case .normal:
            color = SpreadsheetPalette.headerText
            weight = .medium
        case .inRange:
            SpreadsheetPalette.headerSelectedFill.setFill()
            rect.fill()
            color = SpreadsheetPalette.headerSelectedText
            weight = .semibold
        case .whole:
            SpreadsheetPalette.headerWholeFill.setFill()
            rect.fill()
            color = .white
            weight = .semibold
        }
        let drawAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: weight),
            .foregroundColor: color,
        ]
        let size = (label as NSString).size(withAttributes: drawAttributes)
        (label as NSString).draw(
            at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
            withAttributes: drawAttributes
        )
    }

    private func drawFrozenDividers(pane: SpreadsheetPaneGeometry, bounds: CGRect) {
        SpreadsheetPalette.frozenDivider.setFill()
        if layout.frozenRowCount > 0, pane.rowDomain.upperBound == layout.frozenRowCount {
            CGRect(x: 0, y: bounds.maxY - 2, width: bounds.width, height: 2).fill()
        }
        if layout.frozenColumnCount > 0, pane.columnDomain.upperBound == layout.frozenColumnCount {
            CGRect(x: bounds.maxX - 2, y: 0, width: 2, height: bounds.height).fill()
        }
    }
}
