import AppKit
import SwiftUI

/// A web link is a link, a path with no extension a folder, anything unknown its extension in capitals.
public struct HelpiiFileTypeStyle: Equatable, Sendable {
    public var symbolName: String
    public var tintHex: String
    public var kindLabel: String

    public init(symbolName: String, tintHex: String, kindLabel: String) {
        self.symbolName = symbolName
        self.tintHex = tintHex
        self.kindLabel = kindLabel
    }

    public var tint: Color { HelpiiColorValue(hex: tintHex).color }

    public static func isWebLink(_ entry: String) -> Bool {
        let lower = entry.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    private static let table: [(extensions: Set<String>, style: HelpiiFileTypeStyle)] = [
        (["pdf"], .init(symbolName: "doc.richtext.fill", tintHex: "#EF4444", kindLabel: "PDF")),
        (["png", "jpg", "jpeg", "gif", "tiff", "heic", "webp", "bmp", "svg"], .init(symbolName: "photo.fill", tintHex: "#EC4899", kindLabel: "Image")),
        (["csv", "tsv", "xlsx", "xls", "numbers"], .init(symbolName: "tablecells.fill", tintHex: "#22C55E", kindLabel: "Spreadsheet")),
        (["doc", "docx", "pages", "rtf", "odt"], .init(symbolName: "doc.text.fill", tintHex: "#2563EB", kindLabel: "Document")),
        (["md", "markdown"], .init(symbolName: "text.alignleft", tintHex: "#6366F1", kindLabel: "Markdown")),
        (["txt"], .init(symbolName: "doc.plaintext.fill", tintHex: "#64748B", kindLabel: "Text")),
        (["html", "htm"], .init(symbolName: "globe", tintHex: "#F97316", kindLabel: "Web page")),
        (["key", "ppt", "pptx"], .init(symbolName: "rectangle.on.rectangle.fill", tintHex: "#F59E0B", kindLabel: "Slides")),
        (["mp4", "mov", "m4v", "webm"], .init(symbolName: "film.fill", tintHex: "#8B5CF6", kindLabel: "Video")),
        (["mp3", "wav", "m4a", "aac", "flac"], .init(symbolName: "waveform", tintHex: "#14B8A6", kindLabel: "Audio")),
        (["json", "yaml", "yml", "toml", "xml"], .init(symbolName: "curlybraces", tintHex: "#EAB308", kindLabel: "Data")),
        (["swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "sh", "css", "scss"],
         .init(symbolName: "chevron.left.forwardslash.chevron.right", tintHex: "#A855F7", kindLabel: "Code")),
        (["app"], .init(symbolName: "app.badge.fill", tintHex: "#0EA5E9", kindLabel: "App")),
        (["zip", "tar", "gz", "bz2", "7z", "dmg"], .init(symbolName: "doc.zipper", tintHex: "#78716C", kindLabel: "Archive")),
    ]

    public static func style(forEntry entry: String) -> HelpiiFileTypeStyle {
        if isWebLink(entry) { return .init(symbolName: "link", tintHex: "#3B82F6", kindLabel: "Link") }
        let ext = (entry as NSString).pathExtension.lowercased()
        if ext.isEmpty { return .init(symbolName: "folder.fill", tintHex: "#0EA5E9", kindLabel: "Folder") }
        if let hit = table.first(where: { $0.extensions.contains(ext) }) { return hit.style }
        return .init(symbolName: "doc.fill", tintHex: "#94A3B8", kindLabel: ext.uppercased())
    }

    /// The card's title: a link's host, else the file's name.
    public static func title(forEntry entry: String) -> String {
        if isWebLink(entry) { return URL(string: entry)?.host ?? entry }
        return (entry as NSString).lastPathComponent
    }
}

/// Where the cards get their pictures. The app sets it to the Home window's thumbnail loader (images by ImageIO,
/// everything else by Quick Look at 158×116).
@MainActor
public enum HelpiiFileCardThumbnails {
    public static var provider: (@Sendable (_ path: String, _ scale: CGFloat) async -> NSImage?)?
}

/// `HelpiiFileCardRow { entries, open, hoveredEntry }`: the files a job made as cards that wrap 14 apart, each tilted
/// by its place (−3°, 2.5°, −1.5°, 3.5°), straightening and growing to 1.04 under the pointer. A card's menu has Open
/// and, for a file, Show in Finder.
public struct HelpiiFileCardRow: View {
    public static let tilts: [Double] = [-3, 2.5, -1.5, 3.5]
    public static let hoverScale: CGFloat = 1.04

    let entries: [String]
    let open: (String) -> Void
    @ViewState private var hoveredEntry: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(entries: [String], open: @escaping (String) -> Void) {
        self.entries = entries
        self.open = open
    }

    /// Repeats dropped, order kept.
    public static func shownEntries(_ entries: [String]) -> [String] {
        var seen = Set<String>()
        return entries.filter { seen.insert($0).inserted }
    }

    public static func tilt(index: Int, isHovered: Bool, reduceMotion: Bool) -> Double {
        isHovered || reduceMotion ? 0 : tilts[index % tilts.count]
    }

    public var body: some View {
        FlexWrapHStackLayout(horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(Array(Self.shownEntries(entries).enumerated()), id: \.element) { index, entry in
                let isHovered = hoveredEntry == entry
                let style = HelpiiFileTypeStyle.style(forEntry: entry)
                HelpiiStickyFileCard(entry: entry, isHovered: isHovered) { open(entry) }
                    .rotationEffect(.degrees(Self.tilt(index: index, isHovered: isHovered, reduceMotion: reduceMotion)), anchor: .center)
                    .scaleEffect(isHovered ? Self.hoverScale : 1, anchor: .center)
                    .modifier(HomeSpaceHoverPointerModifier(isHovered: Binding(
                        get: { hoveredEntry == entry },
                        set: { hovering in
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                                hoveredEntry = hovering ? entry : (hoveredEntry == entry ? nil : hoveredEntry)
                            }
                        })))
                    .contextMenu {
                        Button("Open") { open(entry) }
                        if !HelpiiFileTypeStyle.isWebLink(entry) {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry)]) }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Open \(HelpiiFileTypeStyle.title(forEntry: entry)), \(style.kindLabel)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open(entry) }
            }
        }
        .padding(.vertical, 6)
        .padding(.leading, 4)
    }
}

/// `HelpiiStickyFileCard`: a white card 138×166 with the file's picture 124×92, its name in bold and "<kind> · Open".
public struct HelpiiStickyFileCard: View {
    let entry: String
    let isHovered: Bool
    let open: () -> Void
    @ViewState private var thumbnail: NSImage?
    @Environment(\.displayScale) private var displayScale

    public init(entry: String, isHovered: Bool, open: @escaping () -> Void) {
        self.entry = entry
        self.isHovered = isHovered
        self.open = open
    }

    private static let titleInk = Color(.sRGB, red: 0.11, green: 0.118, blue: 0.141, opacity: 1)

    public var body: some View {
        let style = HelpiiFileTypeStyle.style(forEntry: entry)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 7) {
                picture(style)
                    .frame(width: 124, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black.opacity(0.22), lineWidth: 1))
                VStack(alignment: .leading, spacing: 5) {
                    Text(HelpiiFileTypeStyle.title(forEntry: entry))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Self.titleInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(alignment: .center, spacing: 4) {
                        if HelpiiFileTypeStyle.isWebLink(entry) {
                            HomeSpaceLinkFavicon(urlString: entry, size: 11) { Image(systemName: "link").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(style.tint) }
                                .clipShape(RoundedRectangle(cornerRadius: 2.5))
                        } else {
                            Image(systemName: style.symbolName).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(style.tint)
                        }
                        Text("\(style.kindLabel) · Open")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Self.titleInk.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 3)
                .padding(.top, 4)
                .padding(.bottom, 6)
            }
            .padding(7)
            .frame(width: 138, height: 166, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.07), lineWidth: 0.5))
            .shadow(color: .black.opacity(isHovered ? 0.24 : 0.16), radius: isHovered ? 10 : 5, x: 0, y: isHovered ? 6 : 3)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .task(id: entry) {
            guard !HelpiiFileTypeStyle.isWebLink(entry), let provider = HelpiiFileCardThumbnails.provider else { return }
            thumbnail = await provider(entry, displayScale)
        }
    }

    @ViewBuilder private func picture(_ style: HelpiiFileTypeStyle) -> some View {
        if let thumbnail {
            Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
        } else if HelpiiFileTypeStyle.isWebLink(entry) {
            ZStack {
                style.tint.opacity(0.14)
                HomeSpaceLinkFavicon(urlString: entry, size: 40) { Image(systemName: style.symbolName).font(.system(size: 26, weight: .semibold)).foregroundStyle(style.tint) }
            }
        } else {
            ZStack {
                style.tint.opacity(0.14)
                Image(systemName: style.symbolName).font(.system(size: 26, weight: .semibold)).foregroundStyle(style.tint)
            }
        }
    }
}
