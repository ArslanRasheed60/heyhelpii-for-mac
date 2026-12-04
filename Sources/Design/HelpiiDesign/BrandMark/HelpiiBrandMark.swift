import SwiftUI

/// The face as a shape: the ⌃ ⌃ eyes and the ⌥ mouth, fitted into the rect and centred. The face's design units x
/// 8.25…39.75, y 2.5…28.5 (its strokes plus room for round caps) fill the rect's shorter side.
public struct HelpiiBrandMarkShape: Shape {
    public init() {}

    public static let contentBox = CGRect(x: 8.25, y: 2.5, width: 31.5, height: 26)

    public func path(in rect: CGRect) -> Path {
        let box = Self.contentBox
        let scale = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.minX + (rect.width - box.width * scale) / 2 - box.minX * scale
        let dy = rect.minY + (rect.height - box.height * scale) / 2 - box.minY * scale
        var path = Path()
        for points in [HelpiiBrandMarkDesign.leftEye, HelpiiBrandMarkDesign.rightEye, HelpiiBrandMarkDesign.mouth, HelpiiBrandMarkDesign.mouthBar] {
            path.addLines(points.map { CGPoint(x: dx + $0.x * scale, y: dy + $0.y * scale) })
        }
        return path
    }
}

public struct HelpiiIntroMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let inset = side * 3.0.squareRoot() / 4
        let points = [
            CGPoint(x: rect.midX + inset, y: rect.midY),
            CGPoint(x: rect.midX - inset, y: rect.midY - side / 2),
            CGPoint(x: rect.midX - inset, y: rect.midY + side / 2),
        ]
        var path = Path()
        path.move(to: CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2))
        for index in 1...3 {
            path.addArc(tangent1End: points[index % 3], tangent2End: points[(index + 1) % 3], radius: side * 0.09)
        }
        path.closeSubpath()
        return path
    }
}

/// The still mark. Nil `color` paints the white-to-blue brand gradient.
public struct HelpiiBrandMark: View {
    public var width: CGFloat
    public var color: Color?
    public var lineWidth: CGFloat

    public init(width: CGFloat, color: Color? = nil, lineWidth: CGFloat) {
        self.width = width
        self.color = color
        self.lineWidth = lineWidth
    }

    public static let gradientStops = [
        HelpiiGelStop(.white, at: 0),
        HelpiiGelStop(HelpiiColorValue(hex: "#C2DBFF"), at: 0.55),
        HelpiiGelStop(HelpiiColorValue(hex: "#86B6FF"), at: 1),
    ]

    public static func height(width: CGFloat) -> CGFloat { width * HelpiiBrandMarkShape.contentBox.height / HelpiiBrandMarkShape.contentBox.width }

    public var body: some View {
        let style = StrokeStyle(
            lineWidth: lineWidth * width / HelpiiBrandMarkShape.contentBox.width,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 10
        )
        Group {
            if let color {
                HelpiiBrandMarkShape().stroke(color, style: style)
            } else {
                HelpiiBrandMarkShape().stroke(
                    LinearGradient(
                        stops: Self.gradientStops.map { Gradient.Stop(color: $0.color.color, location: $0.location) },
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: style
                )
            }
        }
        .frame(width: width, height: Self.height(width: width))
    }
}

/// The living mark. Reduce Motion makes it static. Working is always off on this path; only the layer view can pass it.
public struct HelpiiBrandMarkView: View {
    public var markWidth: CGFloat
    public var strokeColor: Color
    public var strokeWeight: CGFloat
    public var blinkTrigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(markWidth: CGFloat, strokeColor: Color, strokeWeight: CGFloat, blinkTrigger: Int = 0) {
        self.markWidth = markWidth
        self.strokeColor = strokeColor
        self.strokeWeight = strokeWeight
        self.blinkTrigger = blinkTrigger
    }

    public var body: some View {
        let size = HelpiiBrandMarkLayerGeometry.size(markWidth: markWidth)
        HelpiiBrandMarkLayerView(
            markWidth: markWidth,
            strokeColor: strokeColor,
            isStatic: reduceMotion,
            isWorking: false,
            strokeWeight: strokeWeight,
            blinkTrigger: blinkTrigger
        )
        .frame(width: size.width, height: size.height)
    }
}
