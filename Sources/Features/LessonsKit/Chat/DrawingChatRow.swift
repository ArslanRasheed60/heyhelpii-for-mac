import AppKit
import ImageIO
import SwiftUI

/// Copy and sizes of a drawing in the chat, for the notch package to place.
public enum DrawingChatRowCopy {
    public static let drewPrefix = "Drew "
    public static let playInWindow = "Play it in a window"
    public static let playAgain = "Play again"
    public static let playOnWhiteBoard = "Play on a white board"
    public static let showInFinder = "Show in Finder"
    public static let removeFromChat = "Remove from chat"
    public static let removeHelp = "Remove from chat. It stays in Drawings."

    public static func accessibilityLabel(title: String) -> String {
        "Drawing: \(title)"
    }

    public static func playHelp(title: String) -> String {
        "Play “\(title)” again in a window"
    }
}

/// What the chat stores for a drawing: `HeyHelpiiChatHandOff` of kind `drawing` with `lessonID`, and how a row resolves
/// it.
public struct DrawingChatEntry: Codable, Equatable, Sendable, Identifiable {
    public static let kind = "drawing"

    public var id: String
    public var lessonID: UUID
    public var title: String
    public var createdAt: Date

    public init(id: String = UUID().uuidString, lessonID: UUID, title: String, createdAt: Date) {
        self.id = id
        self.lessonID = lessonID
        self.title = title
        self.createdAt = createdAt
    }
}

/// Routes the row's actions.
@MainActor
public final class DrawingChatRowActions {
    private let store: HelpiiLessonStore
    private let openInWindow: (StoredHelpiiLesson) -> Void
    private let playOnWhiteBoard: (StoredHelpiiLesson) -> Void
    private let reveal: (StoredHelpiiLesson) -> Void
    private let removeEntry: (DrawingChatEntry) -> Void
    private let analytics: LessonAnalytics

    public init(
        store: HelpiiLessonStore,
        viewer: HelpiiDrawingWindowViewer,
        fullScreenPlayer: HelpiiLessonPlayer,
        removeEntry: @escaping (DrawingChatEntry) -> Void,
        analytics: @escaping LessonAnalytics = { _ in }
    ) {
        self.store = store
        openInWindow = { viewer.open($0) }
        playOnWhiteBoard = { fullScreenPlayer.play($0, whiteBoard: true) }
        reveal = { store.reveal($0) }
        self.removeEntry = removeEntry
        self.analytics = analytics
    }

    init(
        store: HelpiiLessonStore,
        openInWindow: @escaping (StoredHelpiiLesson) -> Void,
        playOnWhiteBoard: @escaping (StoredHelpiiLesson) -> Void,
        reveal: @escaping (StoredHelpiiLesson) -> Void,
        removeEntry: @escaping (DrawingChatEntry) -> Void,
        analytics: @escaping LessonAnalytics
    ) {
        self.store = store
        self.openInWindow = openInWindow
        self.playOnWhiteBoard = playOnWhiteBoard
        self.reveal = reveal
        self.removeEntry = removeEntry
        self.analytics = analytics
    }

    /// The lesson behind a row, or nil once it left the store: the row then has nothing to show.
    public func stored(for entry: DrawingChatEntry) -> StoredHelpiiLesson? {
        store.stored(id: entry.lessonID)
    }

    public func play(_ stored: StoredHelpiiLesson, whiteBoard: Bool) {
        analytics(.drawingPlayed)
        if whiteBoard {
            playOnWhiteBoard(stored)
        } else {
            openInWindow(stored)
        }
    }

    public func showInFinder(_ stored: StoredHelpiiLesson) {
        reveal(stored)
    }

    /// Removes the row only. The lesson stays in Drawings.
    public func remove(_ entry: DrawingChatEntry) {
        analytics(.chatDrawingRemoved)
        removeEntry(entry)
    }
}

/// Decoded poster thumbnails, shared by rows. `NSCache` with count limit 60.
@MainActor
public final class DrawingPosterCache {
    public static let countLimit = 60
    public static let shared = DrawingPosterCache()

    private let cache = NSCache<NSURL, NSImage>()

    public init() {
        cache.countLimit = Self.countLimit
    }

    public func cached(_ url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    public func load(_ url: URL, maximumPixelSize: Int) async -> NSImage? {
        if let hit = cached(url) { return hit }
        let box = await Task.detached(priority: .utility) {
            LessonImageBox(image: Self.thumbnail(url: url, maximumPixelSize: maximumPixelSize))
        }.value
        guard let image = box.image else { return nil }
        let poster = NSImage(cgImage: image, size: .zero)
        cache.setObject(poster, forKey: url as NSURL)
        return poster
    }

    nonisolated static func thumbnail(url: URL, maximumPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// `HelpiiDrawingLaptopScreen { stored, play, remove, showsTrafficLights, outerCornerRadius }`: the drawing as a little
/// laptop screen 494×314: a dark bezel 7 round a blush paper screen with a title bar tinted from the poster (34 high,
/// its length at the right) over the poster with a gel play button. The notch draws it at 96 wide with no window dots.
public struct HelpiiDrawingLaptopScreen: View {
    public static let screenSize = CGSize(width: 480, height: 266)
    public static let titleBarHeight = 34.0
    public static let contentSize = CGSize(width: 480, height: 300)
    public static let bezelPadding = 7.0
    public static let outerSize = CGSize(width: 494, height: 314)
    /// The poster is read at most 960 pixels on its long side.
    public static let posterPixelSize = 960
    /// The blush paper the screen sits on and its ink.
    static let paperFill = Color(lessonHex: 0xFCE9F1)
    static let tintFallback = Color(lessonHex: 0xFFC7E1)
    static let placeholderInk = Color(lessonHex: 0x7A1F35)

    let stored: StoredHelpiiLesson
    let play: (_ whiteBoard: Bool) -> Void
    let showInFinder: () -> Void
    let remove: (() -> Void)?
    let showsTrafficLights: Bool
    let outerCornerRadius: CGFloat?
    let components: LessonChromeComponents
    let cache: DrawingPosterCache

    @ViewState private var poster: NSImage?
    @ViewState private var headerTint: LessonHeaderTint?
    @ViewState private var isHovered = false
    @ViewState private var isTitleBarHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        stored: StoredHelpiiLesson,
        play: @escaping (_ whiteBoard: Bool) -> Void,
        showInFinder: @escaping () -> Void,
        remove: (() -> Void)?,
        showsTrafficLights: Bool = false,
        outerCornerRadius: CGFloat? = nil,
        components: LessonChromeComponents,
        cache: DrawingPosterCache? = nil
    ) {
        self.stored = stored
        self.play = play
        self.showInFinder = showInFinder
        self.remove = remove
        self.showsTrafficLights = showsTrafficLights
        self.outerCornerRadius = outerCornerRadius
        self.components = components
        self.cache = cache ?? .shared
    }

    /// 17 and 10 by default; with an outer radius given, the inner one is 7 less.
    public static func cornerRadii(outer: CGFloat?) -> (outer: CGFloat, inner: CGFloat) {
        guard let outer else { return (17, 10) }
        return (outer, max(0, outer - 7))
    }

    /// How the notch draws it: 96 wide, its outer corner 6 once scaled.
    public static let notchWidth: CGFloat = 96
    public static var notchScale: CGFloat { notchWidth / outerSize.width }
    public static var notchOuterCornerRadius: CGFloat { 6 / notchScale }
    public static var notchHeight: CGFloat { ceil(outerSize.height * notchScale) }

    private var lesson: HelpiiLesson { stored.lesson }

    public var body: some View {
        let radii = Self.cornerRadii(outer: outerCornerRadius)
        VStack(alignment: .center, spacing: 0) {
            titleBar
            screen
        }
        .frame(width: Self.contentSize.width, height: Self.contentSize.height)
        .background(HelpiiLessonScreenPaper(fill: Self.paperFill))
        .clipShape(RoundedRectangle(cornerRadius: radii.inner, style: .continuous))
        .padding(Self.bezelPadding)
        .frame(width: Self.outerSize.width, height: Self.outerSize.height)
        .background(
            RoundedRectangle(cornerRadius: radii.outer, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: radii.outer, style: .continuous).stroke(Color.white.opacity(isHovered ? 0.26 : 0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 20, x: 0, y: 10)
        .environment(\.colorScheme, .light)
        .onHover { hovering in withAnimation(.easeOut(duration: 0.16)) { isHovered = hovering } }
        .help(DrawingChatRowCopy.playHelp(title: lesson.title))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(DrawingChatRowCopy.accessibilityLabel(title: lesson.title))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { play(false) }
        .contextMenu { menu }
        .task(id: lesson.id) {
            poster = await cache.load(stored.posterURL, maximumPixelSize: Self.posterPixelSize)
            let url = stored.posterURL
            headerTint = await Task.detached(priority: .utility) { LessonHeaderTint.fromPoster(url: url) }.value
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button(DrawingChatRowCopy.playAgain) { play(false) }
        Button(DrawingChatRowCopy.playOnWhiteBoard) { play(true) }
        Button(DrawingChatRowCopy.showInFinder, action: showInFinder)
        if let remove {
            Divider()
            Button(DrawingChatRowCopy.removeFromChat, action: remove)
        }
    }

    private var titleBar: some View {
        ZStack(alignment: .center) {
            ZStack {
                LinearGradient(colors: DrawingWindowPalette.titleBarStops, startPoint: .leading, endPoint: .trailing)
                (headerTint.map { Color(lessonTint: $0) } ?? Self.tintFallback).opacity(0.62)
            }
            .animation(.easeOut(duration: 0.3), value: headerTint)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.08)).frame(height: 0.5) }
            HStack(alignment: .center, spacing: 0) {
                if showsTrafficLights {
                    if let remove {
                        components.trafficButton(.close, isTitleBarHovered, DrawingChatRowCopy.removeHelp) { remove() }
                    }
                    components.trafficButton(.fullScreen, isTitleBarHovered, DrawingChatRowCopy.playInWindow) { play(false) }
                } else {
                    Color.clear.frame(width: 10)
                }
                Spacer()
                HStack(alignment: .center, spacing: 4) {
                    if lesson.hasNarration {
                        Image(systemName: "speaker.wave.2.fill").font(.system(size: 9.5, weight: .semibold))
                    }
                    Text(LessonTimeFormat.duration(lesson.duration))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(DrawingWindowPalette.titleInk.opacity(0.55))
                .padding(.trailing, 10)
            }
            .padding(.horizontal, 5)
            Text(lesson.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DrawingWindowPalette.titleInk.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 90)
                .allowsHitTesting(false)
        }
        .frame(height: Self.titleBarHeight)
        .onHover { isTitleBarHovered = $0 }
    }

    private var screen: some View {
        ZStack {
            if let poster {
                Image(nsImage: poster)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "pencil.and.scribble")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(Self.placeholderInk.opacity(0.5))
            }
            Color.black.opacity(isHovered ? 0.18 : 0)
            Image(systemName: "play.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.82))
                .offset(x: 2)
                .frame(width: 62, height: 62)
                .background(components.gelCircle(isHovered))
                .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 3)
                .opacity(isHovered ? 1 : 0.88)
                .scaleEffect(isHovered && !reduceMotion ? 1.08 : 1)
        }
        .frame(width: Self.screenSize.width, height: Self.screenSize.height)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { play(false) }
    }
}

/// `HelpiiEdgeStackInkScreenPaper(paper: blush, showsDots: true)`: the paper fill, its grain at 0.45 and a board of
/// dots. A fixed speckle stands in for it.
struct HelpiiLessonScreenPaper: View {
    let fill: Color

    var body: some View {
        ZStack {
            fill
            Canvas { context, size in
                var speckle = Path()
                var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
                for _ in 0..<Int(size.width * size.height / 90) {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let x = Double(seed >> 33) / Double(1 << 31) * size.width
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let y = Double(seed >> 33) / Double(1 << 31) * size.height
                    speckle.addRect(CGRect(x: x, y: y, width: 0.6, height: 0.6))
                }
                context.fill(speckle, with: .color(Color.black.opacity(0.05 * 0.45)))
            }
            Canvas { context, size in
                var dots = Path()
                var y = 6.4
                while y < size.height {
                    var x = 6.4
                    while x < size.width {
                        dots.addEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                        x += 16
                    }
                    y += 16
                }
                context.fill(dots, with: .color(Color.black.opacity(0.11)))
            }
        }
        .allowsHitTesting(false)
    }
}
