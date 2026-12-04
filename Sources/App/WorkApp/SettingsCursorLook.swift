import HelpiiDesign
import CursorLayers
import CursorMotionKit
import SwiftUI

/// Saved to defaults and applied at once to every cursor drawing through `CursorAppearanceStore`.
struct CursorLookCard: View {
    let defaults: UserDefaults
    @ObservedObject private var look = CursorAppearanceModel.shared
    @ViewState private var scale: Double = 1

    private var tint: Color {
        Color(hex: defaults.string(forKey: OverlayCursorColorChoice.userDefaultsKey) ?? OverlayCursorColorChoice.fallback.hex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Self.header("SHAPE")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                ForEach(CursorShapeStyle.allCases) { shape in
                    CursorShapeTile(shape: shape, tint: tint, isSelected: look.appearance.shape == shape) { save(shape: shape) }
                }
            }
            .frame(maxWidth: 520)
            // Each shape thinks in its own way; this plays the picked one's at the picked size. Hover a tile to see
            // another's.
            HStack(spacing: 12) {
                CursorShapeThinking(style: look.appearance.shape, tint: tint, scale: look.appearance.scale * 1.6)
                    .frame(width: 48, height: 48)
                Text("While thinking").font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 4)
            Self.header("SIZE").padding(.top, 8)
            HStack(spacing: 12) {
                Text("Smaller").font(.system(size: 12)).foregroundStyle(.secondary)
                Slider(value: $scale, in: CursorAppearance.scaleRange, step: 0.05)
                    .onChange(of: scale) { _, new in if new != look.appearance.scale { save(scale: new) } }
                Text("Larger").font(.system(size: 12)).foregroundStyle(.secondary)
                Text("\(Int((scale * 100).rounded()))%").font(.system(size: 12).monospacedDigit()).frame(width: 40, alignment: .trailing)
            }
            .frame(maxWidth: 520)
            Self.header("POSITION").padding(.top, 8)
            CursorSpotPicker(defaults: defaults, tint: tint, appearance: look.appearance)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { scale = look.appearance.scale }
    }

    static func header(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.1)
            .foregroundStyle(HomeSpaceTheme.tertiary)
            .padding(.horizontal, 4)
    }

    private func save(shape: CursorShapeStyle) {
        defaults.set(shape.rawValue, forKey: CursorAppearanceStore.shapeKey)
        CursorAppearanceStore.load(from: defaults)
    }

    private func save(scale: Double) {
        defaults.set(scale, forKey: CursorAppearanceStore.scaleKey)
        CursorAppearanceStore.load(from: defaults)
    }
}

/// One shape at its resting −35° turn, in the cursor's colour, with its name.
private struct CursorShapeTile: View {
    let shape: CursorShapeStyle
    let tint: Color
    let isSelected: Bool
    let onSelect: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 6) {
                Group {
                    // Hovered, the tile shows how this shape thinks.
                    if isHovered {
                        CursorShapeThinking(style: shape, tint: tint, scale: 22.0 / 16)
                    } else {
                        CursorTriangleShape(appearance: CursorAppearance(shape: shape, scale: 1))
                            .fill(tint)
                            .frame(width: 22, height: 22)
                            .rotationEffect(.degrees(CursorConstants.restingRotationDegrees))
                            .shadow(color: tint.opacity(0.6), radius: 5)
                    }
                }
                .frame(height: 30)
                Text(shape.title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(isSelected ? 0.12 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isSelected ? tint : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(shape.title) cursor")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The mouse is the circle's centre and the cursor a pin inside it, 2.5 times life size; dropping the pin saves the
/// spot and the cursor moves there at once.
private struct CursorSpotPicker: View {
    let defaults: UserDefaults
    let tint: Color
    let appearance: CursorAppearance
    @ViewState private var spot = CursorConstants.preferredFollowOffset

    private static let zoom: CGFloat = 2.5
    private static var side: CGFloat { FollowOffsetStore.maximumReach * 2 * zoom }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            ZStack {
                Circle().fill(Color.primary.opacity(0.04))
                Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                Circle().stroke(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                    .frame(width: Self.side / 2, height: Self.side / 2)
                Path { path in
                    path.move(to: CGPoint(x: Self.side / 2, y: 8))
                    path.addLine(to: CGPoint(x: Self.side / 2, y: Self.side - 8))
                    path.move(to: CGPoint(x: 8, y: Self.side / 2))
                    path.addLine(to: CGPoint(x: Self.side - 8, y: Self.side / 2))
                }
                .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                MousePointerShape()
                    .fill(Color.black)
                    .overlay(MousePointerShape().stroke(Color.white, lineWidth: 1.2))
                    .frame(width: 24, height: 38)
                    .position(x: Self.side / 2 + 12, y: Self.side / 2 + 19)
                CursorTriangleShape(appearance: appearance)
                    .fill(tint)
                    .frame(width: 16 * Self.zoom, height: 16 * Self.zoom)
                    .rotationEffect(.degrees(CursorConstants.restingRotationDegrees))
                    .shadow(color: tint.opacity(0.5), radius: 6)
                    .contentShape(Rectangle())
                    .position(x: Self.side / 2 + spot.dx * Self.zoom, y: Self.side / 2 + spot.dy * Self.zoom)
            }
            .frame(width: Self.side, height: Self.side)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in spot = Self.spot(at: value.location) }
                    .onEnded { value in FollowOffsetStore.save(Self.spot(at: value.location), to: defaults) }
            )
            .accessibilityLabel("Cursor position")
            .accessibilityValue(Self.describe(spot))
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Text("Cursor sits").font(.system(size: 12)).foregroundStyle(.secondary)
                    HomeSpaceSettingsInfoButton("Drag the cursor anywhere in the circle. The centre is your mouse.", topic: "cursor position")
                }
                Text(Self.describe(spot)).font(.system(size: 17, weight: .medium))
                Button("Reset to default") {
                    spot = CursorConstants.preferredFollowOffset
                    FollowOffsetStore.save(spot, to: defaults)
                }
            }
        }
        .onAppear { spot = FollowOffsetStore.saved(in: defaults) }
    }

    private static func spot(at location: CGPoint) -> CGVector {
        let raw = CGVector(dx: (location.x - side / 2) / zoom, dy: (location.y - side / 2) / zoom)
        let kept = FollowOffsetStore.clamped(raw)
        return CGVector(dx: kept.dx.rounded(), dy: kept.dy.rounded())
    }

    static func describe(_ spot: CGVector) -> String {
        let x = Int(spot.dx), y = Int(spot.dy)
        let across = x == 0 ? "centred" : "\(abs(x)) pt \(x > 0 ? "right" : "left")"
        let down = y == 0 ? "level" : "\(abs(y)) pt \(y > 0 ? "below" : "above")"
        return across + ", " + down
    }
}

/// The Mac's arrow pointer, tip at the top left of its frame.
private struct MousePointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0, 0), (0, 17), (4, 13), (7, 19), (9.2, 18), (6.3, 12), (12, 12)]
        let sx = rect.width / 12, sy = rect.height / 19
        var path = Path()
        path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * sx, y: rect.minY + $0.1 * sy) })
        path.closeSubpath()
        return path
    }
}
