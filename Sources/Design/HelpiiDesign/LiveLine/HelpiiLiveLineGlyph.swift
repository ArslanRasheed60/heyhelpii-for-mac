import SwiftUI

/// `HelpiiLiveLineGlyph`: the live line's mark. Every kind is an SF Symbol except `thinking`, which is HeyHelpii's own
/// face playing its working loop (bouncing dots that grow into the face and back).
public enum HelpiiLiveLineGlyph {
    public enum Kind: String, CaseIterable, Sendable {
        case search, read, look, math, note, file, apps, mac, thinking
    }

    /// What a kind is drawn with.
    public enum Drawing: Equatable, Sendable {
        /// An SF Symbol by name.
        case symbol(String)
        /// The brand mark's working loop.
        case workingMark
    }

    public static func drawing(_ kind: Kind) -> Drawing {
        switch kind {
        case .search: .symbol("magnifyingglass")
        case .read: .symbol("book")
        case .look: .symbol("doc.text.magnifyingglass")
        case .math: .symbol("plus.forwardslash.minus")
        case .note: .symbol("pencil")
        case .file: .symbol("doc")
        case .apps: .symbol("square.grid.2x2")
        case .mac: .symbol("cursorarrow")
        case .thinking: .workingMark
        }
    }

    /// The line's stroke width at every size.
    public static let lineWidth: CGFloat = 1.6
    /// The ink's opacity.
    public static let inkOpacity: Double = 0.62
    /// A symbol's point size against the glyph's box, and its weight, chosen so its strokes sit near the 1.6 line.
    public static let symbolScale: CGFloat = 0.78
    public static let symbolWeight: Font.Weight = .medium
    /// The working mark's width against the glyph's box.
    public static let markScale: CGFloat = 0.92
}

/// The glyph drawn in a `size` square in the ink at 0.62. The thinking mark holds still under Reduce Motion.
public struct HelpiiLiveLineGlyphView: View {
    let kind: HelpiiLiveLineGlyph.Kind
    let size: CGFloat
    let ink: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(kind: HelpiiLiveLineGlyph.Kind, size: CGFloat, ink: Color) {
        self.kind = kind
        self.size = size
        self.ink = ink
    }

    public var body: some View {
        Group {
            switch HelpiiLiveLineGlyph.drawing(kind) {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: size * HelpiiLiveLineGlyph.symbolScale, weight: HelpiiLiveLineGlyph.symbolWeight))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(ink.opacity(HelpiiLiveLineGlyph.inkOpacity))
            case .workingMark:
                let markWidth = size * HelpiiLiveLineGlyph.markScale
                HelpiiBrandMarkLayerView(
                    markWidth: markWidth,
                    strokeColor: ink.opacity(HelpiiLiveLineGlyph.inkOpacity),
                    isStatic: reduceMotion,
                    isWorking: true,
                    strokeWeight: HelpiiBrandMarkLayerGeometry.strokeWeight(markWidth: markWidth, lineWidth: HelpiiLiveLineGlyph.lineWidth)
                )
            }
        }
        .frame(width: size, height: size, alignment: .center)
    }
}

/// `HelpiiLiveLineView`: `HStack(.center, 5)` of the glyph at the text size + 3.5, the breathing text (ink 0.5 at rest,
/// 0.95 in the band; `layoutPriority(1)`), the icons when there are any, and a spacer. The row's identity is its batch
/// or its text and kind, so a new line replaces the row, rising 4 and fading in (`easeOut(0.32)`, 0.2 under reduce
/// motion); the icons change with `spring(0.32, 0.82)`.
public struct HelpiiLiveLineView<Icons: View>: View {
    let kind: HelpiiLiveLineGlyph.Kind
    let text: String
    let batchID: String?
    let ink: Color
    let fontSize: CGFloat
    let icons: Icons?
    let iconsKey: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(kind: HelpiiLiveLineGlyph.Kind, text: String, batchID: String? = nil, ink: Color, fontSize: CGFloat = 14.5, iconsKey: Int = 0, @ViewBuilder icons: () -> Icons) {
        self.kind = kind
        self.text = text
        self.batchID = batchID
        self.ink = ink
        self.fontSize = fontSize
        self.iconsKey = iconsKey
        let built = icons()
        self.icons = built is EmptyView ? nil : built
    }

    /// The row's identity.
    public static func identity(text: String, kind: HelpiiLiveLineGlyph.Kind, batchID: String?) -> String { batchID ?? (text + kind.rawValue) }

    public var body: some View {
        HStack(alignment: .center, spacing: 5) {
            HelpiiLiveLineGlyphView(kind: kind, size: fontSize + 3.5, ink: ink)
            HelpiiBreathingText(text: text, fontSize: fontSize, restColor: ink.opacity(0.5), lightColor: ink.opacity(0.95), breathes: !reduceMotion)
                .layoutPriority(1)
            if let icons { icons }
            Spacer(minLength: 0)
        }
        .id(Self.identity(text: text, kind: kind, batchID: batchID))
        .transition(reduceMotion ? .opacity : .offset(x: 0, y: 4).combined(with: .opacity))
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.32), value: text)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82, blendDuration: 0), value: iconsKey)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

public extension HelpiiLiveLineView where Icons == EmptyView {
    init(kind: HelpiiLiveLineGlyph.Kind, text: String, batchID: String? = nil, ink: Color, fontSize: CGFloat = 14.5) {
        self.init(kind: kind, text: text, batchID: batchID, ink: ink, fontSize: fontSize, iconsKey: 0) { EmptyView() }
    }
}
