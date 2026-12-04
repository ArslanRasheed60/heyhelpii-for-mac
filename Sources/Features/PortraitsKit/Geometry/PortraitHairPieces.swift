import CoreGraphics

/// Hair and outfit lists for an appearance. Cloud hairstyles have none.
public enum PortraitHairPieces {
    public static func back(_ hairstyle: HelpiiPortraitHairstyle, framing: HelpiiPortraitFraming) -> [PortraitPiece] {
        switch hairstyle.pack {
        case .puffPals: return PuffPalsHairData.back(hairstyle, framing: framing)
        case .kiCrew: return KiCrewHairData.back(hairstyle, framing: framing)
        case .arcadeAllStars: return ArcadeHairData.back(hairstyle)
        case .storybookSpirits: return StorybookHairData.back(hairstyle, framing: framing)
        case .cloudClub, .classicClouds: return []
        }
    }

    public static func front(_ hairstyle: HelpiiPortraitHairstyle) -> [PortraitPiece] {
        switch hairstyle.pack {
        case .puffPals: return PuffPalsHairData.front(hairstyle)
        case .kiCrew: return KiCrewHairData.front(hairstyle)
        case .arcadeAllStars: return ArcadeHairData.front(hairstyle)
        case .storybookSpirits: return StorybookHairData.front(hairstyle)
        case .cloudClub, .classicClouds: return []
        }
    }

    /// Pack outfit pieces. Empty for the five base outfits.
    public static func outfit(_ outfit: HelpiiPortraitOutfit) -> [PortraitPiece] {
        PackOutfitData.pieces(outfit)
    }
}
