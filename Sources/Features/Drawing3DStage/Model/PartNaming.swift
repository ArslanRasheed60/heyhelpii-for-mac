import Foundation
import simd

/// What a click reports.
public struct StageClick: Sendable, Equatable {
    public var name: String
    public var partID: String?
    public var isLabelled: Bool
}

/// Naming of a clicked part.
public enum PartNaming {
    /// The 19 words and the 2D `TONES` values, in the table's order.
    static let colorWords: [(String, SIMD3<Float>)] = [
        ("black", hex("#30333A")), ("white", hex("#FFFFFF")), ("grey", hex("#7E838D")), ("yellow", hex("#FFD84D")),
        ("golden", hex("#FFB930")), ("orange", hex("#FF9A3C")), ("peach", hex("#FFB59A")), ("coral", hex("#F2706B")),
        ("red", hex("#E5484D")), ("pink", hex("#F59AB5")), ("lilac", hex("#A897F5")), ("violet", hex("#6E5BD8")),
        ("light blue", hex("#5AA8F5")), ("blue", hex("#1F5FCC")), ("mint", hex("#7ED6A0")), ("green", hex("#3E9E5C")),
        ("brown", hex("#A0673D")), ("tan", hex("#D9A877")), ("cream", hex("#FFF3D6")),
    ]

    private static func hex(_ text: String) -> SIMD3<Float> {
        let c = StageColor.parse(text)!
        return SIMD3(c.x, c.y, c.z)
    }

    static func shapeWord(kind: String) -> String {
        switch kind {
        case "sphere": return "ball"
        case "box": return "block"
        case "torus", "ring": return "ring"
        case "cylinder": return "cylinder"
        case "cone": return "cone"
        case "capsule": return "capsule"
        case "tube": return "tube"
        default: return "part"
        }
    }

    /// Nearest word in sRGB.
    public static func colorWord(linear c: SIMD3<Float>) -> String {
        let s = SIMD3(StageColor.linearToSRGB(c.x), StageColor.linearToSRGB(c.y), StageColor.linearToSRGB(c.z))
        return colorWords.min { distance_squared($0.1, s) < distance_squared($1.1, s) }!.0
    }

    /// `_`, `-` to spaces.
    static func humanize(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
    }

    public static func name(of node: FigureNode?) -> String {
        guard let node else { return "this part" }
        if let name = node.name, !name.isEmpty { return "the " + humanize(name) }
        let shape = shapeWord(kind: node.kind)
        if !node.material.bands.isEmpty, !node.material.usesVertexColors { return "the striped " + shape }
        let c = node.material.color
        return "the " + colorWord(linear: SIMD3(c.x, c.y, c.z)) + " " + shape
    }
}
