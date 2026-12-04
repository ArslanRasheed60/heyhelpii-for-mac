import Foundation
import Testing
@testable import PortraitsKit

private struct BlobVector { let hue, cx, cy, d: Double }
private struct TraitVector {
    let seed: String
    let hue: Double
    let blobs: [BlobVector]
    let silhouette: AgentCloudSilhouette
    let mirrored: Bool
    let rest: Double
}

private let traitVectors = [
    TraitVector(seed: "Sunbeam blend", hue: 0.13, blobs: [
        .init(hue: 0.4834, cx: 0.5993, cy: 0.6939, d: 0.6034),
        .init(hue: 0.7288, cx: 0.5289, cy: 0.3728, d: 0.6795),
        .init(hue: 0.0350, cx: 0.3559, cy: 0.6673, d: 0.5740),
    ], silhouette: .compact, mirrored: false, rest: -0.0202),
    TraitVector(seed: "Sky wash", hue: 0.57, blobs: [
        .init(hue: 0.0422, cx: 0.4327, cy: 0.4396, d: 0.6873),
        .init(hue: 0.3105, cx: 0.2838, cy: 0.5455, d: 0.7670),
        .init(hue: 0.3680, cx: 0.7349, cy: 0.6744, d: 0.6882),
    ], silhouette: .compact, mirrored: false, rest: 0.6522),
    TraitVector(seed: "Peach haze", hue: 0.02, blobs: [
        .init(hue: 0.5755, cx: 0.5279, cy: 0.3332, d: 0.6267),
        .init(hue: 0.5964, cx: 0.6320, cy: 0.3165, d: 0.7351),
        .init(hue: 0.2374, cx: 0.4928, cy: 0.3879, d: 0.5777),
    ], silhouette: .compact, mirrored: false, rest: -0.145),
    TraitVector(seed: "Meadow mist", hue: 0.40, blobs: [
        .init(hue: 0.7035, cx: 0.7470, cy: 0.7336, d: 0.6745),
        .init(hue: 0.4041, cx: 0.2665, cy: 0.2623, d: 0.8459),
    ], silhouette: .wide, mirrored: true, rest: 0.728),
]

private func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.00011) -> Bool { abs(a - b) <= tolerance }

@Suite struct IdentityHashTests {
    @Test func djb2StartsAt5381AndMultipliesBy33() {
        #expect(IdentityHash.djb2(scalars: "") == 5381)
        #expect(IdentityHash.djb2(scalars: "a") == 5381 * 33 + 97)
        #expect(IdentityHash.djb2(utf8: "ab") == (5381 * 33 + 97) * 33 + 98)
    }

    @Test func scalarAndUTF8VariantsDifferOutsideASCII() {
        #expect(IdentityHash.djb2(scalars: "é") != IdentityHash.djb2(utf8: "é"))
        #expect(IdentityHash.djb2(scalars: "plain") == IdentityHash.djb2(utf8: "plain"))
    }

    @Test func djb2WrapsInsteadOfTrapping() {
        _ = IdentityHash.djb2(scalars: String(repeating: "overflow", count: 100))
    }

    @Test func randomStaysInUnitRangeWithFourDecimals() {
        var random = CloudTraitRandom(state: 12345)
        for _ in 0..<500 {
            let value = random.next()
            #expect(value >= 0 && value < 1)
            #expect(abs(value * 10_000 - (value * 10_000).rounded()) < 1e-6)
        }
    }

    @Test func randomAdvancesStateByGoldenGamma() {
        var random = CloudTraitRandom(state: 0)
        _ = random.next()
        #expect(random.state == 0x9E37_79B9_7F4A_7C15)
    }
}

@Suite struct CloudTraitTests {
    @Test(arguments: 0..<4) func contractVector(index: Int) {
        let vector = traitVectors[index]
        let traits = AgentCloudFaceTraits(seed: vector.seed, baseHue: vector.hue)
        #expect(traits.colorBlobs.count == vector.blobs.count)
        for (blob, expected) in zip(traits.colorBlobs, vector.blobs) {
            #expect(near(blob.color.hue, expected.hue))
            #expect(near(blob.centerX, expected.cx))
            #expect(near(blob.centerY, expected.cy))
            #expect(near(blob.diameter, expected.d))
        }
        #expect(traits.silhouette == vector.silhouette)
        #expect(traits.isMirrored == vector.mirrored)
        #expect(near(traits.restingGazeDirection, vector.rest))
    }

    @Test func colourConstants() {
        let traits = AgentCloudFaceTraits(seed: "x", baseHue: 0.25)
        #expect(traits.baseColor == CloudTraitColor(hue: 0.25, saturation: 0.3, brightness: 0.92))
        for blob in traits.colorBlobs {
            #expect(blob.color.saturation == 0.6)
            #expect(blob.color.brightness == 0.95)
        }
    }

    @Test func overrideDoesNotShiftLaterDraws() {
        let free = AgentCloudFaceTraits(seed: "same seed")
        let fixed = AgentCloudFaceTraits(seed: "same seed", baseHue: 0.5)
        #expect(free.colorBlobs.map(\.centerX) == fixed.colorBlobs.map(\.centerX))
        #expect(free.silhouette == fixed.silhouette)
        #expect(free.restingGazeDirection == fixed.restingGazeDirection)
    }

    @Test func rangesHoldForManySeeds() {
        for index in 0..<300 {
            let traits = AgentCloudFaceTraits(seed: "seed\(index)")
            #expect((2...3).contains(traits.colorBlobs.count))
            #expect(abs(traits.restingGazeDirection) <= 1)
            for blob in traits.colorBlobs {
                #expect(blob.color.hue >= 0 && blob.color.hue < 1)
                #expect(blob.centerX >= 0.22 && blob.centerX < 0.78)
                #expect(blob.centerY >= 0.25 && blob.centerY < 0.75)
                #expect(blob.diameter >= 0.5 && blob.diameter < 0.85)
            }
        }
    }

    @Test func classicCloudsSeedWithNameAndHue() {
        let look = HelpiiPortraitAppearance(hairstyle: .classicSunbeam, colorway: .honey)
        #expect(look.classicCloudTraits == AgentCloudFaceTraits(seed: "Sunbeam blend", baseHue: 0.13))
    }
}

private struct StubRoster: HelpiiPortraitRosterProviding {
    var portraitAppearancesBySlug: [String: HelpiiPortraitAppearance] = [:]
    var userCustomizedPortraitSlugs: Set<String> = []
    var mapping: [String: String] = [:]
    func slug(forKey key: String) -> String? { mapping[key] }
}

@Suite struct RosterTests {
    private let moon = HelpiiPortraitAppearance(hairstyle: .bob, colorway: .moon)

    @Test func normalizationStripsPrefixThenAsksRosterThenKeepsKey() {
        let roster = StubRoster(mapping: ["alias": "real"])
        #expect(PortraitRoster.normalizedSlug("helpii:abc", in: roster) == "abc")
        #expect(PortraitRoster.normalizedSlug("alias", in: roster) == "real")
        #expect(PortraitRoster.normalizedSlug("other", in: roster) == "other")
    }

    @Test func storedAppearanceWins() {
        let roster = StubRoster(portraitAppearancesBySlug: ["abc": moon])
        #expect(PortraitRoster.appearance(forSlug: "helpii:abc", in: roster) == moon)
        #expect(PortraitRoster.hasStoredAppearance(forSlug: "helpii:abc", in: roster))
        #expect(!PortraitRoster.hasStoredAppearance(forSlug: "zzz", in: roster))
    }

    @Test func defaultIsDjb2ModFourOfCursorClouds() {
        for slug in ["a", "bb", "ccc", "dddd", "agent-7"] {
            let index = Int(IdentityHash.djb2(scalars: slug) % 4)
            let expected = OverlayCursorColorChoice.allCases[index].classicAppearance
            #expect(PortraitRoster.appearance(forSlug: slug, in: EmptyPortraitRoster()) == expected)
        }
    }

    @Test func classicAppearanceTable() {
        #expect(OverlayCursorColorChoice.red.classicAppearance == HelpiiPortraitAppearance(hairstyle: .classicPeach, colorway: .coral))
        #expect(OverlayCursorColorChoice.blue.classicAppearance == HelpiiPortraitAppearance(hairstyle: .classicSky, colorway: .blue))
        #expect(OverlayCursorColorChoice.yellow.classicAppearance == HelpiiPortraitAppearance(hairstyle: .classicSunbeam, colorway: .honey))
        #expect(OverlayCursorColorChoice.green.classicAppearance == HelpiiPortraitAppearance(hairstyle: .classicMeadow, colorway: .mint))
    }

    @Test func cursorChoiceDefaultsToBlue() {
        #expect(OverlayCursorColorChoice(storedHex: nil) == .blue)
        #expect(OverlayCursorColorChoice(storedHex: "#nothing") == .blue)
        #expect(OverlayCursorColorChoice(storedHex: OverlayCursorColorChoice.green.hex) == .green)
    }

    @Test func addedColorsRoundTripAndBorrowNearestCloud() {
        #expect(OverlayCursorColorChoice.allCases.count == 10)
        for choice in OverlayCursorColorChoice.allCases {
            #expect(OverlayCursorColorChoice(storedHex: choice.hex) == choice)
        }
        #expect(OverlayCursorColorChoice(storedHex: "#8E5CF7") == .purple)
        #expect(OverlayCursorColorChoice(storedHex: "#6E6E73") == .graphite)
        #expect(OverlayCursorColorChoice.purple.classicAppearance == OverlayCursorColorChoice.blue.classicAppearance)
        #expect(OverlayCursorColorChoice.indigo.classicAppearance == OverlayCursorColorChoice.blue.classicAppearance)
        #expect(OverlayCursorColorChoice.graphite.classicAppearance == OverlayCursorColorChoice.blue.classicAppearance)
        #expect(OverlayCursorColorChoice.pink.classicAppearance == OverlayCursorColorChoice.red.classicAppearance)
        #expect(OverlayCursorColorChoice.orange.classicAppearance == OverlayCursorColorChoice.yellow.classicAppearance)
        #expect(OverlayCursorColorChoice.teal.classicAppearance == OverlayCursorColorChoice.green.classicAppearance)
        #expect(PortraitRoster.classicDefaults.count == 4)
    }

    @Test func leastUsedPicksOnlyAmongMinimum() {
        let defaults = PortraitRoster.classicDefaults
        let existing = [defaults[0], defaults[0], defaults[1], defaults[2]]
        // Only index 3 is unused, whatever the random source returns.
        #expect(PortraitRoster.pickLeastUsedClassic(existing: existing, random: { _ in 0 }) == defaults[3])
        var offered = 0
        _ = PortraitRoster.pickLeastUsedClassic(existing: [], random: { offered = $0; return 0 })
        #expect(offered == 4)
    }

    @Test func starterAssignmentRespectsCustomizedAndExistingDefaults() {
        let defaults = PortraitRoster.classicDefaults
        let result = PortraitRoster.assignStarterPortraits(
            starterSlugs: ["custom", "keeps", "replaced", "fresh"],
            stored: ["custom": moon, "keeps": defaults[2], "replaced": moon],
            customizedSlugs: ["custom"],
            random: { _ in 0 }
        )
        #expect(result["custom"] == moon)
        #expect(result["keeps"] == defaults[2])
        #expect(result["replaced"].map(defaults.contains) == true)
        #expect(result["fresh"].map(defaults.contains) == true)
    }
}

@Suite struct PackAssignmentTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "PortraitsKitTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        body(defaults)
        defaults.removePersistentDomain(forName: name)
    }

    @Test func keysAreLowercasedOrGuest() {
        #expect(PortraitPackAssignment.assignedPackKey(accountID: "ABC") == "helpii.portrait.assigned-pack.v1.abc")
        #expect(PortraitPackAssignment.classicDefaultKey(accountID: nil) == "helpii.portrait.classic-default.v2.guest")
    }

    @Test func everyoneDefaultsToClassicAndItIsWritten() {
        withDefaults { defaults in
            #expect(PortraitPackAssignment.pack(accountID: nil, defaults: defaults) == .classicClouds)
            #expect(defaults.string(forKey: PortraitPackAssignment.assignedPackKey(accountID: nil)) == "classicClouds")
            #expect(defaults.bool(forKey: PortraitPackAssignment.classicDefaultKey(accountID: nil)))
        }
    }

    @Test func oldAssignmentWithoutFlagIsOverwritten() {
        withDefaults { defaults in
            defaults.set("kiCrew", forKey: PortraitPackAssignment.assignedPackKey(accountID: "a"))
            #expect(PortraitPackAssignment.pack(accountID: "a", defaults: defaults) == .classicClouds)
        }
    }

    @Test func hiddenSelectionWithFlagIsHonoured() {
        withDefaults { defaults in
            defaults.set("kiCrew", forKey: PortraitPackAssignment.assignedPackKey(accountID: "a"))
            defaults.set(true, forKey: PortraitPackAssignment.classicDefaultKey(accountID: "a"))
            #expect(PortraitPackAssignment.pack(accountID: "a", defaults: defaults) == .kiCrew)
        }
    }
}
