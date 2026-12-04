import AppKit
import SwiftUI
import Testing
@testable import HelpiiDesign

@MainActor
@Suite struct TrafficButtonTests {
    private let rect = CGRect(x: 0, y: 0, width: 12, height: 12)

    @Test func paintTable() {
        typealias Kind = HelpiiWindowTrafficButton.Kind
        #expect(Kind.close.fill == rgb(0xFF, 0x73, 0x6A))
        #expect(Kind.close.ring == rgb(0xC1, 0x58, 0x52))
        #expect(Kind.minimize.fill == rgb(0xFE, 0xBC, 0x2E))
        #expect(Kind.minimize.ring == rgb(0xDE, 0x9F, 0x24))
        for kind in [Kind.fullScreen, .exitFullScreen] {
            #expect(kind.fill == rgb(0x19, 0xC3, 0x32))
            #expect(kind.ring == rgb(0x14, 0xA0, 0x2A))
        }
        #expect(Kind.close.glyphPaint == rgb(77, 0, 0, opacity: 0.8))
        #expect(Kind.minimize.glyphPaint == rgb(0x99, 0x57, 0, opacity: 0.85))
        #expect(Kind.fullScreen.glyphPaint == rgb(0, 77, 0, opacity: 0.8))
    }

    @Test func defaultsAndHitArea() {
        let button = HelpiiWindowTrafficButton(kind: .close, showsGlyph: false, help: "Close") {}
        #expect(button.diameter == 12)
        // Visual 12, hit target 20.
        #expect(fittingSize(button) == CGSize(width: 20, height: 20))
    }

    @Test func closeGlyphIsTwoDiagonals() {
        // i = 0.2 w = 2.4 around (6, 6).
        let bounds = HelpiiTrafficCloseGlyph().path(in: rect).boundingRect
        #expect(close(bounds.minX, 3.6, tolerance: 0.0001))
        #expect(close(bounds.maxX, 8.4, tolerance: 0.0001))
        #expect(close(bounds.minY, 3.6, tolerance: 0.0001))
        #expect(close(bounds.maxY, 8.4, tolerance: 0.0001))
    }

    @Test func minimizeGlyphIsAFlatLine() {
        let bounds = HelpiiTrafficMinimizeGlyph().path(in: rect).boundingRect
        #expect(close(bounds.width, 0.52 * 12, tolerance: 0.0001))
        #expect(bounds.height == 0)
        #expect(bounds.midY == 6)
    }

    private func vertices(_ path: Path) -> [CGPoint] {
        var points: [CGPoint] = []
        path.forEach { element in
            switch element {
            case let .move(to: point), let .line(to: point): points.append(point)
            default: break
            }
        }
        return points
    }

    @Test func fullScreenOutwardHasRightAnglesAtOuterCorners() {
        // offset .27 w = 3.24, leg .3 w = 3.6; sign -1: corner (2.76, 2.76), legs run toward +.
        let points = vertices(HelpiiTrafficFullScreenGlyph(pointsInward: false).path(in: rect))
        #expect(close(points[0].x, 2.76, tolerance: 0.0001) && close(points[0].y, 2.76, tolerance: 0.0001))
        #expect(close(points[1].x, 6.36, tolerance: 0.0001) && close(points[1].y, 2.76, tolerance: 0.0001))
        #expect(close(points[2].x, 2.76, tolerance: 0.0001) && close(points[2].y, 6.36, tolerance: 0.0001))
        #expect(points.contains { close($0.x, 9.24, tolerance: 0.0001) && close($0.y, 9.24, tolerance: 0.0001) })
    }

    @Test func fullScreenInwardHasRightAnglesNearCenter() {
        // offset .06 w = .72; sign -1: corner (5.28, 5.28), legs run toward -.
        let points = vertices(HelpiiTrafficFullScreenGlyph(pointsInward: true).path(in: rect))
        #expect(close(points[0].x, 5.28, tolerance: 0.0001) && close(points[0].y, 5.28, tolerance: 0.0001))
        #expect(close(points[1].x, 1.68, tolerance: 0.0001) && close(points[1].y, 5.28, tolerance: 0.0001))
        #expect(close(points[2].x, 5.28, tolerance: 0.0001) && close(points[2].y, 1.68, tolerance: 0.0001))
    }
}

@MainActor
@Suite struct TitleBarAndPanelTests {
    @Test func titleBarHighlightAndHairline() {
        let theme = HelpiiCardTheme(boardHex: "#000000", washHex: "#000000", washAlpha: 0, accentDeepHex: "#000000")
        let image = render(HelpiiWindowTitleBarBackground(theme: theme).frame(width: 100, height: 20), scale: 2)
        let edge = 0xD6 as Int
        // Plain gradient row at the leading edge.
        #expect(close(image.color(x: 0.2, y: 10).red, Double(edge) / 255, tolerance: 0.012))
        // Center of the gradient.
        #expect(close(image.color(x: 50, y: 10).red, 240.0 / 255, tolerance: 0.012))
        // Second point row is the highlight, the first is untouched.
        let base = image.color(x: 50, y: 10).red
        #expect(close(image.color(x: 50, y: 1.5).red, base + (1 - base) * 0.7, tolerance: 0.012))
        #expect(close(image.color(x: 50, y: 0.5).red, base, tolerance: 0.012))
        #expect(close(image.color(x: 50, y: 19.5).red, base * 0.91, tolerance: 0.012))
    }

    @Test func titleBarWashTints() {
        let theme = HelpiiCardTheme(boardHex: "#000000", washHex: "#FF0000", washAlpha: 0.5, accentDeepHex: "#000000")
        let pixel = render(HelpiiWindowTitleBarBackground(theme: theme).frame(width: 100, height: 20)).color(x: 50, y: 10)
        #expect(close(pixel.green, (240.0 / 255) * 0.5, tolerance: 0.012))
    }

    @Test func panelDefaultsAndWideVariant() {
        let panel = HelpiiPanelBackground(usesTransparentPanes: true)
        #expect(panel.cornerRadius == 14)
        #expect(panel.transparentTintOpacity == 0.54)
        #expect(panel.borderOpacity == 0.16)
        #expect(panel.borderLineWidth == 0.5)
        // Raw values at.
        #expect(panel.material.rawValue == 13)
        #expect(panel.blendingMode.rawValue == 0)
        #expect(HelpiiPanelBackground(usesTransparentPanes: false).borderOpacity == 0.1)
        let wide = HelpiiPanelBackground.powerUpWide(usesTransparentPanes: true)
        #expect(wide.cornerRadius == 16)
        #expect(wide.transparentTintOpacity == 0.82)
    }

    @Test func classicPanelPaintsItsFill() {
        let image = render(HelpiiPanelBackground(usesTransparentPanes: false).frame(width: 60, height: 40), backdrop: .white)
        #expect(sameColor(image.color(x: 30, y: 20), rgb(0x19, 0x1A, 0x1F), tolerance: 0.012))
        // Outside the rounded corner.
        #expect(sameColor(image.color(x: 0.5, y: 0.5), rgb(255, 255, 255), tolerance: 0.012))
    }

    @Test func preferenceKey() {
        #expect(HelpiiPanelStylePreference.transparentPanesKey == "HelpiiTransparentPanesEnabled")
        #expect(HelpiiPanelStylePreference.defaultTransparentPanes)
    }

    @Test func effectViewIsTransparentToClicks() {
        let view = NonHitTestingVisualEffectView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(view.hitTest(CGPoint(x: 5, y: 5)) == nil)
    }
}

@Suite struct FlexWrapTests {
    private let layout = FlexWrapHStackLayout(horizontalSpacing: 8, verticalSpacing: 4)
    private let sizes = [CGSize(width: 40, height: 10), CGSize(width: 40, height: 20), CGSize(width: 40, height: 12)]

    @Test func wrapsWhenCandidateExceedsWidth() {
        // 40 + 8 + 40 = 88 fits; 88 + 8 + 40 = 136 does not.
        #expect(layout.rows(of: sizes, maxWidth: 100).map(\.count) == [2, 1])
        #expect(layout.fittingSize(of: sizes, maxWidth: 100) == CGSize(width: 88, height: 20 + 4 + 12))
    }

    @Test func exactFitDoesNotWrap() {
        #expect(layout.rows(of: sizes, maxWidth: 136).map(\.count) == [3])
    }

    @Test func oversizedItemStaysOnAnEmptyRowAndWidthIsCapped() {
        let wide = [CGSize(width: 200, height: 10), CGSize(width: 10, height: 10)]
        #expect(layout.rows(of: wide, maxWidth: 100).map(\.count) == [1, 1])
        #expect(layout.fittingSize(of: wide, maxWidth: 100) == CGSize(width: 100, height: 24))
    }

    @Test func noSubviews() {
        #expect(layout.rows(of: [], maxWidth: 100) == [[]])
        #expect(layout.fittingSize(of: [], maxWidth: 100) == .zero)
    }

    @Test func unboundedWidthIsOneRow() {
        #expect(layout.fittingSize(of: sizes, maxWidth: .infinity) == CGSize(width: 136, height: 20))
    }

    @Test func placement() {
        let origins = layout.origins(of: sizes, in: CGRect(x: 5, y: 7, width: 100, height: 100))
        #expect(origins == [CGPoint(x: 5, y: 7), CGPoint(x: 53, y: 7), CGPoint(x: 5, y: 31)])
    }

    @MainActor
    @Test func realLayoutMatches() {
        let view = FlexWrapHStackLayout(horizontalSpacing: 8, verticalSpacing: 4) {
            Color.clear.frame(width: 40, height: 10)
            Color.clear.frame(width: 40, height: 20)
            Color.clear.frame(width: 40, height: 12)
        }
        .frame(width: 100)
        #expect(fittingSize(view).height == 36)
    }
}

@Suite struct AppIconTests {
    @Test func browserNameDropsTheBundleSuffix() {
        #expect(HelpiiDefaultBrowserIcon.browserName(displayName: "Safari.app") == "Safari")
        #expect(HelpiiDefaultBrowserIcon.browserName(displayName: "Safari") == "Safari")
    }

    @Test func probeIsNotVendorHosted() {
        #expect(HelpiiDefaultBrowserIcon.probeURL.host == "example.com")
    }

    @Test func iconSize() {
        #expect(HelpiiAppIcon.image.size == NSSize(width: 64, height: 64))
    }
}
