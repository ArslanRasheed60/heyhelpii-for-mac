import CoreGraphics
import Foundation

/// The canvas a drawing is written on: the screenshot, in canvas units.
public struct CanvasConfig: Sendable, Hashable {
    public var width: Double
    public var height: Double
    /// Screen points per canvas unit: `displayWidth / width`, or 1.
    public var unitPoints: Double
    public var palette: InkPalette

    public init(width: Double, height: Double, unitPoints: Double = 1, ink: String? = nil) {
        self.width = width
        self.height = height
        self.unitPoints = unitPoints > 0 ? unitPoints : 1
        palette = InkPalette(ink: ink)
    }

    public init(width: Double, height: Double, displayWidth: Double, ink: String? = nil) {
        self.init(width: width, height: height, unitPoints: width > 0 && displayWidth > 0 ? displayWidth / width : 1, ink: ink)
    }

    /// `v` screen points in canvas units.
    public func pt(_ v: Double) -> Double { v / unitPoints }

    public var ink: String { palette.ink }
}

/// How a program, or the painter, asks about a line of text. Answers come from the host's shaper; tests inject fixed
/// metrics.
public protocol TextMeasuring: Sendable {
    func width(of text: String, family: String, size: Double, weight: Int) -> Double
    /// `textBox(description)`: the box of the whole described text, before any nudge or transform.
    func box(of description: TextDescription) -> Box
}

/// What a text element asks the host to set.
public struct TextDescription: Sendable, Hashable, Codable {
    public struct Line: Sendable, Hashable, Codable {
        /// Null when a line takes no `x` of its own.
        public var x: Double?
        public var dy: Double
        public var text: String
        public init(x: Double?, dy: Double, text: String) {
            self.x = x
            self.dy = dy
            self.text = text
        }
    }

    public var family: String
    public var size: Double
    public var weight: Int
    public var anchor: TextAnchor
    public var baseline: String
    public var x: Double
    public var y: Double
    public var lines: [Line]

    public init(family: String, size: Double, weight: Int, anchor: TextAnchor, baseline: String, x: Double, y: Double, lines: [Line]) {
        self.family = family
        self.size = size
        self.weight = weight
        self.anchor = anchor
        self.baseline = baseline
        self.x = x
        self.y = y
        self.lines = lines
    }
}

/// Fixed metrics for offline work: width `len·size·0.47`, height `1.3·size` per line, top `y−0.8·size`.
///
/// A live canvas injects Core Text.
public struct EstimatedTextMeasure: TextMeasuring {
    public init() {}

    public func width(of text: String, family: String, size: Double, weight: Int) -> Double {
        Double(JS.length(text)) * size * 0.47
    }

    public func box(of d: TextDescription) -> Box {
        let widest = d.lines.map { Double(JS.length($0.text)) * d.size * 0.47 }.max() ?? 0
        let x = d.x - (d.anchor == .middle ? widest / 2 : d.anchor == .end ? widest : 0)
        return Box(x, d.y - d.size * 0.8, widest, d.size * 1.3 * Double(Swift.max(1, d.lines.count)))
    }
}

/// What the app knows about the real screen.
public struct CanvasHost: Sendable {
    public typealias Region = @Sendable (_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Double

    /// `#FFFFFF` on dark, `#15171C` on light.
    public var inkFor: @Sendable (_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> String
    /// Non-negative busyness, 0 calm.
    public var busyFor: Region
    /// Luminance 0…1, −1 unknown.
    public var lumFor: Region
    public var figuresFloat: @Sendable () -> Bool
    /// `__hideLoneSources`: credits with no card to sit under are not drawn.
    public var hidesLoneSources: Bool
    public var hidesLoneSourcesNow: (@Sendable () -> Bool)?
    public var textMeasure: any TextMeasuring

    public init(inkFor: @escaping @Sendable (_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> String = { _, _, _, _ in InkPalette.lightText },
                busyFor: @escaping Region = { _, _, _, _ in 0 },
                lumFor: @escaping Region = { _, _, _, _ in -1 },
                figuresFloat: @escaping @Sendable () -> Bool = { false },
                hidesLoneSources: Bool = false,
                textMeasure: any TextMeasuring = EstimatedTextMeasure()) {
        self.inkFor = inkFor
        self.busyFor = busyFor
        self.lumFor = lumFor
        self.figuresFloat = figuresFloat
        self.hidesLoneSources = hidesLoneSources
        self.textMeasure = textMeasure
    }
}
