import CoreGraphics
import Foundation

/// The five bars that replace the triangle while listening.
public enum WaveformBarsGeometry {
    public static let barCount = 5
    public static let barWidth: CGFloat = 2
    public static let barGap: CGFloat = 2
    public static var barPitch: CGFloat { barWidth + barGap }
    public static var totalWidth: CGFloat { CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barGap }
    public static let swiftUIFrame = CGSize(width: 18, height: 14.5)
    /// `width + 40`, `height + 40`, unclipped.
    public static let viewSize = CGSize(width: 58, height: 54.5)
    public static let weights: [CGFloat] = [0.4, 0.7, 1.0, 0.7, 0.4]
    public static let baseHeight: CGFloat = 3
    public static let headroom: CGFloat = 0.75
    public static var restingHeight: CGFloat { baseHeight + headroom }
    public static let levelRange: CGFloat = 10

    public static let levelFloor: CGFloat = 0.008
    public static let levelGain: CGFloat = 2.85
    public static let levelExponent: CGFloat = 0.76
    public static let levelEaseDuration = 0.08

    public static let breathRate = 3.6
    public static let breathPhaseStep = 0.35
    public static let breathKeyframes = 48
    public static var breathDuration: Double { 2 * .pi / breathRate }

    /// `contentsCenter`, so the caps stay round when stretched.
    public static let contentsCenter = CGRect(x: 0, y: 0.4, width: 1, height: 0.2)
    public static let barImageSize = CGSize(width: 2, height: 4)
    public static let barImageCornerRadius: CGFloat = 1.5

    public static let stopIconSide: CGFloat = 7
    public static let stopIconCornerRadius: CGFloat = 1.5
    public static let stopIconShadowOpacity = 0.6
    public static let stopIconShadowRadius: CGFloat = 6

    /// `a = max(level − 0.008, 0)`, `b = min(a × 2.85, 1)`, `c = b ^ 0.76`.
    public static func easedLevel(_ level: CGFloat) -> CGFloat {
        pow(min(max(level - levelFloor, 0) * levelGain, 1), levelExponent)
    }

    public static func height(level: CGFloat, bar index: Int) -> CGFloat {
        levelRange * easedLevel(level) * weights[index] + baseHeight + headroom
    }

    public static func heights(level: CGFloat) -> [CGFloat] {
        (0..<barCount).map { height(level: level, bar: $0) }
    }

    public static func barX(_ index: Int, midX: CGFloat) -> CGFloat {
        midX - totalWidth / 2 + barWidth / 2 + CGFloat(index) * barPitch
    }

    /// `0.75·sin(2π·k/48)`, `k = 0…48`.
    public static var breathValues: [CGFloat] {
        (0...breathKeyframes).map { headroom * CGFloat(sin(2 * .pi * Double($0) / Double(breathKeyframes))) }
    }

    public static var breathKeyTimes: [Double] {
        (0...breathKeyframes).map { Double($0) / Double(breathKeyframes) }
    }

    /// `duration × ((t·3.6 + i·0.35) mod 2π) / 2π`, from the wall clock so every window stays in phase.
    public static func breathTimeOffset(wallClock t: TimeInterval, bar index: Int) -> Double {
        let phase = (t * breathRate + Double(index) * breathPhaseStep).truncatingRemainder(dividingBy: 2 * .pi)
        return breathDuration * phase / (2 * .pi)
    }
}
