import AppKit
import SwiftUI

/// `Save drawing` when there's something to save, `Clear` always.
public struct HelpiiDrawingSaveOfferView: View {
    let saveTitle: String?
    let components: LessonChromeComponents
    let onSave: () -> Void
    let onClear: () -> Void

    public init(saveTitle: String?, components: LessonChromeComponents, onSave: @escaping () -> Void, onClear: @escaping () -> Void) {
        self.saveTitle = saveTitle
        self.components = components
        self.onSave = onSave
        self.onClear = onClear
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let saveTitle {
                components.gelButton(
                    HelpiiDrawingSaveOffer.saveTitleText,
                    HelpiiDrawingSaveOffer.saveSystemImage,
                    HelpiiDrawingSaveOffer.saveHelp(title: saveTitle),
                    onSave
                )
            }
            components.gelButton(
                HelpiiDrawingSaveOffer.clearTitleText,
                HelpiiDrawingSaveOffer.clearSystemImage,
                HelpiiDrawingSaveOffer.clearHelp,
                onClear
            )
        }
        .padding(10)
    }
}

/// The real panel. Not exercised by tests, which never open windows.
@MainActor
public final class AppKitSaveOfferPanelHost: LessonOfferPanelHosting {
    public static let fadeInDuration = 0.2
    public static let fadeOutDuration = 0.18
    public static let moveDuration = 0.22  // Ease in-out from

    private let components: LessonChromeComponents
    private let applyCapturePolicy: (NSPanel) -> Void
    private var panel: NSPanel?
    private var content: NSView?

    /// `applyCapturePolicy` is `HelpiiWindowCapturePolicy.apply(panel, role: cursorChromeHiddenFromOwnCapture)`, owned by the notch shell.
    public init(components: LessonChromeComponents, applyCapturePolicy: @escaping (NSPanel) -> Void = { _ in }) {
        self.components = components
        self.applyCapturePolicy = applyCapturePolicy
    }

    public var hasPanel: Bool { panel != nil }
    public var panelFrame: CGRect { panel?.frame ?? .zero }

    public func makeContent(saveTitle: String?, onSave: @escaping () -> Void, onClear: @escaping () -> Void) -> CGSize {
        let view = NSHostingView(rootView: HelpiiDrawingSaveOfferView(saveTitle: saveTitle, components: components, onSave: onSave, onClear: onClear))
        content = view
        return view.fittingSize
    }

    public func present(frame: CGRect) {
        let panel = NSPanel(
            contentRect: frame,
            styleMask: NSWindow.StyleMask(rawValue: LessonPanelStyle.styleMaskRawValue),
            backing: .buffered,
            defer: false
        )
        LessonPanelStyle.saveOffer.apply(to: panel)
        applyCapturePolicy(panel)
        content?.frame = CGRect(origin: .zero, size: frame.size)
        panel.contentView = content
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeInDuration
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }

    public func move(to frame: CGRect, animated: Bool) {
        guard let panel else { return }
        guard animated else {
            panel.setFrame(frame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.moveDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    public func fadeOut() {
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeOutDuration
            panel.animator().alphaValue = 0
        } completionHandler: {
            panel.orderOut(nil)
        }
    }

    public func orderOut() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// Reads `accessibilityDisplayShouldReduceMotion` for the offer and the print.
public enum LessonReduceMotion {
    public static let system: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}
