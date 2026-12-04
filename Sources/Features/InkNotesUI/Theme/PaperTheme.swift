import AppKit
import InkNotesKit
import SwiftUI

extension Color {
    public init(inkHex hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity)
    }
}

/// Hand and number fonts. "Hand" is a system font: `round(size * 0.86)`, regular under 22, semibold from 22.
public enum InkFont {
    public static func handPointSize(_ size: CGFloat) -> CGFloat { (size * 0.86).rounded() }
    public static func handWeight(_ size: CGFloat) -> NSFont.Weight { size < 22 ? .regular : .semibold }

    public static func handNSFont(_ size: CGFloat) -> NSFont {
        InkFontCache.shared.font(size: size)
    }

    public static func hand(_ size: CGFloat) -> Font { Font(handNSFont(size)) }

    public static func number(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

private final class InkFontCache: @unchecked Sendable {
    static let shared = InkFontCache()
    private let lock = NSLock()
    private var fonts: [CGFloat: NSFont] = [:]

    func font(size: CGFloat) -> NSFont {
        lock.lock()
        defer { lock.unlock() }
        if let cached = fonts[size] { return cached }
        let font = NSFont.systemFont(ofSize: InkFont.handPointSize(size), weight: InkFont.handWeight(size))
        fonts[size] = font
        return font
    }
}

/// Curves the note uses.
public enum InkEase {
    public static func back(_ t: Double) -> Double {
        let u = t - 1
        return u * u * u * 2.70158 + u * u * 1.70158 + 1
    }

    public static func smootherstep(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return x * x * x * (x * (x * 6 - 15) + 10)
    }

    /// Progress of a clock through a window, clamped.
    public static func progress(_ clock: Double, from start: Double, to end: Double) -> Double {
        guard end > start else { return clock >= end ? 1 : 0 }
        return min(1, max(0, (clock - start) / (end - start)))
    }
}

/// Paper stocks in picker order; the default is cream.
public enum PaperStock: String, CaseIterable, Sendable {
    case sky, butter, mint, periwinkle, peach, blush, kraft, cream

    public var fillHex: UInt32 {
        switch self {
        case .sky: 0xD7E5FF
        case .butter: 0xFEEEC7
        case .mint: 0xD3F0DC
        case .periwinkle: 0xE3DEFF
        case .peach: 0xFFDDC9
        case .blush: 0xFFC7E1
        case .kraft: 0xEEE3CF
        case .cream: 0xF3E9CC
        }
    }

    public var inkHex: UInt32 {
        switch self {
        case .sky: 0x1B3A8C
        case .butter: 0x5A3A00
        case .mint: 0x1D5A33
        case .periwinkle: 0x2B3990
        case .peach: 0x8A3B0F
        case .blush: 0x7A1F35
        case .kraft: 0x5A3D16
        case .cream: 0x2D5BE3
        }
    }

    public var softHex: UInt32 {
        switch self {
        case .sky: 0xEBF1FD
        case .butter: 0xFCF5E3
        case .mint: 0xE9F6EC
        case .periwinkle: 0xF0EEFD
        case .peach: 0xFDEEE5
        case .blush: 0xFCE9F1
        case .kraft: 0xF4EEE2
        case .cream: 0xFBF7EC
        }
    }

    public var darkInkHex: UInt32 {
        switch self {
        case .sky: 0x0E1A1F
        case .butter: 0x1C1606
        case .mint: 0x0F2417
        case .periwinkle: 0x141A38
        case .peach: 0x2D190B
        case .blush: 0x2C1418
        case .kraft: 0x2B2114
        case .cream: 0x2B2620
        }
    }

    public var fill: Color { Color(inkHex: fillHex) }
    public var ink: Color { Color(inkHex: inkHex) }
    public var soft: Color { Color(inkHex: softHex) }
    public var darkInk: Color { Color(inkHex: darkInkHex) }
}

/// One note's paper. `HelpiiNotePaperColors`, defaults key `helpii.notePaperColors.v1`, no UI.
public struct InkPaperColors: Equatable, Sendable {
    public static let defaultsKey = "helpii.notePaperColors.v1"

    public var topHex: UInt32
    public var midHex: UInt32
    public var bottomHex: UInt32

    /// `#FFFCF3`, `#FBF7EC` at 0.4, `#F7F2E4`.
    public static let standard = InkPaperColors(topHex: 0xFFFCF3, midHex: 0xFBF7EC, bottomHex: 0xF7F2E4)

    public init(topHex: UInt32, midHex: UInt32, bottomHex: UInt32) {
        self.topHex = topHex
        self.midHex = midHex
        self.bottomHex = bottomHex
    }

    public var gradient: LinearGradient {
        LinearGradient(stops: [
            .init(color: Color(inkHex: topHex), location: 0),
            .init(color: Color(inkHex: midHex), location: 0.4),
            .init(color: Color(inkHex: bottomHex), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }

    /// Stored as `noteID: [top, mid, bottom]` of hex numbers.
    public static func stored(for noteID: String, defaults: UserDefaults = .standard) -> InkPaperColors? {
        guard let dictionary = defaults.dictionary(forKey: defaultsKey),
              let values = dictionary[noteID] as? [Int], values.count == 3 else { return nil }
        return InkPaperColors(topHex: UInt32(values[0]), midHex: UInt32(values[1]), bottomHex: UInt32(values[2]))
    }

    public static func store(_ colors: InkPaperColors, for noteID: String, defaults: UserDefaults = .standard) {
        var dictionary = defaults.dictionary(forKey: defaultsKey) ?? [:]
        dictionary[noteID] = [Int(colors.topHex), Int(colors.midHex), Int(colors.bottomHex)]
        defaults.set(dictionary, forKey: defaultsKey)
    }
}

public struct InkStyle {
    public var ink: Color
    public var quiet: Color
    public var fresh: Color
    public var highlighter: Color
    public var latestEdit: Int?
    public var penSchedule: InkPenSchedule?
    public var isWorking: Bool?

    /// Ink `#2B2620`, quiet `#8A8F9E` at 0.58, fresh Helpii blue.
    public init(ink: Color = Color(inkHex: 0x2B2620), quiet: Color = Color(inkHex: 0x8A8F9E, opacity: 0.58), fresh: Color = Color(inkHex: 0x2D5BE3), highlighter: Color = Color(inkHex: 0xE7DBBE, opacity: 0.42), latestEdit: Int? = nil, penSchedule: InkPenSchedule? = nil, isWorking: Bool? = nil) {
        self.ink = ink
        self.quiet = quiet
        self.fresh = fresh
        self.highlighter = highlighter
        self.latestEdit = latestEdit
        self.penSchedule = penSchedule
        self.isWorking = isWorking
    }

    public static func forNote(_ note: InkLiveNote, isWorking: Bool) -> InkStyle {
        InkStyle(latestEdit: note.latestEdit, penSchedule: note.penSchedule, isWorking: isWorking)
    }
}

public struct InkActions {
    public var send: (String) -> Void
    public var open: (String) -> Void
    public var resolvePath: (String) -> String
    public var toggle: (_ itemText: String, _ noteID: String) -> Void
    public var perform: (InkNoteAction) -> Void
    public var feedback: () -> InkActionFeedback
    public var routines: () -> [InkRoutineControl]
    public var setRoutinePaused: (_ id: String, _ paused: Bool) -> Void
    public var setRoutineInterval: (_ id: String, _ minutes: Int) -> Void
    public var runRoutineNow: (_ id: String) -> Void
    public var track: (_ event: String, _ properties: [String: String]) -> Void
    public var connections: InkConnections?
    public var images: (any InkImageLoading)?
    public var noteID: String

    public init(send: @escaping (String) -> Void = { _ in }, open: @escaping (String) -> Void = { _ in }, resolvePath: @escaping (String) -> String = { $0 }, toggle: @escaping (String, String) -> Void = { _, _ in }, perform: @escaping (InkNoteAction) -> Void = { _ in }, feedback: @escaping () -> InkActionFeedback = { InkActionFeedback() }, routines: @escaping () -> [InkRoutineControl] = { [] }, setRoutinePaused: @escaping (String, Bool) -> Void = { _, _ in }, setRoutineInterval: @escaping (String, Int) -> Void = { _, _ in }, runRoutineNow: @escaping (String) -> Void = { _ in }, track: @escaping (String, [String: String]) -> Void = { _, _ in }, connections: InkConnections? = nil, images: (any InkImageLoading)? = nil, noteID: String = "") {
        self.send = send
        self.open = open
        self.resolvePath = resolvePath
        self.toggle = toggle
        self.perform = perform
        self.feedback = feedback
        self.routines = routines
        self.setRoutinePaused = setRoutinePaused
        self.setRoutineInterval = setRoutineInterval
        self.runRoutineNow = runRoutineNow
        self.track = track
        self.connections = connections
        self.images = images
        self.noteID = noteID
    }
}

public struct InkRoutineControl: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var intervalMinutes: Int
    public var isPaused: Bool
    public var isPausedAfterFailures: Bool
    public var isRunning: Bool
    public var nextRunAt: Date?
    public var runCount: Int

    public init(id: String, title: String, intervalMinutes: Int, isPaused: Bool = false, isPausedAfterFailures: Bool = false, isRunning: Bool = false, nextRunAt: Date? = nil, runCount: Int = 0) {
        self.id = id
        self.title = title
        self.intervalMinutes = intervalMinutes
        self.isPaused = isPaused
        self.isPausedAfterFailures = isPausedAfterFailures
        self.isRunning = isRunning
        self.nextRunAt = nextRunAt
        self.runCount = runCount
    }
}

/// Where photos and thumbnails come from. The app supplies it.
public protocol InkImageLoading: AnyObject {
    /// A photo for a search query. Nil when no image provider is set up.
    func photo(query: String) async -> NSImage?
    /// An image from a resolved local path or URL.
    func image(at location: String) async -> NSImage?
}

// MARK: Environment

private struct InkClockKey: EnvironmentKey { static let defaultValue: Double = .greatestFiniteMagnitude }
private struct InkStyleKey: EnvironmentKey { static let defaultValue = InkStyle() }
private struct InkActionsKey: EnvironmentKey { static let defaultValue = InkActions() }
private struct InkContentWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 378 }
private struct InkIsWindowPreviewKey: EnvironmentKey { static let defaultValue = false }
private struct InkIsGlancePreviewKey: EnvironmentKey { static let defaultValue = false }
private struct InkNowKey: EnvironmentKey { static let defaultValue: () -> Date = { Date() } }

public extension EnvironmentValues {
    /// `HelpiiInkPenClockKey`. Defaults to "everything finished".
    var inkClock: Double {
        get { self[InkClockKey.self] }
        set { self[InkClockKey.self] = newValue }
    }

    var inkStyle: InkStyle {
        get { self[InkStyleKey.self] }
        set { self[InkStyleKey.self] = newValue }
    }

    var inkActions: InkActions {
        get { self[InkActionsKey.self] }
        set { self[InkActionsKey.self] = newValue }
    }

    var inkContentWidth: CGFloat {
        get { self[InkContentWidthKey.self] }
        set { self[InkContentWidthKey.self] = newValue }
    }

    var inkIsWindowPreview: Bool {
        get { self[InkIsWindowPreviewKey.self] }
        set { self[InkIsWindowPreviewKey.self] = newValue }
    }

    var inkIsGlancePreview: Bool {
        get { self[InkIsGlancePreviewKey.self] }
        set { self[InkIsGlancePreviewKey.self] = newValue }
    }

    /// Wall clock for countdowns and dates; injected so tests are stable.
    var inkNow: () -> Date {
        get { self[InkNowKey.self] }
        set { self[InkNowKey.self] = newValue }
    }
}

/// The land-in shared by objects.
struct InkLanding: ViewModifier {
    @Environment(\.inkClock) private var clock
    let landsAt: Double
    var duration = InkPenTiming.landWindow
    var scaleFrom = 0.12
    var drop: CGFloat = 6

    func body(content: Content) -> some View {
        let t = InkEase.progress(clock, from: landsAt, to: landsAt + duration)
        content
            .opacity(min(1, t * 2.5))
            .scaleEffect(1 + scaleFrom * (1 - InkEase.back(t)))
            .offset(y: drop * (1 - t))
    }
}

extension View {
    func inkLanding(_ landsAt: Double, duration: Double = InkPenTiming.landWindow, scaleFrom: Double = 0.12, drop: CGFloat = 6) -> some View {
        modifier(InkLanding(landsAt: landsAt, duration: duration, scaleFrom: scaleFrom, drop: drop))
    }

    /// Paper shadow in the note's usual form.
    func inkPaperShadow(_ opacity: Double, radius: CGFloat = 4, y: CGFloat = 1.5) -> some View {
        shadow(color: .black.opacity(opacity), radius: radius, x: 0, y: y)
    }
}
