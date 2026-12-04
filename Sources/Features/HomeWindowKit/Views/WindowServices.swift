import AppKit
import HelpiiDesign
import PortraitsKit
import SwiftUI

enum WindowInk {
    static let primary = HomeSpaceWindowTheme.Token.primaryText.color
    static let secondary = HomeSpaceWindowTheme.Token.secondaryText.color
    static let tertiary = HomeSpaceWindowTheme.Token.tertiaryText.color
    static let hairline = HomeSpaceWindowTheme.Token.hairline.color
    static let dropBlue = Color(hex: "#2F7CF6")
}

/// `spring(response 0.32, damping 0.88)` of column changes.
public enum HeyHelpiiWindowAnimation {
    public static let columns = Animation.spring(
        response: HeyHelpiiWindowMetrics.columnSpringResponse,
        dampingFraction: HeyHelpiiWindowMetrics.columnSpringDamping,
        blendDuration: 0
    )
}

/// Everything the window asks of the app.
@MainActor
public protocol HeyHelpiiWindowActions: AnyObject {
    func send(_ plan: HeyHelpiiWindowSendPlan, key: String)
    func openFile(path: String)
    func revealFile(path: String)
    func openExternalURL(_ url: URL)
    func moveToEarlier(key: String)
    func openAccount()
    func pickFiles(completion: @escaping ([String]) -> Void)
    /// The chat stays.
    func stopAgent(key: String, target: HeyHelpiiWindowSendPlan.Target)
    /// The sidebar appeared: the app names up to 12 unnamed jobs.
    func sidebarAppeared()
    func changeLook(slug: String)
    func archiveHelpii(slug: String)
    func togglePin(slug: String)
}

public extension HeyHelpiiWindowActions {
    func stopAgent(key: String, target: HeyHelpiiWindowSendPlan.Target) {}
    func sidebarAppeared() {}
    func changeLook(slug: String) {}
    func archiveHelpii(slug: String) {}
    func togglePin(slug: String) {}
}

/// Only a Helpii's portrait has a look to change; jobs and the main thread don't.
public enum HeyHelpiiWindowLookMenu {
    public static let title = "Change look…"
    public static let archiveTitle = "Archive"
    public static let pinTitle = "Pin to dock"
    public static let unpinTitle = "Unpin from dock"

    public static func slug(forKey key: String) -> String? {
        if case .helpii(let slug) = HeyHelpiiWindowKey(rawValue: key), !slug.isEmpty { return slug }
        return nil
    }
}

/// Adds the menu only where there is a look to change, so other avatars get no empty menu.
struct WindowChangeLookMenu: ViewModifier {
    var key: String
    var changeLook: ((String) -> Void)?
    var archive: ((String) -> Void)? = nil
    var pin: ((String) -> Void)? = nil
    var isPinned = false

    func body(content: Content) -> some View {
        if let changeLook, let slug = HeyHelpiiWindowLookMenu.slug(forKey: key) {
            // The portrait takes no clicks, so without a SwiftUI layer over it the header's drag view underneath got the right-click
            // and no menu opened (seen live). The clear layer is hit-tested by SwiftUI and carries the menu.
            content
                .overlay(Color.clear.contentShape(Rectangle()))
                .contextMenu {
                    Button(HeyHelpiiWindowLookMenu.title) { changeLook(slug) }
                    if let pin { Button(isPinned ? HeyHelpiiWindowLookMenu.unpinTitle : HeyHelpiiWindowLookMenu.pinTitle) { pin(slug) } }
                    if let archive { Button(HeyHelpiiWindowLookMenu.archiveTitle) { archive(slug) } }
                }
        } else {
            content
        }
    }
}

/// One selectable conversation.
public struct HeyHelpiiWindowThreadContent: Equatable, Sendable {
    public var key: String
    public var title: String
    public var subtitle: String
    public var isBusy: Bool
    public var symbolName: String
    public var glyph: HelpiiHandoffGlyph?
    public var sendTarget: HeyHelpiiWindowSendPlan.Target
    public var turns: [HeyHelpiiWindowTurn]
    public var liveTurn: HeyHelpiiWindowTurn?
    public var liveTurnID: UUID?
    public var didFinishLoading: Bool
    /// Main thread only.
    public var handOffs: [HeyHelpiiWindowHandOff] = []
    /// `HeyHelpiiWindowTranscript.baseDirectoryPath`, the folder relative pictures in replies resolve against.
    public var baseDirectoryPath: String?
    public var kindSymbolName: String?
    /// Messages the running turn took that the job gave a thumbs-up, trimmed (`SteerTapbackTracker`).
    public var acknowledgedSteers: [String] = []
    /// The files the latest turn created, changed or deleted.
    public var fileChanges: [HeyHelpiiWindowFileChange] = []
    public var dataSourceNames: [String] = []
    /// The Helpii is pinned to the dock.
    public var isPinned = false
    /// A Helpii's suggested first requests, already cut to what shows (`HeyHelpiiWindowFirstAsks.visible`).
    public var firstAsks: [String] = []

    public init(
        key: String,
        title: String,
        subtitle: String,
        isBusy: Bool = false,
        symbolName: String,
        glyph: HelpiiHandoffGlyph? = nil,
        sendTarget: HeyHelpiiWindowSendPlan.Target,
        turns: [HeyHelpiiWindowTurn] = [],
        liveTurn: HeyHelpiiWindowTurn? = nil,
        liveTurnID: UUID? = nil,
        didFinishLoading: Bool = true
    ) {
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.isBusy = isBusy
        self.symbolName = symbolName
        self.glyph = glyph
        self.sendTarget = sendTarget
        self.turns = turns
        self.liveTurn = liveTurn
        self.liveTurnID = liveTurnID
        self.didFinishLoading = didFinishLoading
    }

    /// Main thread title and subtitle.
    public static func main(isBusy: Bool, turns: [HeyHelpiiWindowTurn] = [], liveTurn: HeyHelpiiWindowTurn? = nil, liveTurnID: UUID? = nil, handOffs: [HeyHelpiiWindowHandOff] = []) -> Self {
        var made = Self(
            key: HeyHelpiiWindowKey.mainRaw,
            title: HeyHelpiiWindowCopy.windowTitle,
            subtitle: isBusy ? HeyHelpiiWindowCopy.answering : HeyHelpiiWindowCopy.yourChat,
            isBusy: isBusy,
            symbolName: HeyHelpiiWindowSidebarEntry.mainSymbol,
            sendTarget: .companion,
            turns: turns,
            liveTurn: liveTurn,
            liveTurnID: liveTurnID
        )
        made.handOffs = handOffs
        return made
    }
}

public struct HeyHelpiiWindowAccount: Equatable, Sendable {
    public var name: String?
    public var planLabel: String
    public var usage: HeyHelpiiWindowUsage?

    public init(name: String? = nil, planLabel: String = "", usage: HeyHelpiiWindowUsage? = nil) {
        self.name = name
        self.planLabel = planLabel
        self.usage = usage
    }
}

/// Plain data the app publishes into the window.
@MainActor
public final class HeyHelpiiWindowViewModel: ObservableObject {
    @Published public var entries: [HeyHelpiiWindowSidebarEntry] = []
    @Published public var recentKeys: Set<String> = []
    @Published public var threads: [String: HeyHelpiiWindowThreadContent] = [:]
    @Published public var account = HeyHelpiiWindowAccount()
    @Published public var talkKeyLabel: String?
    @Published public var mainThreadIsBusy = false
    public var now: () -> Date = Date.init
    public var calendar = Calendar.current

    public init() {}

    public var sidebarEntries: HeyHelpiiWindowSidebarEntries {
        HeyHelpiiWindowSidebarEntries(entries: entries, recentKeys: recentKeys)
    }

    public func thread(forKey key: String) -> HeyHelpiiWindowThreadContent? {
        if let thread = threads[key] { return thread }
        return key == HeyHelpiiWindowKey.mainRaw ? .main(isBusy: mainThreadIsBusy) : nil
    }
}

/// 22 and 24 pt leading avatar.
struct WindowAgentAvatar: View {
    var key: String
    var name: String
    var symbolName: String
    var glyph: HelpiiHandoffGlyph?
    var size: CGFloat
    /// The agent is at work: its face sways and bobs.
    var isWorking = false
    var changeLook: ((String) -> Void)? = nil
    var archive: ((String) -> Void)? = nil
    var pin: ((String) -> Void)? = nil
    var isPinned = false

    var body: some View {
        Group {
            if let glyph {
                HandoffGlyphTile(glyph: glyph, size: size)
            } else if case .helpii = HeyHelpiiWindowKey(rawValue: key) {
                // `HomeSpaceCloudFaceView`'s motion on the agent's own character: it bobs while working, breathes when
                // idle, blinks, glances and follows the pointer.
                HomeSpaceLivelyFace(seed: key, mood: isWorking ? .running : .happy, faceSize: size)
                    .accessibilityLabel(name)
            } else {
                Image(systemName: symbolName)
                    .font(.system(size: size * 0.55, weight: .semibold))
                    .foregroundStyle(WindowInk.secondary)
            }
        }
        .frame(width: size, height: size)
        .modifier(WindowChangeLookMenu(key: glyph == nil ? key : "", changeLook: changeLook, archive: archive, pin: pin, isPinned: isPinned))
    }
}

/// Handoff glyphs, drawn with SF Symbols.
struct HandoffGlyphTile: View {
    var glyph: HelpiiHandoffGlyph
    var size: CGFloat

    static func defaultSymbol(_ glyph: HelpiiHandoffGlyph) -> String {
        switch glyph {
        case .drive: "steeringwheel"
        case .macStep: "macbook"
        case .yourTurn: "hand.raised.fill"
        case .heyHelpii: "bubble.left.fill"
        }
    }

    var body: some View {
        Image(systemName: Self.defaultSymbol(glyph))
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(WindowInk.secondary)
    }
}
