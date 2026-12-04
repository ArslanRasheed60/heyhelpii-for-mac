import Foundation

/// Stored roster state a portrait needs. The app's roster store implements this (JobsKit or the app shell).
public protocol HelpiiPortraitRosterProviding: Sendable {
    var portraitAppearancesBySlug: [String: HelpiiPortraitAppearance] { get }
    var userCustomizedPortraitSlugs: Set<String> { get }
    /// Maps a raw key onto a slug when it is not `helpii:` prefixed. Nil keeps the key.
    func slug(forKey key: String) -> String?
}

public extension HelpiiPortraitRosterProviding {
    func slug(forKey key: String) -> String? { nil }
}

public struct EmptyPortraitRoster: HelpiiPortraitRosterProviding {
    public var portraitAppearancesBySlug: [String: HelpiiPortraitAppearance] { [:] }
    public var userCustomizedPortraitSlugs: Set<String> { [] }

    public init() {}
}

/// Identity to appearance (section 3.2 A). Random only in `pickLeastUsedClassic`.
public enum PortraitRoster {
    /// The four cursor colour clouds in `OverlayCursorColorChoice.allCases` order.
    public static let classicDefaults: [HelpiiPortraitAppearance] = [OverlayCursorColorChoice.red, .blue, .yellow, .green]
        .map(\.classicAppearance)

    /// Strips `helpii:` or asks the roster, falling back to the key itself.
    public static func normalizedSlug(_ key: String, in roster: any HelpiiPortraitRosterProviding) -> String {
        if key.hasPrefix("helpii:") { return String(key.dropFirst(7)) }
        return roster.slug(forKey: key) ?? key
    }

    /// Stored appearance or the classic cloud picked by djb2 of the slug.
    public static func appearance(forSlug key: String, in roster: any HelpiiPortraitRosterProviding) -> HelpiiPortraitAppearance {
        let slug = normalizedSlug(key, in: roster)
        if let stored = roster.portraitAppearancesBySlug[slug] { return stored }
        return defaultAppearance(forSlug: slug)
    }

    public static func defaultAppearance(forSlug slug: String) -> HelpiiPortraitAppearance {
        classicDefaults[Int(IdentityHash.djb2(scalars: slug) % UInt64(classicDefaults.count))]
    }

    public static func hasStoredAppearance(forSlug key: String, in roster: any HelpiiPortraitRosterProviding) -> Bool {
        roster.portraitAppearancesBySlug[normalizedSlug(key, in: roster)] != nil
    }

    /// A random cloud among those least used so far, or the first default.
    public static func pickLeastUsedClassic(
        existing: [HelpiiPortraitAppearance],
        random: (Int) -> Int = { Int.random(in: 0..<$0) }
    ) -> HelpiiPortraitAppearance {
        let counts = classicDefaults.map { candidate in existing.filter { $0 == candidate }.count }
        let lowest = counts.min() ?? 0
        let candidates = zip(classicDefaults, counts).filter { $0.1 == lowest }.map(\.0)
        guard !candidates.isEmpty else { return classicDefaults[0] }
        return candidates[random(candidates.count)]
    }

    /// Stored looks after giving each uncustomized starter one of the four clouds. A starter that already has one of
    /// the four keeps it.
    public static func assignStarterPortraits(
        starterSlugs: [String],
        stored: [String: HelpiiPortraitAppearance],
        customizedSlugs: Set<String>,
        random: (Int) -> Int = { Int.random(in: 0..<$0) }
    ) -> [String: HelpiiPortraitAppearance] {
        var result = stored
        for slug in starterSlugs where !customizedSlugs.contains(slug) {
            if let current = result[slug], classicDefaults.contains(current) { continue }
            result[slug] = pickLeastUsedClassic(existing: Array(result.values), random: random)
        }
        return result
    }
}

/// Per-account pack, forced to classic clouds until the v2 flag is set.
public struct PortraitPackAssignment {
    public static func assignedPackKey(accountID: String?) -> String {
        "helpii.portrait.assigned-pack.v1.\(accountSuffix(accountID))"
    }

    public static func classicDefaultKey(accountID: String?) -> String {
        "helpii.portrait.classic-default.v2.\(accountSuffix(accountID))"
    }

    private static func accountSuffix(_ accountID: String?) -> String {
        accountID?.lowercased() ?? "guest"
    }

    public static func pack(accountID: String?, defaults: UserDefaults) -> HelpiiPortraitPack {
        if defaults.bool(forKey: classicDefaultKey(accountID: accountID)),
           let raw = defaults.string(forKey: assignedPackKey(accountID: accountID)),
           let pack = HelpiiPortraitPack(rawValue: raw) {
            return pack
        }
        defaults.set(HelpiiPortraitPack.classicClouds.rawValue, forKey: assignedPackKey(accountID: accountID))
        defaults.set(true, forKey: classicDefaultKey(accountID: accountID))
        return .classicClouds
    }
}
