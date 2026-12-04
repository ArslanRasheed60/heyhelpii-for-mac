import CoreGraphics
import SwiftUI
import Testing
@testable import HelpiiDesign

@Suite struct SurfaceMetricsTests {
    // settings "Surface metrics", compact/expanded, in field order.
    @Test func compactColumn() {
        let m = HomeSpaceSurfaceMetrics.compact
        #expect(
            [m.density, m.railWidth, m.rowAvatarSize, m.pinnedAvatarDiameterCap, m.headerReservedHeight,
             m.headerIdentityAvatarSize, m.mascotFaceScale, m.suggestionCharacterSize, m.settingsSidebarWidth,
             m.voicePillHeight, m.voicePillLabelFontSize, m.thoughtBubbleFontSize, m.heroGreetingFontSize,
             m.heroSubtitleFontSize, m.artifactCardWidth, m.artifactPreviewHeight]
                == [0, 220, 32, 56, 60, 34, 0.62, 110, 180, 42, 13, 14, 18, 12, 124, 88]
        )
    }

    @Test func expandedColumn() {
        let m = HomeSpaceSurfaceMetrics.expanded
        #expect(
            [m.density, m.railWidth, m.rowAvatarSize, m.pinnedAvatarDiameterCap, m.headerReservedHeight,
             m.headerIdentityAvatarSize, m.mascotFaceScale, m.suggestionCharacterSize, m.settingsSidebarWidth,
             m.voicePillHeight, m.voicePillLabelFontSize, m.thoughtBubbleFontSize, m.heroGreetingFontSize,
             m.heroSubtitleFontSize, m.artifactCardWidth, m.artifactPreviewHeight]
                == [1, 300, 40, 72, 76, 42, 1, 195, 228, 52, 14, 16, 22, 13, 158, 116]
        )
    }

    // density = clamp(min((w-820)/430, (h-560)/240), 0, 1).
    @Test func densityEndpointsAndClamping() {
        #expect(HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 820, height: 560)) == .compact)
        #expect(HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 1250, height: 800)) == .expanded)
        #expect(HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 400, height: 300)) == .compact)
        #expect(HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 4000, height: 3000)) == .expanded)
    }

    @Test func theTighterAxisWins() {
        let wideOnly = HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 4000, height: 560))
        #expect(wideOnly.density == 0)
        let tallOnly = HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 820, height: 3000))
        #expect(tallOnly.density == 0)
        let mixed = HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 1250, height: 620))
        #expect(close(mixed.density, 0.25, tolerance: 0.0001))
    }

    // Worked midpoint: pixel fields round, fractional fields stay exact.
    @Test func midpointRoundsPixelFieldsOnly() {
        let m = HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 1035, height: 680))
        #expect(close(m.density, 0.5, tolerance: 0.0001))
        #expect(m.railWidth == 260)
        #expect(m.rowAvatarSize == 36)
        #expect(m.pinnedAvatarDiameterCap == 64)
        #expect(m.headerReservedHeight == 68)
        #expect(m.headerIdentityAvatarSize == 38)
        #expect(close(m.mascotFaceScale, 0.81, tolerance: 0.0001))
        // 152.5 rounds away from zero.
        #expect(m.suggestionCharacterSize == 153)
        #expect(m.settingsSidebarWidth == 204)
        #expect(m.voicePillHeight == 47)
        #expect(close(m.voicePillLabelFontSize, 13.5, tolerance: 0.0001))
        #expect(close(m.thoughtBubbleFontSize, 15, tolerance: 0.0001))
        #expect(close(m.heroGreetingFontSize, 20, tolerance: 0.0001))
        #expect(close(m.heroSubtitleFontSize, 12.5, tolerance: 0.0001))
        #expect(m.artifactCardWidth == 141)
        #expect(m.artifactPreviewHeight == 102)
    }

    // home-window: the settings window overrides the surface to 900 x 640.
    @Test func settingsWindowSurface() {
        let m = HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 900, height: 640))
        let density = 80.0 / 430.0
        #expect(close(Double(m.density), density, tolerance: 0.0001))
        #expect(m.settingsSidebarWidth == 189)
        #expect(close(Double(m.heroGreetingFontSize), 18 + 4 * density, tolerance: 0.0001))
    }

    @Test func nonFiniteSizesStayCompact() {
        #expect(HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: CGFloat.infinity, height: 800)) == .compact)
        #expect(HomeSpaceSurfaceMetrics.metrics(for: CGSize(width: 1250, height: CGFloat.nan)) == .compact)
    }

    @Test func settingsSpacingFormulas() {
        #expect(HomeSpaceSurfaceMetrics.compact.settingsSectionSpacing == 12)
        #expect(HomeSpaceSurfaceMetrics.expanded.settingsSectionSpacing == 20)
        #expect(HomeSpaceSurfaceMetrics.compact.settingsPageInset == 24)
        #expect(HomeSpaceSurfaceMetrics.expanded.settingsPageInset == 32)
    }

    // The environment key's default is the expanded column.
    @Test func environmentDefaultIsExpanded() {
        #expect(EnvironmentValues().homeSpaceSurfaceMetrics == .expanded)
    }
}
