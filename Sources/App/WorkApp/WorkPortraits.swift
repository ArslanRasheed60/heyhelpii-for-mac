import AppKit
import Foundation
import JobsKit
import AppCore
import PortraitsKit
import SettingsKit
import SwiftUI

/// Home's ambient keys. `homeSpaceAmbientMotionFrozen` freezes with Reduce Motion; Core Animation idle life stays on,
/// because its layers run outside SwiftUI's update loop (home-window.
public struct WorkHomeAmbient: Equatable {
    public var motionFrozen: Bool
    public var coreAnimationAmbientLife: Bool

    public init(reduceMotion: Bool) {
        motionFrozen = reduceMotion
        coreAnimationAmbientLife = !reduceMotion
    }
}

extension PortraitsBridge {
    /// The cursor colour setting as a portrait: `overlayCursorColorHex` to the classic of that colour.
    public var cursorChoice: OverlayCursorColorChoice {
        OverlayCursorColorChoice(storedHex: defaults.string(forKey: SettingsKey.cursorColorHex))
    }

    /// The main Helpii wears the cursor's colour, unless the person dressed it themselves.
    public func mainAppearance() -> HelpiiPortraitAppearance {
        portraits.portraitAppearancesBySlug["main"] ?? cursorChoice.classicAppearance
    }

    public func saveAppearance(_ appearance: HelpiiPortraitAppearance, slug: String, userCustomized: Bool) {
        guard let data = try? JSONEncoder().encode(appearance), let json = try? JSONDecoder().decode(RosterJSON.self, from: data) else { return }
        roster.setPortraitAppearance(json, slug: slug, userCustomized: userCustomized)
    }
}

@MainActor
public final class WorkPortraitEditorModel: ObservableObject {
    @Published public var appearance: HelpiiPortraitAppearance
    public let slug: String
    private let portraits: PortraitsBridge

    init(slug: String, portraits: PortraitsBridge) {
        self.slug = slug
        self.portraits = portraits
        appearance = PortraitRoster.appearance(forSlug: slug, in: portraits.portraits)
    }

    public func save() { portraits.saveAppearance(appearance, slug: slug, userCustomized: true) }
}

struct WorkPortraitEditorView: View {
    @ObservedObject var model: WorkPortraitEditorModel
    var close: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HelpiiCharacterPortrait(seed: model.slug, size: 120, mood: .happy, tracksPointerGaze: false, appearanceOverride: model.appearance).frame(width: 120, height: 120)
            Form {
                Picker("Hair", selection: $model.appearance.hairstyle) { ForEach(HelpiiPortraitHairstyle.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Hair color", selection: $model.appearance.hairColor) { colors }
                Picker("Outfit", selection: $model.appearance.outfitStyle) { ForEach(HelpiiPortraitOutfit.allCases) { Text($0.displayName).tag($0) } }
                Picker("Outfit color", selection: $model.appearance.outfitColor) { colors }
                // The accent (`HelpiiPortraitAppearance.accentColor`) paints the outfit's trim and, with some outfits,
                // the hands.
                Picker("Accent", selection: $model.appearance.accentColor) { colors }
                Picker("Skin", selection: $model.appearance.skinTone) { ForEach(HelpiiPortraitSkinTone.allCases) { Text($0.displayName).tag($0) } }
                Picker("Eyes", selection: $model.appearance.eyeColor) { colors }
                Picker("Background", selection: $model.appearance.backgroundColor) { colors }
            }
            HStack {
                Button("Cancel", action: close)
                Button("Save") {
                    model.save()
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
    }

    private var colors: some View { ForEach(HelpiiPortraitColorway.allCases) { Text($0.rawValue).tag($0) } }
}
