import Foundation

/// Sixty hairstyles in index order. Raw values are the persisted strings and the display names.
public enum HelpiiPortraitHairstyle: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case bob = "Soft bob", topknot = "Spiral bun", pixie = "Wild pixie", twinBuns = "Space buns"
    case waves = "Long waves", curls = "Curly crop", ponytail = "High pony", undercut = "Undercut"
    case braids = "Twin braids", puff = "Cloud puff"
    case flame = "Flame spikes", comet = "Comet sweep", partedSpikes = "Split spikes", bladeTail = "Blade ponytail"
    case crest = "Rising crest", crescent = "Crescent crop", storm = "Storm mane", monkKnot = "Temple knot"
    case windTails = "Wind tails", haloBob = "Orbit bob"
    case heroCap = "Hero cap", foxHood = "Fox hood", knightHelm = "Knight helm", crown = "Star crown"
    case robot = "Robot shell", leafCap = "Leaf cap", pilot = "Pilot helmet", bearHood = "Bear hood"
    case jester = "Jester hat", pirate = "Captain hat"
    case cloudCumulus = "Cumulus", cloudCotton = "Cotton", cloudRipple = "Ripple", cloudBillow = "Billow"
    case cloudBloom = "Bloom", cloudTuft = "Tuft", cloudDrift = "Drift", cloudPillow = "Pillow"
    case cloudNimbus = "Nimbus", cloudWisp = "Wisp"
    case classicSky = "Sky wash", classicPeach = "Peach haze", classicMeadow = "Meadow mist"
    case classicSunbeam = "Sunbeam blend", classicTwilight = "Twilight swirl", classicApricot = "Apricot glow"
    case classicPetal = "Petal drift", classicBluebell = "Bluebell breeze", classicSherbet = "Sherbet skies"
    case classicMoonbeam = "Moonbeam mist"
    case seedHood = "Seed hood", ribbonBob = "Ribbon bob", sleepyEars = "Sleepy ears", meadowHat = "Meadow hat"
    case catKerchief = "Cat kerchief", windPart = "Wind part", candleTuft = "Candle tuft"
    case berryBraids = "Berry braids", acornCap = "Acorn cap", moonMantle = "Moon mantle"

    public var id: String { rawValue }
    public var displayName: String { rawValue }

    /// Pack membership by index range.
    public var pack: HelpiiPortraitPack {
        switch Self.indexes[self] ?? 0 {
        case 0..<10: return .puffPals
        case 10..<20: return .kiCrew
        case 30..<40: return .cloudClub
        case 40..<50: return .classicClouds
        case 50..<60: return .storybookSpirits
        default: return .arcadeAllStars
        }
    }

    public var isCloud: Bool { pack.isCloud }

    private static let indexes: [HelpiiPortraitHairstyle: Int] = Dictionary(
        uniqueKeysWithValues: allCases.enumerated().map { ($0.element, $0.offset) })
}

/// Raw values are the persisted strings and the display names for cloud packs.
public enum HelpiiPortraitColorway: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case blue = "Blue", coral = "Coral", mint = "Mint", honey = "Honey", violet = "Violet"
    case ember = "Ember", rose = "Rose", cobalt = "Cobalt", peach = "Peach", moon = "Moon"

    public var id: String { rawValue }
    public var colorwayName: String { rawValue }

    /// Name used for hair colours outside the cloud packs.
    public var hairName: String {
        switch self {
        case .blue: return "Ocean"
        case .coral: return "Coral"
        case .mint: return "Jade"
        case .honey: return "Golden"
        case .violet: return "Violet"
        case .ember: return "Auburn"
        case .rose: return "Rose"
        case .cobalt: return "Midnight"
        case .peach: return "Chestnut"
        case .moon: return "Silver"
        }
    }

    /// Hue used to seed classic cloud traits.
    public var classicHue: Double {
        switch self {
        case .blue: return 0.57
        case .coral: return 0.02
        case .mint: return 0.4
        case .honey: return 0.13
        case .violet: return 0.75
        case .ember: return 0.07
        case .rose: return 0.9
        case .cobalt: return 0.65
        case .peach: return 0.04
        case .moon: return 0.52
        }
    }

    /// Skin picked when an appearance only names a colourway.
    public var defaultSkin: HelpiiPortraitSkinTone {
        switch self {
        case .blue, .coral: return .peach
        case .mint, .violet: return .warmTan
        case .honey, .rose: return .sand
        case .ember, .peach: return .caramel
        case .cobalt: return .cocoa
        case .moon: return .deep
        }
    }

    /// Current classic cloud background.
    public var classicBackground: HelpiiPortraitColorway {
        switch self {
        case .blue, .violet, .cobalt: return .mint
        case .coral, .ember, .rose, .peach: return .honey
        case .mint: return .peach
        case .honey: return .rose
        case .moon: return .blue
        }
    }

    /// Classic cloud background before `backgroundPaletteVersion` existed.
    public var legacyClassicBackground: HelpiiPortraitColorway {
        switch self {
        case .blue, .ember: return .blue
        case .coral, .cobalt: return .coral
        case .mint, .rose: return .mint
        case .honey: return .honey
        case .violet, .peach: return .violet
        case .moon: return .moon
        }
    }
}

/// Raw values are the persisted strings. The first five are drawn by the body builder itself.
public enum HelpiiPortraitOutfit: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case classic, hoodie, dress, overalls, jacket
    case gi, battleArmor, trainingSuit, monkRobe, flightSuit
    case adventurer, knightArmor, royalDress, spaceSuit, mascotSuit
    case forestPoncho, courierDress, gardenApron, travelCoat, lanternRobe

    public var id: String { rawValue }

    var rawIndex: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public var displayName: String {
        switch self {
        case .classic: return "Classic"
        case .hoodie: return "Hoodie"
        case .dress: return "Dress"
        case .overalls: return "Overalls"
        case .jacket: return "Jacket"
        case .gi: return "Martial arts gi"
        case .battleArmor: return "Battle armor"
        case .trainingSuit: return "Training suit"
        case .monkRobe: return "Monk robe"
        case .flightSuit: return "Flight suit"
        case .adventurer: return "Adventurer"
        case .knightArmor: return "Knight armor"
        case .royalDress: return "Royal dress"
        case .spaceSuit: return "Space suit"
        case .mascotSuit: return "Mascot suit"
        case .forestPoncho: return "Forest poncho"
        case .courierDress: return "Courier dress"
        case .gardenApron: return "Garden apron"
        case .travelCoat: return "Travel coat"
        case .lanternRobe: return "Lantern robe"
        }
    }
}

/// Raw values are the persisted strings.
public enum HelpiiPortraitSkinTone: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case porcelain, peach, sand, warmTan, caramel, cocoa, umber, deep

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .porcelain: return "Porcelain"
        case .peach: return "Peach"
        case .sand: return "Sand"
        case .warmTan: return "Warm tan"
        case .caramel: return "Caramel"
        case .cocoa: return "Cocoa"
        case .umber: return "Umber"
        case .deep: return "Deep"
        }
    }
}

/// Raw values are also the accessibility values.
public enum HelpiiPortraitExpression: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case curious = "Curious", listening = "Listening", thinking = "Thinking", happy = "Happy", sleepy = "Sleepy"
    case surprised = "Surprised", skeptical = "Skeptical", shy = "Shy", excited = "Excited", laughing = "Laughing"
    case determined = "Focused", loving = "Heart eyes", sad = "Concerned"

    public var id: String { rawValue }
    public var accessibilityValue: String { rawValue }
}

public enum HelpiiPortraitReaction: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case wave = "Wave", wink = "Wink", boop = "Boop", giggle = "Giggle", celebrate = "Celebrate", dance = "Dance"

    public var id: String { rawValue }
    public var displayName: String { rawValue }
}

public enum HelpiiPortraitFraming: Int, CaseIterable, Sendable, Hashable {
    case fullBody, faceOnly, outfitDetail, hairDetail, skinDetail, eyesDetail

    /// `fullBody` and `outfitDetail` are never framed in this build.
    public var normalized: HelpiiPortraitFraming {
        switch self {
        case .fullBody, .outfitDetail: return .faceOnly
        default: return self
        }
    }
}

/// Raw values are the strings stored by the account pack assignment.
public enum HelpiiPortraitPack: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case puffPals, kiCrew, arcadeAllStars, cloudClub, classicClouds, storybookSpirits

    public var id: String { rawValue }

    public var isCloud: Bool { self == .cloudClub || self == .classicClouds }

    public var displayName: String {
        switch self {
        case .puffPals: return "Puff Pals"
        case .kiCrew: return "Ki Crew"
        case .arcadeAllStars: return "Arcade All-Stars"
        case .cloudClub: return "Cloud Club"
        case .classicClouds: return "Dreamy Cloud"
        case .storybookSpirits: return "Storybook Spirits"
        }
    }

    public var tagline: String {
        switch self {
        case .puffPals: return "Small heroes with big hearts"
        case .kiCrew: return "Brave little fighters"
        case .arcadeAllStars: return "Everyone gets a signature move"
        case .cloudClub: return "Fluffy shapes, bold characters"
        case .classicClouds: return "The first dreamy little clouds"
        case .storybookSpirits: return "Small magic in ordinary days"
        }
    }

    /// Outfits offered by the pack.
    public var outfits: [HelpiiPortraitOutfit] {
        switch self {
        case .puffPals: return [.classic, .hoodie, .dress, .overalls, .jacket]
        case .kiCrew: return [.gi, .battleArmor, .trainingSuit, .monkRobe, .flightSuit]
        case .arcadeAllStars: return [.adventurer, .knightArmor, .royalDress, .spaceSuit, .mascotSuit]
        case .cloudClub, .classicClouds: return [.classic]
        case .storybookSpirits: return [.forestPoncho, .courierDress, .gardenApron, .travelCoat, .lanternRobe]
        }
    }
}

/// Fill slot of a hair or outfit piece. `nil` at a use site means no fill.
public enum HelpiiPortraitHairFill: Int, CaseIterable, Sendable, Hashable {
    case hair, hairShadow, hairHighlight, outfit, accent
}

public enum AgentCloudFaceMood: Int, CaseIterable, Sendable, Hashable {
    case running, happy, sad, sleepy

    /// Expression when no override is set.
    public var expression: HelpiiPortraitExpression {
        switch self {
        case .running: return .thinking
        case .happy: return .happy
        case .sad: return .sad
        case .sleepy: return .sleepy
        }
    }
}

public enum AgentCloudSilhouette: Int, CaseIterable, Sendable, Hashable {
    case wide, compact
}

/// The four cursor colours that select a classic cloud.
public enum OverlayCursorColorChoice: Int, CaseIterable, Sendable, Hashable {
    case red, blue, yellow, green
    // Added colours, appended so existing raw values (0–3) keep their meaning.
    case purple, pink, orange, teal, indigo, graphite

    /// The default with no saved choice.
    public static let `default` = OverlayCursorColorChoice.blue

    /// Value stored under `overlayCursorColorHex`.
    public var hex: String {
        switch self {
        case .red: return "#FF4C4C"
        case .blue: return "#3380FF"
        case .yellow: return "#D4A017"
        case .green: return "#26C281"
        case .purple: return "#8E5CF7"
        case .pink: return "#FF5CA8"
        case .orange: return "#FF8A2B"
        case .teal: return "#14B8C4"
        case .indigo: return "#5856D6"
        case .graphite: return "#6E6E73"
        }
    }

    /// First choice whose hex matches, otherwise blue.
    public init(storedHex: String?) {
        self = Self.allCases.first { $0.hex == storedHex } ?? Self.default
    }

    /// Classic cloud for a cursor colour.
    public var classicAppearance: HelpiiPortraitAppearance {
        switch self {
        case .red: return HelpiiPortraitAppearance(hairstyle: .classicPeach, colorway: .coral)
        case .blue: return HelpiiPortraitAppearance(hairstyle: .classicSky, colorway: .blue)
        case .yellow: return HelpiiPortraitAppearance(hairstyle: .classicSunbeam, colorway: .honey)
        case .green: return HelpiiPortraitAppearance(hairstyle: .classicMeadow, colorway: .mint)
        // No classic cloud exists for the added colours.
        case .purple, .indigo, .graphite: return OverlayCursorColorChoice.blue.classicAppearance
        case .pink: return OverlayCursorColorChoice.red.classicAppearance
        case .orange: return OverlayCursorColorChoice.yellow.classicAppearance
        case .teal: return OverlayCursorColorChoice.green.classicAppearance
        }
    }
}
