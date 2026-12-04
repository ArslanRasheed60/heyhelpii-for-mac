import AppKit
import SwiftUI
import Testing
@testable import PortraitsKit

@Suite struct ReactionDeliveryTests {
    @Test func storesWithTwoSecondLifetime() {
        var delivery = HelpiiPortraitReactionDelivery()
        delivery.update(reactionID: 1, reaction: .wave, motionEnabled: true, now: 10)
        #expect(delivery.pending?.expiresAt == 12)
    }

    @Test func sameIDIsIgnored() {
        var delivery = HelpiiPortraitReactionDelivery(lastReactionID: 3)
        delivery.update(reactionID: 3, reaction: .wave, motionEnabled: true, now: 0)
        #expect(delivery.pending == nil)
    }

    @Test func motionOffStoresNothingButConsumesID() {
        var delivery = HelpiiPortraitReactionDelivery()
        delivery.update(reactionID: 1, reaction: .wave, motionEnabled: false, now: 0)
        #expect(delivery.pending == nil)
        #expect(delivery.lastReactionID == 1)
    }

    @Test func deliveredOnceWhenActive() {
        var delivery = HelpiiPortraitReactionDelivery()
        delivery.update(reactionID: 1, reaction: .dance, motionEnabled: true, now: 0)
        #expect(delivery.take(isActive: false, motionEnabled: true, now: 1) == nil)
        #expect(delivery.pending != nil)
        #expect(delivery.take(isActive: true, motionEnabled: true, now: 1.5) == .dance)
        #expect(delivery.take(isActive: true, motionEnabled: true, now: 1.6) == nil)
    }

    @Test func expiresAtTwoSeconds() {
        var delivery = HelpiiPortraitReactionDelivery()
        delivery.update(reactionID: 1, reaction: .wave, motionEnabled: true, now: 0)
        #expect(delivery.take(isActive: true, motionEnabled: true, now: 2) == nil)
        #expect(delivery.pending == nil)
    }

    @Test func motionTurnedOffDrops() {
        var delivery = HelpiiPortraitReactionDelivery()
        delivery.update(reactionID: 1, reaction: .wave, motionEnabled: true, now: 0)
        #expect(delivery.take(isActive: true, motionEnabled: false, now: 1) == nil)
        #expect(delivery.pending == nil)
    }
}

@Suite struct InteractionTests {
    @Test func clickRules() {
        #expect(PortraitInteraction.reaction(clickCount: 2, framing: .faceOnly, rigY: 0) == .giggle)
        #expect(PortraitInteraction.reaction(clickCount: 3, framing: .hairDetail, rigY: 300) == .giggle)
        #expect(PortraitInteraction.reaction(clickCount: 1, framing: .hairDetail, rigY: 250) == .wave)
        #expect(PortraitInteraction.reaction(clickCount: 1, framing: .hairDetail, rigY: 249) == .boop)
        #expect(PortraitInteraction.reaction(clickCount: 1, framing: .faceOnly, rigY: 300) == .boop)
    }

    @Test func activeNeedsEveryCondition() {
        #expect(PortraitInteraction.isActive(motionEnabled: true, isScrolling: false, windowIsVisible: true, windowIsOccluded: false, isHiddenOrHasHiddenAncestor: false, visibleRectIsEmpty: false))
        #expect(!PortraitInteraction.isActive(motionEnabled: false, isScrolling: false, windowIsVisible: true, windowIsOccluded: false, isHiddenOrHasHiddenAncestor: false, visibleRectIsEmpty: false))
        #expect(!PortraitInteraction.isActive(motionEnabled: true, isScrolling: true, windowIsVisible: true, windowIsOccluded: false, isHiddenOrHasHiddenAncestor: false, visibleRectIsEmpty: false))
        #expect(!PortraitInteraction.isActive(motionEnabled: true, isScrolling: false, windowIsVisible: false, windowIsOccluded: false, isHiddenOrHasHiddenAncestor: false, visibleRectIsEmpty: false))
        #expect(!PortraitInteraction.isActive(motionEnabled: true, isScrolling: false, windowIsVisible: true, windowIsOccluded: true, isHiddenOrHasHiddenAncestor: false, visibleRectIsEmpty: false))
        #expect(!PortraitInteraction.isActive(motionEnabled: true, isScrolling: false, windowIsVisible: true, windowIsOccluded: false, isHiddenOrHasHiddenAncestor: true, visibleRectIsEmpty: false))
        #expect(!PortraitInteraction.isActive(motionEnabled: true, isScrolling: false, windowIsVisible: true, windowIsOccluded: false, isHiddenOrHasHiddenAncestor: false, visibleRectIsEmpty: true))
    }

    @Test func idleConstants() {
        #expect(PortraitInteraction.firstIdleDelay == 1.1...2.8)
        #expect(PortraitInteraction.repeatIdleDelay == 3.4...6.5)
        #expect(PortraitInteraction.idleGlanceX == -0.22...0.22)
        #expect(PortraitInteraction.idleGlanceY == -0.12...0.12)
        #expect(!PortraitInteraction.idleTickBlinks(expression: .sleepy))
        #expect(!PortraitInteraction.idleTickBlinks(expression: .laughing))
        #expect(PortraitInteraction.idleTickBlinks(expression: .sad))
    }

    @Test func helpCopy() {
        #expect(PortraitInteraction.accessibilityHelp == "Their eyes follow your pointer. Click to wave hi.")
    }

    @Test func idleLifeRule() {
        #expect(portraitAnimatesWhileIdle(size: 64, ambientMotionFrozen: false, coreAnimationAmbientLife: false))
        #expect(!portraitAnimatesWhileIdle(size: 63, ambientMotionFrozen: false, coreAnimationAmbientLife: true))
        #expect(!portraitAnimatesWhileIdle(size: 64, ambientMotionFrozen: true, coreAnimationAmbientLife: false))
        #expect(portraitAnimatesWhileIdle(size: 64, ambientMotionFrozen: true, coreAnimationAmbientLife: true))
    }
}

@Suite struct InterviewTests {
    @Test func stateTable() {
        let rows: [(StageVoiceState, HelpiiPortraitExpression, CGFloat, CGFloat)] = [
            (.preparing, .curious, 1, 0), (.idle, .happy, 1, 0), (.listening, .listening, 1.06, -6),
            (.thinking, .thinking, 0.97, 3), (.speaking, .excited, 1.03, -3),
        ]
        #expect(rows.map(\.0) == StageVoiceState.allCases)
        for (state, expression, scale, offset) in rows {
            #expect(state.expression == expression)
            #expect(state.stageScale == scale)
            #expect(state.stageOffset == offset)
        }
    }

    @Test func width() {
        #expect(OnboardingInterviewCharacter.width(for: OverlayCursorColorChoice.yellow.classicAppearance) == 195 * 0.9)
        #expect(OnboardingInterviewCharacter.width(for: HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue)) == 195)
    }

    @Test func yellowCharacterIsSunbeamHoney() {
        let look = OverlayCursorColorChoice.yellow.classicAppearance
        #expect(look.hairstyle == .classicSunbeam && look.hairColor == .honey)
    }
}

@MainActor
@Suite struct PortraitViewTests {
    private func configuration(
        expression: HelpiiPortraitExpression = .curious,
        appearance: HelpiiPortraitAppearance = OverlayCursorColorChoice.blue.classicAppearance,
        handlesClicks: Bool = true,
        motionEnabled: Bool = true,
        showsAvatarBackground: Bool = true,
        framing: HelpiiPortraitFraming = .faceOnly
    ) -> PortraitView.Configuration {
        PortraitView.Configuration(
            expression: expression, appearance: appearance, motionEnabled: motionEnabled, reaction: .wave, reactionID: 0,
            framing: framing, animatesWhileIdle: false, tracksPointer: true, handlesClicks: handlesClicks,
            gazeTarget: nil, blinkOverride: nil, blinksOnPointerEntry: true, showsAvatarBackground: showsAvatarBackground
        )
    }

    private func view() -> PortraitView {
        PortraitView(
            frame: NSRect(x: 0, y: 0, width: 100, height: 100),
            appearance: OverlayCursorColorChoice.blue.classicAppearance,
            framing: .faceOnly
        )
    }

    @Test func flippedAndNotFirstResponder() {
        #expect(view().isFlipped)
        #expect(!view().acceptsFirstResponder)
    }

    @Test func hitTestNeedsClicksAndMotion() {
        let portrait = view()
        portrait.configure(configuration(handlesClicks: false))
        #expect(portrait.hitTest(NSPoint(x: 50, y: 50)) == nil)
        portrait.configure(configuration(handlesClicks: true, motionEnabled: false))
        #expect(portrait.hitTest(NSPoint(x: 50, y: 50)) == nil)
        portrait.configure(configuration(handlesClicks: true))
        #expect(portrait.hitTest(NSPoint(x: 50, y: 50)) === portrait)
    }

    @Test func inactiveWithoutWindow() {
        let portrait = view()
        portrait.configure(configuration())
        #expect(!portrait.isActive)
    }

    @Test func expressionAppliesUnanimatedWhenInactive() {
        let portrait = view()
        portrait.configure(configuration(expression: .sad))
        #expect(portrait.rig.expression == .sad)
        #expect(portrait.rig.closedLids[0].animation(forKey: "path") == nil)
        #expect(abs(portrait.rig.gaze.y - 0.3) < 1e-9)
    }

    @Test func accessibility() {
        let portrait = view()
        portrait.configure(configuration(expression: .loving))
        #expect(portrait.accessibilityLabel() == "Blue Helpii, Sky wash")
        #expect(portrait.accessibilityValue() as? String == "Heart eyes")
        #expect(portrait.accessibilityRole() == .button)
        #expect(portrait.accessibilityHelp() == PortraitInteraction.accessibilityHelp)
        portrait.configure(configuration(expression: .loving, handlesClicks: false))
        #expect(portrait.accessibilityRole() == .image)
        #expect(portrait.accessibilityHelp() == nil)
    }

    @Test func avatarMaskFollowsFramingAndFlag() {
        let portrait = view()
        portrait.configure(configuration(showsAvatarBackground: true))
        #expect(portrait.layer?.mask != nil)
        portrait.configure(configuration(showsAvatarBackground: false))
        #expect(portrait.layer?.mask == nil)
        portrait.configure(configuration(showsAvatarBackground: true, framing: .hairDetail))
        #expect(portrait.layer?.mask == nil)
    }

    @Test func paletteChangeRebuildsRig() {
        let portrait = view()
        portrait.configure(configuration(appearance: HelpiiPortraitAppearance(hairstyle: .bob, colorway: .mint)))
        #expect(!portrait.rig.isCloud)
    }
}

@Suite struct AvatarFolderTests {
    @Test func slugValidity() {
        #expect(HelpiiAvatarFolder.isValidSlug("agent"))
        #expect(!HelpiiAvatarFolder.isValidSlug(""))
        #expect(!HelpiiAvatarFolder.isValidSlug("a/b"))
        #expect(!HelpiiAvatarFolder.isValidSlug("a\\b"))
        #expect(HelpiiAvatarFolder.isValidSlug(String(repeating: "a", count: 120)))
        #expect(!HelpiiAvatarFolder.isValidSlug(String(repeating: "a", count: 121)))
    }

    /// Published FNV-1a 64 vectors.
    @Test func fnvVectors() {
        #expect(HelpiiAvatarFolder.fnv1a("") == 0xCBF2_9CE4_8422_2325)
        #expect(HelpiiAvatarFolder.fnv1a("a") == 0xAF63_DC4C_8601_EC8C)
    }

    @Test func poolFileNeedsUnderscoreAndExtension() {
        #expect(HelpiiAvatarFolder.isPoolFile(URL(fileURLWithPath: "/x/_one.PNG")))
        #expect(HelpiiAvatarFolder.isPoolFile(URL(fileURLWithPath: "/x/_two.jpeg")))
        #expect(!HelpiiAvatarFolder.isPoolFile(URL(fileURLWithPath: "/x/agent.png")))
        #expect(!HelpiiAvatarFolder.isPoolFile(URL(fileURLWithPath: "/x/_one.gif")))
    }

    private func writeImage(to url: URL) throws {
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        image.unlockFocus()
        let rep = NSBitmapImageRep(data: try #require(image.tiffRepresentation))
        try #require(rep?.representation(using: .png, properties: [:])).write(to: url)
    }

    @Test func lookupOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pk-avatars-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let empty = HelpiiAvatarFolder(directory: directory)
        #expect(empty.image(forSlug: "agent") == nil)

        try writeImage(to: directory.appendingPathComponent("agent.png"))
        let exact = HelpiiAvatarFolder(directory: directory)
        #expect(exact.image(forSlug: "agent") != nil)
        // A file without the pool prefix never serves another slug.
        #expect(exact.image(forSlug: "other") == nil)

        try writeImage(to: directory.appendingPathComponent("_stock.png"))
        let pooled = HelpiiAvatarFolder(directory: directory)
        #expect(pooled.image(forSlug: "other") != nil)
        #expect(pooled.image(forSlug: "bad/slug") == nil)
    }

    @Test func missingFolderIsNil() {
        let folder = HelpiiAvatarFolder(directory: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
        #expect(folder.image(forSlug: "agent") == nil)
    }
}

@Suite struct BrandMarkTests {
    @Test func sizes() {
        #expect(HelpiiBrandMarkGeometry.designSize == CGSize(width: 48, height: 31))
        #expect(HelpiiBrandMarkGeometry.height(forWidth: 48) == 31)
        #expect(HelpiiBrandMarkGeometry.lineWidth(markWidth: 48, strokeWeight: 1) == 3)
        #expect(HelpiiBrandMarkGeometry.lineWidth(markWidth: 96, strokeWeight: 0.5) == 3)
    }
}
