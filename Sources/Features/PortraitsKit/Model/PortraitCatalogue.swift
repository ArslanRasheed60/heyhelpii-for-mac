import Foundation

/// A named catalogue character. Optional fields fall back to the base appearance.
public struct HelpiiPortraitCharacter: Sendable, Hashable, Identifiable {
    public var name: String
    public var introduction: String
    public var hairstyle: HelpiiPortraitHairstyle
    public var colorway: HelpiiPortraitColorway
    public var outfitStyle: HelpiiPortraitOutfit
    public var outfitColor: HelpiiPortraitColorway?
    public var accentColor: HelpiiPortraitColorway?
    public var skinTone: HelpiiPortraitSkinTone?
    public var eyeColor: HelpiiPortraitColorway?

    public var id: String { name }

    /// Unset colours come from the base appearance; set ones override it.
    public var appearance: HelpiiPortraitAppearance {
        var look = HelpiiPortraitAppearance(hairstyle: hairstyle, colorway: colorway)
        look.outfitStyle = outfitStyle
        if let outfitColor { look.outfitColor = outfitColor }
        if let accentColor { look.accentColor = accentColor }
        if let skinTone { look.skinTone = skinTone }
        if let eyeColor { look.eyeColor = eyeColor }
        return look
    }
}

public enum HelpiiPortraitCatalogue {
    private typealias Entry = HelpiiPortraitCharacter

    public static func characters(in pack: HelpiiPortraitPack) -> [HelpiiPortraitCharacter] {
        switch pack {
        case .puffPals: return puffPals
        case .kiCrew: return kiCrew
        case .arcadeAllStars: return arcadeAllStars
        case .cloudClub: return cloudClub
        case .classicClouds: return classicClouds
        case .storybookSpirits: return storybookSpirits
        }
    }

    /// Puff Pals character for a seed: djb2 over UTF-8 modulo the catalogue.
    public static func character(forSeed seed: String) -> HelpiiPortraitCharacter {
        puffPals[Int(IdentityHash.djb2(utf8: seed) % UInt64(puffPals.count))]
    }

    static let puffPals: [HelpiiPortraitCharacter] = [
        Entry("Blue", "Curious by nature. Glad to see you.", .bob, .blue, .classic, nil, nil, nil, nil),
        Entry("Poppy", "Tiny bun, huge plans.", .topknot, .coral, .classic, nil, nil, nil, nil),
        Entry("Sprout", "A cowlick for sure, a plan most likely.", .pixie, .mint, .classic, nil, nil, nil, nil),
        Entry("Sunny", "Two buns, all bright side.", .twinBuns, .honey, .classic, nil, nil, nil, nil),
        Entry("Lumi", "Head of soft waves, mind like a laser.", .waves, .violet, .classic, nil, nil, nil, nil),
        Entry("Ember", "Each curl hides a little trouble.", .curls, .ember, .classic, nil, nil, nil, nil),
        Entry("Peppy", "Ponytail on, ready for anything.", .ponytail, .rose, .classic, nil, nil, nil, nil),
        Entry("Indie", "Calm and sure, fringe with an attitude.", .undercut, .cobalt, .classic, nil, nil, nil, nil),
        Entry("Coco", "Ties up your loose threads in tidy braids.", .braids, .peach, .classic, nil, nil, nil, nil),
        Entry("Mochi", "Fluffy hair, all ears.", .puff, .moon, .classic, nil, nil, nil, nil),
    ]

    static let kiCrew: [HelpiiPortraitCharacter] = [
        Entry("Kiro", "Short in height, huge in heart.", .flame, .cobalt, .gi, .cobalt, nil, .sand, .cobalt),
        Entry("Sora", "Forever heading somewhere further.", .comet, .honey, .battleArmor, .honey, .blue, .cocoa, .honey),
        Entry("Ren", "Stays calm, answers right on cue.", .partedSpikes, .violet, .trainingSuit, .violet, nil, .peach, .violet),
        Entry("Aiko", "Gentle grin, clever strategy.", .bladeTail, .peach, .gi, .peach, nil, .caramel, .peach),
        Entry("Taro", "Shows up early, never quits.", .crest, .coral, .battleArmor, .coral, .peach, .deep, .coral),
        Entry("Nami", "Tough tasks look easy around here.", .crescent, .blue, .flightSuit, .blue, nil, .porcelain, .blue),
        Entry("Zeno", "Calm right up to the big moment.", .storm, .moon, .trainingSuit, .moon, nil, .umber, .moon),
        Entry("Kuma", "Breathes in, then makes it count.", .monkKnot, .ember, .monkRobe, .ember, .peach, .warmTan, .ember),
        Entry("Rumi", "Double the bounce, double the ponytails.", .windTails, .rose, .gi, .rose, nil, .sand, .rose),
        Entry("Iona", "Small traveler, star-sized dreams.", .haloBob, .mint, .flightSuit, .mint, nil, .cocoa, .mint),
    ]

    static let arcadeAllStars: [HelpiiPortraitCharacter] = [
        Entry("Dash", "Hands on, let's build.", .heroCap, .coral, .adventurer, .blue, nil, .peach, .honey),
        Entry("Pip", "Fast feet, sharp mind.", .foxHood, .ember, .mascotSuit, .ember, nil, .sand, .mint),
        Entry("Rook", "Small, bold, and guarding your back.", .knightHelm, .moon, .knightArmor, .moon, nil, .deep, .blue),
        Entry("Luma", "Polite as a queen, sly as a fox.", .crown, .honey, .royalDress, .rose, nil, .caramel, .violet),
        Entry("Bolt", "Whirr, click, job well done.", .robot, .mint, .spaceSuit, .mint, nil, .cocoa, .honey),
        Entry("Moss", "Wanders the long way to bright ideas.", .leafCap, .mint, .adventurer, .mint, nil, .warmTan, .peach),
        Entry("Nova", "Tiny steps, big launches.", .pilot, .violet, .spaceSuit, .violet, nil, .umber, .coral),
        Entry("Bram", "Bear hugs and light feet.", .bearHood, .peach, .mascotSuit, .peach, nil, .porcelain, .cobalt),
        Entry("Jinx", "Sleeves full of surprises.", .jester, .rose, .royalDress, .violet, nil, .deep, .moon),
        Entry("Finn", "Small captain, wide-open seas.", .pirate, .cobalt, .adventurer, .coral, nil, .sand, .ember),
    ]

    static let cloudClub: [HelpiiPortraitCharacter] = [
        Entry("Nimbus", "Lost in thought, yet always ready to help.", .cloudCumulus, .blue, .classic, nil, nil, nil, nil),
        Entry("Mallow", "Cushy, calm, and all ears.", .cloudCotton, .moon, .classic, nil, nil, nil, nil),
        Entry("Dewdrop", "A new idea drifting over to you.", .cloudRipple, .mint, .classic, nil, nil, nil, nil),
        Entry("Buttercup", "Brightness for gray afternoons.", .cloudBillow, .honey, .classic, nil, nil, nil, nil),
        Entry("Daydream", "Dreams high, works hard.", .cloudBloom, .violet, .classic, nil, nil, nil, nil),
        Entry("Sorbet", "A small twist of good cheer.", .cloudTuft, .peach, .classic, nil, nil, nil, nil),
        Entry("Drift", "Steady progress, gentle speed.", .cloudDrift, .cobalt, .classic, nil, nil, nil, nil),
        Entry("Rosie", "Little puff, big hello.", .cloudPillow, .rose, .classic, nil, nil, nil, nil),
        Entry("Blush", "Shy at first, full of sparks.", .cloudNimbus, .coral, .classic, nil, nil, nil, nil),
        Entry("Wisp", "Floats easily, catches on fast.", .cloudWisp, .ember, .classic, nil, nil, nil, nil),
    ]

    static let classicClouds: [HelpiiPortraitCharacter] = [
        Entry("Sky", "A friendly face with endless ideas.", .classicSky, .blue, .classic, nil, nil, nil, nil),
        Entry("Peaches", "Always glad you came.", .classicPeach, .coral, .classic, nil, nil, nil, nil),
        Entry("Meadow", "Calm air, clean slate.", .classicMeadow, .mint, .classic, nil, nil, nil, nil),
        Entry("Sunbeam", "Bringing light to your afternoon.", .classicSunbeam, .honey, .classic, nil, nil, nil, nil),
        Entry("Twilight", "Gentle shades, clever thoughts.", .classicTwilight, .violet, .classic, nil, nil, nil, nil),
        Entry("Apricot", "A small warm cheer for you.", .classicApricot, .ember, .classic, nil, nil, nil, nil),
        Entry("Petal", "Kind to be around, careful with help.", .classicPetal, .rose, .classic, nil, nil, nil, nil),
        Entry("Bluebell", "Dreamy, but organized.", .classicBluebell, .cobalt, .classic, nil, nil, nil, nil),
        Entry("Sherbet", "Brightening ordinary days.", .classicSherbet, .peach, .classic, nil, nil, nil, nil),
        Entry("Moonbeam", "Here with you, morning to midnight.", .classicMoonbeam, .moon, .classic, nil, nil, nil, nil),
    ]

    static let storybookSpirits: [HelpiiPortraitCharacter] = [
        Entry("Fern", "Knows the hidden path between the trees.", .seedHood, .mint, .forestPoncho, .mint, .honey, .sand, .peach),
        Entry("Miri", "One little parcel, one big journey.", .ribbonBob, .peach, .courierDress, .cobalt, .coral, .warmTan, .peach),
        Entry("Bramble", "Always packs a spare scarf for you.", .sleepyEars, .moon, .forestPoncho, .moon, .ember, .porcelain, .cobalt),
        Entry("Tansy", "Sows small ideas and keeps them growing.", .meadowHat, .honey, .gardenApron, .mint, .peach, .cocoa, .honey),
        Entry("Nori", "Perfect for a drizzly day indoors.", .catKerchief, .cobalt, .courierDress, .violet, .honey, .sand, .mint),
        Entry("Solvi", "Collects maps of lovely places to wander.", .windPart, .ember, .travelCoat, .blue, .honey, .caramel, .blue),
        Entry("Wick", "A cozy glow for late-night work.", .candleTuft, .ember, .lanternRobe, .honey, .ember, .peach, .honey),
        Entry("Pippa", "Deep pockets, tiny treasures.", .berryBraids, .peach, .gardenApron, .coral, .mint, .deep, .peach),
        Entry("Yarrow", "Great journeys begin as small seeds.", .acornCap, .honey, .travelCoat, .ember, .mint, .umber, .honey),
        Entry("Lune", "Hears the rain and your half-formed ideas.", .moonMantle, .violet, .lanternRobe, .violet, .blue, .porcelain, .violet),
    ]
}

private extension HelpiiPortraitCharacter {
    init(
        _ name: String,
        _ introduction: String,
        _ hairstyle: HelpiiPortraitHairstyle,
        _ colorway: HelpiiPortraitColorway,
        _ outfitStyle: HelpiiPortraitOutfit,
        _ outfitColor: HelpiiPortraitColorway?,
        _ accentColor: HelpiiPortraitColorway?,
        _ skinTone: HelpiiPortraitSkinTone?,
        _ eyeColor: HelpiiPortraitColorway?
    ) {
        self.init(
            name: name,
            introduction: introduction,
            hairstyle: hairstyle,
            colorway: colorway,
            outfitStyle: outfitStyle,
            outfitColor: outfitColor,
            accentColor: accentColor,
            skinTone: skinTone,
            eyeColor: eyeColor
        )
    }
}
