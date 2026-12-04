import CursorMotionKit
import SwiftUI

/// Drawn in the cursor's 16-point frame times its size, turned to the resting −35° like the cursor, and timed by the
/// clock so it needs no state. The Cursor page plays the same view in its previews.
public struct CursorShapeThinking: View {
    public var style: CursorShapeStyle
    public var tint: Color
    public var scale: Double

    public init(style: CursorShapeStyle, tint: Color, scale: Double = 1) {
        self.style = style
        self.tint = tint
        self.scale = scale
    }

    public var body: some View {
        TimelineView(.animation) { context in
            Self.frame(style: style, tint: tint, unit: 16 * scale, t: context.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: 24 * scale, height: 24 * scale)
    }

    /// One frame at time `t`. `unit` is the cursor's frame side in points.
    @ViewBuilder
    static func frame(style: CursorShapeStyle, tint: Color, unit u: Double, t: Double) -> some View {
        let shape = { (s: CursorShapeStyle) in
            CursorTriangleShape(appearance: CursorAppearance(shape: s, scale: 1)).fill(tint).frame(width: u, height: u)
        }
        let wave = { (period: Double) in sin(t * 2 * .pi / period) }
        let phase = { (period: Double) in t.truncatingRemainder(dividingBy: period) / period }
        ZStack {
            switch style {
            case .triangle:
                Self.classicDots(tint: tint, unit: u, t: t)
            case .teardrop:
                let w = wave(1.2)
                shape(.teardrop).scaleEffect(x: 1, y: 1 + 0.12 * max(0, w), anchor: .bottom).offset(y: 0.18 * u * max(0, w) - 0.06 * u * max(0, -w))
            case .softKite:
                shape(.softKite).rotationEffect(.degrees(14 * wave(1.1)))
            case .orb:
                let p = phase(1.4)
                ZStack {
                    Circle().stroke(tint, lineWidth: 0.1 * u).frame(width: 0.9 * u, height: 0.9 * u).scaleEffect(0.6 + p).opacity(0.9 * (1 - p))
                    shape(.orb)
                }
            case .chevron:
                let k = (wave(0.9) + 1) / 2
                shape(.chevron).offset(y: -0.25 * u * k)
            case .comet:
                shape(.comet).offset(y: -0.25 * u).rotationEffect(.degrees(360 * phase(1.3)))
            case .spark:
                let k = (wave(1.4) + 1) / 2
                shape(.spark).rotationEffect(.degrees(90 * k)).scaleEffect(0.85 + 0.3 * k)
            case .hollowTriangle:
                shape(.hollowTriangle).rotationEffect(.degrees(360 * phase(1.6)))
            case .solidDot:
                shape(.solidDot).scaleEffect(0.98 + 0.18 * wave(1.3))
            case .halo:
                let p = phase(1.8)
                ZStack {
                    Circle().fill(tint.opacity(0.35 * (1 - p))).frame(width: 0.9 * u, height: 0.9 * u).scaleEffect(0.6 + p)
                    Circle().fill(tint).frame(width: 0.42 * u, height: 0.42 * u)
                }
            case .ring:
                Circle().trim(from: 0, to: 0.68).stroke(tint, style: StrokeStyle(lineWidth: 0.16 * u, lineCap: .round))
                    .frame(width: 0.66 * u, height: 0.66 * u).rotationEffect(.degrees(360 * phase(0.9)))
            case .trailingDots:
                // The cursor's three dots, head to tail, popping in turn down the trail.
                let sizes: [(y: Double, r: Double)] = [(-0.3, 0.25), (0.12, 0.14), (0.36, 0.08)]
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        let k = max(0, sin((t - Double(i) * 0.2) * 2 * .pi / 1.2))
                        Circle().fill(tint).frame(width: 2 * sizes[i].r * u, height: 2 * sizes[i].r * u)
                            .scaleEffect(0.75 + 0.45 * k).opacity(0.55 + 0.45 * k).offset(y: sizes[i].y * u)
                    }
                }
            case .triad:
                Self.threeDots(tint: tint, unit: u, radius: 0.15 * u, distance: 0.36 * u).rotationEffect(.degrees(360 * phase(1.5)))
            case .target:
                let p = phase(1.4)
                ZStack {
                    Circle().stroke(tint, lineWidth: 0.09 * u).frame(width: 0.9 * u, height: 0.9 * u)
                        .scaleEffect(1.5 - 0.9 * p).opacity(p < 0.6 ? p / 0.6 * 0.85 : (1 - p) / 0.4 * 0.85)
                    Circle().fill(tint).frame(width: 0.34 * u, height: 0.34 * u)
                }
            case .softDoubleRing:
                ZStack {
                    Circle().stroke(tint.opacity(0.45), style: StrokeStyle(lineWidth: 0.07 * u, dash: [0.35 * u, 0.12 * u]))
                        .frame(width: 0.95 * u, height: 0.95 * u).rotationEffect(.degrees(360 * phase(3)))
                    Circle().stroke(tint.opacity(0.75), style: StrokeStyle(lineWidth: 0.09 * u, dash: [0.22 * u, 0.09 * u]))
                        .frame(width: 0.6 * u, height: 0.6 * u).rotationEffect(.degrees(-360 * phase(2)))
                    Circle().fill(tint).frame(width: 0.3 * u, height: 0.3 * u)
                }
            }
        }
        .rotationEffect(.degrees(style == .triangle ? 0 : CursorConstants.restingRotationDegrees))
        .shadow(color: tint.opacity(0.6), radius: 0.3 * u)
    }

    static func threeDots(tint: Color, unit u: Double, radius: Double, distance: Double) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let angle = Double(i) * 2 * .pi / 3 - .pi / 2
                Circle().fill(tint).frame(width: 2 * radius, height: 2 * radius).offset(x: distance * cos(angle), y: distance * sin(angle))
            }
        }
    }

    /// The cursor itself plays the real layers.
    static func classicDots(tint: Color, unit u: Double, t: Double) -> some View {
        let step = (t / ThinkingDotsGeometry.stepPeriod).rounded(.down)
        let within = min(1, (t - step * ThinkingDotsGeometry.stepPeriod) / ThinkingDotsGeometry.stepMove)
        let eased = within < 0.5 ? 2 * within * within : 1 - pow(-2 * within + 2, 2) / 2
        return threeDots(tint: tint, unit: u, radius: ThinkingDotsGeometry.dotRadius * u / 16, distance: ThinkingDotsGeometry.orbitRadius * u / 16)
            .rotationEffect(.degrees(120 * (step + eased) - 35))
    }
}

/// While the cursor thinks with a shape of its own: its animation stands in for the cursor, which it holds hidden, and
/// hands back on the next answer after a short fade.
struct CursorShapeThinkingPiece: View {
    var style: CursorShapeStyle
    var isThinking: Bool
    var tint: Color
    var scale: Double
    var onCursorBodyHoldChange: (Bool) -> Void

    var body: some View {
        CursorShapeThinking(style: style, tint: tint, scale: scale)
            .opacity(isThinking ? 1 : 0)
            .animation(.easeOut(duration: ThinkingDotsGeometry.fadeDuration), value: isThinking)
            .onChange(of: isThinking, initial: true) { _, thinking in
                DispatchQueue.main.async { onCursorBodyHoldChange(thinking) }
            }
            .onDisappear { DispatchQueue.main.async { onCursorBodyHoldChange(false) } }
    }
}
