import SwiftUI

public enum LessonTrafficKind: Sendable {
    case close
    case fullScreen
}

/// Shared controls that belong to the design system: `HelpiiGelSurface`, `HelpiiGelButton`, `HelpiiWindowTrafficButton`.
/// `HelpiiDesign` was still being written when this package was, so views take them here. The integrator passes real ones.
public struct LessonChromeComponents {
    public var gelCircle: @MainActor (_ isHovered: Bool) -> AnyView
    public var gelButton: @MainActor (_ title: String, _ systemImage: String, _ help: String?, _ action: @escaping () -> Void) -> AnyView
    public var trafficButton: @MainActor (_ kind: LessonTrafficKind, _ showsGlyph: Bool, _ help: String, _ action: @escaping () -> Void) -> AnyView

    public init(
        gelCircle: @escaping @MainActor (_ isHovered: Bool) -> AnyView,
        gelButton: @escaping @MainActor (_ title: String, _ systemImage: String, _ help: String?, _ action: @escaping () -> Void) -> AnyView,
        trafficButton: @escaping @MainActor (_ kind: LessonTrafficKind, _ showsGlyph: Bool, _ help: String, _ action: @escaping () -> Void) -> AnyView
    ) {
        self.gelCircle = gelCircle
        self.gelButton = gelButton
        self.trafficButton = trafficButton
    }

    @MainActor
    public static let approximate = LessonChromeComponents(
        gelCircle: { _ in
            AnyView(
                Circle()
                    .fill(LinearGradient(colors: [Color(lessonHex: 0xFBFBFB), Color(lessonHex: 0xE4E4E4)], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1))
            )
        },
        gelButton: { title, systemImage, help, action in
            AnyView(
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(lessonHex: 0x626262))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: HelpiiDrawingSaveOffer.buttonCornerRadius, style: .continuous)
                                .fill(LinearGradient(colors: [Color(lessonHex: 0xFBFBFB), Color(lessonHex: 0xE4E4E4)], startPoint: .top, endPoint: .bottom))
                        )
                }
                .buttonStyle(.plain)
                .help(help ?? "")
            )
        },
        trafficButton: { kind, showsGlyph, help, action in
            AnyView(
                Button(action: action) {
                    Circle()
                        .fill(kind == .close ? Color(lessonHex: 0xFF736A) : Color(lessonHex: 0x19C332))
                        .frame(width: 12, height: 12)
                        .overlay {
                            if showsGlyph {
                                Image(systemName: kind == .close ? "xmark" : "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 7, weight: .bold))
                                    .foregroundStyle(.black.opacity(0.6))
                            }
                        }
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help(help)
            )
        }
    )
}

extension Color {
    /// sRGB from `0xRRGGBB`.
    init(lessonHex hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    init(lessonTint tint: LessonHeaderTint) {
        self.init(hue: tint.hue, saturation: tint.saturation, brightness: tint.brightness)
    }
}

/// Colours and sizes of the viewer that appear in more than one view.
enum DrawingWindowPalette {
    static let backdrop = Color(lessonHex: 0x04060C)
    /// `palette[5]`: the ink over the title bar.
    static let titleInk = Color(lessonHex: 0x2C1418)
    static let timeLabel = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.565, green: 0.576, blue: 0.627, alpha: 1)
                : NSColor(srgbRed: 0.353, green: 0.365, blue: 0.4, alpha: 1)
        }
    )
    static let titleBarStops = [Color(lessonHex: 0xD6D5D7), Color(lessonHex: 0xF0F0F0), Color(lessonHex: 0xD6D5D7)]
}
