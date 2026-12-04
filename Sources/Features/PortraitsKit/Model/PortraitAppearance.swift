import Foundation

/// A portrait's full look.
public struct HelpiiPortraitAppearance: Sendable, Hashable {
    public var hairstyle: HelpiiPortraitHairstyle
    public var hairColor: HelpiiPortraitColorway
    public var outfitStyle: HelpiiPortraitOutfit
    public var outfitColor: HelpiiPortraitColorway
    public var accentColor: HelpiiPortraitColorway
    public var skinTone: HelpiiPortraitSkinTone
    public var eyeColor: HelpiiPortraitColorway
    public var backgroundColor: HelpiiPortraitColorway

    public init(
        hairstyle: HelpiiPortraitHairstyle,
        hairColor: HelpiiPortraitColorway,
        outfitStyle: HelpiiPortraitOutfit,
        outfitColor: HelpiiPortraitColorway,
        accentColor: HelpiiPortraitColorway,
        skinTone: HelpiiPortraitSkinTone,
        eyeColor: HelpiiPortraitColorway,
        backgroundColor: HelpiiPortraitColorway
    ) {
        self.hairstyle = hairstyle
        self.hairColor = hairColor
        self.outfitStyle = outfitStyle
        self.outfitColor = outfitColor
        self.accentColor = accentColor
        self.skinTone = skinTone
        self.eyeColor = eyeColor
        self.backgroundColor = backgroundColor
    }

    /// The legacy initializer every default goes through.
    public init(hairstyle: HelpiiPortraitHairstyle, colorway: HelpiiPortraitColorway) {
        self.init(
            hairstyle: hairstyle,
            hairColor: colorway,
            outfitStyle: hairstyle.pack.outfits[0],
            outfitColor: colorway,
            accentColor: colorway,
            skinTone: colorway.defaultSkin,
            eyeColor: colorway,
            backgroundColor: hairstyle.pack == .classicClouds ? colorway.classicBackground : colorway
        )
    }

    public var pack: HelpiiPortraitPack { hairstyle.pack }
    public var isCloud: Bool { hairstyle.isCloud }

    /// Accessibility label of the portrait view.
    public var accessibilityLabel: String {
        let colour = isCloud ? hairColor.colorwayName : hairColor.hairName
        return "\(colour) Helpii, \(hairstyle.displayName)"
    }
}

extension HelpiiPortraitAppearance: Codable {
    /// Written by every encode. Its absence on decode triggers the background migration.
    public static let backgroundPaletteVersion = 1

    enum CodingKeys: String, CodingKey {
        case hairstyle, hairColor, outfitStyle, outfitColor, accentColor, skinTone, eyeColor, backgroundColor
        case backgroundPaletteVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        func value<T: RawRepresentable>(_ key: CodingKeys, default fallback: T) -> T where T.RawValue == String {
            guard let raw = (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil else { return fallback }
            return T(rawValue: raw) ?? fallback
        }

        // Each missing or unknown field falls back in this order.
        let legacy = HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue)
        let hairstyle = value(.hairstyle, default: legacy.hairstyle)
        let hairColor = value(.hairColor, default: legacy.hairColor)
        let outfitStyle = value(.outfitStyle, default: hairstyle.pack.outfits[0])
        let outfitColor = value(.outfitColor, default: hairColor)
        let accentColor = value(.accentColor, default: outfitColor)
        let skinTone = value(.skinTone, default: hairColor.defaultSkin)
        let eyeColor = value(.eyeColor, default: outfitColor)
        let isClassic = hairstyle.pack == .classicClouds
        var background = value(.backgroundColor, default: isClassic ? hairColor.classicBackground : hairColor)

        if isClassic {
            let version = (try? container.decodeIfPresent(Int.self, forKey: .backgroundPaletteVersion)) ?? nil
            if version == nil, background == hairColor.legacyClassicBackground {
                background = hairColor.classicBackground
            }
        }

        self.init(
            hairstyle: hairstyle,
            hairColor: hairColor,
            outfitStyle: outfitStyle,
            outfitColor: outfitColor,
            accentColor: accentColor,
            skinTone: skinTone,
            eyeColor: eyeColor,
            backgroundColor: background
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hairstyle, forKey: .hairstyle)
        try container.encode(hairColor, forKey: .hairColor)
        try container.encode(outfitStyle, forKey: .outfitStyle)
        try container.encode(outfitColor, forKey: .outfitColor)
        try container.encode(accentColor, forKey: .accentColor)
        try container.encode(skinTone, forKey: .skinTone)
        try container.encode(eyeColor, forKey: .eyeColor)
        try container.encode(backgroundColor, forKey: .backgroundColor)
        try container.encode(Self.backgroundPaletteVersion, forKey: .backgroundPaletteVersion)
    }
}
