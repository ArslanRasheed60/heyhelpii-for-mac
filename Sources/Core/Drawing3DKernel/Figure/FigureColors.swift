/// The engine side of a part's colours. A `figure()` part's colour names mean the colours real things of that name have
/// (`REAL_TONES`); light keeps the vivid 2D tones (`TONES`).
public enum FigureColors {
    /// 2D marks, `scene3d`, glow tints, emissive and labels.
    public static let tones: [String: String] = [
        "ink": "#30333A", "white": "#FFFFFF", "grey": "#7E838D", "butter": "#FFD84D", "sun": "#FFB930", "orange": "#FF9A3C",
        "peach": "#FFB59A", "coral": "#F2706B", "red": "#E5484D", "pink": "#F59AB5", "lilac": "#A897F5", "violet": "#6E5BD8",
        "sky": "#5AA8F5", "blue": "#1F5FCC", "mint": "#7ED6A0", "leaf": "#3E9E5C", "brown": "#A0673D", "tan": "#D9A877",
        "cream": "#FFF3D6",
    ]

    /// `figure()` material colours.
    public static let realTones: [String: String] = [
        "ink": "#2C2E33", "white": "#E8E6E1", "grey": "#8B8E93", "butter": "#E0C477", "sun": "#D6A83C", "orange": "#C9692E",
        "peach": "#D8A287", "coral": "#C1604F", "red": "#A8352D", "pink": "#C7848F", "lilac": "#9E92C0", "violet": "#5D4D90",
        "sky": "#8AAFCC", "blue": "#2F5689", "mint": "#94BCA2", "leaf": "#53794A", "brown": "#6D4A2F", "tan": "#B9946F",
        "cream": "#E4D9C2",
    ]

    /// Other words for the tones, and two colours with no tone of their own.
    static let colorWords: [String: String] = [
        "yellow": "sun", "gold": "sun", "golden": "sun", "purple": "violet", "lavender": "lilac", "green": "leaf",
        "lightgreen": "mint", "darkgreen": "leaf", "lightblue": "sky", "darkblue": "blue", "navy": "blue", "black": "ink",
        "gray": "grey", "lightgrey": "grey", "lightgray": "grey", "beige": "cream", "rose": "pink", "magenta": "pink",
        "salmon": "peach", "skyblue": "sky", "lime": "mint", "teal": "#2A9D8F", "turquoise": "#2EC4B6",
    ]

    public static func normalized(_ color: String) -> String {
        let key = jsRemovingSpacesAndDashes(color.lowercased())
        if tones[key] != nil { return key }
        return colorWords[key] ?? jsTrimmed(color)
    }

    /// `realTone(normColor(c))`: passes through anything that is not a tone. An empty colour is ink.
    public static func real(_ color: String) -> String {
        let name = normalized(color)
        if let tone = realTones[name] { return tone }
        return name.isEmpty ? realTones["ink"]! : name
    }

    public static func helpii(_ color: String) -> String {
        let name = normalized(color)
        if let tone = tones[name] { return tone }
        return name.isEmpty ? tones["ink"]! : name
    }

    /// The `mat` words the engine knows. Anything else is gloss with that word as its tint.
    public static let materialKinds: Set<String> = [
        "steel", "alu", "aluminum", "aluminium", "titanium", "chrome", "brass", "copper", "gold", "iron", "black", "rubber",
        "glass", "water", "wood", "ceramic", "paper", "gloss", "paint", "plastic", "soft", "matte", "metal", "glow",
    ]

    static let materialKeys = ["color", "roughness", "metalness", "emissive", "emissiveIntensity", "opacity", "double", "flat",
                               "bands", "colors", "glow"]

    private static func convertedReal(_ value: RecipeValue) -> RecipeValue {
        if case .string(let text) = value { return .string(real(text)) }
        return value
    }

    private static func convertedHelpii(_ value: RecipeValue) -> RecipeValue {
        if case .string(let text) = value { return .string(helpii(text)) }
        return value
    }

    /// Step 3 of the pipeline: the material keys picked from a part's params with their colours converted, then `mat`
    /// parsed into `mat` and `tint`.
    static func material(from params: [String: RecipeValue]) -> [String: RecipeValue] {
        var material: [String: RecipeValue] = [:]
        for key in materialKeys {
            if let value = params[key] { material[key] = value }
        }
        if let color = material["color"], color != .null { material["color"] = convertedReal(color) }
        if let emissive = material["emissive"], emissive != .null { material["emissive"] = convertedHelpii(emissive) }
        for key in ["bands", "colors"] {
            if let list = material[key]?.arrayValue { material[key] = .array(list.map(convertedReal)) }
        }

        if case .string(let text)? = params["mat"] {
            let trimmed = jsTrimmed(text)
            if !trimmed.isEmpty {
                let pieces = trimmed.lowercased().split(separator: ":", omittingEmptySubsequences: false).map { jsTrimmed(String($0)) }
                let kind = pieces[0]
                let tint = pieces.count > 1 ? pieces[1] : ""
                let known = materialKinds.contains(kind)
                material["mat"] = .string(known ? kind : "gloss")
                let tintWord = !tint.isEmpty ? tint : (known ? "" : kind)
                if !tintWord.isEmpty {
                    material["tint"] = .string(kind == "glow" ? helpii(tintWord) : real(tintWord))
                }
            }
        }
        return material
    }
}
