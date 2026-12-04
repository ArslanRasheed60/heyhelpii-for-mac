import AppKit
import HelpiiDesign
import SwiftUI

/// `Delete forever` red is exact.
public enum LocalEraseMetrics {
    public static let panelWidth: CGFloat = 440
    public static let panelHeight: CGFloat = 320
    public static let closeFrame: CGFloat = 22
    public static let closePressedScale: CGFloat = 1.08
    public static let deleteRed = HelpiiColorValue(red: 0xF2 / 255.0, green: 0x7D / 255.0, blue: 0x7D / 255.0)
    public static let styleMask: NSWindow.StyleMask = [.titled, .fullSizeContentView]
}

public struct LocalEraseFlowView: View {
    @ObservedObject private var model: LocalEraseFlowModel
    private let onClose: () -> Void
    @ViewState private var isCloseHovered = false

    public init(model: LocalEraseFlowModel, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
                .id(model.step)
                .transition(.opacity)
        }
        .padding(20)
        .frame(width: LocalEraseMetrics.panelWidth, alignment: .topLeading)
        .frame(minHeight: LocalEraseMetrics.panelHeight, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18).fill(HomeSpaceTheme.card))
        .overlay(alignment: .topTrailing) { closeButton.padding(14) }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: model.step)
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(HomeSpaceTheme.secondary)
                .frame(width: LocalEraseMetrics.closeFrame, height: LocalEraseMetrics.closeFrame)
                .scaleEffect(isCloseHovered ? LocalEraseMetrics.closePressedScale : 1)
        }
        .buttonStyle(.plain)
        .disabled(!model.canClose)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isCloseHovered))
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: isCloseHovered)
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .warning:
            title(LocalEraseCopy.warningTitle)
            body(LocalEraseCopy.warningBody)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                HelpiiGelButton(LocalEraseCopy.neverMind, appearance: .secondaryWhite, action: onClose)
                HelpiiGelButton(LocalEraseCopy.continue) { model.advance() }
            }
        case .confirm:
            title(LocalEraseCopy.confirmTitle)
            body(LocalEraseCopy.confirmBody)
            body(LocalEraseCopy.confirmNote)
            TextField("", text: $model.typedConfirmation, prompt: Text(LocalEraseCopy.confirmationWord))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(HomeSpaceTheme.ink.opacity(0.07)))
            if let error = model.errorText { SettingsText.errorLabel(error) }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                HelpiiGelButton(LocalEraseCopy.goBack, appearance: .secondaryWhite) { model.goBack() }
                HelpiiGelButton(LocalEraseCopy.deleteForever, tint: LocalEraseMetrics.deleteRed.color, isLoading: model.isWorking) {
                    Task { await model.deleteForever() }
                }
                .disabled(!model.canDelete)
                .opacity(model.canDelete ? 1 : 0.5)
            }
        case .done:
            title(LocalEraseCopy.doneTitle)
            body(LocalEraseCopy.doneBody)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(HomeSpaceTheme.primary)
            .padding(.trailing, 24)
    }

    private func body(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(HomeSpaceTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

final class LocalErasePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Owns the panel. The app calls `present`.
@MainActor
public final class LocalErasePanelController {
    private var panel: NSPanel?

    public init() {}

    static func makePanel() -> NSPanel {
        let panel = LocalErasePanel(
            contentRect: NSRect(x: 0, y: 0, width: LocalEraseMetrics.panelWidth, height: LocalEraseMetrics.panelHeight),
            styleMask: LocalEraseMetrics.styleMask,
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .normal
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isExcludedFromWindowsMenu = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isReleasedWhenClosed = false
        return panel
    }

    public func present(model: LocalEraseFlowModel) {
        let panel = panel ?? Self.makePanel()
        self.panel = panel
        panel.contentView = NSHostingView(rootView: LocalEraseFlowView(model: model) { [weak self] in self?.close() })
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    public func close() {
        panel?.orderOut(nil)
    }
}

@MainActor
public enum AgentFolderOpenPanel {
    public static func choose(_ configuration: AgentFolderPanelConfiguration) async -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = configuration.canChooseFiles
        panel.canChooseDirectories = configuration.canChooseDirectories
        panel.allowsMultipleSelection = configuration.allowsMultipleSelection
        panel.canCreateDirectories = configuration.canCreateDirectories
        panel.prompt = configuration.prompt
        panel.message = configuration.message
        panel.title = configuration.title
        if let path = configuration.directoryPath {
            panel.directoryURL = URL(fileURLWithPath: path)
        }
        let response = await panel.begin()
        return response == .OK ? panel.urls.first?.path : nil
    }
}
