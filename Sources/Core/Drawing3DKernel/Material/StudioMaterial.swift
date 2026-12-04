import Foundation

/// What the studio shader draws a part with, resolved from the mark's material. Field layout follows
/// `DaVinci3DMaterial`.
public struct StudioMaterial: Sendable, Equatable {
    /// Linear rgb, alpha 1.
    public var color: SIMD4<Float>
    public var roughness: Float
    public var metalness: Float
    public var emissive: SIMD3<Float>
    public var opacity: Float
    public var isDoubleSided: Bool
    public var isFlatShaded: Bool
    public var usesVertexColors: Bool
    /// Linear rgb, alpha 1, at most 16. Non-empty bands turn the base color white so they multiply cleanly.
    public var bands: [SIMD4<Float>]
    public var clearcoat: Float
    public var clearcoatRoughness: Float
    public var sheen: Float
    public var isGlass: Bool
    /// xyz the plane's unit normal, w its offset. Zero when not cut.
    public var cutPlane: SIMD4<Float>
    public var cutFacesViewer: Bool

    public static let maximumBands = 16

    /// The struct's starting values, kept for any field a preset row does not set. sRGB 0.866667 grey.
    public static let initial = StudioMaterial(
        color: { () -> SIMD4<Float> in
            let grey = sRGBToLinear(Float(bitPattern: 0x3F5D_DDDE))
            return SIMD4(grey, grey, grey, 1)
        }(),
        roughness: 0.5, metalness: 0.05, emissive: .zero, opacity: 1, isDoubleSided: false, isFlatShaded: false,
        usesVertexColors: false, bands: [], clearcoat: 0, clearcoatRoughness: 0.12, sheen: 0, isGlass: false,
        cutPlane: .zero, cutFacesViewer: false)
}

/// One row of the studio preset table.
public struct StudioPreset: Sendable, Equatable {
    public var hex: String
    public var metalness: Float
    public var roughness: Float
    public var clearcoat: Float
    public var clearcoatRoughness: Float?
    public var sheen: Float
    public var opacity: Float?
    public var isGlass: Bool

    init(_ hex: String, metal: Float, rough: Float, coat: Float = 0, coatRough: Float? = nil, sheen: Float = 0,
         opacity: Float? = nil, glass: Bool = false) {
        self.hex = hex
        metalness = metal
        roughness = rough
        clearcoat = coat
        clearcoatRoughness = coatRough
        self.sheen = sheen
        self.opacity = opacity
        isGlass = glass
    }

    /// Every name in the table. `glow` also sets emissive to color × 1.2 per channel, in `StudioMaterial.resolve`.
    public static let table: [String: StudioPreset] = [
        "steel": StudioPreset("#C2C8CF", metal: 0.95, rough: 0.24),
        "alu": aluminum, "aluminum": aluminum, "aluminium": aluminum,
        "titanium": StudioPreset("#8E99A8", metal: 0.85, rough: 0.34),
        "chrome": StudioPreset("#EEF2F6", metal: 1, rough: 0.08),
        "brass": StudioPreset("#D2A64C", metal: 0.95, rough: 0.30),
        "copper": StudioPreset("#CC7F55", metal: 0.95, rough: 0.30),
        "gold": StudioPreset("#F2C14E", metal: 1, rough: 0.22),
        "iron": StudioPreset("#5E636B", metal: 0.45, rough: 0.70),
        "black": StudioPreset("#33373D", metal: 0.10, rough: 0.40, coat: 0.40),
        "rubber": StudioPreset("#34383D", metal: 0, rough: 0.85, sheen: 0.30),
        "glass": StudioPreset("#DCEBFA", metal: 0, rough: 0.06, coat: 1, opacity: 0.28, glass: true),
        "water": StudioPreset("#3F7390", metal: 0, rough: 0.05, coat: 1, opacity: 0.72, glass: true),
        "wood": StudioPreset("#C99A68", metal: 0, rough: 0.70),
        "ceramic": StudioPreset("#F5F0E6", metal: 0, rough: 0.25, coat: 0.60),
        "paper": StudioPreset("#FAF7F0", metal: 0, rough: 0.95),
        "paint": StudioPreset("#5AA8F5", metal: 0.05, rough: 0.40, coat: 0.50),
        "plastic": StudioPreset("#5AA8F5", metal: 0, rough: 0.50, coat: 0.20),
        "soft": softMatte, "matte": softMatte,
        "metal": StudioPreset("#C9D1DC", metal: 0.65, rough: 0.30, coat: 0.30),
        "glow": StudioPreset("#FF9A3C", metal: 0, rough: 0.40),
        "gloss": gloss,
    ]

    private static let aluminum = StudioPreset("#D3D5D6", metal: 0.55, rough: 0.55)
    private static let softMatte = StudioPreset("#5AA8F5", metal: 0, rough: 0.85, sheen: 0.35)

    /// A part with no `mat`, and any name that matches no row, takes this one.
    public static let gloss = StudioPreset("#B9BEC4", metal: 0, rough: 0.42, coat: 0.30, coatRough: 0.25)
}

/// The standard sRGB decode, in Float.
public func sRGBToLinear(_ value: Float) -> Float {
    if 0.04045 <= value { return powf(value * 0.9478673 + 0.0521327, 2.4) }
    return value * 0.07739938
}

public enum MaterialColor {
    /// `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa`, trimmed and case-insensitive, as sRGB 0..1. Alpha is dropped because
    /// materials use rgb only. A host with that parser passes it to `StudioMaterial.resolve`.
    @Sendable public static func parseHex(_ text: String) -> SIMD3<Float>? {
        let trimmed = jsTrimmed(text).lowercased()
        guard trimmed.hasPrefix("#") else { return nil }
        let digits = Array(trimmed.dropFirst())
        guard digits.count == 3 || digits.count == 4 || digits.count == 6 || digits.count == 8 else { return nil }
        let values = digits.map(\.hexDigitValue)
        guard values.allSatisfy({ $0 != nil }) else { return nil }
        func channel(_ index: Int) -> Float {
            if digits.count <= 4 { return Float(Double(values[index]! * 17) / 255) }
            return Float(Double(values[index * 2]! * 16 + values[index * 2 + 1]!) / 255)
        }
        return SIMD3(channel(0), channel(1), channel(2))
    }

    /// `parseHex`, decoded to linear.
    @Sendable public static func parseHexLinear(_ text: String) -> SIMD3<Float>? {
        parseHex(text).map { SIMD3(sRGBToLinear($0.x), sRGBToLinear($0.y), sRGBToLinear($0.z)) }
    }
}

extension StudioMaterial {
    /// A colour string to linear rgb.
    public typealias ColorParser = @Sendable (String) -> SIMD3<Float>?

    /// A mark's material dictionary to the shader's material: the preset row of `mat`, then its overrides in order.
    ///
    /// With a source, emissive = source × intensity, and intensity is `emissiveIntensity` if given, else 0.9 with the
    /// flag on, else 1. With neither, the preset's emissive stays.
    public static func resolve(_ material: [String: RecipeValue], parseColor: ColorParser = MaterialColor.parseHexLinear) -> StudioMaterial {
        var out = StudioMaterial.initial

        // A preset. The tint, when it parses, replaces the row's colour.
        let kind = material["mat"]?.stringValue ?? "gloss"
        let preset = StudioPreset.table[kind] ?? StudioPreset.gloss
        let tint = material["tint"]?.stringValue.flatMap(parseColor)
        let base = tint ?? parseColor(preset.hex) ?? MaterialColor.parseHexLinear(preset.hex) ?? .zero
        out.color = SIMD4(base, 1)
        out.metalness = preset.metalness
        out.roughness = preset.roughness
        out.clearcoat = preset.clearcoat
        if let coatRough = preset.clearcoatRoughness { out.clearcoatRoughness = coatRough }
        out.sheen = preset.sheen
        if let opacity = preset.opacity { out.opacity = opacity }
        out.isGlass = preset.isGlass
        if kind == "glow" { out.emissive = base * 1.2 }

        if let color = material["color"]?.stringValue.flatMap(parseColor) {
            out.color = SIMD4(color, 1)
            if kind == "glow" { out.emissive = color * 1.2 }
        }

        if let roughness = number(material["roughness"]) { out.roughness = min(1, max(0, roughness)) }
        if let metalness = number(material["metalness"]) { out.metalness = min(1, max(0, metalness)) }
        // Only below 1, floored at 0: `opacity: 1` does not make preset glass opaque.
        if let opacity = number(material["opacity"]), opacity < 1 { out.opacity = max(0, opacity) }

        let glowFlag = flag(material["glow"])
        let emissiveColor = material["emissive"]?.stringValue.flatMap(parseColor)
        if glowFlag || emissiveColor != nil {
            let source = emissiveColor ?? SIMD3(out.color.x, out.color.y, out.color.z)
            let intensity = number(material["emissiveIntensity"]) ?? (glowFlag ? 0.9 : 1)
            out.emissive = source * intensity
        }

        if flag(material["double"]) { out.isDoubleSided = true }
        if flag(material["flat"]) { out.isFlatShaded = true }

        let bands = (material["bands"]?.arrayValue ?? []).compactMap { $0.stringValue.flatMap(parseColor) }
        if !bands.isEmpty {
            out.bands = bands.prefix(maximumBands).map { SIMD4($0, 1) }
            out.color = SIMD4(1, 1, 1, out.color.w)
        }

        if let list = material["cut"]?.arrayValue {
            let values = list.compactMap(number)
            if values.count == 4 {
                let normal = SIMD3(values[0], values[1], values[2])
                let length = (normal.x * normal.x + normal.y * normal.y + normal.z * normal.z).squareRoot()
                if length > 0.001 {
                    let unit = normal / length
                    out.cutPlane = SIMD4(unit, values[3])
                    out.cutFacesViewer = flag(material["cutFacing"])
                }
            }
        }
        return out
    }

    private static func number(_ value: RecipeValue?) -> Float? {
        value?.finiteNumber.map(Float.init)
    }

    /// `as? Bool` on a value from the wire: true, or the number 1.
    private static func flag(_ value: RecipeValue?) -> Bool {
        switch value {
        case .bool(let on)?: return on
        case .number(let number)?: return number == 1
        default: return false
        }
    }
}
