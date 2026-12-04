import AppKit
import HelpiiDesign
import SwiftUI
import UniformTypeIdentifiers

/// The composer: a rounded input with fixed corner radius and bottom padding.
struct HeyHelpiiWindowComposer: View {
    static let defaultCornerRadius: CGFloat = 21
    static let defaultBottomPadding: CGFloat = 14
    static let maxWidth: CGFloat = 680

    var thread: HeyHelpiiWindowThreadContent
    @ObservedObject var model: HeyHelpiiWindowModel
    var talkKeyLabel: String?
    var now: () -> Date
    var actions: HeyHelpiiWindowActions
    var analytics: HeyHelpiiWindowAnalytics

    @ViewState private var text = ""
    @ViewState private var files: [String] = []
    @ViewState private var isFocused = false
    @ViewState private var textHeight: CGFloat = 18
    @ViewState private var isAttachHovered = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if let talkKeyLabel {
                HeyHelpiiWindowTalkChip(keyLabel: talkKeyLabel)
            }
            input
        }
        .frame(maxWidth: Self.maxWidth)
        .padding(.top, 10)
        .padding(.bottom, Self.defaultBottomPadding)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .animation(HelpiiGelSpring.animation(response: 0.24), value: files)
        .onChange(of: model.droppedFilePaths) { _, paths in
            guard !paths.isEmpty else { return }
            for path in model.consumeDroppedFiles() where !files.contains(path) { files.append(path) }
        }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !files.isEmpty {
                HeyHelpiiAttachmentStrip(files: $files)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(HeyHelpiiWindowCopy.placeholder(name: thread.title))
                            .font(.system(size: 13))
                            .foregroundStyle(WindowInk.primary.opacity(0.4))
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                    HeyHelpiiComposerTextView(
                        text: $text,
                        height: $textHeight,
                        isFocused: $isFocused,
                        onSubmit: send
                    )
                    .frame(height: textHeight)
                }
                .padding(.vertical, 7)
                attachButton
                if Self.showsStop(thread) { stopButton }
                sendButton
            }
        }
        .padding(.vertical, 6)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Self.defaultCornerRadius).fill(HomeSpaceWindowTheme.receivedBubble))
        .overlay(
            RoundedRectangle(cornerRadius: Self.defaultCornerRadius)
                .stroke(WindowInk.primary.opacity(isFocused ? 0.22 : 0.12), lineWidth: 1)
        )
    }

    private var attachButton: some View {
        Button {
            actions.pickFiles { picked in
                for path in picked where !files.contains(path) { files.append(path) }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(WindowInk.primary.opacity(0.7))
                .frame(width: 30, height: 30)
                .background(Circle().fill(WindowInk.primary.opacity(isAttachHovered ? 0.08 : 0)))
        }
        .buttonStyle(.plain)
        .help(HeyHelpiiWindowCopy.attachFiles)
        .onHover { isAttachHovered = $0 }
    }

    private var sendButton: some View {
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty
        return Button(action: send) {
            Image(systemName: "arrow.up")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.85))
                .frame(width: 30, height: 30)
                .background(HelpiiGelSurface(shape: Circle(), appearance: .primaryBlue))
        }
        .buttonStyle(.plain)
        .disabled(isEmpty)
        .help(HeyHelpiiWindowCopy.send)
    }

    /// Typing still steers it.
    static func showsStop(_ thread: HeyHelpiiWindowThreadContent) -> Bool {
        guard thread.isBusy else { return false }
        if case .companion = thread.sendTarget { return false }
        return true
    }

    private var stopButton: some View {
        Button {
            analytics.record(action: "window_agent_stopped", properties: [:])
            actions.stopAgent(key: thread.key, target: thread.sendTarget)
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(WindowInk.primary.opacity(0.75))
                .frame(width: 30, height: 30)
                .background(Circle().fill(WindowInk.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(HeyHelpiiWindowCopy.stopTask)
    }

    private func send() {
        guard let plan = HeyHelpiiWindowSendPlan(rawText: text, files: files, target: thread.sendTarget, input: .typed) else { return }
        let date = now()
        model.appendPendingSent(HeyHelpiiWindowPendingSent(text: plan.text, files: plan.files, sentAt: date), forKey: thread.key, now: date)
        analytics.record(action: HeyHelpiiWindowAnalyticsAction.messageSent, properties: ["has_files": plan.files.isEmpty ? "false" : "true"])
        actions.send(plan, key: thread.key)
        text = ""
        files = []
    }
}

/// Holding is wired by `ShortcutsKit`; this chip is the visible label.
struct HeyHelpiiWindowTalkChip: View {
    var keyLabel: String

    var body: some View {
        Text(HeyHelpiiWindowCopy.talkChip(key: keyLabel))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.85))
            .shadow(color: .white.opacity(0.8), radius: 1, y: 1.5)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(HelpiiGelSurface(shape: Capsule(), appearance: .primaryBlue))
            .help(HeyHelpiiWindowCopy.talkHelp(key: keyLabel))
    }
}

struct HeyHelpiiAttachmentStrip: View {
    @Binding var files: [String]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(files, id: \.self) { path in
                    AttachmentThumbnail(path: path) {
                        files.removeAll { $0 == path }
                    }
                }
            }
        }
        .frame(height: 62)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
    }
}

struct AttachmentThumbnail: View {
    var path: String
    var remove: (() -> Void)?

    @ViewState private var isHovered = false

    var body: some View {
        ThumbnailImage(path: path, placeholderSymbolSize: 20)
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 11).fill(WindowInk.primary.opacity(0.12)))
            .overlay(alignment: .topTrailing) {
                if let remove, isHovered {
                    Button(action: remove) {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 13))
                    }
                    .buttonStyle(.plain)
                }
            }
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .help((path as NSString).lastPathComponent)
    }
}

/// Backed by `NSTextView`.
struct HeyHelpiiComposerTextView: NSViewRepresentable {
    static let defaultMaxHeight: CGFloat = 160

    @Binding var text: String
    @Binding var height: CGFloat
    @Binding var isFocused: Bool
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        let view = ComposerNSTextView()
        view.font = .systemFont(ofSize: 13)
        view.textColor = HomeSpaceWindowTheme.Token.primaryText.nsColor.withAlphaComponent(0.92)
        view.insertionPointColor = HomeSpaceWindowTheme.Token.primaryText.nsColor
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.delegate = context.coordinator
        view.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.parent.isFocused = focused
        }
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = nsView.documentView as? NSTextView else { return }
        if view.string != text { view.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: HeyHelpiiComposerTextView

        init(parent: HeyHelpiiComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
            if let manager = view.layoutManager, let container = view.textContainer {
                manager.ensureLayout(for: container)
                let used = ceil(manager.usedRect(for: container).height)
                parent.height = min(HeyHelpiiComposerTextView.defaultMaxHeight, max(18, used))
            }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) || flags.contains(.option) {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                parent.onSubmit()
            }
            return true
        }
    }
}

final class ComposerNSTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChange?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onFocusChange?(false) }
        return accepted
    }
}
