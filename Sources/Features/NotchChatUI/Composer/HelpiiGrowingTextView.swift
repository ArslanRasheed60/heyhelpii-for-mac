import AppKit
import HelpiiDesign
import SwiftUI

/// AppKit text view in a scroll view. Used by the chat composer.
public struct HelpiiGrowingTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var font: NSFont
    var textColor: NSColor
    var maximumLines: Int
    var onSubmit: () -> Void
    var onEscape: (() -> Void)?
    /// The text view moved into or out of a window: the composer's host window reader (`NotchHeyHelpiiHostWindowReader`).
    var onWindowChange: ((NSTextView, NSWindow?) -> Void)?

    public init(text: Binding<String>, isFocused: Binding<Bool>, font: NSFont, textColor: NSColor, maximumLines: Int, onSubmit: @escaping () -> Void,
                onEscape: (() -> Void)? = nil, onWindowChange: ((NSTextView, NSWindow?) -> Void)? = nil) {
        _text = text
        _isFocused = isFocused
        self.font = font
        self.textColor = textColor
        self.maximumLines = maximumLines
        self.onSubmit = onSubmit
        self.onEscape = onEscape
        self.onWindowChange = onWindowChange
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none  // Raw value 1.
        let view = ComposerTextView()
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.font = font
        view.textColor = textColor
        view.insertionPointColor = textColor
        view.string = text
        scroll.documentView = view
        context.coordinator.textView = view
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = context.coordinator.textView else { return }
        view.font = font
        view.textColor = textColor
        view.insertionPointColor = textColor
        if !view.hasMarkedText(), view.string != text { view.string = text }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 200
        let fit = context.coordinator.measure(text: text, width: width, font: font, maximumLines: maximumLines)
        context.coordinator.isScrollingContent = fit.isClamped
        return CGSize(width: width, height: fit.height)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: HelpiiGrowingTextView
        weak var textView: ComposerTextView?
        var isScrollingContent = false
        var reportedFocus: Bool?
        private let measuringStorage = NSTextStorage()
        private let measuringLayoutManager = NSLayoutManager()
        private let measuringContainer = NSTextContainer()

        init(_ parent: HelpiiGrowingTextView) {
            self.parent = parent
            measuringContainer.lineFragmentPadding = 0
            measuringLayoutManager.addTextContainer(measuringContainer)
            measuringStorage.addLayoutManager(measuringLayoutManager)
        }

        /// Height rounded to nearest, at least one line, at most `maximumLines`.
        func measure(text: String, width: CGFloat, font: NSFont, maximumLines: Int) -> (height: CGFloat, isClamped: Bool) {
            measuringContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude)
            measuringStorage.setAttributedString(NSAttributedString(string: text.isEmpty ? " " : text, attributes: [.font: font]))
            measuringLayoutManager.ensureLayout(for: measuringContainer)
            let used = measuringLayoutManager.usedRect(for: measuringContainer).height
            let line = measuringLayoutManager.defaultLineHeight(for: font)
            let maximum = line * CGFloat(maximumLines)
            return (min(max(used, line), maximum).rounded(), used > maximum)
        }

        public func textDidChange(_ notification: Notification) {
            guard let view = textView else { return }
            parent.text = view.string
            view.scrollRangeToVisible(view.selectedRange())
        }

        public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                let flags = NSApp?.currentEvent?.modifierFlags ?? []
                if flags.contains(.shift) || flags.contains(.option) {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.onSubmit()
                }
                return true
            case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape?()
                return parent.onEscape != nil
            default:
                return false
            }
        }

        func report(focus: Bool) {
            guard reportedFocus != focus else { return }
            reportedFocus = focus
            parent.isFocused = focus
        }
    }

    public final class ComposerTextView: NSTextView {
        weak var coordinator: Coordinator?

        public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        public override func paste(_ sender: Any?) { pasteAsPlainText(sender) }

        public override func becomeFirstResponder() -> Bool {
            let result = super.becomeFirstResponder()
            if result { coordinator?.report(focus: true) }
            return result
        }

        public override func resignFirstResponder() -> Bool {
            let result = super.resignFirstResponder()
            if result { coordinator?.report(focus: false) }
            return result
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.parent.onWindowChange?(self, window)
        }
    }
}
