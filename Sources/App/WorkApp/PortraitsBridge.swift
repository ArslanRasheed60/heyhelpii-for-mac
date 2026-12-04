import AppKit
import HelpiiDesign
import Foundation
import JobsKit
import AppCore
import PortraitsKit
import SwiftUI

/// `HelpiiPortraitRosterProviding` over `StoredRoster`. A value, rebuilt when the roster changes.
public struct RosterPortraits: HelpiiPortraitRosterProviding {
    public var portraitAppearancesBySlug: [String: HelpiiPortraitAppearance]
    public var userCustomizedPortraitSlugs: Set<String>

    public init(roster: StoredRoster) {
        var appearances: [String: HelpiiPortraitAppearance] = [:]
        for (slug, value) in roster.portraitAppearancesBySlug ?? [:] {
            if let data = try? JSONEncoder().encode(value), let appearance = try? JSONDecoder().decode(HelpiiPortraitAppearance.self, from: data) {
                appearances[slug] = appearance
            }
        }
        portraitAppearancesBySlug = appearances
        userCustomizedPortraitSlugs = Set(roster.userCustomizedPortraitSlugs ?? [])
    }

    public func slug(forKey key: String) -> String? { key.hasPrefix("helpii:") ? String(key.dropFirst(7)) : nil }
}

/// Portrait environment for the Home window.
@MainActor
public struct PortraitsBridge {
    public let avatars: HelpiiAvatarFolder
    let roster: HelpiiRoster
    let defaults: UserDefaults

    public init(environment: AppContext, roster: HelpiiRoster) {
        avatars = HelpiiAvatarFolder(directory: environment.paths.avatars)
        self.roster = roster
        defaults = environment.defaults
    }

    public var ambient: WorkHomeAmbient { WorkHomeAmbient(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }

    public var portraits: RosterPortraits { RosterPortraits(roster: roster.stored) }

    /// PortraitsKit "app must supply". Reads the roster when applied, so a rebuilt root sees new portraits.
    public func apply<Content: View>(to content: Content) -> some View {
        content
            .environment(\.helpiiPortraitRoster, portraits)
            .environment(\.helpiiAvatarImageProvider, avatars)
            .environment(\.homeSpaceAmbientMotionFrozen, ambient.motionFrozen)
            .environment(\.homeSpaceCoreAnimationAmbientLife, ambient.coreAnimationAmbientLife)
    }

    public func assignStarterPortrait(slug: String) {
        guard !PortraitRoster.hasStoredAppearance(forSlug: slug, in: portraits) else { return }
        let appearance = PortraitRoster.pickLeastUsedClassic(existing: Array(portraits.portraitAppearancesBySlug.values))
        guard let data = try? JSONEncoder().encode(appearance), let json = try? JSONDecoder().decode(RosterJSON.self, from: data) else { return }
        roster.setPortraitAppearance(json, slug: slug)
    }
}
