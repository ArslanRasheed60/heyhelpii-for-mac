import Foundation
import JobsKit
import NotchCore
import AppCore
import PortraitsKit

/// The same conversion as Work's `RosterPortraits`, which Surfaces can't reach.
struct SurfacesRosterPortraits: HelpiiPortraitRosterProviding {
    var portraitAppearancesBySlug: [String: HelpiiPortraitAppearance]
    var userCustomizedPortraitSlugs: Set<String>

    init(documents: JobDocumentStore) {
        let stored = documents.data(forKey: JobKeys.roster).flatMap { try? JobJSON.decoder().decode(StoredRoster.self, from: $0) } ?? StoredRoster()
        self.init(roster: stored)
    }

    init(roster: StoredRoster) {
        var appearances: [String: HelpiiPortraitAppearance] = [:]
        for (slug, value) in roster.portraitAppearancesBySlug ?? [:] {
            if let data = try? JSONEncoder().encode(value), let appearance = try? JSONDecoder().decode(HelpiiPortraitAppearance.self, from: data) {
                appearances[slug] = appearance
            }
        }
        portraitAppearancesBySlug = appearances
        userCustomizedPortraitSlugs = Set(roster.userCustomizedPortraitSlugs ?? [])
    }

    func slug(forKey key: String) -> String? { key.hasPrefix("helpii:") ? String(key.dropFirst(7)) : nil }

    /// The body colour of the look a seed's face is drawn with. The components are used as sRGB here.
    func bodyTint(seed: String) -> NotchRGBA {
        let color = PortraitRoster.appearance(forSlug: seed, in: self).bodyColor
        return NotchRGBA(color.red, color.green, color.blue, alpha: color.alpha)
    }
}
