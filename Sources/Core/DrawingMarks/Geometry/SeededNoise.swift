import Foundation

/// The repeatable noise behind every wobble.
public struct SeededNoise: Sendable, Hashable {
    private var state: UInt32

    /// Hashes the seed string one code point at a time, on each one's first UTF-16 unit.
    public init(seed: String) {
        var s: UInt32 = 0
        for scalar in seed.unicodeScalars {
            let unit = UInt32(String(scalar).utf16.first ?? 0)
            s = s &* 31 &+ unit
        }
        state = s
    }

    public init(state: UInt32) { self.state = state }

    /// The next draw in `[0, 1)`.
    public mutating func next() -> Double {
        state = state &* 1_664_525 &+ 1_013_904_223
        return Double(state) / 4_294_967_296
    }

    /// A mark's own generator: `(id or "") + decimal(index)`.
    public static func forMark(id: String?, index: Int) -> SeededNoise { SeededNoise(seed: (id ?? "") + String(index)) }

    /// The separate generator of an ellipse's wash.
    public static func forEllipseWash(index: Int) -> SeededNoise { SeededNoise(seed: "f" + String(index)) }

    /// A program's `random` and `Math.random`, independent of every mark seed.
    public static func forProgram() -> SeededNoise { SeededNoise(state: 20_260_925) }
}
