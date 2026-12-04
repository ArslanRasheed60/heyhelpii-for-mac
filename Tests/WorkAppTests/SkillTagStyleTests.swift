@testable import WorkApp
import AppKit
import HelpiiDesign
import SkillsKit
import CoreGraphics
import SwiftUI
import Foundation
import Testing

struct SkillTagStyleTests {
    @Test func appTagsUseTheirSiteIcon() {
        #expect(SkillTagStyle.site(for: "Figma prototypes") == "figma.com")
        #expect(SkillTagStyle.site(for: "After Effects") == "adobe.com")
        #expect(SkillTagStyle.site(for: "Photoshop") == "adobe.com")
        #expect(SkillTagStyle.site(for: "DaVinci Resolve") == "blackmagicdesign.com")
        #expect(SkillTagStyle.site(for: "Xcode") == "developer.apple.com")
        #expect(SkillTagStyle.site(for: "Linear tickets") == "linear.app")
        #expect(SkillTagStyle.site(for: "writing") == nil)
        #expect(SkillTagStyle.iconURL(for: "obsidian")?.absoluteString == "https://icons.duckduckgo.com/ip3/obsidian.md.ico")
    }

    @Test func otherTagsGetAKeywordSymbolInOrder() {
        #expect(SkillTagStyle.symbol(for: "Video editing") == "video.fill")
        #expect(SkillTagStyle.symbol(for: "YouTube") == "play.rectangle.fill")
        #expect(SkillTagStyle.symbol(for: "Shorts") == "rectangle.portrait.fill")
        #expect(SkillTagStyle.symbol(for: "Copywriting") == "pencil")
        #expect(SkillTagStyle.symbol(for: "Storytelling") == "text.book.closed.fill")
        #expect(SkillTagStyle.symbol(for: "Colour grading") == "paintpalette.fill")
        #expect(SkillTagStyle.symbol(for: "UI design") == "paintbrush.pointed.fill")
        #expect(SkillTagStyle.symbol(for: "Coding") == "chevron.left.forwardslash.chevron.right")
        #expect(SkillTagStyle.symbol(for: "Indie hackers") == "hammer.fill")
        #expect(SkillTagStyle.symbol(for: "Startups") == "flame.fill")
        #expect(SkillTagStyle.symbol(for: "Websites") == "globe")
        #expect(SkillTagStyle.symbol(for: "MVP") == "cube.fill")
        #expect(SkillTagStyle.symbol(for: "Product") == "shippingbox.fill")
        #expect(SkillTagStyle.symbol(for: "Scope") == "scope")
        #expect(SkillTagStyle.symbol(for: "Pitch decks") == "megaphone.fill")
        #expect(SkillTagStyle.symbol(for: "Research") == "magnifyingglass")
        #expect(SkillTagStyle.symbol(for: "Music") == "music.note")
        #expect(SkillTagStyle.symbol(for: "Simplicity") == "sparkles")
        #expect(SkillTagStyle.symbol(for: "Vision") == "eye.fill")
        #expect(SkillTagStyle.symbol(for: "Keynote") == "rectangle.on.rectangle.fill")
        #expect(SkillTagStyle.symbol(for: "Cooking") == nil)
    }

    @Test func tagAndCategoryColours() {
        // h = 31 × scalar sum, "a" = 97 → 97 mod 7 = 6.
        #expect(SkillTagStyle.colorHex(for: "A") == "#F472B6")
        #expect(SkillTagStyle.colorHex(for: "b") == SkillTagStyle.palette[98 % 7])
        #expect(SkillCategoryStyle.colorHex(for: "Design") == "#F472B6")
        #expect(SkillCategoryStyle.colorHex(for: "coding") == "#38BDF8")
        #expect(SkillCategoryStyle.colorHex(for: "general") == "#A78BFA")
        #expect(SkillCategoryStyle.colorHex(for: "a") == SkillCategoryStyle.fallback[97 % 6])
    }
}

struct SkillCategoryAndFlowTests {
    @Test func categoryFallsBackToTheDefaultSymbolAndColour() {
        #expect(SkillCategoryStyle.symbol(for: "Productivity", remote: nil) == "checkmark.circle.fill")
        #expect(SkillCategoryStyle.symbol(for: "Cooking", remote: "") == "tag.fill")
        #expect(SkillCategoryStyle.symbol(for: "Design", remote: "star") == "star")
        #expect(SkillCategoryStyle.colorHex(for: "Design", remote: "not a colour") == "#F472B6")
        #expect(SkillCategoryStyle.colorHex(for: "Design", remote: "#112233") == "#112233")
    }

    @Test func goodForWrapsInTwoRowsAndHidesTheRest() {
        let layout = SkillFlowLayout(spacing: 6, maxRows: 2)
        let sizes = Array(repeating: CGSize(width: 40, height: 20), count: 7)
        // 100 wide: two per row (40 + 6 + 40), so rows 0, 0, 1, 1, then hidden.
        #expect(layout.rowIndexes(of: sizes, maxWidth: 100) == [0, 0, 1, 1, nil, nil, nil])
        let frames = layout.frames(of: sizes, maxWidth: 100)
        #expect(frames[1] == CGRect(x: 46, y: 0, width: 40, height: 20))
        #expect(frames[2] == CGRect(x: 0, y: 26, width: 40, height: 20))
        #expect(frames[4] == nil)
    }
}

@MainActor @Suite struct SkillTagChipRenderTests {
    @Test func goodForChipsDrawTheirIcons() throws {
        let tags = ["Video editing", "Copywriting", "Coding", "Research", "Pitch decks", "Music", "Cooking", "Startups"]
        let view = SkillFlowLayout(spacing: 6, maxRows: 2).rows { ForEach(tags, id: \.self) { SkillTagChip(text: $0) } }
            .frame(width: 300, alignment: .leading).padding(12).background(Color(hex: "#1C1E24"))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width == 648)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("skill-good-for-chips.png"))
        }
    }
}

/// The detail column's pills, badges, usage line and title.
@MainActor @Suite struct SkillDetailColumnTests {
    @Test func usageLineCountsAndTitleIsTheFileName() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let manager = h.work.skillsBridge.skills
        _ = try await manager.createSkill(SkillWrite(displayName: "Cutter", content: "Body"))
        await manager.refreshLibrary()
        let skill = try #require(manager.powerUps.first)
        let model = WorkSkillsModel(manager: manager)
        #expect(model.usersLine(skill) == "Be the first to use this")
        _ = manager.activate(skill)
        await manager.syncActivations()
        let used = try #require(manager.powerUps.first { $0.id == skill.id })
        #expect(model.usersLine(used) == "1 person used this")
        var many = used
        many.remoteUsersCount = 1234
        #expect(model.usersLine(many) == "1,234 people used this")
        #expect(WorkSkillsModel.detailTitle(skill) == "Cutter.md")
    }

    @Test func pillsAndBadgesUseTheirWordsAndColours() {
        #expect(SkillStatusPill.inReview == SkillStatusPill(text: "Under review · you can use it meanwhile", symbol: "clock.fill", hex: "#FFB224"))
        #expect(SkillStatusPill.shared(teamName: "Design").text == "Shared with Design")
        #expect(SkillStatusPill.shared(teamName: " ").text == "Shared with your team")
        #expect(SkillStatusBadgeChip.label(.trending) == "Trending" && SkillStatusBadgeChip.symbol(.trending) == "flame.fill" && SkillStatusBadgeChip.hex(.trending) == "#F97316")
        #expect(SkillStatusBadgeChip.symbol(.popular) == "star.fill" && SkillStatusBadgeChip.hex(.popular) == "#EC4899")
        #expect(SkillStatusBadgeChip.label(.new) == "New" && SkillStatusBadgeChip.symbol(.new) == "sparkles" && SkillStatusBadgeChip.hex(.new) == "#10B981")
    }

    @Test func headerPiecesRender() throws {
        let view = VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                Text("Video Cutter.md").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(Color(hex: "#ECECEF"))
                SkillVerifiedBadge(size: 13)
                SkillStatusBadgeChip(badge: .trending, fontSize: 9)
                SkillStatusBadgeChip(badge: .new, fontSize: 9)
            }
            SkillStatusPillView(pill: .inReview)
            SkillStatusPillView(pill: .shared(teamName: nil))
        }
        .padding(20).background(Color(hex: "#1C1E24")).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width > 200)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("skill-detail-header.png"))
        }
    }
}
