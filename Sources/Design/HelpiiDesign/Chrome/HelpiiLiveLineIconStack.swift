import AppKit
import SwiftUI

/// `HelpiiLiveLineIcon`: a website by its host, or an app.
public enum HelpiiLiveLineIcon: Hashable {
    case site(host: String)
    case app(toolkit: String, name: String)
}

/// `HelpiiLiveLineIconStack { icons, more, size, ink }`: round white tiles overlapping by 0.28 of their size, each
/// holding the site's icon (or the app's mark) at 0.66, a faint ring and a small shadow; `+N` after them in rounded
/// semibold. Icons come and go with a 0.4 scale and fade (a fade alone with reduced motion).
public struct HelpiiLiveLineIconStack: View {
    public static let overlapFraction: CGFloat = 0.28
    public static let iconFraction: CGFloat = 0.66

    let icons: [HelpiiLiveLineIcon]
    let more: Int
    let size: CGFloat
    let ink: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(icons: [HelpiiLiveLineIcon], more: Int, size: CGFloat, ink: Color) {
        self.icons = icons
        self.more = more
        self.size = size
        self.ink = ink
    }

    public var body: some View {
        HStack(alignment: .center, spacing: -size * Self.overlapFraction) {
            ForEach(icons, id: \.self) { icon in
                tile(icon)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.4, anchor: .center).combined(with: .opacity))
            }
            if more > 0 {
                Text("+\(more)")
                    .font(.system(size: size * 0.62, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink.opacity(0.55))
                    .padding(.leading, size * 0.42)
            }
        }
        .accessibilityHidden(true)
    }

    private func tile(_ icon: HelpiiLiveLineIcon) -> some View {
        ZStack(alignment: .center) {
            Circle().fill(Color.white)
            content(icon)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
        }
        .frame(width: size, height: size, alignment: .center)
        .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 1, x: 0, y: 0.5)
    }

    @ViewBuilder private func content(_ icon: HelpiiLiveLineIcon) -> some View {
        switch icon {
        case .site(let host):
            HomeSpaceLinkFavicon(urlString: "https://\(host)", size: size * Self.iconFraction) {
                Image(systemName: "globe")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.4))
            }
        case .app:
            Image(systemName: "square.grid.2x2").font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(Color.black.opacity(0.4))
                .frame(width: size * Self.iconFraction, height: size * Self.iconFraction, alignment: .center)
        }
    }
}
