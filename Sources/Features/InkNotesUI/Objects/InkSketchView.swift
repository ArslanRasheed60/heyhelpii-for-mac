import InkNotesKit
import SwiftUI

/// Sketch painting numbers.
enum InkSketchPaint {
    static let pieceStagger = 0.16
    static let pieceDuration = 0.45
    static let wash = 0.16
    static let arrowHead: CGFloat = 8
    static let arrowHeadSmall: CGFloat = 6
    static let badgeSize: CGFloat = 24
    static let badgeTextSize: CGFloat = 14

    static func strokeWidth(_ size: InkSketchModel.Size) -> CGFloat {
        switch size {
        case .small: 1.8
        case .normal: 2
        case .big: 2.6
        }
    }

    /// Text sizes 13/12, 16/15, 22/19; first of each pair when there is room.
    static func textSize(_ size: InkSketchModel.Size, compact: Bool) -> CGFloat {
        switch size {
        case .small: compact ? 12 : 13
        case .normal: compact ? 15 : 16
        case .big: compact ? 19 : 22
        }
    }

    /// A hand-drawn polyline through points: wobble 0.03-0.2 of a stroke's length scale, seeded.
    static func wobbly(_ points: [CGPoint], random: inout InkSketchRandom) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        var previous = first
        for point in points.dropFirst() {
            let length = hypot(point.x - previous.x, point.y - previous.y)
            let amount = min(1.6, max(0.03, Double(length) * 0.03))
            let mid = CGPoint(
                x: (previous.x + point.x) / 2 + random.wobble(amount),
                y: (previous.y + point.y) / 2 + random.wobble(amount))
            path.addQuadCurve(to: point, control: mid)
            previous = point
        }
        return path
    }

    static func outline(_ shape: InkSketchModel.Shape, random: inout InkSketchRandom) -> Path {
        switch shape.geometry {
        case .box(let x, let y, let width, let height):
            let corners = [CGPoint(x: x, y: y), CGPoint(x: x + width, y: y), CGPoint(x: x + width, y: y + height), CGPoint(x: x, y: y + height), CGPoint(x: x, y: y)]
            return wobbly(corners, random: &random)
        case .circle(let x, let y, let radius):
            let steps = 28
            let points = (0...steps).map { index -> CGPoint in
                let angle = Double(index) / Double(steps) * 2 * .pi
                return CGPoint(x: x + cos(angle) * radius, y: y + sin(angle) * radius)
            }
            return wobbly(points, random: &random)
        case .line(let from, let to), .arrow(let from, let to):
            let start = CGPoint(x: from.x, y: from.y)
            let end = CGPoint(x: to.x, y: to.y)
            guard shape.isCurved else { return wobbly([start, end], random: &random) }
            var path = Path()
            path.move(to: start)
            let bend = hypot(end.x - start.x, end.y - start.y) * 0.2
            path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 - bend))
            return path
        case .path(let points):
            return wobbly(points.map { CGPoint(x: $0.x, y: $0.y) }, random: &random)
        case .text, .icon, .dot, .badge:
            return Path()
        }
    }

    static func arrowHeadPath(from: CGPoint, to: CGPoint, size: CGFloat) -> Path {
        let angle = atan2(to.y - from.y, to.x - from.x)
        var path = Path()
        for side in [-0.5, 0.5] {
            path.move(to: to)
            path.addLine(to: CGPoint(x: to.x - cos(angle + side) * size, y: to.y - sin(angle + side) * size))
        }
        return path
    }
}

/// `HelpiiInkSketch`: canvas 380 x `h`, drawn piece by piece. `HelpiiInkSketchPainter`.
struct InkSketchView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkContentWidth) private var contentWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.stamp(at: clock).value
        let model = InkSketchModel(block: value)
        let scale = min(1, contentWidth / InkSketchModel.canvasWidth)
        VStack(alignment: .leading, spacing: 4) {
            Canvas { context, _ in
                context.scaleBy(x: scale, y: scale)
                draw(model, in: &context)
            }
            .frame(width: InkSketchModel.canvasWidth * scale, height: model.height * scale)
            .accessibilityLabel(model.caption.isEmpty ? "Sketch" : model.caption)
            if !model.caption.isEmpty {
                Text(model.caption)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(style.ink.opacity(0.45))
            }
        }
    }

    private func draw(_ model: InkSketchModel, in context: inout GraphicsContext) {
        var random = InkSketchRandom(seed: InkSketchRandom.seed(for: block.id))
        for (index, shape) in model.shapes.enumerated() {
            let start = block.landsAt + Double(index) * InkSketchPaint.pieceStagger
            let t = reduceMotion ? 1 : InkEase.progress(clock, from: start, to: start + InkSketchPaint.pieceDuration)
            // The generator advances for every shape, so a shape's wobble does not depend on the clock.
            let path = InkSketchPaint.outline(shape, random: &random)
            guard t > 0 else { continue }
            let color = shape.color?.hex.map { Color(inkHex: $0) } ?? style.ink
            draw(shape, path: path, color: color, t: t, in: &context)
        }
    }

    private func draw(_ shape: InkSketchModel.Shape, path: Path, color: Color, t: Double, in context: inout GraphicsContext) {
        let stroke = StrokeStyle(lineWidth: InkSketchPaint.strokeWidth(shape.size), lineCap: .round, lineJoin: .round, dash: shape.isDashed ? [5, 4] : [])
        if !path.isEmpty {
            if shape.isFilled { context.fill(path, with: .color(color.opacity(InkSketchPaint.wash * t))) }
            context.stroke(path.trimmedPath(from: 0, to: t), with: .color(color), style: stroke)
        }
        switch shape.geometry {
        case .arrow(let from, let to) where t >= 1:
            let head = shape.size == .small ? InkSketchPaint.arrowHeadSmall : InkSketchPaint.arrowHead
            context.stroke(InkSketchPaint.arrowHeadPath(from: CGPoint(x: from.x, y: from.y), to: CGPoint(x: to.x, y: to.y), size: head), with: .color(color), style: stroke)
        case .text(let x, let y):
            label(shape.label ?? "", at: CGPoint(x: x, y: y), size: shape.size, color: color, opacity: t, in: &context)
        case .icon(let x, let y, let name, let size):
            context.opacity = t
            context.draw(Text(Image(systemName: name)).font(.system(size: size)).foregroundColor(color), at: CGPoint(x: x, y: y))
            context.opacity = 1
        case .dot(let x, let y):
            let radius = InkSketchPaint.strokeWidth(shape.size) * 2
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(color.opacity(t)))
        case .badge(let x, let y):
            let side = InkSketchPaint.badgeSize
            context.opacity = t
            context.fill(Path(ellipseIn: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)), with: .color(color))
            context.draw(Text(shape.label ?? "").font(.system(size: InkSketchPaint.badgeTextSize, weight: .bold)).foregroundColor(.white), at: CGPoint(x: x, y: y))
            context.opacity = 1
            return
        default:
            break
        }
        if let text = shape.label, !isLabelShape(shape) {
            label(text, at: labelAnchor(shape), size: shape.size, color: color, opacity: t, in: &context)
        }
    }

    private func isLabelShape(_ shape: InkSketchModel.Shape) -> Bool {
        if case .text = shape.geometry { return true }
        return false
    }

    private func labelAnchor(_ shape: InkSketchModel.Shape) -> CGPoint {
        switch shape.geometry {
        case .box(let x, let y, let width, let height): CGPoint(x: x + width / 2, y: y + height / 2)
        case .circle(let x, let y, _), .dot(let x, let y), .icon(let x, let y, _, _), .badge(let x, let y), .text(let x, let y): CGPoint(x: x, y: y)
        case .line(let from, let to), .arrow(let from, let to): CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2 - 10)
        case .path(let points): points.first.map { CGPoint(x: $0.x, y: $0.y - 10) } ?? .zero
        }
    }

    private func label(_ text: String, at point: CGPoint, size: InkSketchModel.Size, color: Color, opacity: Double, in context: inout GraphicsContext) {
        context.opacity = opacity
        context.draw(Text(text).font(InkFont.hand(InkSketchPaint.textSize(size, compact: contentWidth < 360))).foregroundColor(color), at: point)
        context.opacity = 1
    }
}
