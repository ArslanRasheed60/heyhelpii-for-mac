import AppKit
import HelpiiDesign
import SkillsKit
import Foundation
import SwiftUI

/// A tag that names an app shows that app's site icon. Categories have fixed colours.
public enum SkillTagStyle {
    /// The lowercased tag contains the word, checked in this order. The Adobe apps share one site.
    static let appSites: [(words: [String], site: String)] = [
        (["davinci"], "blackmagicdesign.com"), (["youtube"], "youtube.com"), (["figma"], "figma.com"), (["ableton"], "ableton.com"),
        (["blender"], "blender.org"), (["premiere", "photoshop", "illustrator", "after effects"], "adobe.com"),
        (["xcode"], "developer.apple.com"), (["notion"], "notion.so"), (["slack"], "slack.com"), (["discord"], "discord.com"),
        (["spotify"], "spotify.com"), (["github"], "github.com"), (["vercel"], "vercel.com"), (["stripe"], "stripe.com"),
        (["capcut"], "capcut.com"), (["canva"], "canva.com"), (["obsidian"], "obsidian.md"), (["linear"], "linear.app"),
    ]

    /// The lowercased tag contains any of the words, checked in this order.
    static let symbols: [(words: [String], symbol: String)] = [
        (["video", "davinci", "reel", "edit"], "video.fill"),
        (["youtube", "tube"], "play.rectangle.fill"),
        (["short"], "rectangle.portrait.fill"),
        (["script", "writ", "copy"], "pencil"),
        (["story"], "text.book.closed.fill"),
        (["color", "colour"], "paintpalette.fill"),
        (["design", "figma"], "paintbrush.pointed.fill"),
        (["cod"], "chevron.left.forwardslash.chevron.right"),
        (["build", "ship", "indie", "craft"], "hammer.fill"),
        (["startup", "motivat", "hack"], "flame.fill"),
        (["web"], "globe"),
        (["mvp"], "cube.fill"),
        (["product"], "shippingbox.fill"),
        (["focus", "scope"], "scope"),
        (["pitch"], "megaphone.fill"),
        (["research"], "magnifyingglass"),
        (["music"], "music.note"),
        (["simpl", "taste"], "sparkles"),
        (["vision"], "eye.fill"),
        (["keynote", "present"], "rectangle.on.rectangle.fill"),
    ]

    static let palette = ["#818CF8", "#F87171", "#38BDF8", "#34D399", "#FBBF24", "#A78BFA", "#F472B6"]

    public static func site(for tag: String) -> String? {
        let text = tag.lowercased()
        return appSites.first { $0.words.contains { text.contains($0) } }?.site
    }

    public static func iconURL(for tag: String) -> URL? {
        site(for: tag).flatMap { URL(string: "https://icons.duckduckgo.com/ip3/\($0).ico") }
    }

    public static func symbol(for tag: String) -> String? {
        let text = tag.lowercased()
        return symbols.first { $0.words.contains { text.contains($0) } }?.symbol
    }

    public static func colorHex(for tag: String) -> String { palette[hashIndex(tag.lowercased(), count: palette.count)] }

    /// Folded over the unicode scalars: `h × 31 + scalar`, kept to 31 bits (as `WorkSkillAvatar`'s gradient).
    static func hashIndex(_ text: String, count: Int) -> Int {
        var hash: UInt64 = 0
        for scalar in text.unicodeScalars { hash = (hash &* 31 &+ UInt64(scalar.value)) & 0x7fff_ffff }
        return Int(hash % UInt64(count))
    }
}

public enum SkillCategoryStyle {
    /// The lowercased name equals one of these.
    static let named: [String: String] = [
        "design": "#F472B6", "coding": "#38BDF8", "writing": "#FBBF24", "video": "#F87171",
        "music": "#34D399", "marketing": "#FB923C", "productivity": "#2DD4BF", "general": "#A78BFA",
    ]
    /// Any other name: hashed into these six.
    static let fallback = ["#818CF8", "#F87171", "#38BDF8", "#34D399", "#FBBF24", "#A78BFA"]

    static let symbols: [String: String] = [
        "design": "paintbrush.pointed.fill", "coding": "chevron.left.forwardslash.chevron.right", "writing": "pencil", "video": "video.fill",
        "music": "music.note", "marketing": "megaphone.fill", "productivity": "checkmark.circle.fill", "general": "sparkles",
    ]

    public static func symbol(for category: String, remote: String?) -> String {
        if let remote, !remote.isEmpty { return remote }
        return symbols[category.lowercased()] ?? "tag.fill"
    }

    /// The library's colour when it is a valid hex, else the colour for the name.
    public static func colorHex(for category: String, remote: String?) -> String {
        if let remote, isHex(remote) { return remote }
        return colorHex(for: category)
    }

    static func isHex(_ text: String) -> Bool {
        let digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        return [6, 8].contains(digits.count) && digits.allSatisfy(\.isHexDigit)
    }

    public static func colorHex(for category: String) -> String {
        let name = category.lowercased()
        return named[name] ?? fallback[SkillTagStyle.hashIndex(name, count: fallback.count)]
    }
}

/// Nothing when neither matches.
public struct SkillTagIconView: View {
    public var tag: String
    public var size: CGFloat
    var loader: (URL) async -> NSImage? = SkillTagIconView.loadIcon
    @ViewState private var icon: NSImage?

    public init(tag: String, size: CGFloat) {
        self.tag = tag
        self.size = size
    }

    public var body: some View {
        if let url = SkillTagStyle.iconURL(for: tag) {
            Group {
                if let icon { Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit) } else { Color.clear }
            }
            .frame(width: size + 3, height: size + 3)
            .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            .task(id: url) { icon = await loader(url) }
        } else if let symbol = SkillTagStyle.symbol(for: tag) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(Color(hex: SkillTagStyle.colorHex(for: tag)))
        }
    }

    private static let cache = NSCache<NSURL, NSImage>()

    static func loadIcon(_ url: URL) async -> NSImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

/// The skills panel's `FlowLayout`: rows wrap left-aligned with one spacing both ways; items past `maxRows` are not
/// shown. GOOD FOR uses spacing 6 and two rows.
public struct SkillFlowLayout: Layout {
    public var spacing: CGFloat
    public var maxRows: Int?

    public init(spacing: CGFloat, maxRows: Int? = nil) {
        self.spacing = spacing
        self.maxRows = maxRows
    }

    /// Row index per item, nil once past `maxRows`.
    public func rowIndexes(of sizes: [CGSize], maxWidth: CGFloat) -> [Int?] {
        var row = 0
        var x: CGFloat = 0
        var rowHasItems = false
        return sizes.map { size in
            if rowHasItems, x + spacing + size.width > maxWidth {
                row += 1
                x = 0
                rowHasItems = false
            }
            x += (rowHasItems ? spacing : 0) + size.width
            rowHasItems = true
            if let maxRows, row >= maxRows { return nil }
            return row
        }
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return frames(of: sizes, maxWidth: proposal.width ?? .infinity).compactMap { $0 }
            .reduce(CGSize.zero) { CGSize(width: max($0.width, $1.maxX), height: max($0.height, $1.maxY)) }
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        // A layout cannot hide a view, so an item past `maxRows` goes below the box; `SkillFlowLayout.rows` clips it away.
        for (index, frame) in frames(of: sizes, maxWidth: bounds.width).enumerated() {
            if let frame {
                subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: ProposedViewSize(frame.size))
            } else {
                subviews[index].place(at: CGPoint(x: bounds.minX, y: bounds.maxY + 10_000), anchor: .topLeading, proposal: ProposedViewSize(sizes[index]))
            }
        }
    }

    /// Frames relative to the layout's origin; nil for a hidden item.
    public func frames(of sizes: [CGSize], maxWidth: CGFloat) -> [CGRect?] {
        let rows = rowIndexes(of: sizes, maxWidth: maxWidth)
        var rowHeights: [Int: CGFloat] = [:]
        for (size, row) in zip(sizes, rows) { if let row { rowHeights[row] = max(rowHeights[row] ?? 0, size.height) } }
        var rowTops: [Int: CGFloat] = [:]
        var top: CGFloat = 0
        for row in rowHeights.keys.sorted() {
            rowTops[row] = top
            top += rowHeights[row, default: 0] + spacing
        }
        var x: CGFloat = 0
        var current = -1
        return zip(sizes, rows).map { size, row in
            guard let row else { return nil }
            if row != current { current = row; x = 0 }
            let frame = CGRect(x: x, y: rowTops[row] ?? 0, width: size.width, height: size.height)
            x += size.width + spacing
            return frame
        }
    }
}

extension SkillFlowLayout {
    /// The layout with items past `maxRows` clipped away.
    public func rows<Content: View>(@ViewBuilder _ content: () -> Content) -> some View { self { content() }.clipped() }
}

/// Shared by BUILT FOR and GOOD FOR: the tag's icon at 10 beside its text, 11 medium, #ECECEF, on a corner-8 plate of
/// white 0.07 with a white 0.12 line.
struct SkillTagChip: View {
    var text: String

    var body: some View {
        HStack(spacing: 5) {
            SkillTagIconView(tag: text, size: 10)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(Color(hex: "#ECECEF"))
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }
}

/// A status line under a skill's name. Symbol 9 semibold and text 10 semibold in the pill's colour, padding 9×5, on a
/// capsule of the same colour at 0.14.
public struct SkillStatusPill: Equatable, Sendable {
    public var text: String
    public var symbol: String
    public var hex: String

    /// While the skill is in review.
    public static let inReview = SkillStatusPill(text: "Under review · you can use it meanwhile", symbol: "clock.fill", hex: "#FFB224")

    /// Shared with the caller's team, by name when the library gives one.
    public static func shared(teamName: String?) -> SkillStatusPill {
        let name = teamName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return SkillStatusPill(text: name.isEmpty ? "Shared with your team" : "Shared with \(name)", symbol: "person.2.fill", hex: "#60a5fa")
    }
}

struct SkillStatusPillView: View {
    var pill: SkillStatusPill

    var body: some View {
        let color = Color(hex: pill.hex)
        HStack(spacing: 5) {
            Image(systemName: pill.symbol).font(.system(size: 9, weight: .semibold))
            Text(pill.text).font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.14)))
    }
}

/// `checkmark.seal.fill` at `size`, semibold, white in dark and black in light.
struct SkillVerifiedBadge: View {
    var size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: "checkmark.seal.fill").font(.system(size: size, weight: .semibold)).foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
    }
}

struct SkillStatusBadgeChip: View {
    var badge: SkillStatusBadge
    var fontSize: CGFloat

    static func label(_ badge: SkillStatusBadge) -> String {
        switch badge { case .trending: "Trending"; case .popular: "Popular"; case .new: "New" }
    }

    static func symbol(_ badge: SkillStatusBadge) -> String {
        switch badge { case .trending: "flame.fill"; case .popular: "star.fill"; case .new: "sparkles" }
    }

    static func hex(_ badge: SkillStatusBadge) -> String {
        switch badge { case .trending: "#F97316"; case .popular: "#EC4899"; case .new: "#10B981" }
    }

    var body: some View {
        let color = Color(hex: Self.hex(badge))
        HStack(spacing: 3) {
            Image(systemName: Self.symbol(badge)).font(.system(size: fontSize - 1, weight: .bold))
            Text(Self.label(badge)).font(.system(size: fontSize, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.16)))
    }
}
