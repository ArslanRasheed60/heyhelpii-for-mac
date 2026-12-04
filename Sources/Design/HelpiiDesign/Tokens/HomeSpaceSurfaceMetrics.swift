import CoreGraphics
import SwiftUI

/// Layout metrics of a HomeSpace surface, interpolated from its size.
public struct HomeSpaceSurfaceMetrics: Hashable, Sendable {
    public var density: CGFloat
    public var railWidth: CGFloat
    public var rowAvatarSize: CGFloat
    public var pinnedAvatarDiameterCap: CGFloat
    public var headerReservedHeight: CGFloat
    public var headerIdentityAvatarSize: CGFloat
    public var mascotFaceScale: CGFloat
    public var suggestionCharacterSize: CGFloat
    public var settingsSidebarWidth: CGFloat
    public var voicePillHeight: CGFloat
    public var voicePillLabelFontSize: CGFloat
    public var thoughtBubbleFontSize: CGFloat
    public var heroGreetingFontSize: CGFloat
    public var heroSubtitleFontSize: CGFloat
    public var artifactCardWidth: CGFloat
    public var artifactPreviewHeight: CGFloat

    public static let compact = HomeSpaceSurfaceMetrics(
        density: 0,
        railWidth: 220,
        rowAvatarSize: 32,
        pinnedAvatarDiameterCap: 56,
        headerReservedHeight: 60,
        headerIdentityAvatarSize: 34,
        mascotFaceScale: 0.62,
        suggestionCharacterSize: 110,
        settingsSidebarWidth: 180,
        voicePillHeight: 42,
        voicePillLabelFontSize: 13,
        thoughtBubbleFontSize: 14,
        heroGreetingFontSize: 18,
        heroSubtitleFontSize: 12,
        artifactCardWidth: 124,
        artifactPreviewHeight: 88
    )

    public static let expanded = HomeSpaceSurfaceMetrics(
        density: 1,
        railWidth: 300,
        rowAvatarSize: 40,
        pinnedAvatarDiameterCap: 72,
        headerReservedHeight: 76,
        headerIdentityAvatarSize: 42,
        mascotFaceScale: 1,
        suggestionCharacterSize: 195,
        settingsSidebarWidth: 228,
        voicePillHeight: 52,
        voicePillLabelFontSize: 14,
        thoughtBubbleFontSize: 16,
        heroGreetingFontSize: 22,
        heroSubtitleFontSize: 13,
        artifactCardWidth: 158,
        artifactPreviewHeight: 116
    )

    /// The compact metrics until the surface reports a finite size.
    public static func metrics(for size: CGSize) -> HomeSpaceSurfaceMetrics {
        guard size.width.isFinite, size.height.isFinite else { return .compact }
        let progress = min((size.width - 820) / 430, (size.height - 560) / 240)
        return compact.interpolated(to: expanded, by: progress)
    }

    /// Progress is clamped to 0...1. Pixel-valued fields round to the nearest point, away from zero on ties; density,
    /// face scale and font sizes stay fractional.
    public func interpolated(to other: HomeSpaceSurfaceMetrics, by progress: CGFloat) -> HomeSpaceSurfaceMetrics {
        let t = min(1, max(0, progress))
        func exact(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        func rounded(_ a: CGFloat, _ b: CGFloat) -> CGFloat { exact(a, b).rounded(.toNearestOrAwayFromZero) }
        return HomeSpaceSurfaceMetrics(
            density: exact(density, other.density),
            railWidth: rounded(railWidth, other.railWidth),
            rowAvatarSize: rounded(rowAvatarSize, other.rowAvatarSize),
            pinnedAvatarDiameterCap: rounded(pinnedAvatarDiameterCap, other.pinnedAvatarDiameterCap),
            headerReservedHeight: rounded(headerReservedHeight, other.headerReservedHeight),
            headerIdentityAvatarSize: rounded(headerIdentityAvatarSize, other.headerIdentityAvatarSize),
            mascotFaceScale: exact(mascotFaceScale, other.mascotFaceScale),
            suggestionCharacterSize: rounded(suggestionCharacterSize, other.suggestionCharacterSize),
            settingsSidebarWidth: rounded(settingsSidebarWidth, other.settingsSidebarWidth),
            voicePillHeight: rounded(voicePillHeight, other.voicePillHeight),
            voicePillLabelFontSize: exact(voicePillLabelFontSize, other.voicePillLabelFontSize),
            thoughtBubbleFontSize: exact(thoughtBubbleFontSize, other.thoughtBubbleFontSize),
            heroGreetingFontSize: exact(heroGreetingFontSize, other.heroGreetingFontSize),
            heroSubtitleFontSize: exact(heroSubtitleFontSize, other.heroSubtitleFontSize),
            artifactCardWidth: rounded(artifactCardWidth, other.artifactCardWidth),
            artifactPreviewHeight: rounded(artifactPreviewHeight, other.artifactPreviewHeight)
        )
    }

    /// `density*8+12`: spacing between settings sections.
    public var settingsSectionSpacing: CGFloat { density * 8 + 12 }

    /// `density*8+24`: the scaffold's horizontal and bottom padding.
    public var settingsPageInset: CGFloat { settingsSectionSpacing + 12 }
}

private struct HomeSpaceSurfaceMetricsKey: EnvironmentKey {
    /// Copies the expanded metrics.
    static let defaultValue = HomeSpaceSurfaceMetrics.expanded
}

extension EnvironmentValues {
    /// Set by whoever hosts a HomeSpace surface.
    public var homeSpaceSurfaceMetrics: HomeSpaceSurfaceMetrics {
        get { self[HomeSpaceSurfaceMetricsKey.self] }
        set { self[HomeSpaceSurfaceMetricsKey.self] = newValue }
    }
}
