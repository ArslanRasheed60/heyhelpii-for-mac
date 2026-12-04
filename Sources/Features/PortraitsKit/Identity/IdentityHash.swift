import Foundation

/// djb2 hashes used for identity: `h = 5381; h = h * 33 + value`, wrapping `UInt64`.
public enum IdentityHash {
    /// Over Unicode scalars. Roster appearance and cloud traits.
    public static func djb2(scalars string: String) -> UInt64 {
        string.unicodeScalars.reduce(5381) { $0 &* 33 &+ UInt64($1.value) }
    }

    /// Over UTF-8 bytes.
    public static func djb2(utf8 string: String) -> UInt64 {
        string.utf8.reduce(5381) { $0 &* 33 &+ UInt64($1) }
    }
}

/// SplitMix64 reduced to four decimals.
public struct CloudTraitRandom: Sendable {
    public private(set) var state: UInt64

    public init(state: UInt64) {
        self.state = state
    }

    public mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z % 10_000) / 10_000
    }
}
