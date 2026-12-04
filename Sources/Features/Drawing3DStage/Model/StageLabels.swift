import CoreGraphics
import Drawing3DKernel
import Foundation
import simd

/// The text widths labels need. The default uses Core Text; the app can supply the 2D text path's own measure.
public protocol LabelMeasuring: AnyObject {
    func width(of text: String, size: CGFloat) -> CGFloat
}

public enum LabelSlot: Sendable, Equatable { case left, right, top, bottom
    public init?(side: String?) {
        switch side {
        case "left": self = .left
        case "right": self = .right
        case "top", "above": self = .top
        case "bottom", "below": self = .bottom
        default: return nil
        }
    }
    var opposite: LabelSlot {
        switch self { case .left: return .right; case .right: return .left; case .top: return .bottom; case .bottom: return .top }
    }
    var isSide: Bool { self == .left || self == .right }
}

public struct LabelSpec: Sendable, Equatable {
    public var id: String
    public var point: SIMD3<Float>?
    public var follow: String?
    public var text: String
    public var side: String?
    public var fontSize: CGFloat

    public init(id: String, point: SIMD3<Float>? = nil, follow: String? = nil, text: String, side: String? = nil,
                fontSize: CGFloat = 19) {
        self.id = id
        self.point = point
        self.follow = follow
        self.text = text
        self.side = side
        self.fontSize = fontSize <= 0 ? 19 : fontSize
    }
}

public struct LabelFitting: Sendable, Equatable {
    public var lines: Int
    public var size: CGFloat
    public var width: CGFloat
}

public final class StageLabel {
    public let spec: LabelSpec
    public let start: Double
    public let duration: Double
    public let oneLineWidth: CGFloat
    public let twoLines: (first: String, second: String, width: CGFloat)?
    public let requestedSlot: LabelSlot?
    public var slot: LabelSlot?
    public var fitting: LabelFitting?
    public var targetBox: CGRect?
    public var shownBox: CGRect?
    public var dot: CGPoint = .zero

    init(spec: LabelSpec, start: Double, duration: Double, measure: LabelMeasuring) {
        self.spec = spec
        self.start = start
        self.duration = duration
        requestedSlot = LabelSlot(side: spec.side)
        oneLineWidth = measure.width(of: spec.text, size: spec.fontSize)
        twoLines = StageLabel.breakLines(spec.text, size: spec.fontSize, measure: measure)
    }

    /// The word break with the narrower longest line. Only the fact of a two-line break was read.
    static func breakLines(_ text: String, size: CGFloat, measure: LabelMeasuring) -> (String, String, CGFloat)? {
        let words = text.split(separator: " ").map(String.init)
        guard words.count > 1 else { return nil }
        var best: (String, String, CGFloat)?
        for cut in 1..<words.count {
            let a = words[..<cut].joined(separator: " "), b = words[cut...].joined(separator: " ")
            let w = max(measure.width(of: a, size: size), measure.width(of: b, size: size))
            if best == nil || w < best!.2 { best = (a, b, w) }
        }
        return best
    }
}

/// Word placement handed to whatever paints label text.
public struct LabelWords: Sendable, Equatable {
    public enum Anchor: Sendable, Equatable { case start, middle, end }
    public var id: String
    public var lines: [String]
    public var x: CGFloat
    public var baseline: CGFloat
    public var anchor: Anchor
    public var size: CGFloat
    public var fill: SIMD4<Float>
    public var start: Double
    public var duration: Double
    public static let fontFamily = "'Patrick Hand', cursive"

    public init(id: String, lines: [String], x: CGFloat, baseline: CGFloat, anchor: Anchor, size: CGFloat, fill: SIMD4<Float>, start: Double, duration: Double) {
        self.id = id
        self.lines = lines
        self.x = x
        self.baseline = baseline
        self.anchor = anchor
        self.size = size
        self.fill = fill
        self.start = start
        self.duration = duration
    }
}

/// A leader or dot, in drawable pixels. Colours are premultiplied.
public struct StageCapsule: Sendable, Equatable {
    public var a: SIMD2<Float>
    public var b: SIMD2<Float>
    public var radius: Float
    public var haloWidth: Float
    public var color: SIMD4<Float>
    public var halo: SIMD4<Float>
}

public enum LabelLayout {
    public static let lineHeightFactor: CGFloat = 1.12

    /// Fit for slot s.
    public static func fit(slot: LabelSlot, width w: CGFloat, height h: CGFloat, size: CGFloat, oneLineWidth: CGFloat,
                           twoLineWidth: CGFloat?) -> LabelFitting? {
        if slot.isSide && h < size * 1.15 { return nil }
        if w >= oneLineWidth { return LabelFitting(lines: 1, size: size, width: oneLineWidth) }
        if let two = twoLineWidth, two <= w, !slot.isSide || h >= size * 2.3 {
            return LabelFitting(lines: 2, size: size, width: two)
        }
        let shrunk = size * w / oneLineWidth
        if shrunk >= 14 { return LabelFitting(lines: 1, size: shrunk, width: w) }
        return nil
    }

    public static func wrapLimit(labelAreaWidth: CGFloat) -> CGFloat { max(120, min(240, labelAreaWidth / 3)) }

    /// First wish without a sticky or requested slot.
    public static func firstWish(dot: CGPoint, extent e: CGRect) -> LabelSlot {
        if e.width >= 1.5 * e.height {
            if dot.x < e.minX + 0.14 * e.width { return .left }
            if dot.x > e.maxX - 0.14 * e.width { return .right }
            return e.midY <= dot.y ? .bottom : .top
        }
        return e.midX <= dot.x ? .right : .left
    }

    public static func candidates(wish: LabelSlot, dot: CGPoint, extent e: CGRect) -> [LabelSlot] {
        let nearX: LabelSlot = e.midX <= dot.x ? .right : .left
        let nearY: LabelSlot = e.midY <= dot.y ? .bottom : .top
        return [wish, wish.opposite, nearX, nearX.opposite, nearY]
    }

    /// Items keep their order and stay `gap` apart, each cluster centred on its wishes and kept inside low...high.
    public static func spread(wishes: [CGFloat], lengths: [CGFloat], gap: CGFloat, low: CGFloat, high: CGFloat) -> [CGFloat] {
        struct Cluster { var members: [Int]; var start: CGFloat; var length: CGFloat }
        let order = wishes.indices.sorted { wishes[$0] < wishes[$1] }
        var clusters: [Cluster] = []
        func centred(_ members: [Int]) -> Cluster {
            let total = members.reduce(CGFloat(0)) { $0 + lengths[$1] } + gap * CGFloat(members.count - 1)
            let mean = members.reduce(CGFloat(0)) { $0 + wishes[$1] } / CGFloat(members.count)
            var start = mean - total / 2
            if start + total > high { start = high - total }
            if start < low { start = low }
            return Cluster(members: members, start: start, length: total)
        }
        for i in order {
            clusters.append(centred([i]))
            while clusters.count > 1 {
                let b = clusters[clusters.count - 1], a = clusters[clusters.count - 2]
                guard a.start + a.length + gap > b.start else { break }
                clusters.removeLast(2)
                clusters.append(centred(a.members + b.members))
            }
        }
        var out = wishes
        for c in clusters {
            var at = c.start
            for m in c.members {
                out[m] = at + lengths[m] / 2
                at += lengths[m] + gap
            }
        }
        return out
    }

    /// Halo by ink.
    public static func halo(ink: String) -> SIMD4<Float> {
        switch ink.uppercased() {
        case "#FFFFFF": return SIMD4(0.031373, 0.054902, 0.117647, 0.55)
        case "#15171C": return SIMD4(1, 1, 1, 0.6)
        default: return SIMD4(0, 0, 0, 0)
        }
    }

    /// Slots and target boxes for every label, in canvas units. Boxes do not ease here.
    public static func layOut(labels: [StageLabel], extent e: CGRect, labelArea area: CGRect) {
        let available: [LabelSlot: CGFloat] = [
            .right: area.maxX - (e.maxX + 22),
            .left: (e.minX - 22) - area.minX,
            .top: (e.minY - 16) - area.minY,
            .bottom: area.maxY - (e.maxY + 16),
        ]
        let limit = wrapLimit(labelAreaWidth: area.width)
        func tryFit(_ label: StageLabel, _ slot: LabelSlot) -> LabelFitting? {
            let w = slot.isSide ? min(available[slot]!, limit) : min(area.width, limit)
            let h = slot.isSide ? area.height : available[slot]!
            return fit(slot: slot, width: w, height: h, size: label.spec.fontSize, oneLineWidth: label.oneLineWidth,
                       twoLineWidth: label.twoLines?.width)
        }
        var bySlot: [LabelSlot: [StageLabel]] = [:]
        var movable = Set<ObjectIdentifier>()
        for label in labels {
            // A placed label keeps its slot and fit, and rebalancing leaves it.
            if let slot = label.slot, label.fitting != nil {
                bySlot[slot, default: []].append(label)
                continue
            }
            let wish = label.requestedSlot ?? firstWish(dot: label.dot, extent: e)
            var chosen: (LabelSlot, LabelFitting)?
            for slot in candidates(wish: wish, dot: label.dot, extent: e) {
                if let f = tryFit(label, slot) { chosen = (slot, f); break }
            }
            if chosen == nil {
                // Fits nowhere: size 14, in two lines when it can break, even if it overflows.
                let slot: LabelSlot = available[.right]! >= available[.left]! ? .right : .left
                let size = label.spec.fontSize
                chosen = (slot, LabelFitting(lines: label.twoLines == nil ? 1 : 2, size: 14, width: (label.twoLines?.width ?? label.oneLineWidth) * 14 / size))
            }
            label.slot = chosen!.0
            label.fitting = chosen!.1
            if label.requestedSlot == nil { movable.insert(ObjectIdentifier(label)) }
            bySlot[chosen!.0, default: []].append(label)
        }
        // Crowded sides even out.
        if e.width >= 1.5 * e.height {
            rebalance(labels, a: .top, b: .bottom, threshold: e.height * 0.25, tolerance: 3, movable: movable, tryFit: tryFit, bySlot: &bySlot) { abs($0.y - e.midY) }
        } else {
            rebalance(labels, a: .left, b: .right, threshold: e.width * 0.2, tolerance: 2, movable: movable, tryFit: tryFit, bySlot: &bySlot) { abs($0.x - e.midX) }
        }
        for (slot, members) in bySlot {
            let height = { (l: StageLabel) in CGFloat(l.fitting!.lines) * l.fitting!.size * lineHeightFactor }
            if slot.isSide {
                let ys = spread(wishes: members.map(\.dot.y), lengths: members.map(height), gap: 6, low: area.minY, high: area.maxY)
                for (label, y) in zip(members, ys) {
                    let w = label.fitting!.width, h = height(label)
                    let x = slot == .right ? e.maxX + 22 : e.minX - 22 - w
                    label.targetBox = CGRect(x: x, y: y - h / 2, width: w, height: h)
                }
            } else {
                let xs = spread(wishes: members.map(\.dot.x), lengths: members.map(\.fitting!.width), gap: 14, low: area.minX, high: area.maxX)
                for (label, x) in zip(members, xs) {
                    let w = label.fitting!.width, h = height(label)
                    let y = slot == .top ? e.minY - 16 - h : e.maxY + 16
                    label.targetBox = CGRect(x: x - w / 2, y: y, width: w, height: h)
                }
            }
        }
    }

    /// At most one pass per label: while the two slots differ by the tolerance or more, the crowded slot gives up its
    /// label nearest the centre line, among those under the threshold with no requested side, that fits the other
    /// slot.
    private static func rebalance(_ labels: [StageLabel], a: LabelSlot, b: LabelSlot, threshold: CGFloat, tolerance: Int, movable: Set<ObjectIdentifier>,
                                  tryFit: (StageLabel, LabelSlot) -> LabelFitting?, bySlot: inout [LabelSlot: [StageLabel]], distance: (CGPoint) -> CGFloat) {
        for _ in labels {
            let countA = labels.filter { $0.slot == a }.count, countB = labels.filter { $0.slot == b }.count
            guard abs(countA - countB) >= tolerance else { return }
            let (from, to) = countA > countB ? (a, b) : (b, a)
            let candidates = labels.filter { $0.slot == from && movable.contains(ObjectIdentifier($0)) && distance($0.dot) < threshold }
                .sorted { distance($0.dot) < distance($1.dot) }
            guard let moved = candidates.first(where: { tryFit($0, to) != nil }) else { return }
            moved.slot = to
            moved.fitting = tryFit(moved, to)
            bySlot[from]?.removeAll { $0 === moved }
            bySlot[to, default: []] = labels.filter { $0.slot == to }
        }
    }

    /// Box ease. k = 1 − 0.78^dt with dt in frames, clamped [0, 240]. Returns whether anything moved above 0.3.
    public static func easeBoxes(labels: [StageLabel], now t: Double, lastEase: Double?) -> Bool {
        let dt = lastEase.map { min(240, max(0, (t - $0) * 60)) } ?? 0
        let k = CGFloat(1 - pow(0.78, dt))
        var gliding = false
        for label in labels where t >= label.start {
            guard let target = label.targetBox else { continue }
            guard let shown = label.shownBox else { label.shownBox = target; continue }
            let x = shown.minX + (target.minX - shown.minX) * k, y = shown.minY + (target.minY - shown.minY) * k
            if abs(x - shown.minX) > 0.3 || abs(y - shown.minY) > 0.3 { gliding = true }
            label.shownBox = CGRect(x: x, y: y, width: target.width, height: target.height)
        }
        return gliding
    }

    /// Leader start on the box edge.
    public static func leaderStart(box: CGRect, slot: LabelSlot) -> CGPoint {
        switch slot {
        case .left: return CGPoint(x: box.maxX + 5, y: box.midY)
        case .right: return CGPoint(x: box.minX - 5, y: box.midY)
        case .top: return CGPoint(x: box.midX, y: box.maxY + 3)
        case .bottom: return CGPoint(x: box.midX, y: box.minY - 3)
        }
    }

    /// Leader then dot for one placed label. `origin` is the outer rectangle's corner.
    public static func capsules(label: StageLabel, now t: Double, origin: CGPoint, px: CGFloat, ink: SIMD4<Float>,
                                halo: SIMD4<Float>) -> [StageCapsule] {
        guard let box = label.shownBox, let slot = label.slot else { return [] }
        let alpha = Float(StageMath.clamp01((t - label.start) / 0.25))
        func pixel(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float((p.x - origin.x) * px), Float((p.y - origin.y) * px)) }
        let color = SIMD4(ink.x * ink.w * alpha, ink.y * ink.w * alpha, ink.z * ink.w * alpha, ink.w * alpha)
        let glow = SIMD4(halo.x * halo.w * alpha, halo.y * halo.w * alpha, halo.z * halo.w * alpha, halo.w * alpha)
        let dot = pixel(label.dot), scale = Float(px)
        return [
            StageCapsule(a: pixel(leaderStart(box: box, slot: slot)), b: dot, radius: 1.1 * scale, haloWidth: 1.4 * scale, color: color, halo: glow),
            StageCapsule(a: dot, b: dot, radius: 3.6 * scale, haloWidth: 1.6 * scale, color: color, halo: glow),
        ]
    }

    public static func words(label: StageLabel, ink: SIMD4<Float>) -> LabelWords? {
        guard let box = label.shownBox, let slot = label.slot, let f = label.fitting else { return nil }
        let lines = f.lines == 2 ? label.twoLines.map { [$0.first, $0.second] } ?? [label.spec.text] : [label.spec.text]
        let (x, anchor): (CGFloat, LabelWords.Anchor)
        switch slot {
        case .left: (x, anchor) = (box.maxX, .end)
        case .right: (x, anchor) = (box.minX, .start)
        case .top, .bottom: (x, anchor) = (box.midX, .middle)
        }
        return LabelWords(id: label.spec.id, lines: lines, x: x, baseline: box.minY + f.size * 0.895, anchor: anchor,
                          size: f.size, fill: ink, start: label.start, duration: label.duration)
    }
}
