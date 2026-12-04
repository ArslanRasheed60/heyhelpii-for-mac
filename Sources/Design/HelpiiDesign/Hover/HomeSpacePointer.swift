import AppKit
import Foundation
import SwiftUI

/// Which cursor the hovered gel and HomeSpace controls ask for. Controls register by ID, so moving the pointer between
/// two adjacent controls never drops to the arrow in between.
public struct HomeSpacePointerCursorState: Sendable {
    public enum Cursor: Sendable { case pointingHand, arrow }

    private var activeControls = Set<UUID>()

    public init() {}

    public mutating func update(active: Bool, controlID: UUID) -> Cursor {
        if active {
            activeControls.insert(controlID)
        } else {
            activeControls.remove(controlID)
        }
        return activeControls.isEmpty ? .arrow : .pointingHand
    }
}

@MainActor
enum HomeSpacePointerCursor {
    private static var state = HomeSpacePointerCursorState()

    static func update(active: Bool, controlID: UUID) {
        switch state.update(active: active, controlID: controlID) {
        case .pointingHand: NSCursor.pointingHand.set()
        case .arrow: NSCursor.arrow.set()
        }
    }
}

/// Publishes hover to a binding and shows the pointing hand while hovered and enabled.
public struct HomeSpaceHoverPointerModifier: ViewModifier {
    @Binding var isHovered: Bool
    var isEnabled: Bool

    @ViewState private var controlID = UUID()

    public init(isHovered: Binding<Bool>, isEnabled: Bool = true) {
        _isHovered = isHovered
        self.isEnabled = isEnabled
    }

    public func body(content: Content) -> some View {
        content
            .onHover { hovering in
                isHovered = hovering
                HomeSpacePointerCursor.update(active: hovering && isEnabled, controlID: controlID)
            }
            .onChange(of: isEnabled) { _, enabled in
                HomeSpacePointerCursor.update(active: enabled && isHovered, controlID: controlID)
            }
            .onDisappear {
                HomeSpacePointerCursor.update(active: false, controlID: controlID)
            }
    }
}

/// The same pointer behavior without a hover binding.
public struct HomeSpacePointerModifier: ViewModifier {
    var isEnabled: Bool

    @ViewState private var controlID = UUID()

    public init(isEnabled: Bool = true) {
        self.isEnabled = isEnabled
    }

    public func body(content: Content) -> some View {
        content
            .onHover { hovering in
                HomeSpacePointerCursor.update(active: hovering && isEnabled, controlID: controlID)
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled {
                    HomeSpacePointerCursor.update(active: false, controlID: controlID)
                }
            }
            .onDisappear {
                HomeSpacePointerCursor.update(active: false, controlID: controlID)
            }
    }
}

extension View {
    /// Adds a pointing-hand cursor rect over the view.
    public func pointerCursor(_ isEnabled: Bool = true) -> some View {
        overlay {
            if isEnabled {
                HelpiiCursorRectView(cursor: .pointingHand)
            }
        }
    }

    /// Adds an I-beam cursor rect over the view (`IBeamCursorView`).
    public func iBeamCursor() -> some View {
        overlay { HelpiiCursorRectView(cursor: .iBeam) }
    }

    /// An AppKit tooltip over the view.
    public func nativeTooltip(_ tooltip: String) -> some View {
        overlay { HelpiiNativeTooltipView(tooltip: tooltip) }
    }
}

private struct HelpiiCursorRectView: NSViewRepresentable {
    let cursor: NSCursor

    func makeNSView(context: Context) -> HelpiiCursorRectNSView {
        HelpiiCursorRectNSView(cursor: cursor)
    }

    func updateNSView(_ view: HelpiiCursorRectNSView, context: Context) {
        view.window?.invalidateCursorRects(for: view)
    }
}

/// Clicks must reach the SwiftUI control underneath, so the view is transparent to hit testing. Cursor rects do not
/// depend on it.
final class HelpiiCursorRectNSView: NSView {
    private let cursor: NSCursor

    init(cursor: NSCursor) {
        self.cursor = cursor
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: cursor)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private struct HelpiiNativeTooltipView: NSViewRepresentable {
    let tooltip: String

    func makeNSView(context: Context) -> HelpiiTooltipNSView {
        let view = HelpiiTooltipNSView()
        view.toolTip = tooltip
        return view
    }

    func updateNSView(_ view: HelpiiTooltipNSView, context: Context) {
        view.toolTip = tooltip
    }
}

private final class HelpiiTooltipNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
