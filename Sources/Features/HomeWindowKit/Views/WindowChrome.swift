import AppKit
import HelpiiDesign
import SwiftUI

/// Spacing 0, glyphs on group hover, dimmed when the control state is inactive.
struct HeyHelpiiWindowTrafficLights: View {
    var isFullScreen: Bool
    var close: () -> Void
    var miniaturize: () -> Void
    var toggleFullScreen: () -> Void

    @Environment(\.controlActiveState) private var controlActiveState
    @ViewState private var isHovered = false

    var body: some View {
        let dimmed = controlActiveState == .inactive
        HStack(spacing: 0) {
            HelpiiWindowTrafficButton(kind: .close, showsGlyph: isHovered, help: HeyHelpiiWindowCopy.close, isDimmed: dimmed, action: close)
            HelpiiWindowTrafficButton(kind: .minimize, showsGlyph: isHovered, help: HeyHelpiiWindowCopy.minimize, isDimmed: dimmed, action: miniaturize)
            HelpiiWindowTrafficButton(
                kind: isFullScreen ? .exitFullScreen : .fullScreen,
                showsGlyph: isHovered,
                help: isFullScreen ? HeyHelpiiWindowCopy.exitFullScreen : HeyHelpiiWindowCopy.enterFullScreen,
                isDimmed: dimmed,
                action: toggleFullScreen
            )
        }
        .onHover { isHovered = $0 }
    }
}

struct HeyHelpiiWindowHeaderButton: View {
    static let defaultHoverForeground = 0.85

    var systemImageName: String
    var help: String
    var action: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImageName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(WindowInk.primary.opacity(isHovered ? Self.defaultHoverForeground : 0.6))
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(WindowInk.hairline.opacity(isHovered ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpacePointerModifier())
        .help(help)
        .accessibilityLabel(help)
        .onHover { isHovered = $0 }
    }
}

struct HeyHelpiiWindowBackChip: View {
    var action: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.left").font(.system(size: 10.5, weight: .bold))
                Text(HeyHelpiiWindowCopy.back).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(WindowInk.primary.opacity(0.78))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(WindowInk.hairline.opacity(isHovered ? 0.08 : 0)))
            .overlay(Capsule().stroke(WindowInk.hairline.opacity(0.1), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpacePointerModifier())
        .help(HeyHelpiiWindowCopy.backToChats)
        .accessibilityLabel(HeyHelpiiWindowCopy.backToChats)
        .onHover { isHovered = $0 }
    }
}

struct HeyHelpiiWindowColumnResizeHandle: View {
    @ObservedObject var model: HeyHelpiiWindowModel
    var windowWidth: CGFloat

    @ViewState private var isHovered = false
    @ViewState private var dragStartWidth: CGFloat?
    @ViewState private var cursorPushed = false

    var body: some View {
        Capsule()
            .fill(WindowInk.primary.opacity(isHovered ? 0.3 : 0))
            .frame(width: 3, height: 44)
            .frame(width: 12)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .help(HeyHelpiiWindowCopy.dragToResize)
            .onHover { hovering in
                isHovered = hovering
                if hovering { pushCursor() } else if dragStartWidth == nil { popCursor() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStartWidth ?? model.documentWidth
                        dragStartWidth = start
                        model.setDocumentWidth(proposed: start - value.translation.width, windowWidth: windowWidth)
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                        if !isHovered { popCursor() }
                        model.persistDocumentWidth()
                    }
            )
            .onDisappear { popCursor() }
    }

    private func pushCursor() {
        guard !cursorPushed else { return }
        NSCursor.resizeLeftRight.push()
        cursorPushed = true
    }

    private func popCursor() {
        guard cursorPushed else { return }
        NSCursor.pop()
        cursorPushed = false
    }
}

/// How the notch opens this window. Hover fill and scale were not captured.
public struct NotchExpandToWindowButton: View {
    static let defaultHoverScale: CGFloat = 1.06
    static let defaultRestingFill = 0.1
    static let defaultHoverFill = 0.18

    public var diameter: CGFloat
    public var action: () -> Void
    @ViewState private var isHovered = false

    public init(diameter: CGFloat, action: @escaping () -> Void) {
        self.diameter = diameter
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(isHovered ? 0.95 : 0.75))
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(Color.white.opacity(isHovered ? Self.defaultHoverFill : Self.defaultRestingFill)))
                .scaleEffect(isHovered ? Self.defaultHoverScale : 1)
                .animation(.easeOut(duration: 0.15), value: isHovered)
        }
        .buttonStyle(.plain)
        .help(HeyHelpiiWindowCopy.openInWindow)
        .accessibilityLabel(HeyHelpiiWindowCopy.openInWindow)
        .onHover { isHovered = $0 }
    }
}

/// `HeyHelpiiWindowDragView`: double click per `AppleActionOnDoubleClick`, otherwise window drag.
public final class HeyHelpiiWindowDragView: NSView {
    public override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2 else {
            window?.performDrag(with: event)
            return
        }
        switch HeyHelpiiWindowDoubleClickAction(defaultsValue: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) {
        case .miniaturize: window?.miniaturize(nil)
        case .toggleFullScreen: window?.toggleFullScreen(nil)
        case .zoom: window?.zoom(nil)
        }
    }
}

struct HeyHelpiiWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> HeyHelpiiWindowDragView { HeyHelpiiWindowDragView() }
    func updateNSView(_ nsView: HeyHelpiiWindowDragView, context: Context) {}
}
