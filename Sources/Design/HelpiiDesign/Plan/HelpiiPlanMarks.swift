import SwiftUI

/// `HelpiiPlanTickBox { isDone, isCurrent, size, cornerRadius, ink, todoIsCircle }`: to do, a ring (a circle at 0.8 of
/// the size, ink 0.25, 1.4 wide) or a rounded square border (ink 0.28, 2 wide); done, a rounded square of ink at 0.3
/// that springs in from 0.55 (0.28, 0.55) with a white check drawn over it (`easeOut(0.22)` after 0.06). While current
/// and not done, the thinking dots (activity indicator kind 3) tinted ink 0.6, 18×14 scaled to `size·0.95/18`. The
/// fold's rows pass `isCurrent: false`.
public struct HelpiiPlanTickBox: View {
    let isDone: Bool
    let isCurrent: Bool
    let size: CGFloat
    let cornerRadius: CGFloat
    let ink: Color
    let todoIsCircle: Bool

    public init(isDone: Bool, isCurrent: Bool = false, size: CGFloat, cornerRadius: CGFloat, ink: Color, todoIsCircle: Bool) {
        self.isDone = isDone
        self.isCurrent = isCurrent
        self.size = size
        self.cornerRadius = cornerRadius
        self.ink = ink
        self.todoIsCircle = todoIsCircle
    }

    public var body: some View {
        ZStack(alignment: .center) {
            if isCurrent, !isDone {
                HelpiiThinkingDots(tint: ink.opacity(0.6))
                    .frame(width: 18, height: 14)
                    .scaleEffect(size * 0.95 / 18)
            } else if !isDone {
                if todoIsCircle {
                    Circle().strokeBorder(ink.opacity(0.25), lineWidth: 1.4).frame(width: size * 0.8, height: size * 0.8)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(ink.opacity(0.28), lineWidth: 2)
                }
            }
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(ink.opacity(0.3))
                .scaleEffect(isDone ? 1 : 0.55, anchor: .center)
                .opacity(isDone ? 1 : 0)
                .animation(.spring(response: 0.28, dampingFraction: 0.55), value: isDone)
            HelpiiPlanCheck()
                .trim(from: 0, to: isDone ? 1 : 0)
                .stroke(Color.white, style: StrokeStyle(lineWidth: max(1.6, size * 0.12), lineCap: .round, lineJoin: .round))
                .padding(size * 0.24)
                .animation(.easeOut(duration: 0.22).delay(0.06), value: isDone)
        }
        .frame(width: size, height: size)
    }
}

/// `HelpiiPlanCheck`: through (0.08, 0.55), (0.40, 0.85), (0.94, 0.18) of its box, open.
public struct HelpiiPlanCheck: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.85))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.94, y: rect.minY + rect.height * 0.18))
        return path
    }
}

/// `HelpiiPlanStrike`: a 1.2 bar at 0.54 of the text's height, growing from the leading edge once done (`easeOut(0.26)`
/// after 0.08).
public struct HelpiiPlanStrike: ViewModifier {
    let isDone: Bool
    let color: Color

    public init(isDone: Bool, color: Color) {
        self.isDone = isDone
        self.color = color
    }

    public func body(content: Content) -> some View {
        content.overlay(alignment: .leading) {
            GeometryReader { geometry in
                Rectangle()
                    .fill(color)
                    .frame(width: geometry.size.width, height: 1.2)
                    .scaleEffect(x: isDone ? 1 : 0, y: 1, anchor: .leading)
                    .position(x: geometry.size.width / 2, y: geometry.size.height * 0.54)
                    .animation(.easeOut(duration: 0.26).delay(0.08), value: isDone)
            }
            .allowsHitTesting(false)
        }
    }
}


/// The notch's thinking dots in SwiftUI: three dots 4 wide, 3 apart, in a 14-high row; each breathes with `(sin(2.8·t +
/// 0.85·i) + 1) / 2`, scale 0.55 + 0.45·w, opacity 0.4 + 0.6·w, a halo of radius 3 at 0.55 of the opacity. Still under
/// reduce motion.
public struct HelpiiThinkingDots: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(tint: Color) { self.tint = tint }

    static let diameter: CGFloat = 4, spacing: CGFloat = 3, rowHeight: CGFloat = 14, omega = 2.8, phi = 0.85

    static func wave(t: Double, index: Int) -> Double { (sin(omega * t + phi * Double(index)) + 1) / 2 }

    public var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            HStack(spacing: Self.spacing) {
                ForEach(0..<3, id: \.self) { index in
                    let w = Self.wave(t: t, index: index)
                    Circle()
                        .fill(tint)
                        .frame(width: Self.diameter, height: Self.diameter)
                        .scaleEffect(0.55 + 0.45 * w)
                        .shadow(color: tint.opacity(0.55 * (0.4 + 0.6 * w)), radius: 3)
                        .opacity(0.4 + 0.6 * w)
                }
            }
            .frame(height: Self.rowHeight)
        }
    }
}
