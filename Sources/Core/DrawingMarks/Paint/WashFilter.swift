import Foundation

/// The fill filters' parameters and pixel rules. The host rasterizes them off the main thread; these are the numbers.
public enum WashFilter {
    public static let seed = 3
    public static let baseFrequency = 0.035
    public static let octaves = 2
    public static let displacementScale = 3.5
    /// A wash's raster grows by this share of the path's width and height on each side.
    public static let boundsGrowth = 0.1
    public static let fadeDuration = 0.35
    public static let outlinedFadeDelay = 0.18

    public static func noise() -> SVGTurbulence { SVGTurbulence(seed: seed, baseFrequency: baseFrequency, octaves: octaves) }

    /// The whole-pixel shift for a turbulence sample: `Int(3.5·ppu·n + 0.5 − 1.75·ppu)`. `out(x,y) = in(x+shift, y+shift)`, transparent when out of bounds.
    public static func shift(sample n: Double, pixelsPerUnit ppu: Double) -> Int {
        Int(displacementScale * ppu * n + 0.5 - 1.75 * ppu)
    }

    /// Where a destination pixel samples the noise, in user space: `(x+1)/ppu`, `(y+1)/ppu` from the bounds origin.
    public static func samplePosition(pixelX x: Int, pixelY y: Int, pixelsPerUnit ppu: Double) -> (x: Double, y: Double) {
        (Double(x + 1) / ppu, Double(y + 1) / ppu)
    }

    /// `fillArea`: pts bbox area; else `|w·h|`; else `4r²`; else `4·rx·ry`.
    public static func fillArea(_ m: Mark) -> Double {
        if let pts = m.pts, !pts.isEmpty {
            let xs = pts.map { $0.x.isNaN ? 0 : Double($0.x) }, ys = pts.map { $0.y.isNaN ? 0 : Double($0.y) }
            return (xs.max()! - xs.min()!) * (ys.max()! - ys.min()!)
        }
        if let w = m.w.truthy, let h = m.h.truthy { return abs(w * h) }
        if let r = m.r.truthy { return 4 * r * r }
        if let rx = m.rx.truthy, let ry = m.ry.truthy { return 4 * rx * ry }
        return 0
    }

    /// Whether a mark's fill takes the wash displacement.
    public static func isWashed(_ m: Mark, pen: PenConfig) -> Bool {
        pen.wash && m.wash != false && fillArea(m) <= pen.washMaxArea
    }
}

/// The pencil's grain.
public enum GrainFilter {
    public static let seed = 7
    public static let baseFrequency = 0.9
    public static let octaves = 1
    /// The grain mask covers the stroke's box grown by this many units.
    public static let boundsGrowth = 2.0

    public static func noise() -> SVGTurbulence { SVGTurbulence(seed: seed, baseFrequency: baseFrequency, octaves: octaves) }

    public static func alpha(sample n: Double) -> Double { Swift.max(0, Swift.min(1, 1.1 - 1.2 * n)) }
}

/// The standard SVG `feTurbulence` algorithm in fractal-noise mode, as the filter specification defines it.
public struct SVGTurbulence: Sendable, Hashable {
    private static let latticeSize = 0x100
    private static let perlinN = 0x1000
    private static let tableSize = 0x100 + 0x100 + 2

    private var lattice: [Int]
    private var gradients: [[Double]] // channel × index × 2, flattened
    private let baseFrequency: Double
    private let octaves: Int

    public init(seed: Int, baseFrequency: Double, octaves: Int) {
        self.baseFrequency = baseFrequency
        self.octaves = octaves
        lattice = Array(repeating: 0, count: SVGTurbulence.tableSize)
        gradients = Array(repeating: Array(repeating: 0, count: SVGTurbulence.tableSize * 2), count: 4)
        var rand = SVGTurbulence.setupSeed(seed)
        let size = SVGTurbulence.latticeSize
        for k in 0..<4 {
            for i in 0..<size {
                lattice[i] = i
                var gx = 0.0, gy = 0.0
                rand = SVGTurbulence.random(rand)
                gx = Double((rand % (size + size)) - size) / Double(size)
                rand = SVGTurbulence.random(rand)
                gy = Double((rand % (size + size)) - size) / Double(size)
                let length = (gx * gx + gy * gy).squareRoot()
                gradients[k][i * 2] = gx / length
                gradients[k][i * 2 + 1] = gy / length
            }
        }
        var i = size - 1
        while i > 0 {
            let k = lattice[i]
            rand = SVGTurbulence.random(rand)
            let j = rand % size
            lattice[i] = lattice[j]
            lattice[j] = k
            i -= 1
        }
        for i in 0..<(size + 2) {
            lattice[size + i] = lattice[i]
            for k in 0..<4 {
                gradients[k][(size + i) * 2] = gradients[k][i * 2]
                gradients[k][(size + i) * 2 + 1] = gradients[k][i * 2 + 1]
            }
        }
    }

    private static let randM = 2_147_483_647
    private static let randA = 16807
    private static let randQ = 127_773
    private static let randR = 2836

    private static func setupSeed(_ value: Int) -> Int {
        var seed = value
        if seed <= 0 { seed = -(seed % (randM - 1)) + 1 }
        if seed > randM - 1 { seed = randM - 1 }
        return seed
    }

    static func random(_ seed: Int) -> Int {
        var result = randA * (seed % randQ) - randR * (seed / randQ)
        if result <= 0 { result += randM }
        return result
    }

    private func noise2(channel: Int, x: Double, y: Double) -> Double {
        let n = SVGTurbulence.perlinN
        let mask = SVGTurbulence.latticeSize - 1
        let t0 = x + Double(n)
        let bx0 = Int(t0) & mask, bx1 = (Int(t0) + 1) & mask
        let rx0 = t0 - t0.rounded(.towardZero), rx1 = rx0 - 1
        let t1 = y + Double(n)
        let by0 = Int(t1) & mask, by1 = (Int(t1) + 1) & mask
        let ry0 = t1 - t1.rounded(.towardZero), ry1 = ry0 - 1
        let i = lattice[bx0], j = lattice[bx1]
        let b00 = lattice[i + by0], b10 = lattice[j + by0], b01 = lattice[i + by1], b11 = lattice[j + by1]
        let sCurve = { (t: Double) in t * t * (3 - 2 * t) }
        let sx = sCurve(rx0), sy = sCurve(ry0)
        let lerp = { (t: Double, a: Double, b: Double) in a + t * (b - a) }
        let g = gradients[channel]
        let dot = { (index: Int, rx: Double, ry: Double) in rx * g[index * 2] + ry * g[index * 2 + 1] }
        let a = lerp(sx, dot(b00, rx0, ry0), dot(b10, rx1, ry0))
        let b = lerp(sx, dot(b01, rx0, ry1), dot(b11, rx1, ry1))
        return lerp(sy, a, b)
    }

    /// One channel of fractal noise at a user-space point, mapped to `0…1`. Channel 3 is alpha, the one the wash and grain read.
    public func sample(x: Double, y: Double, channel: Int = 3) -> Double {
        var sum = 0.0
        var vx = x * baseFrequency, vy = y * baseFrequency
        var ratio = 1.0
        for _ in 0..<octaves {
            sum += noise2(channel: channel, x: vx, y: vy) / ratio
            vx *= 2
            vy *= 2
            ratio *= 2
        }
        return Swift.max(0, Swift.min(1, (sum + 1) / 2))
    }
}
