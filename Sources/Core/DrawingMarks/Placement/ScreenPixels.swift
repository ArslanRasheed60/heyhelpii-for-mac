import Foundation

/// The screenshot's bytes, answering the host's `lumFor`, `busyFor` and `inkFor`.
///
/// Bytes are 8-bit RGBA, row 0 at the image's top, sized as the program's canvas (`W`, `H`).
public struct ScreenPixels: Sendable, Hashable {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]

    public init?(width: Int, height: Int, rgba: [UInt8]) {
        guard width >= 1, height >= 1, rgba.count >= width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    private func luma(_ x: Int, _ y: Int) -> Double {
        let i = (y * width + x) * 4
        return (0.2126 * Double(rgba[i]) + 0.7152 * Double(rgba[i + 1]) + 0.0722 * Double(rgba[i + 2])) / 255
    }

    /// The most common brightness band of a region: background brightness, robust against text and small marks. −1 when nothing can be read.
    public func luminance(x: Double, y: Double, w: Double, h: Double) -> Double {
        let x0 = Swift.max(0, Int(x.rounded(.down))), y0 = Swift.max(0, Int(y.rounded(.down)))
        let x1 = Swift.min(width - 1, Int((x + w).rounded(.up))), y1 = Swift.min(height - 1, Int((y + h).rounded(.up)))
        guard x0 < x1, y0 < y1 else { return -1 }
        let step = ScreenPixels.luminanceStep(columns: x1 - x0, rows: y1 - y0)
        var sums = Array(repeating: 0.0, count: 20), counts = Array(repeating: 0, count: 20)
        var py = y0
        while py <= y1 {
            var px = x0
            while px <= x1 {
                let l = luma(px, py)
                let bin = Swift.min(19, Int(l * 20))
                sums[bin] += l
                counts[bin] += 1
                px += step
            }
            py += step
        }
        var best = 0
        for k in 1..<20 where counts[k] > counts[best] { best = k }
        return counts[best] > 0 ? sums[best] / Double(counts[best]) : -1
    }

    static func luminanceStep(columns: Int, rows: Int) -> Int {
        Swift.max(1, Int((Double(columns * rows) / 400).squareRoot().rounded(.down)))
    }

    /// Mean edge strength of a region, 0 calm.
    public func busyness(x: Double, y: Double, w: Double, h: Double) -> Double {
        let x0 = Swift.max(0, Int(x.rounded(.down))), y0 = Swift.max(0, Int(y.rounded(.down)))
        let x1 = Swift.min(width - 2, Int((x + w).rounded(.up))), y1 = Swift.min(height - 2, Int((y + h).rounded(.up)))
        guard x0 < x1, y0 < y1 else { return 0 }
        let stepY = Swift.max(1, (y1 - y0) / 160), stepX = Swift.max(1, (x1 - x0) / 160)
        var sum = 0.0, n = 0
        var py = y0
        while py <= y1 {
            for px in x0..<x1 { sum += abs(luma(px + 1, py) - luma(px, py)) }
            n += x1 - x0
            py += stepY
        }
        var px = x0
        while px <= x1 {
            for qy in y0..<y1 { sum += abs(luma(px, qy + 1) - luma(px, qy)) }
            n += y1 - y0
            px += stepX
        }
        return n < 1 ? 0 : sum / Double(n)
    }

    /// `#FFFFFF` unless the region is lighter than 0.58, then `#15171C`.
    public func ink(x: Double, y: Double, w: Double, h: Double) -> String {
        let lum = luminance(x: x, y: y, w: w, h: h)
        return lum >= 0 && lum > 0.58 ? InkPalette.darkText : InkPalette.lightText
    }
}

extension CanvasHost {
    /// A host answering from a screenshot's bytes.
    public init(screen: ScreenPixels?, figuresFloat: @escaping @Sendable () -> Bool = { false }, hidesLoneSources: Bool = false, textMeasure: any TextMeasuring = EstimatedTextMeasure()) {
        self.init(figuresFloat: figuresFloat, hidesLoneSources: hidesLoneSources, textMeasure: textMeasure)
        guard let screen else { return }
        inkFor = { screen.ink(x: $0, y: $1, w: $2, h: $3) }
        busyFor = { screen.busyness(x: $0, y: $1, w: $2, h: $3) }
        lumFor = { screen.luminance(x: $0, y: $1, w: $2, h: $3) }
    }
}
