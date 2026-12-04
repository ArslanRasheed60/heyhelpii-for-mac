import SwiftUI

/// The box takes the rect less `tailDrop` at the bottom; the tail is a fixed outline drawn at `tailDrop / 9` of its
/// design size. With no tail drop it is a plain continuous rounded rectangle. A sent chat bubble is this shape
/// mirrored, so its tail sits at the bottom-trailing corner.
public struct MascotSpeechBubbleShape: Shape {
    public var cornerRadius: CGFloat
    public var tailDrop: CGFloat

    public init(cornerRadius: CGFloat, tailDrop: CGFloat) {
        self.cornerRadius = cornerRadius
        self.tailDrop = tailDrop
    }

    /// The tail's curves in design units from the box's bottom-leading corner, y down: `(to, control1, control2)`.
    static let tailStart = CGPoint(x: 32.13, y: 0)
    static let tailCurves: [(to: CGPoint, control1: CGPoint, control2: CGPoint)] = [
        (CGPoint(x: 16.12, y: 4.69), CGPoint(x: 26.48, y: 0), CGPoint(x: 21.08, y: 1.97)),
        (CGPoint(x: 7.66, y: 8.55), CGPoint(x: 12.04, y: 6.95), CGPoint(x: 8.53, y: 8.49)),
        (CGPoint(x: 5.72, y: 4.94), CGPoint(x: 5.03, y: 8.76), CGPoint(x: 4.69, y: 6.28)),
        (CGPoint(x: 8.36, y: 0.94), CGPoint(x: 6.74, y: 3.61), CGPoint(x: 7.91, y: 1.88)),
        (CGPoint(x: 6.43, y: -5.03), CGPoint(x: 9.38, y: -1.19), CGPoint(x: 8.18, y: -3.45)),
    ]
    static let tailJoinControl = CGPoint(x: 2.48, y: -8.6)
    static let tailDesignDrop: CGFloat = 9
    static let joinControlRadiusFraction: CGFloat = 0.86

    public func path(in rect: CGRect) -> Path {
        guard tailDrop > 0 else { return Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous) }
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - tailDrop)
        let radius = min(cornerRadius, body.height / 2)
        let scale = tailDrop / Self.tailDesignDrop
        func tail(_ point: CGPoint) -> CGPoint { CGPoint(x: body.minX + point.x * scale, y: body.maxY + point.y * scale) }

        var path = Path()
        path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX - radius, y: body.minY))
        path.addArc(center: CGPoint(x: body.maxX - radius, y: body.minY + radius), radius: radius, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - radius))
        path.addArc(center: CGPoint(x: body.maxX - radius, y: body.maxY - radius), radius: radius, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: tail(Self.tailStart))
        for curve in Self.tailCurves {
            path.addCurve(to: tail(curve.to), control1: tail(curve.control1), control2: tail(curve.control2))
        }
        path.addCurve(
            to: CGPoint(x: body.minX, y: body.maxY - radius),
            control1: tail(Self.tailJoinControl),
            control2: CGPoint(x: body.minX, y: body.maxY - radius * Self.joinControlRadiusFraction)
        )
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + radius))
        path.addArc(center: CGPoint(x: body.minX + radius, y: body.minY + radius), radius: radius, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}
