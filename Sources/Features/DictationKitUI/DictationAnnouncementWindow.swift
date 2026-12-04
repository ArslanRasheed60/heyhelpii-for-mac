import AppKit
import DictationKit
import SwiftUI

// The CLT SDK also exports a same-named State macro whose plugin is bundled only with Xcode.
typealias ViewState<Value> = SwiftUI.State<Value>

/// `DictationAnnouncementPanel`: a normal-level panel that can become key and main.
private final class DictationAnnouncementPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
public final class DictationAnnouncementWindowController {
    public static let contentWidth: CGFloat = 440
    public static let initialContentHeight: CGFloat = 360

    private var panel: NSPanel?
    private var resizeObserver: (any NSObjectProtocol)?
    private var cancelRecording: (() -> Void)?

    public init() {}

    public var isPanelVisible: Bool { panel != nil }

    /// Parameters
    /// - accentChoice: the cursor color choice index, read by `DictationAnnouncementStyle.accent(forChoice:)`.
    /// - transparentPanesEnabled: `HelpiiTransparentPanesEnabled`, default true.
    public func show(model: DictationAnnouncementModel, accentChoice: Int, transparentPanesEnabled: Bool = true) {
        guard panel == nil else { return }
        cancelRecording = { [weak model] in model?.cancelChangingShortcut() }

        let hostingView = NSHostingView(rootView: DictationAnnouncementView(
            model: model,
            accentChoice: accentChoice,
            transparentPanesEnabled: transparentPanesEnabled,
            onDismiss: { [weak self] in self?.dismiss() }
        ))
        hostingView.frame = NSRect(x: 0, y: 0, width: Self.contentWidth, height: Self.initialContentHeight)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        let panel = DictationAnnouncementPanel(
            contentRect: hostingView.frame,
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = false
        panel.level = .normal
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isExcludedFromWindowsMenu = true
        panel.sharingType = .readOnly
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.contentView = hostingView

        Self.center(panel)
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak panel] _ in
            MainActor.assumeIsolated {
                if let panel { Self.center(panel) }
            }
        }

        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    public func dismiss() {
        cancelRecording?()
        cancelRecording = nil
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        resizeObserver = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    /// The screen under the mouse, else the panel's, main or first; centered in its visible frame.
    private static func center(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            panel.center()
            return
        }
        panel.setFrameOrigin(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.midY - panel.frame.height / 2))
    }
}

/// Values from "Layout values, Announcement window". Unknowns are marked; none of it has been compared on screen.
public enum DictationAnnouncementStyle {
    public static let cornerRadius: CGFloat = 14
    public static let transparentTint = 0.54
    public static let transparentBorder = 0.16
    public static let classicBorder = 0.1
    public static let borderWidth: CGFloat = 0.5
    public static let classicFill = Color(red: 0x19 / 255.0, green: 0x1A / 255.0, blue: 0x1F / 255.0)

    public static func accent(forChoice choice: Int) -> Color {
        let (red, green, blue) = accentComponents(forChoice: choice)
        return Color(red: red, green: green, blue: blue)
    }

    public static func accentComponents(forChoice choice: Int) -> (Double, Double, Double) {
        // One entry per cursor colour, in the order of the cursor's colour choices. An unknown index is the default blue.
        switch choice {
        case 0: (1.0, 0.298, 0.298)
        case 1: (0.2, 0.502, 1.0)
        case 2: (0.831, 0.627, 0.090)
        case 3: (0.149, 0.761, 0.506)
        case 4: (0.5569, 0.3608, 0.9686)
        case 5: (1.0, 0.3608, 0.6588)
        case 6: (1.0, 0.5412, 0.1686)
        case 7: (0.0784, 0.7216, 0.7686)
        case 8: (0.3451, 0.3373, 0.8392)
        case 9: (0.4314, 0.4314, 0.4510)
        default: (0.2, 0.502, 1.0)
        }
    }
}

struct DictationAnnouncementView: View {
    @ObservedObject var model: DictationAnnouncementModel
    let accentChoice: Int
    let transparentPanesEnabled: Bool
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var appeared = false
    @ViewState private var isHoveringClose = false

    private var accent: Color { DictationAnnouncementStyle.accent(forChoice: accentChoice) }

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            content
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.18), value: model.showsShortcutConflict)
        .background(panelBackground.ignoresSafeArea(.container, edges: .top))
        .overlay(alignment: .topTrailing) {
            closeButton.padding(10)
        }
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared ? 1 : 0.985)
        .offset(y: appeared ? 0 : 10)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.4, dampingFraction: 0.86)) {
                appeared = true
            }
        }
        .onDisappear {
            model.cancelChangingShortcut()
        }
    }

    @ViewBuilder
    private var content: some View {
        icon.padding(.bottom, 18)
        VStack(spacing: 8) {
            Text(DictationCopy.announcementTitle)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
            Text(DictationCopy.announcementBody)
                .font(.system(size: 13, weight: .medium))
                .lineSpacing(2)
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        configCard
            .frame(maxWidth: 340)
            .padding(.top, 22)
        if model.showsShortcutConflict {
            Text(DictationCopy.announcementConflict)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
                .padding(.top, 10)
        }
        gotItButton.padding(.top, 18)
    }

    private var icon: some View {
        ZStack(alignment: .bottomTrailing) {
            DictationIntroMark()
                .fill(accent)
                .frame(width: 48, height: 48)
                .shadow(color: accent.opacity(0.55), radius: 16)
                .shadow(color: accent.opacity(0.35), radius: 30)
                .frame(width: 66, height: 60)
            Image(systemName: "mic.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(accent)
                .frame(width: 24, height: 24)
                .background(Circle().fill(.white))
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                .offset(x: 9, y: 5)
        }
        .frame(width: 66, height: 60)
    }

    private var configCard: some View {
        VStack(spacing: 0) {
            shortcutRow
            languageRow
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(model.isRecordingShortcut ? 0.28 : 0.16), lineWidth: 0.5)
        )
    }

    private func rowLabel(symbol: String, title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 16)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
        }
        .foregroundStyle(.white)
    }

    private var shortcutRow: some View {
        HStack(spacing: 10) {
            rowLabel(symbol: "keyboard", title: DictationCopy.announcementShortcutRow)
            Spacer(minLength: 8)
            if let symbols = model.shortcutSymbols {
                HStack(spacing: 4) {
                    ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.vertical, 3)
                            .padding(.horizontal, 6)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(red: 0x40 / 255.0, green: 0x40 / 255.0, blue: 0x40 / 255.0)))
                    }
                }
            } else {
                Text(DictationCopy.announcementNotSet)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
            HStack(spacing: 6) {
                if model.isRecordingShortcut {
                    pill(DictationCopy.announcementCancel) { model.cancelChangingShortcut() }
                } else {
                    pill(DictationCopy.announcementChange) { model.beginChangingShortcut() }
                }
            }
        }
        .frame(height: 32)
        .animation(.easeOut(duration: 0.16), value: model.isRecordingShortcut)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(.white.opacity(0.08)))
                .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var languageRow: some View {
        HStack(spacing: 10) {
            rowLabel(symbol: "globe", title: DictationCopy.announcementLanguageRow)
            Spacer(minLength: 8)
            Menu {
                Button {
                    model.selectAutoDetect()
                } label: {
                    menuLabel(DictationCopy.announcementAutoDetect, isSelected: model.isAutoDetectEnabled)
                }
                Divider()
                ForEach(model.languages) { language in
                    Button {
                        model.selectLanguage(language.code)
                    } label: {
                        menuLabel(language.displayName, isSelected: !model.isAutoDetectEnabled && model.selectedLanguageCode == language.code)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(model.languageMenuTitle)
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(.white)
                .contentShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .frame(height: 32)
    }

    @ViewBuilder
    private func menuLabel(_ title: String, isSelected: Bool) -> some View {
        if isSelected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private var gotItButton: some View {
        Button(action: onDismiss) {
            Text(DictationCopy.announcementGotIt)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.vertical, 9)
                .frame(maxWidth: 320)
                .background(Capsule().fill(accent))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }

    private var closeButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(isHoveringClose ? 0.95 : 0.72))
                .frame(width: 22, height: 22)
                .background(Circle().fill(.white.opacity(isHoveringClose ? 0.16 : 0.08)))
                .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 0.5))
                .scaleEffect(isHoveringClose ? 1.08 : 1)
                .animation(.spring(response: 0.28, dampingFraction: 0.7), value: isHoveringClose)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(DictationCopy.announcementClose)
        .onHover { isHoveringClose = $0 }
    }

    @ViewBuilder
    private var panelBackground: some View {
        let shape = RoundedRectangle(cornerRadius: DictationAnnouncementStyle.cornerRadius, style: .continuous)
        if transparentPanesEnabled {
            ZStack {
                HUDVisualEffect()
                Color.black.opacity(DictationAnnouncementStyle.transparentTint)
            }
            .clipShape(shape)
            .overlay(shape.stroke(.white.opacity(DictationAnnouncementStyle.transparentBorder), lineWidth: DictationAnnouncementStyle.borderWidth))
        } else {
            shape.fill(DictationAnnouncementStyle.classicFill)
                .overlay(shape.stroke(.white.opacity(DictationAnnouncementStyle.classicBorder), lineWidth: DictationAnnouncementStyle.borderWidth))
        }
    }
}

/// `HelpiiIntroMark`, the accent element of the icon: an equilateral triangle pointing right with rounded corners.
struct DictationIntroMark: Shape {
    static let cornerRadiusFraction: CGFloat = 0.09

    static func vertices(in rect: CGRect) -> [CGPoint] {
        let side = min(rect.width, rect.height)
        let halfHeight = side * 3.0.squareRoot() / 4
        return [
            CGPoint(x: rect.midX + halfHeight, y: rect.midY),
            CGPoint(x: rect.midX - halfHeight, y: rect.midY - side / 2),
            CGPoint(x: rect.midX - halfHeight, y: rect.midY + side / 2),
        ]
    }

    func path(in rect: CGRect) -> Path {
        let points = Self.vertices(in: rect)
        let radius = min(rect.width, rect.height) * Self.cornerRadiusFraction
        var path = Path()
        path.move(to: CGPoint(x: (points[2].x + points[0].x) / 2, y: (points[2].y + points[0].y) / 2))
        for index in points.indices {
            path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % points.count], radius: radius)
        }
        path.closeSubpath()
        return path
    }
}

/// Material `hudWindow`, blending `behindWindow`.
private struct HUDVisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
