import AppKit
import SwiftUI

extension View {
    /// Keeps editable AppKit text views under this view legible in a forced-dark surface whatever the system appearance
    /// is. After each update it walks the window's views and restyles every editable field that touches this view's
    /// frame grown by 8 pt, plus the first responder.
    public func helpiiTextInputAppearance(foregroundColor: Color, insertionPointColor: Color) -> some View {
        background {
            HelpiiTextInputAppearanceView(foregroundColor: foregroundColor, insertionPointColor: insertionPointColor)
        }
    }
}

private struct HelpiiTextInputAppearanceView: NSViewRepresentable {
    let foregroundColor: Color
    let insertionPointColor: Color

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        scheduleApply(from: view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        scheduleApply(from: view)
    }

    /// The hop to the main queue lets the fields around the view install first.
    private func scheduleApply(from view: NSView) {
        let foreground = foregroundColor
        let insertion = insertionPointColor
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            HelpiiTextInputAppearanceApplier.apply(
                around: view,
                foreground: NSColor(foreground).usingColorSpace(.sRGB) ?? .labelColor,
                insertionPoint: NSColor(insertion).usingColorSpace(.sRGB)
            )
        }
    }
}

enum HelpiiTextInputAppearanceApplier {
    /// A nil insertion color falls back to the foreground.
    @MainActor
    static func apply(around view: NSView, foreground: NSColor, insertionPoint: NSColor?) {
        guard let window = view.window else { return }
        let rect = view.convert(view.bounds, to: nil).insetBy(dx: -8, dy: -8)
        let insertion = insertionPoint ?? foreground
        if let content = window.contentView {
            walk(content, intersecting: rect, foreground: foreground, insertionPoint: insertion)
        }
        if let responder = window.firstResponder as? NSTextView {
            style(responder, foreground: foreground, insertionPoint: insertion)
        }
    }

    /// A null rect matches everything. Subviews are visited whether or not the parent matched.
    @MainActor
    static func walk(_ view: NSView, intersecting rect: CGRect, foreground: NSColor, insertionPoint: NSColor) {
        let frame = view.convert(view.bounds, to: nil)
        if rect.isNull || rect.intersects(frame) {
            if let field = view as? NSTextField, field.isEditable {
                style(field, foreground: foreground, insertionPoint: insertionPoint)
            }
            if let textView = view as? NSTextView, textView.isEditable {
                style(textView, foreground: foreground, insertionPoint: insertionPoint)
            }
        }
        for subview in view.subviews {
            walk(subview, intersecting: rect, foreground: foreground, insertionPoint: insertionPoint)
        }
    }

    @MainActor
    private static func style(_ field: NSTextField, foreground: NSColor, insertionPoint: NSColor) {
        field.appearance = NSAppearance(named: .darkAqua)
        field.textColor = foreground
        if let editor = field.currentEditor() as? NSTextView {
            style(editor, foreground: foreground, insertionPoint: insertionPoint)
        }
    }

    @MainActor
    private static func style(_ textView: NSTextView, foreground: NSColor, insertionPoint: NSColor) {
        textView.appearance = NSAppearance(named: .darkAqua)
        textView.textColor = foreground
        textView.insertionPointColor = insertionPoint
        var selected = textView.selectedTextAttributes
        selected[.foregroundColor] = foreground
        textView.selectedTextAttributes = selected
    }
}
