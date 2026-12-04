import CoreGraphics
import Foundation

/// The four ordered groups a mark paints into, bottom to top.
public enum PaintGroup: String, Sendable, Hashable, Codable, CaseIterable {
    case under, main, hl, words
}

/// The animation names the painter declares. The host alone gives them meaning.
public enum AnimationName: String, Sendable, Hashable, Codable {
    case pen, fadein, pop, swipe, write, marquee, grow, set
}

/// One declared animation, in seconds.
public struct AnimationSpec: Sendable, Hashable, Codable {
    public var name: AnimationName
    public var duration: Double
    /// Start after the declaring moment (`clock − delayBase`), quantized to 0.01 s.
    public var delay: Double
    public var curve: CubicBezier
    /// The duration before pace.
    public var unscaledDuration: Double

    /// `max(0.001, duration)`, what the host animates over.
    public var hostDuration: Double { Swift.max(PainterConstants.minimumHostDuration, duration) }

    /// `max(now, declaredAt + delay)`: a late spec starts now and plays in full, delayed but never skipped.
    public func hostBegin(declaredAt: Double, now: Double) -> Double { Swift.max(now, declaredAt + delay) }
}

/// A path as painted: a polygon the painter computed, or path data as written.
public enum PaintPath: Sendable, Hashable, Codable {
    case polygon([CGPoint], closed: Bool)
    case data(String)

    /// The path as SVG text.
    public var svgData: String {
        switch self {
        case .polygon(let pts, let closed): return HandGeometry.pathData(pts, closed: closed)
        case .data(let d): return d
        }
    }

    /// Bounding box of the drawn path: `pathBox`.
    public var bounds: Box? {
        switch self {
        case .polygon(let pts, _):
            guard let first = pts.first else { return nil }
            var x0 = Double(first.x), x1 = x0, y0 = Double(first.y), y1 = y0
            for p in pts {
                x0 = Swift.min(x0, Double(p.x))
                x1 = Swift.max(x1, Double(p.x))
                y0 = Swift.min(y0, Double(p.y))
                y1 = Swift.max(y1, Double(p.y))
            }
            return Box(x0, y0, x1 - x0, y1 - y0)
        case .data(let d):
            return SVGPath(d).bounds
        }
    }
}

/// The wide round-capped centreline stroke whose `strokeEnd` runs 0 → 1 to reveal a finished outline.
public struct PenMask: Sendable, Hashable, Codable {
    public var id: Int
    /// The centreline, each coordinate to 0.1 unit.
    public var centreline: [CGPoint]
    public var strokeWidth: Double
    public var animation: AnimationSpec
    /// The unscaled pen duration `clamp(base + L/per, min, max)` of the real wobbled centreline.
    public var penDuration: Double
    public var length: Double
}

/// A soft blurred shadow in the ink's colour, revealed with the pen by its own wider mask.
public struct InkGlow: Sendable, Hashable, Codable {
    public var opacity: Double
    public var radius: Double
    /// The glow mask's width: the pen mask's width plus the radius.
    public var maskWidth: Double
}

public struct InkNode: Sendable, Hashable, Codable {
    public var path: PaintPath
    public var colour: String
    public var opacity: Double
    public var maskID: Int
    public var glow: InkGlow?
    /// `brush: 'pencil'`: the grain mask.
    public var grain: Bool
}

public struct HaloNode: Sendable, Hashable, Codable {
    public var path: PaintPath
    public var band: HaloBand
    public var maskID: Int
}

/// A filled shape: crisp, or displaced by the wash filter.
public struct FillNode: Sendable, Hashable, Codable {
    public var path: PaintPath
    public var colour: String
    public var opacity: Double
    public var washed: Bool
    /// `translate(shift.x + 0.8, shift.y + 1)` for a shifted path.
    public var translate: CGPoint?
}

/// A frame's tint, sprung open from the top-left corner.
public struct MarqueeTintNode: Sendable, Hashable, Codable {
    public var box: MarqueeBox
    public var colour: String
    public var opacity: Double
}

/// A frame's dashed line and its helper layers.
public struct MarqueeLineNode: Sendable, Hashable, Codable {
    public var box: MarqueeBox
    public var colour: String
    public var strokeWidth: Double
    public var dashOn: Double
    public var dashOff: Double
}

/// A disc that pops in: a `dot`, or a point-like run of a path.
public struct DiscNode: Sendable, Hashable, Codable {
    public var centre: CGPoint
    public var radius: Double
    public var colour: String
}

public struct HighlightNode: Sendable, Hashable, Codable {
    public var path: PaintPath
    public var colour: String
    public var opacity: Double
    public var multiply: Bool
    public var origin: CGPoint
}

public struct TextNode: Sendable, Hashable, Codable {
    public var description: TextDescription
    public var fill: String
    /// Weight as written; nil paints the regular 400.
    public var weight: Int?
    /// Degrees about `(rotationCentre)`.
    public var rotation: Double?
    public var rotationCentre: CGPoint?
    public var knockoutColour: String?
    /// `max(5, 0.45·fs)`, quantized to two decimals.
    public var knockoutWidth: Double?
    /// The label-dodge shift. Other rules read boxes with it as is; `renderedNudge` is what the element is translated by.
    public var nudge: CGPoint?
    /// The measured box before nudge and transform.
    public var box: Box

    /// `translate(dx dy)` to one decimal, applied before the rotation.
    public var renderedNudge: CGPoint? {
        nudge.map { CGPoint(x: JS.fixed(Double($0.x), 1), y: JS.fixed(Double($0.y), 1)) }
    }
}

public struct PhotoNode: Sendable, Hashable, Codable {
    public var box: Box
    public var query: String
    public var radius: Double
    public var rotation: Double
}

public struct WindowNode: Sendable, Hashable, Codable {
    public var box: Box
    public var header: Double
    public var title: String?
    public var board: String
    public var background: String?
    public var tint: String?
    public var tintAlpha: Double?
}

public struct Scene3DNode: Sendable, Hashable, Codable {
    public var id: String?
    public var box: Box
    public var ink: String?
    public var camera: MarkValue
    public var card: MarkValue?
    public var canvas: CGSize
    public var look: MarkValue?
}

public struct Part3DNode: Sendable, Hashable, Codable {
    public var stage: String?
    public var part: MarkValue
}

public struct Label3DNode: Sendable, Hashable, Codable {
    public var stage: String?
    public var label: MarkValue
    public var fill: String
    public var family: String
    public var size: Double
}

public struct Marker3DNode: Sendable, Hashable, Codable {
    public var kind: MarkKind
    public var stage: String?
    /// The tick's id for `tick3d`; the `op` for `motion3d` and `camera3d`.
    public var data: MarkValue
}

public struct MoleculeNode: Sendable, Hashable, Codable {
    public var box: Box
    public var smiles: String
}

public enum PaintContent: Sendable, Hashable, Codable {
    case ink(InkNode)
    case halo(HaloNode)
    case fill(FillNode)
    case marqueeTint(MarqueeTintNode)
    case marqueeLine(MarqueeLineNode)
    case disc(DiscNode)
    case highlight(HighlightNode)
    case text(TextNode)
    case photo(PhotoNode)
    case window(WindowNode)
    case scene3D(Scene3DNode)
    case part3D(Part3DNode)
    case label3D(Label3DNode)
    case marker3D(Marker3DNode)
    case molecule(MoleculeNode)
}

/// One painted element: the unit the renderer draws as one layer.
public struct PaintNode: Sendable, Hashable, Codable, Identifiable {
    public var id: Int
    public var markIndex: Int
    /// Paint order within a group: elements sort by this key, then by arrival, so a repaint keeps its depth.
    public var depth: Double
    public var group: PaintGroup
    public var role: MarkRole?
    public var content: PaintContent
    public var animation: AnimationSpec?
    /// The edit transform the node is wrapped in.
    public var transform: MarkTransform?
    /// Bounding box before nudge and transform; nil when nothing can be measured (`getBBox` of 0 × 0).
    public var bounds: Box?
    /// Taken off the card; kept only until its fade or reverse pen ends.
    public var isGone: Bool = false

    var maskID: Int? {
        switch content {
        case .ink(let n): return n.maskID
        case .halo(let n): return n.maskID
        default: return nil
        }
    }

    var isHalo: Bool { if case .halo = content { return true } else { return false } }

    var textNode: TextNode? { if case .text(let n) = content { return n } else { return nil } }
}

/// What one mark painted.
public struct PaintedMark: Sendable, Hashable, Codable {
    public var index: Int
    public var nodes: [PaintNode]
    public var masks: [PenMask]
    /// What the mark's paint case returned, unscaled. The clock advances from this.
    public var duration: Double
    /// `st0`, rounded to milliseconds in `placed`.
    public var start: Double
}

extension PaintedMark {
    /// A 3D label's words as a 2D `text` element under `words`, with `write`. 3d. The stage builds it; the painter
    /// treats it like any text.
    public static func stageLabelWords(
        unit: Int, markIndex: Int, family: String, size: Double, anchor: TextAnchor, x: Double, baseline: Double, lines: [String], lineHeight: Double, fill: String, duration: Double, box: Box
    ) -> PaintedMark {
        let description = TextDescription(
            family: family, size: size, weight: 400, anchor: anchor, baseline: "auto", x: x, y: baseline,
            lines: lines.enumerated().map { TextDescription.Line(x: x, dy: $0.offset == 0 ? 0 : lineHeight, text: $0.element) })
        let animation = AnimationSpec(name: .write, duration: duration, delay: 0, curve: CubicBezier(0, 0, 0.58, 1), unscaledDuration: duration)
        let node = PaintNode(
            id: unit, markIndex: markIndex, depth: Double(unit), group: .words, role: nil,
            content: .text(TextNode(description: description, fill: fill, weight: 400, rotation: nil, rotationCentre: nil, knockoutColour: nil, knockoutWidth: nil, nudge: nil, box: box)),
            animation: animation, transform: nil, bounds: box)
        return PaintedMark(index: markIndex, nodes: [node], masks: [], duration: duration, start: 0)
    }
}

/// A window whose box or board changed after it was drawn: the host morphs it with `grow`.
public struct WindowUpdate: Sendable, Hashable, Codable {
    public var markIndex: Int
    public var nodeID: Int?
    public var box: Box
    public var board: String?
}

/// What an edit asks the renderer to run: Core Animation over drawn elements, `at` seconds after the call.
public enum PaintMotion: Sendable, Hashable, Codable {
    /// The pen runs backwards over `masks` (host `strokeEnd = 1 − dash`, dash 0→1), `fades` go opacity 1→0, then all are removed.
    case unpaint(masks: [Int], fades: [Int], nodes: [Int], at: Double, duration: Double, curve: CubicBezier)
    /// Elements glide to a new transform, each from its own.
    case glide(items: [GlideItem], at: Double, duration: Double, curve: CubicBezier)
}

public struct GlideItem: Sendable, Hashable, Codable {
    public var node: Int
    public var from: MarkTransform
    public var to: MarkTransform
}
