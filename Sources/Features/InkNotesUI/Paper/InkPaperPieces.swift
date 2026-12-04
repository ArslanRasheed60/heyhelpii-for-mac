import AppKit
import InkNotesKit
import SwiftUI

public enum InkFileKind: Equatable, Sendable {
    case slides, pdf, sheet, image, doc, page, other(String), folder

    static let defaultImageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tif", "tiff", "bmp", "svg"]

    public init(fileName: String) {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "key", "ppt", "pptx": self = .slides
        case "pdf": self = .pdf
        case "numbers", "xls", "xlsx", "csv": self = .sheet
        case "doc", "docx", "pages", "md": self = .doc
        case "htm", "html": self = .page
        case "": self = .folder
        default: self = Self.defaultImageExtensions.contains(ext) ? .image : .other(ext.uppercased())
        }
    }

    public var label: String {
        switch self {
        case .slides: "Keynote"
        case .pdf: "PDF"
        case .sheet: "Sheet"
        case .image: "Image"
        case .doc: "Doc"
        case .page: "Page"
        case .folder: "Folder"
        case .other(let name): name
        }
    }

    public var topHex: UInt32 {
        switch self {
        case .slides: 0x5AA2FA
        case .pdf: 0xFF6B5E
        case .sheet: 0x43C46B
        case .image: 0xB48BF5
        case .doc: 0x7FA6E8
        case .page: 0xF5A524
        case .other, .folder: 0xB6BBC6
        }
    }

    public var bottomHex: UInt32 {
        switch self {
        case .slides: 0x2368DA
        case .pdf: 0xE0392B
        case .sheet: 0x23994A
        case .image: 0x7E57D9
        case .doc: 0x4A73C9
        case .page: 0xD9850B
        case .other, .folder: 0x8F95A3
        }
    }
}

/// `HelpiiPaperFileChip`: corner 6, opacity 0.88, stroke `#2B2620` 0.28.
public struct InkPaperFileChip: View {
    let name: String
    var height: CGFloat = 20
    var fontSize: CGFloat = 11

    public init(name: String, height: CGFloat = 20, fontSize: CGFloat = 11) {
        self.name = name
        self.height = height
        self.fontSize = fontSize
    }

    public var body: some View {
        let kind = InkFileKind(fileName: name)
        Text(name)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundColor(.white)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [Color(inkHex: kind.topHex), Color(inkHex: kind.bottomHex)], startPoint: .top, endPoint: .bottom))
                    .opacity(0.88))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(inkHex: 0x2B2620, opacity: 0.28)))
    }
}

/// `HelpiiPaperStamp` status words and colours: `HelpiiThingStatus.word` and `.color`.
public enum InkPaperStatus: String, CaseIterable, Sendable {
    case needsYou = "NEEDS YOU", writing = "WRITING", watching = "WATCHING", ready = "READY", paused = "PAUSED", done = "DONE"

    public var hex: UInt32 {
        switch self {
        case .needsYou: 0xB85A06
        case .writing, .watching: 0x2D5BE3
        case .ready: 0x1F8A4C
        case .done, .paused: 0x6B7285
        }
    }
}

public struct InkPaperStamp: View {
    let status: InkPaperStatus
    var word: String?
    var fontSize: CGFloat = 13
    var rotationDegrees: Double = -4

    public init(status: InkPaperStatus, word: String? = nil, fontSize: CGFloat = 13, rotationDegrees: Double = -4) {
        self.status = status
        self.word = word
        self.fontSize = fontSize
        self.rotationDegrees = rotationDegrees
    }

    /// The worn stamp image, turned.
    public var body: some View {
        Image(nsImage: InkPaperTextures.stamp(word: word ?? status.rawValue, color: NSColor(Color(inkHex: status.hex)), fontSize: fontSize))
            .rotationEffect(.degrees(rotationDegrees))
            .accessibilityLabel(word ?? status.rawValue)
    }
}

/// `HelpiiPaperSticker`: circle with a white glare 0.55, `needs\nyou` bold at 0.238 of the diameter, rotate -9, shadow black 0.18.
public struct InkPaperSticker: View {
    public enum Kind: Sendable { case live, new, needsYou }
    let kind: Kind
    var diameter: CGFloat = 44

    public init(kind: Kind, diameter: CGFloat = 44) {
        self.kind = kind
        self.diameter = diameter
    }

    private var word: String {
        switch kind {
        case .live: "live"
        case .new: "new"
        case .needsYou: "needs\nyou"
        }
    }

    private var hex: UInt32 {
        switch kind {
        case .live: 0x2F7CF6
        case .new: 0x2D5BE3
        case .needsYou: 0xB85A06
        }
    }

    public var body: some View {
        ZStack {
            Circle().fill(Color(inkHex: hex))
            Circle().fill(Color.white.opacity(0.55)).frame(width: diameter * 0.3, height: diameter * 0.3).offset(x: -diameter * 0.2, y: -diameter * 0.22)
            Text(word)
                .font(.system(size: diameter * 0.238, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundColor(.white)
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(-9))
        .shadow(color: .black.opacity(0.18), radius: 3, x: 0, y: 1.5)
    }
}

/// `HelpiiPaperStripes`: slanted bars `width` wide every `spacing`, leaning at `angleDegrees` (60 by default), from
/// `-slant - spacing` (an absolute x) past the right edge.
public struct InkPaperStripes: Shape {
    var spacing: CGFloat
    var width: CGFloat
    var angle: Double

    public init(spacing: CGFloat = 6, width: CGFloat = 1, angle: Double = 60) {
        self.spacing = spacing
        self.width = width
        self.angle = angle
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        guard spacing > 0 else { return path }
        let slant = rect.height / CGFloat(tan(angle * .pi / 180))
        var x = -slant - spacing
        while x < rect.maxX + spacing {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + slant, y: rect.minY))
            path.addLine(to: CGPoint(x: x + slant + width, y: rect.minY))
            path.addLine(to: CGPoint(x: x + width, y: rect.maxY))
            path.closeSubpath()
            x += spacing
        }
        return path
    }
}

/// `HelpiiPaperGelButton`: capsule, white rim 0.6, hover 1.03, press 0.96, `#1E5FE0` blue.
public struct InkPaperGelButton: View {
    public enum Gel: Sendable { case blue, white, butter, mint }
    let title: String
    var gel: Gel = .blue
    var height: CGFloat = 28
    var horizontalPadding: CGFloat = 14
    var fontSize: CGFloat = 12.5
    var systemImage: String?
    let action: () -> Void
    @ViewState private var isHovering = false

    public init(title: String, gel: Gel = .blue, height: CGFloat = 28, horizontalPadding: CGFloat = 14, fontSize: CGFloat = 12.5, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.gel = gel
        self.height = height
        self.horizontalPadding = horizontalPadding
        self.fontSize = fontSize
        self.systemImage = systemImage
        self.action = action
    }

    private var fill: Color {
        switch gel {
        case .blue: Color(inkHex: 0x1E5FE0)
        case .white: .white
        case .butter: PaperStock.butter.fill
        case .mint: PaperStock.mint.fill
        }
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundColor(gel == .blue ? .white : Color(inkHex: 0x2B2620))
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background(Capsule().fill(fill))
            .overlay(Capsule().stroke(Color.white.opacity(0.6)))
        }
        .buttonStyle(InkGelPress())
        .scaleEffect(isHovering ? 1.03 : 1)
        .onHover { hovering in
            isHovering = hovering
            if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}

private struct InkGelPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}

/// `HelpiiPaperGlyph` case names (Codable).
public enum InkPaperGlyph: String, CaseIterable, Codable, Sendable {
    case plane, bubble, bars, desk, pencil, spark, tray, calendar, doc, globe, cart, music, code, mail, pin, chart

    public var approximateSymbol: String {
        switch self {
        case .plane: "airplane"
        case .bubble: "bubble.left"
        case .bars: "line.3.horizontal"
        case .desk: "table.furniture"
        case .pencil: "pencil"
        case .spark: "sparkle"
        case .tray: "tray"
        case .calendar: "calendar"
        case .doc: "doc"
        case .globe: "globe"
        case .cart: "cart"
        case .music: "music.note"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .mail: "envelope"
        case .pin: "pin"
        case .chart: "chart.bar"
        }
    }
}
