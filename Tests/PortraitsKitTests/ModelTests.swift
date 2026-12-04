import Foundation
import Testing
@testable import PortraitsKit

@Suite struct AppearanceTests {
    @Test func legacyInitializer() {
        let look = HelpiiPortraitAppearance(hairstyle: .flame, colorway: .cobalt)
        #expect(look.outfitStyle == HelpiiPortraitPack.kiCrew.outfits[0])
        #expect(look.outfitColor == .cobalt && look.accentColor == .cobalt && look.eyeColor == .cobalt)
        #expect(look.skinTone == .cocoa)
        #expect(look.backgroundColor == .cobalt)
    }

    @Test func classicUsesItsBackgroundTable() {
        #expect(HelpiiPortraitAppearance(hairstyle: .classicSky, colorway: .blue).backgroundColor == .mint)
    }

    @Test func defaultSkinTable() {
        let expected: [(HelpiiPortraitColorway, HelpiiPortraitSkinTone)] = [
            (.blue, .peach), (.coral, .peach), (.mint, .warmTan), (.honey, .sand), (.violet, .warmTan),
            (.ember, .caramel), (.rose, .sand), (.cobalt, .cocoa), (.peach, .caramel), (.moon, .deep),
        ]
        for (colorway, skin) in expected { #expect(colorway.defaultSkin == skin) }
    }

    @Test func classicBackgroundTables() {
        let current: [(HelpiiPortraitColorway, HelpiiPortraitColorway)] = [
            (.blue, .mint), (.coral, .honey), (.mint, .peach), (.honey, .rose), (.violet, .mint),
            (.ember, .honey), (.rose, .honey), (.cobalt, .mint), (.peach, .honey), (.moon, .blue),
        ]
        for (colorway, background) in current { #expect(colorway.classicBackground == background) }
        let old: [(HelpiiPortraitColorway, HelpiiPortraitColorway)] = [
            (.blue, .blue), (.coral, .coral), (.mint, .mint), (.honey, .honey), (.violet, .violet),
            (.ember, .blue), (.rose, .mint), (.cobalt, .coral), (.peach, .violet), (.moon, .moon),
        ]
        for (colorway, background) in old { #expect(colorway.legacyClassicBackground == background) }
    }

    private func decode(_ json: String) throws -> HelpiiPortraitAppearance {
        try JSONDecoder().decode(HelpiiPortraitAppearance.self, from: Data(json.utf8))
    }

    @Test func roundTripsAndWritesPaletteVersion() throws {
        let look = HelpiiPortraitAppearance(
            hairstyle: .comet, hairColor: .honey, outfitStyle: .battleArmor, outfitColor: .rose,
            accentColor: .blue, skinTone: .cocoa, eyeColor: .mint, backgroundColor: .peach
        )
        let data = try JSONEncoder().encode(look)
        #expect(try JSONDecoder().decode(HelpiiPortraitAppearance.self, from: data) == look)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["backgroundPaletteVersion"] as? Int == 1)
        #expect(Set(object?.keys.map { $0 } ?? []) == [
            "hairstyle", "hairColor", "outfitStyle", "outfitColor", "accentColor", "skinTone",
            "eyeColor", "backgroundColor", "backgroundPaletteVersion",
        ])
    }

    @Test func emptyObjectDecodesToLegacyDefault() throws {
        #expect(try decode("{}") == HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue))
    }

    @Test func oldClassicBackgroundMigrates() throws {
        let look = try decode(#"{"hairstyle":"Sky wash","hairColor":"Blue","backgroundColor":"Blue"}"#)
        #expect(look.backgroundColor == .mint)
    }

    @Test func versionedOrChosenBackgroundsStay() throws {
        let versioned = try decode(#"{"hairstyle":"Sky wash","hairColor":"Blue","backgroundColor":"Blue","backgroundPaletteVersion":1}"#)
        #expect(versioned.backgroundColor == .blue)
        let chosen = try decode(#"{"hairstyle":"Sky wash","hairColor":"Blue","backgroundColor":"Rose"}"#)
        #expect(chosen.backgroundColor == .rose)
        let nonClassic = try decode(#"{"hairstyle":"Soft bob","hairColor":"Blue","backgroundColor":"Blue"}"#)
        #expect(nonClassic.backgroundColor == .blue)
    }

    @Test func accessibilityLabelUsesHairOrColorwayName() {
        #expect(HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue).accessibilityLabel == "Ocean Helpii, Soft bob")
        #expect(HelpiiPortraitAppearance(hairstyle: .classicSky, colorway: .blue).accessibilityLabel == "Blue Helpii, Sky wash")
    }
}

@Suite struct EnumerationTests {
    @Test func sixtyHairstylesTenPerPackInOrder() {
        let all = HelpiiPortraitHairstyle.allCases
        #expect(all.count == 60)
        let packs: [HelpiiPortraitPack] = [.puffPals, .kiCrew, .arcadeAllStars, .cloudClub, .classicClouds, .storybookSpirits]
        for (index, style) in all.enumerated() { #expect(style.pack == packs[index / 10]) }
    }

    @Test func spotDisplayNames() {
        #expect(HelpiiPortraitHairstyle.bob.displayName == "Soft bob")
        #expect(HelpiiPortraitHairstyle.pirate.displayName == "Captain hat")
        #expect(HelpiiPortraitHairstyle.classicMoonbeam.displayName == "Moonbeam mist")
        #expect(HelpiiPortraitHairstyle.moonMantle.displayName == "Moon mantle")
    }

    @Test func packsCopy() {
        let expected: [(HelpiiPortraitPack, String, String)] = [
            (.puffPals, "Puff Pals", "Small heroes with big hearts"),
            (.kiCrew, "Ki Crew", "Brave little fighters"),
            (.arcadeAllStars, "Arcade All-Stars", "Everyone gets a signature move"),
            (.cloudClub, "Cloud Club", "Fluffy shapes, bold characters"),
            (.classicClouds, "Dreamy Cloud", "The first dreamy little clouds"),
            (.storybookSpirits, "Storybook Spirits", "Small magic in ordinary days"),
        ]
        for (pack, name, line) in expected {
            #expect(pack.displayName == name)
            #expect(pack.tagline == line)
        }
    }

    @Test func cloudPacks() {
        #expect(HelpiiPortraitPack.allCases.filter(\.isCloud) == [.cloudClub, .classicClouds])
    }

    @Test func labelsInOrder() {
        #expect(HelpiiPortraitOutfit.allCases.count == 20)
        #expect(HelpiiPortraitOutfit.gi.displayName == "Martial arts gi")
        #expect(HelpiiPortraitSkinTone.allCases.map(\.displayName) == ["Porcelain", "Peach", "Sand", "Warm tan", "Caramel", "Cocoa", "Umber", "Deep"])
        #expect(HelpiiPortraitReaction.allCases.map(\.displayName) == ["Wave", "Wink", "Boop", "Giggle", "Celebrate", "Dance"])
    }

    @Test func framingNormalization() {
        #expect(HelpiiPortraitFraming.fullBody.normalized == .faceOnly)
        #expect(HelpiiPortraitFraming.outfitDetail.normalized == .faceOnly)
        for framing in [HelpiiPortraitFraming.faceOnly, .hairDetail, .skinDetail, .eyesDetail] {
            #expect(framing.normalized == framing)
        }
    }

    @Test func moodMapping() {
        #expect(AgentCloudFaceMood.running.expression == .thinking)
        #expect(AgentCloudFaceMood.happy.expression == .happy)
        #expect(AgentCloudFaceMood.sad.expression == .sad)
        #expect(AgentCloudFaceMood.sleepy.expression == .sleepy)
    }

    @Test func overrideMapping() {
        #expect(CloudFaceExpression.listening.rigExpression == .listening)
        #expect(CloudFaceExpression.happy.rigExpression == .happy)
        #expect(CloudFaceExpression.happySoft.rigExpression == .happy)
        #expect(CloudFaceExpression.focused.rigExpression == .determined)
        #expect(CloudFaceExpression.surprised.rigExpression == .surprised)
        #expect(CloudFaceExpression.neutral.rigExpression == .curious)
        #expect(CloudFaceExpression.quizzical.rigExpression == .curious)
    }
}

@Suite struct CatalogueTests {
    @Test func tenCharactersPerPackMatchingPack() {
        for pack in HelpiiPortraitPack.allCases {
            let characters = HelpiiPortraitCatalogue.characters(in: pack)
            #expect(characters.count == 10)
            #expect(Set(characters.map(\.name)).count == 10)
            for character in characters { #expect(character.hairstyle.pack == pack) }
        }
    }

    @Test func seedLookupIsDjb2OverUTF8IntoPuffPals() {
        let seed = "some seed"
        let index = Int(IdentityHash.djb2(utf8: seed) % 10)
        #expect(HelpiiPortraitCatalogue.character(forSeed: seed) == HelpiiPortraitCatalogue.characters(in: .puffPals)[index])
    }

    @Test func optionalFieldsOverrideLegacy() {
        let sora = HelpiiPortraitCatalogue.characters(in: .kiCrew)[1]
        #expect(sora.name == "Sora")
        let look = sora.appearance
        #expect(look.outfitStyle == .battleArmor && look.accentColor == .blue && look.skinTone == .cocoa)
        let blue = HelpiiPortraitCatalogue.characters(in: .puffPals)[0].appearance
        #expect(blue == HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue))
    }
}

@Suite struct ExpressionTableTests {
    private struct Row {
        let e: HelpiiPortraitExpression, name: String, roll: CGFloat, left: CGFloat, right: CGFloat
        let gazeX: CGFloat, gazeY: CGFloat, w: CGFloat, a: CGFloat, b: CGFloat, caretL: CGFloat, caretR: CGFloat
    }

    private static let rows: [Row] = [
        .init(e: .curious, name: "Curious", roll: -0.035, left: 1, right: 0.96, gazeX: 0, gazeY: 0, w: 18, a: 4, b: 2, caretL: 16, caretR: 16),
        .init(e: .listening, name: "Listening", roll: 0.035, left: 1.06, right: 1.06, gazeX: 0, gazeY: 0, w: 18, a: 4, b: 2, caretL: 17, caretR: 17),
        .init(e: .thinking, name: "Thinking", roll: -0.06, left: 0.86, right: 0.86, gazeX: -0.35, gazeY: -0.25, w: 18, a: 0, b: -1, caretL: 9, caretR: 9),
        .init(e: .happy, name: "Happy", roll: 0, left: 0.92, right: 0.92, gazeX: 0, gazeY: 0, w: 22, a: 5, b: 2, caretL: 16, caretR: 16),
        .init(e: .sleepy, name: "Sleepy", roll: 0.07, left: 0.06, right: 0.06, gazeX: 0, gazeY: 0, w: 13, a: 1, b: 0, caretL: 16, caretR: 16),
        .init(e: .surprised, name: "Surprised", roll: 0, left: 1.09, right: 1.09, gazeX: 0, gazeY: 0, w: 17, a: 13, b: -13, caretL: 20, caretR: 20),
        .init(e: .skeptical, name: "Skeptical", roll: -0.085, left: 0.66, right: 1.02, gazeX: -0.3, gazeY: 0, w: 18, a: 0, b: -1, caretL: 4, caretR: 16),
        .init(e: .shy, name: "Shy", roll: 0.075, left: 0.86, right: 0.86, gazeX: 0.32, gazeY: 0.3, w: 14, a: 5, b: 3, caretL: 12, caretR: 12),
        .init(e: .excited, name: "Excited", roll: 0, left: 1.09, right: 1.09, gazeX: 0, gazeY: 0, w: 32, a: 19, b: -3, caretL: 18, caretR: 18),
        .init(e: .laughing, name: "Laughing", roll: -0.03, left: 0.06, right: 0.06, gazeX: 0, gazeY: 0, w: 32, a: 19, b: -3, caretL: 16, caretR: 16),
        .init(e: .determined, name: "Focused", roll: 0, left: 0.82, right: 0.82, gazeX: 0, gazeY: 0, w: 18, a: 4, b: 2, caretL: 8, caretR: 8),
        .init(e: .loving, name: "Heart eyes", roll: 0, left: 1, right: 1, gazeX: 0, gazeY: 0, w: 22, a: 5, b: 2, caretL: 18, caretR: 18),
        .init(e: .sad, name: "Concerned", roll: 0.075, left: 0.85, right: 0.85, gazeX: 0, gazeY: 0.3, w: 18, a: -5, b: -3, caretL: -14, caretR: -14),
    ]

    @Test func tableOrderMatchesEnumOrder() {
        #expect(Self.rows.map(\.e) == HelpiiPortraitExpression.allCases)
    }

    @Test(arguments: 0..<13) func row(index: Int) {
        let row = Self.rows[index]
        #expect(row.e.accessibilityValue == row.name)
        #expect(row.e.roll == row.roll)
        #expect(row.e.eyeScaleY(eye: 0) == row.left)
        #expect(row.e.eyeScaleY(eye: 1) == row.right)
        #expect(row.e.restingGaze == CGPoint(x: row.gazeX, y: row.gazeY))
        #expect(row.e.mouth.width == row.w && row.e.mouth.top == row.a && row.e.mouth.bottom == row.b)
        #expect(row.e.caretHeight(eye: 0) == row.caretL)
        #expect(row.e.caretHeight(eye: 1) == row.caretR)
    }

    @Test func cheeksAndBrows() {
        for e in [HelpiiPortraitExpression.shy, .loving, .laughing] { #expect(e.cheekOpacity == 0.6) }
        #expect(HelpiiPortraitExpression.happy.cheekOpacity == 0.22)
        #expect(HelpiiPortraitExpression.curious.cheekOpacity == 0)
        #expect(HelpiiPortraitExpression.determined.browRotation(eye: 0) == 0.28)
        #expect(HelpiiPortraitExpression.determined.browRotation(eye: 1) == -0.28)
        #expect(HelpiiPortraitExpression.happy.browRotation(eye: 0) == -0.12)
        #expect(HelpiiPortraitExpression.happy.browRotation(eye: 1) == 0.08)
        #expect(HelpiiPortraitExpression.surprised.browTranslationY == -8)
        #expect(HelpiiPortraitExpression.happy.browTranslationY == 5)
    }
}

@Suite struct PaletteTests {
    private func hex(_ color: PortraitColor) -> UInt32 {
        UInt32((color.red * 255).rounded()) << 16 | UInt32((color.green * 255).rounded()) << 8 | UInt32((color.blue * 255).rounded())
    }

    private static let colorways = HelpiiPortraitColorway.allCases

    @Test func columnsFromContractTable() {
        let columns: [((HelpiiPortraitColorway) -> PortraitColor, [UInt32])] = [
            (PortraitPalette.darkHair, [0x479BBC, 0xF67871, 0x159F79, 0xE5AE28, 0x8067B7, 0x983F2B, 0xD76092, 0x343B78, 0x593B43, 0xBBC5DB]),
            (PortraitPalette.light, [0x70CCF5, 0xFF9990, 0x68D2A9, 0xF6D268, 0xB3A0E1, 0xEDA064, 0xEEABCF, 0x8C9EEB, 0xF3B093, 0xC1DCCB]),
            (PortraitPalette.accent, [0xF9CC77, 0xBFE7C7, 0xF1BCDB, 0x9ADBD1, 0xF9D58B, 0x9ADBD1, 0xBFE7C7, 0xF9CC77, 0xF9D58B, 0xF1BCDB]),
            (PortraitPalette.background, [0xF9D1B4, 0xD9CEF5, 0xF8EDB8, 0xBCE4F8, 0xD3EDCE, 0xBCE7DF, 0xC9DDF7, 0xF7DCB5, 0xF2CFDE, 0xDDD2F5]),
            (PortraitPalette.storybookHair, [0x426A73, 0xAA6252, 0x53684D, 0x9C763E, 0x665E78, 0x854B32, 0x9E6375, 0x343D4A, 0x493A35, 0x92998C]),
            (PortraitPalette.storybookOutfit, [0x81A7B3, 0xD48E7D, 0x91AA83, 0xDEBE76, 0xAAA0BD, 0xBD8866, 0xC899A7, 0x7887A2, 0xDBC0A0, 0xC7CEBC]),
            (PortraitPalette.cloudClubBase, [0x73BCE9, 0xEE9A98, 0x71C5AC, 0xE7C064, 0xAF98DB, 0xDEAA7E, 0xDB99BD, 0x899DDD, 0xEFB29A, 0xB5C9DE]),
        ]
        for (column, values) in columns {
            #expect(Self.colorways.map { hex(column($0)) } == values)
        }
    }

    @Test func classicTrio() {
        let expected: [(UInt32, UInt32, UInt32)] = [
            (0xB4E8EE, 0x438FDA, 0x79C5ED), (0xF8C3A4, 0xE86E79, 0xEF9A91), (0xBFDE9F, 0x46A88C, 0x86C9A0),
            (0xF8E7A9, 0xDCA443, 0xEACB70), (0xDBC0E9, 0x8765C3, 0xB197DA), (0xF5CE93, 0xD7774B, 0xE8A16E),
            (0xF4C5D8, 0xCF6C9F, 0xE69EBE), (0xB8C4EC, 0x556CB2, 0x8393CD), (0xF7E1AA, 0xE58FAA, 0xF0C4B0),
            (0xE2DDED, 0x95A6BC, 0xBFCAD6),
        ]
        for (colorway, values) in zip(Self.colorways, expected) {
            let trio = PortraitPalette.classicTrio(colorway)
            #expect(hex(trio.light) == values.0 && hex(trio.deep) == values.1 && hex(trio.mid) == values.2)
        }
    }

    @Test func skinAndFixedColours() {
        let skins: [UInt32] = [0xF7DFD1, 0xFFC9AD, 0xF5C79B, 0xEAB18F, 0xB97651, 0x8A5342, 0x75472F, 0x694137]
        #expect(HelpiiPortraitSkinTone.allCases.map { hex(PortraitPalette.skin($0)) } == skins)
        #expect(hex(PortraitPalette.storybookInk) == 0x42332F)
        #expect(hex(PortraitPalette.cheek) == 0xE7828F)
        #expect(hex(PortraitPalette.cloudCheek) == 0xDF8C9C)
        #expect(hex(PortraitPalette.heart) == 0xE26487)
        #expect(PortraitPalette.ink == PortraitColor(red: 0.055, green: 0.07, blue: 0.09))
        #expect(PortraitPalette.classicEye.alpha == 0.95)
    }

    @Test func hues() {
        let hues = [0.57, 0.02, 0.40, 0.13, 0.75, 0.07, 0.9, 0.65, 0.04, 0.52]
        #expect(Self.colorways.map(\.classicHue) == hues)
    }

    @Test func bodyColourByPack() {
        #expect(hex(HelpiiPortraitAppearance(hairstyle: .classicSunbeam, colorway: .honey).bodyColor) == 0xEACB70)
        #expect(hex(HelpiiPortraitAppearance(hairstyle: .cloudCumulus, colorway: .blue).bodyColor) == 0x73BCE9)
        #expect(hex(HelpiiPortraitAppearance(hairstyle: .seedHood, colorway: .blue).bodyColor) == 0x426A73)
        #expect(hex(HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue).bodyColor) == 0x479BBC)
    }

    @Test func outfitAndEyeResolution() {
        let puff = HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue)
        #expect(hex(puff.outfitPaint) == 0x70CCF5)
        #expect(hex(puff.eyePaint) == 0x70CCF5)
        let story = HelpiiPortraitAppearance(hairstyle: .seedHood, colorway: .blue)
        #expect(hex(story.outfitPaint) == 0x81A7B3)
        #expect(hex(story.eyePaint) == 0x426A73)
        #expect(hex(HelpiiPortraitAppearance(hairstyle: .cloudCumulus, colorway: .blue).eyePaint) == 0x73BCE9)
    }

    @Test func hairShadeMixes() {
        let look = HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue)
        let base = PortraitPalette.darkHair(.blue)
        let shadow = look.paint(for: .hairShadow)
        let highlight = look.paint(for: .hairHighlight)
        #expect(abs(shadow.red - base.red * (1 - 0.23)) < 1e-9)
        #expect(abs(highlight.red - (base.red + (1 - base.red) * 0.16)) < 1e-9)
        #expect(look.paint(for: .hair) == base)
    }

    @Test func cloudClubFeatureFormula() {
        let base = PortraitPalette.cloudClubBase(.blue)
        let feature = PortraitPalette.cloudClubFeature(.blue)
        #expect(abs(feature.red - (base.red * 0.3 + 0.12)) < 1e-9)
        #expect(abs(feature.blue - (base.blue * 0.3 + 0.12)) < 1e-9)
    }
}
