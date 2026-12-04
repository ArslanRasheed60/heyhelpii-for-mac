import DrawingMarks
import DrawingPacing
import Foundation

/// Maps real marks onto what the pacer needs. Geometry stays raw here because `natural()` reads raw values.
public enum PacedMarkMapping {
    public static func pacedMark(for mark: Mark) -> PacedMark {
        let outline = mark.outline != false
        var paced = PacedMark(
            shape(of: mark),
            role: mark.role.map { DrawingPacing.MarkRole(rawValue: $0.rawValue) },
            outline: outline,
            together: mark.together == true,
            hasFill: isFilled(mark),
            fillAlpha: mark.fillAlpha,
            box: MarkBoxes.markBox(mark).map { CanvasBox(minX: $0.x0, minY: $0.y0, maxX: $0.x1, maxY: $0.y1) },
            at: mark.at.flatMap(point),
            step: mark.step.map(stepNumber),
            turn: mark.turn,
            hasStage: mark.stage != nil,
            isSourcePlate: mark.sourcePlate == true,
            action: PacedMark.HostAction(
                ring: mark.ring,
                box: mark.box.map { [$0.x, $0.y, $0.w, $0.h] },
                label: mark.label,
                payload: mark.payload,
                query: mark.query,
                link: mark.link
            ),
            editEstimate: mark.estimate
        )
        if mark.kind == .text, mark.style == TextStyle.caps {
            paced.painted = .writtenText(mark.text ?? "undefined", caps: true)  // Caps paints 2n − 1 units
        }
        return paced
    }

    public static func say(_ say: DrawingMarks.ProgramSay) -> DrawingPacing.ProgramSay {
        DrawingPacing.ProgramSay(text: say.text, at: say.at, step: stepNumber(say.step), turn: say.turn)
    }

    /// The pacer compares steps only for equality, and keys them as whole numbers. A program may write `step(1.5)`, so
    /// any other value gets a number of its own that no whole step can collide with.
    static func stepNumber(_ step: Double) -> Int {
        if step == step.rounded(), abs(step) < 1e15 { return Int(step) }
        return Int(truncatingIfNeeded: step.bitPattern >> 1) | (1 << 61)
    }

    private static func point(_ p: CGPoint) -> CanvasPoint? {
        p.x.isFinite && p.y.isFinite ? CanvasPoint(Double(p.x), Double(p.y)) : nil
    }

    private static func points(_ list: [CGPoint]?) -> [CanvasPoint?] { (list ?? []).map(point) }

    private static func isFilled(_ mark: Mark) -> Bool {
        !(mark.fill ?? "").isEmpty  // the program reads `!m.fill`, so "none" still counts
    }

    private static func shape(of m: Mark) -> PacedMark.Shape {
        switch m.kind {
        case .line: return .line(points: points(m.pts), dash: m.dash != nil, marquee: m.marquee != nil)
        case .arrow: return .arrow(points: points(m.pts))
        case .circle: return .circle(radius: m.r, radiusX: m.rx, radiusY: m.ry)
        case .ellipse: return .ellipse(radius: m.r, radiusX: m.rx, radiusY: m.ry)
        case .rect: return .rect(width: m.w, height: m.h)
        case .poly: return .poly(points: points(m.pts), marquee: m.marquee != nil)
        case .path: return .path(data: m.d)
        case .dot: return .dot(radius: m.r)
        case .highlight: return .highlight
        case .text: return .text(m.text ?? "undefined")
        case .label3d: return .label3d(m.text ?? "undefined")
        case .molecule: return .molecule
        case .image: return .image
        case .window: return .window
        case .stage3d: return .stage3d
        case .part3d: return .part3d(isCopyOrGroup: m.copyOf != nil || m.partKind == "group")
        case .motion3d: return .motion3d
        case .camera3d: return .camera3d
        case .tick3d: return .tick3d
        case .edit:
            let op = m.op
            let kind = op.flatMap { EditOperation.Kind(rawValue: $0.kind.rawValue) } ?? .other
            return .edit(EditOperation(kind: kind, turn: op?.turn, keep: op?.keep))
        default: return .other(m.kind.rawValue)
        }
    }
}
