import AppKit
import Drawing3DStage
import DrawingMarks
import DrawingRender
import Foundation

/// After that they follow their box. The mark index is this stage's own.
@MainActor public final class CompanionStageWords: LabelWordsPainting {
    /// Above any mark's own node ids.
    private static var nextUnit = 1_000_000_000
    /// No drawn mark: the pen takes the stroke, timings for it go nowhere.
    nonisolated static let markIndex = -1

    private struct Written {
        var unit: Int
        var x: CGFloat
        var baseline: CGFloat
        var lines: [String]
        var size: CGFloat
        var position: CGPoint
    }

    private weak var painter: CanvasPainter?
    private let placement: () -> CGAffineTransform
    private var written: [String: Written] = [:]

    public init(painter: CanvasPainter, placement: @escaping () -> CGAffineTransform = { .identity }) {
        self.painter = painter
        self.placement = placement
    }

    /// `#RRGGBB`, as the painter's glow table keys colours.
    nonisolated static func hex(_ c: SIMD4<Float>) -> String {
        func byte(_ v: Float) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.x), byte(c.y), byte(c.z))
    }

    public func paint(_ words: [LabelWords], outerOrigin: CGPoint, now: Double) {
        guard let painter else { return }
        let place = placement()
        var live = Set<String>()
        var removed: [Int] = []
        for word in words {
            live.insert(word.id)
            let at = CGPoint(x: word.x, y: word.baseline).applying(place)
            if let old = written[word.id], old.lines == word.lines, old.size == word.size {
                painter.offsetUnit(old.unit, from: old.position, by: CGVector(dx: at.x - old.x, dy: at.y - old.baseline))
                continue
            }
            let replaced = written[word.id]
            if let replaced { removed.append(replaced.unit) }
            let unit = Self.nextUnit
            Self.nextUnit += 1
            let height = CGFloat(word.lines.count) * word.size * LabelLayout.lineHeightFactor
            let anchor: TextAnchor
            switch word.anchor {
            case .start: anchor = .start
            case .middle: anchor = .middle
            case .end: anchor = .end
            @unknown default: anchor = .start
            }
            // A refit's words stand at once; only the first time is written.
            let mark = PaintedMark.stageLabelWords(
                unit: unit, markIndex: Self.markIndex, family: LabelWords.fontFamily, size: word.size, anchor: anchor, x: at.x, baseline: at.y, lines: word.lines,
                lineHeight: word.size * LabelLayout.lineHeightFactor, fill: Self.hex(word.fill), duration: replaced == nil ? word.duration : 0,
                box: Box(at.x, at.y - word.size, 0, height))
            painter.apply(PaintBatch(marks: [mark], removedUnits: removed, declaredAt: word.start))
            removed = []
            written[word.id] = Written(unit: unit, x: at.x, baseline: at.y, lines: word.lines, size: word.size, position: painter.positionOfUnit(unit) ?? .zero)
        }
        for (id, gone) in written where !live.contains(id) {
            removed.append(gone.unit)
            written[id] = nil
        }
        if !removed.isEmpty { painter.apply(PaintBatch(removedUnits: removed)) }
    }

    func removeAll() {
        guard let painter, !written.isEmpty else { return }
        painter.apply(PaintBatch(removedUnits: written.values.map(\.unit)))
        written = [:]
    }
}
