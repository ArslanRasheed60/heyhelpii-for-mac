import HelpiiDesign
import InkNotesKit
import SwiftUI

/// Pure parts of the sheet: rows and camera.
public enum InkSheetRow: Equatable, Identifiable {
    case title
    case pageName(index: Int, pageID: String)
    case group(InkGroup, pageIndex: Int)

    public var id: String {
        switch self {
        case .title: "title"
        case .pageName(_, let pageID): "name-" + pageID
        case .group(let group, _): group.id
        }
    }

    /// Title, then each page's name and its groups, leaving out what has not landed. A first page keeps its default
    /// name off the page unless named.
    public static func rows(note: InkLiveNote, clock: Double, notePath: String? = nil) -> [InkSheetRow] {
        var rows: [InkSheetRow] = []
        if note.title != nil { rows.append(.title) }
        for (index, page) in note.pages.enumerated() where page.landsAt <= clock {
            rows.append(.pageName(index: index, pageID: page.id))
            for group in InkGrouping.groups(page: page, clock: clock, notePath: notePath) where group.blocks.contains(where: { $0.landsAt <= clock }) {
                rows.append(.group(group, pageIndex: index))
            }
        }
        return rows
    }
}

public enum InkSheetCamera {
    public static let penLine = 0.32

    /// Scroll offset that keeps a row of `penY` at the pen line, never past the top or the bottom of the content.
    public static func target(penY: Double, contentHeight: Double, viewport: Double) -> Double {
        guard viewport > 0 else { return 0 }
        return max(0, min(penY - viewport * penLine, contentHeight - viewport))
    }

    public static func followGate(penY: Double, placeTop: Double, placeBottom: Double, viewport: Double) -> Double {
        guard placeBottom - placeTop > 0.5, viewport > 0 else { return 0 }
        let x = (penY - placeTop) / viewport
        let rising = min(1, max(0, (x - 0.8) / 0.15))
        let falling = min(1, max(0, (x - 1.5) / 0.25 + 1))
        return rising * (1 - falling)
    }

    /// `min(1.6, max(0.8, height * 0.00083 + 0.8))` from the same function.
    public static func followSpeed(placeHeight: Double) -> Double {
        min(1.6, max(0.8, placeHeight * 0.0008333333333333334 + 0.8))
    }
}

private struct InkRowFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// `HelpiiInkSheetView`, the real note page.
public struct InkSheetView: View {
    let note: InkLiveNote
    let clock: Double
    let actions: InkActions
    var paper: InkPaperColors
    var notePath: String?
    var isWorking: Bool
    var followsPenInHeight: CGFloat?
    var drawsCard: Bool
    public var stamp: InkPaperStatus?
    public var sticker: InkPaperSticker.Kind?
    public var tag: (status: InkThingStatus, text: String)?
    public var progress: Double?
    public var grainOpacity: Double = 0.35
    @ViewState private var frames: [String: CGRect] = [:]
    @Environment(\.inkContentWidth) private var contentWidth

    /// `HelpiiInkSheetFreezesRowsAtRest`, default true.
    public static let freezeDefaultsKey = "HelpiiInkSheetFreezesRowsAtRest"
    public static func freezesRowsAtRest(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: freezeDefaultsKey) as? Bool ?? true
    }

    public init(note: InkLiveNote, clock: Double, actions: InkActions = InkActions(), paper: InkPaperColors = .standard, notePath: String? = nil, isWorking: Bool = false, followsPenInHeight: CGFloat? = nil, drawsCard: Bool = true) {
        self.note = note
        self.clock = clock
        self.actions = actions
        self.paper = paper
        self.notePath = notePath
        self.isWorking = isWorking
        self.followsPenInHeight = followsPenInHeight
        self.drawsCard = drawsCard
    }

    private var isAtRest: Bool { note.isSettled(at: clock) && !isWorking }

    public var body: some View {
        let rows = InkSheetRow.rows(note: note, clock: clock, notePath: notePath)
        let sheet = VStack(alignment: .leading, spacing: 14) {
            ForEach(rows) { row in
                rowView(row)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: InkRowFrames.self, value: [row.id: proxy.frame(in: .named("helpii.ink.sheet"))])
                    })
            }
            if isWorking, !note.isSettled(at: clock) || rows.isEmpty {
                InkRestingPencil().padding(.top, 6)
            } else if isWorking {
                InkRestingPencil(isTapping: true).padding(.top, 6)
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 30)
        .coordinateSpace(name: "helpii.ink.sheet")
        .onPreferenceChange(InkRowFrames.self) { frames = $0 }
        .environment(\.inkClock, clock)
        .environment(\.inkStyle, InkStyle.forNote(note, isWorking: isWorking))
        .environment(\.inkActions, actions)
        .background {
            if drawsCard {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(paper.gradient)
                    InkPaperGrain(opacity: grainOpacity).clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if stamp != nil || sticker != nil || tag != nil || progress != nil {
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(alignment: .center, spacing: 10) {
                        if let tag { InkPaperStatusTag(status: tag.status, text: tag.text) }
                        if let stamp { InkPaperStamp(status: stamp) }
                        if let sticker { InkPaperSticker(kind: sticker, diameter: 40) }
                    }
                    if let progress {
                        InkPaperProgressBar(fraction: progress, width: 96, height: 6, color: Color(inkHex: 0x2D5BE3), track: Color(inkHex: 0x2B2620, opacity: 0.12))
                    }
                }
                .padding(.top, 10)
                .padding(.trailing, 12)
                .allowsHitTesting(false)
            }
        }

        if let viewport = followsPenInHeight {
            sheet
                .offset(y: -cameraOffset(viewport: viewport))
                .frame(height: viewport, alignment: .top)
                .clipped()
        } else {
            sheet
        }
    }

    private func cameraOffset(viewport: CGFloat) -> CGFloat {
        guard let focus = note.penFocus(at: clock), let frame = frames[focus.placeID] else { return 0 }
        let height = frames.values.map(\.maxY).max() ?? 0
        return InkSheetCamera.target(penY: frame.maxY, contentHeight: height + 30, viewport: viewport)
    }

    @ViewBuilder
    private func rowView(_ row: InkSheetRow) -> some View {
        switch row {
        case .title:
            if let title = note.title {
                InkLine(words: title, font: InkFont.hand(31))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .pageName(let index, _):
            InkPageNameRow(name: note.pages[index].name)
        case .group(let group, _):
            let view = InkGroupView(group: group)
            if isAtRest, Self.freezesRowsAtRest(), !InkGroupView.interactiveKinds.contains(group.kind) {
                view.compositingGroup()
            } else {
                view
            }
        }
    }
}

/// Page-name band: hand 24 on the `#E7DBBE` 0.42 highlighter, padding 10, 8.
struct InkPageNameRow: View {
    @Environment(\.inkStyle) private var style
    let name: InkLiveNote.Words

    var body: some View {
        InkLine(words: name, font: InkFont.hand(24))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 2).fill(style.highlighter))
    }
}

/// `HelpiiInkTopOfNote`: the sheet at the top of a conversation. Both are offered through `isScaled`.
public struct InkTopOfNote: View {
    let note: InkLiveNote
    let clock: Double
    let actions: InkActions
    var paper: InkPaperColors
    var isWorking: Bool
    var isScaled: Bool

    public init(note: InkLiveNote, clock: Double, actions: InkActions = InkActions(), paper: InkPaperColors = .standard, isWorking: Bool = false, isScaled: Bool = false) {
        self.note = note
        self.clock = clock
        self.actions = actions
        self.paper = paper
        self.isWorking = isWorking
        self.isScaled = isScaled
    }

    public var body: some View {
        let sheet = InkSheetView(note: note, clock: clock, actions: actions, paper: paper, isWorking: isWorking)
            .environment(\.inkContentWidth, InkEdgeCardLayout.contentWidth)
        if isScaled {
            sheet
                .frame(width: InkEdgeCardLayout.contentWidth / 0.95 + 44)
                .scaleEffect(0.95)
                .frame(width: InkEdgeCardLayout.contentWidth + 2 + 44)
        } else {
            sheet
        }
    }
}

/// `HelpiiInkEdgeCardLayout`: 12 inset, footer 34.
public enum InkEdgeCardLayout {
    public static let inset = 12.0
    public static let footer = 34.0
    public static let contentWidth: CGFloat = 378

    public static func outerWidth(_ width: Double) -> Double { width + inset }
    public static func outerHeight(_ height: Double, titleBar: Double) -> Double { height + footer + titleBar + inset }
}

/// `HelpiiLiveLineView`: what the job is doing now. This passes the step's kind and text. Its icons
/// (`HelpiiLiveLineIconStack`) are the notch's.
public struct InkLiveLineView: View {
    let line: InkLiveLine
    let ink: Color
    let fontSize: CGFloat

    public init(line: InkLiveLine, ink: Color = Color(inkHex: 0x6B655A), fontSize: CGFloat = 14.5) {
        self.line = line
        self.ink = ink
        self.fontSize = fontSize
    }

    public var body: some View {
        HelpiiLiveLineView(
            kind: HelpiiLiveLineGlyph.Kind(rawValue: line.kind.rawValue) ?? .thinking, text: line.text, batchID: line.batchID, ink: ink, fontSize: fontSize)
    }
}
