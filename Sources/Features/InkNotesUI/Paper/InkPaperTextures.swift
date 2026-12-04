import AppKit
import HelpiiDesign
import SwiftUI

/// `HelpiiPaperRandom`, shared with HelpiiDesign.
public typealias InkPaperRandom = HelpiiPaperRandom

public enum InkPaperTextures {
    /// `grain`: 160 × 160 noise, a wrapping 3 × 3 blur (centre 4, the rest 1, over 12), then `min(1, v^2.2 × 0.3)` as
    /// premultiplied (107, 102, 92) at that alpha.
    public static let grain: CGImage? = makeGrain(size: 160, seed: 7)

    static func makeGrain(size: Int, seed: UInt64) -> CGImage? {
        var random = InkPaperRandom(seed: seed)
        var noise = [Double](repeating: 0, count: size * size)
        for index in noise.indices { noise[index] = random.unit() }
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                var sum = 0.0
                for dy in -1...1 {
                    for dx in -1...1 {
                        let value = noise[((y + dy + size) % size) * size + (x + dx + size) % size]
                        sum += value * (dx == 0 && dy == 0 ? 4 : 1)
                    }
                }
                let alpha = min(1, pow(sum / 12, 2.2) * 0.3)
                let offset = (y * size + x) * 4
                bytes[offset] = UInt8(alpha * 107)
                bytes[offset + 1] = UInt8(alpha * 102)
                bytes[offset + 2] = UInt8(alpha * 92)
                bytes[offset + 3] = UInt8(alpha * 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }

    nonisolated(unsafe) private static var stamps: [String: NSImage] = [:]

    /// A worn rubber stamp. The word in the heavy system font, kerned 0.09 of the size, in a rounded box (inset 1,
    /// radius 3.5, line 1.7), drawn at 3× and worn by `floor(w × h / 26)` cleared ellipses seeded by the word (FNV-1a +
    /// 11). Cached.
    public static func stamp(word: String, color: NSColor, fontSize: CGFloat) -> NSImage {
        let key = "\(word)|\(color.hashValue)|\(fontSize)"
        if let cached = stamps[key] { return cached }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
        let kern = 0.09 * fontSize
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .kern: kern, .foregroundColor: color]
        let text = NSAttributedString(string: word, attributes: attributes)
        let textSize = text.size()
        let size = NSSize(width: ceil(textSize.width - kern + 16), height: ceil(fontSize + 10))
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            color.setStroke()
            let box = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3.5, yRadius: 3.5)
            box.lineWidth = 1.7
            box.stroke()
            text.draw(at: NSPoint(x: (rect.width - textSize.width + kern) / 2, y: (rect.height - textSize.height) / 2))
            var random = InkPaperRandom(seed: fnv1a(word) &+ 11)
            context.setBlendMode(.clear)
            for _ in 0..<Int(floor(rect.width * rect.height / 26)) {
                let x = random.unit() * rect.width, y = random.unit() * rect.height
                let radius = 0.18 + 0.42 * random.unit()
                let squash = 0.6 + 0.8 * random.unit()
                context.fillEllipse(in: CGRect(x: x - radius, y: y - radius * squash, width: radius * 2, height: radius * 2 * squash))
            }
            return true
        }
        stamps[key] = image
        return image
    }

    static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }
}

/// `HelpiiPaperGrain { opacity }`: the grain tiled at scale 2, multiplied over what is under it. HeyHelpii lays it on a
/// note's paper.
public struct InkPaperGrain: View {
    let opacity: Double

    public init(opacity: Double) { self.opacity = opacity }

    public var body: some View {
        if let grain = InkPaperTextures.grain {
            Image(decorative: grain, scale: 2)
                .resizable(resizingMode: .tile)
                .blendMode(.multiply)
                .opacity(opacity)
                .allowsHitTesting(false)
        }
    }
}

/// `HelpiiPaperGelPlate { gel, showsShadow }`: a capsule of the gel's gradient, a white gloss from 0.88 to clear by
/// 0.46, a rim of 1 in the gel's edge colour, and a shadow `#141E3C` at 0.16, radius 3, 3 down.
public struct InkPaperGelPlate: View {
    public enum Gel: Sendable { case blue, white, butter, mint }
    let gel: Gel
    var showsShadow = true

    public init(gel: Gel, showsShadow: Bool = true) {
        self.gel = gel
        self.showsShadow = showsShadow
    }

    static func stops(_ gel: Gel) -> [(UInt32, CGFloat)] {
        switch gel {
        case .blue: [(0xEDF4FF, 0), (0xD6E7FF, 0.18), (0xA2C7FF, 0.5), (0x99CBF8, 0.8), (0xA2D2F7, 1)]
        case .white: [(0xFBFBFB, 0), (0xEDEDED, 0.42), (0xE4E4E4, 1)]
        case .butter: [(0xFFF6D2, 0), (0xFFE48A, 0.4), (0xF8CB4A, 1)]
        case .mint: [(0xECFBEE, 0), (0xC6EECB, 0.45), (0x9BD9A4, 1)]
        }
    }

    static func rim(_ gel: Gel) -> UInt32 {
        switch gel {
        case .blue: 0x221898
        case .white: 0x626262
        case .butter: 0x7A4D00
        case .mint: 0x1E5E2D
        }
    }

    public var body: some View {
        ZStack {
            Capsule().fill(LinearGradient(stops: Self.stops(gel).map { .init(color: Color(inkHex: $0.0), location: $0.1) }, startPoint: .top, endPoint: .bottom))
            Capsule().fill(LinearGradient(stops: [.init(color: .white.opacity(0.88), location: 0), .init(color: .white.opacity(0), location: 0.46)], startPoint: .top, endPoint: .bottom))
            Capsule().stroke(Color(inkHex: Self.rim(gel)), lineWidth: 1)
        }
        .shadow(color: showsShadow ? Color(inkHex: 0x141E3C).opacity(0.16) : .clear, radius: 3, x: 0, y: 3)
    }
}

public enum InkThingStatus: String, CaseIterable, Sendable {
    case needsYou, working, watching, ready, done, paused

    public var word: String {
        switch self {
        case .needsYou: "NEEDS YOU"
        case .working: "WRITING"
        case .watching: "WATCHING"
        case .ready: "READY"
        case .done: "DONE"
        case .paused: "PAUSED"
        }
    }

    public var hex: UInt32 {
        switch self {
        case .needsYou: 0xB85A06
        case .working, .watching: 0x2D5BE3
        case .ready: 0x1F8A4C
        case .done, .paused: 0x6B7285
        }
    }
}

/// `HelpiiPaperStatusTag { status, text, height, fontSize }`: a pill of the status's gel with its text at `fontSize`
/// semibold, a pulsing-dot look for watching, stripes for working. HeyHelpii shows a routine's schedule with it on the
/// job's note.
public struct InkPaperStatusTag: View {
    let status: InkThingStatus
    let text: String
    var height: CGFloat = 22
    var fontSize: CGFloat = 11

    public init(status: InkThingStatus, text: String, height: CGFloat = 22, fontSize: CGFloat = 11) {
        self.status = status
        self.text = text
        self.height = height
        self.fontSize = fontSize
    }

    static func ink(_ status: InkThingStatus) -> Color {
        switch status {
        case .needsYou: Color(inkHex: 0x3A2600)
        case .ready: Color(inkHex: 0x0F2E17)
        case .working, .watching: Color.black.opacity(0.86)
        case .done, .paused: Color(inkHex: 0xC9CBD3)
        }
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 6) {
            if status == .watching {
                Circle().fill(Color(inkHex: 0x1E5FE0)).frame(width: 6, height: 6)
                    .overlay(Circle().stroke(Color(inkHex: 0x1E5FE0).opacity(0.18), lineWidth: 2.5))
            }
            Text(text).font(.system(size: fontSize, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(Self.ink(status))
        .shadow(color: status == .done || status == .paused ? .clear : .white.opacity(0.6), radius: 0.4, x: 0, y: 1)
        .padding(.horizontal, 10)
        .frame(height: height)
        .background(plate)
    }

    @ViewBuilder private var plate: some View {
        switch status {
        case .needsYou: InkPaperGelPlate(gel: .butter)
        case .ready: InkPaperGelPlate(gel: .mint)
        case .watching: InkPaperGelPlate(gel: .blue)
        case .working:
            ZStack {
                InkPaperGelPlate(gel: .blue)
                Capsule().fill(Color.white.opacity(0.45)).mask(InkPaperStripes(spacing: 10, width: 5, angle: 60)).clipShape(Capsule())
                Capsule().stroke(Color(inkHex: 0x221898), lineWidth: 1)
            }
        case .done, .paused:
            Capsule().fill(Color.white.opacity(0.1)).overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.75))
        }
    }
}

/// `HelpiiPaperProgressBar { fraction, width, height, color, track }`: a capsule track and a capsule fill at least as
/// wide as it is high, "N percent" for VoiceOver. HeyHelpii shows a job's plan with it on its note.
public struct InkPaperProgressBar: View {
    let fraction: Double
    let width: CGFloat
    let height: CGFloat
    let color: Color
    let track: Color

    public init(fraction: Double, width: CGFloat, height: CGFloat, color: Color, track: Color) {
        self.fraction = fraction
        self.width = width
        self.height = height
        self.color = color
        self.track = track
    }

    public static func fillWidth(fraction: Double, width: CGFloat, height: CGFloat) -> CGFloat { max(height, CGFloat(min(1, max(0, fraction))) * width) }

    public var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(track)
            Capsule().fill(color).frame(width: Self.fillWidth(fraction: fraction, width: width, height: height))
        }
        .frame(width: width, height: height)
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }
}
