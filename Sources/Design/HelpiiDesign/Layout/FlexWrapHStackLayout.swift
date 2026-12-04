import SwiftUI

/// A left-aligned wrapping row. No cache, no custom spacing. Subviews are measured unspecified and placed at their
/// measured size.
public struct FlexWrapHStackLayout: Layout {
    public var horizontalSpacing: CGFloat
    public var verticalSpacing: CGFloat

    public init(horizontalSpacing: CGFloat, verticalSpacing: CGFloat) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        fittingSize(of: subviews.map { $0.sizeThatFits(.unspecified) }, maxWidth: proposal.width ?? .infinity)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        for (index, origin) in origins(of: sizes, in: bounds).enumerated() {
            subviews[index].place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(sizes[index]))
        }
    }

    /// Always at least one row, possibly empty.
    public func rows(of sizes: [CGSize], maxWidth: CGFloat) -> [[CGSize]] {
        var rows: [[CGSize]] = [[]]
        var rowWidth: CGFloat = 0
        for size in sizes {
            let isRowEmpty = rows[rows.count - 1].isEmpty
            let candidate = rowWidth + (isRowEmpty ? 0 : horizontalSpacing) + size.width
            if candidate > maxWidth, !isRowEmpty {
                rows.append([size])
                rowWidth = size.width
            } else {
                rows[rows.count - 1].append(size)
                rowWidth = candidate
            }
        }
        return rows
    }

    public func fittingSize(of sizes: [CGSize], maxWidth: CGFloat) -> CGSize {
        let rows = rows(of: sizes, maxWidth: maxWidth)
        var height: CGFloat = 0
        var widest: CGFloat = 0
        for (index, row) in rows.enumerated() {
            height += (index > 0 ? verticalSpacing : 0) + (row.map(\.height).max() ?? 0)
            let width = row.map(\.width).reduce(0, +) + horizontalSpacing * CGFloat(max(row.count - 1, 0))
            widest = max(widest, width)
        }
        return CGSize(width: min(widest, maxWidth), height: height)
    }

    public func origins(of sizes: [CGSize], in bounds: CGRect) -> [CGPoint] {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        return sizes.map { size in
            if x + size.width > bounds.maxX, x != bounds.minX {
                y += rowHeight + verticalSpacing
                x = bounds.minX
                rowHeight = 0
            }
            let origin = CGPoint(x: x, y: y)
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
            return origin
        }
    }
}
