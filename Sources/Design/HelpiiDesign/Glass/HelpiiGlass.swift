import AppKit
import Combine
import SwiftUI

/// An older Mac always has the black look and shows no switch.
///
/// The app shell calls `configure` at launch. Until then (and in every offline test) glass is off, so views draw as they always did.
@MainActor
public final class HelpiiGlass: ObservableObject {
    public static let shared = HelpiiGlass()

    /// Absent means on: a Mac that supports glass gets it without being asked.
    public static let defaultsKey = "HeyHelpiiGlassEffect"

    public nonisolated static var isSupportedOnThisMac: Bool {
        if #available(macOS 26.0, *) { true } else { false }
    }

    /// The rule: supported, and not switched off.
    public nonisolated static func resolve(isSupported: Bool, stored: Bool?) -> Bool { isSupported && (stored ?? true) }

    /// Glass is being drawn now.
    @Published public private(set) var isActive = false
    /// The Mac can draw glass, so the switch is offered.
    @Published public private(set) var isSupported = false
    /// The switch's position.
    @Published public private(set) var isEnabled = true

    private var defaults: UserDefaults?

    /// Whether the app's own switch (`shared`) is drawing glass now, for colours that are resolved outside a view: the dim text
    /// colours are brighter on glass (`HomeSpaceDynamicToken.glassDark`). Only `shared` sets it, so a switch made in a test
    /// changes nothing.
    public nonisolated(unsafe) private(set) static var isDrawnNow = false

    public init() {}

    public func configure(defaults: UserDefaults, isSupported: Bool = HelpiiGlass.isSupportedOnThisMac) {
        self.defaults = defaults
        self.isSupported = isSupported
        let stored = defaults.object(forKey: Self.defaultsKey) as? Bool
        isEnabled = stored ?? true
        isActive = Self.resolve(isSupported: isSupported, stored: stored)
        if self === HelpiiGlass.shared { Self.isDrawnNow = isActive }
    }

    public func setEnabled(_ on: Bool) {
        defaults?.set(on, forKey: Self.defaultsKey)
        isEnabled = on
        isActive = Self.resolve(isSupported: isSupported, stored: on)
        if self === HelpiiGlass.shared { Self.isDrawnNow = isActive }
    }
}

/// A sheet of the system's glass that fills its frame, for the back of a window. Nothing on a Mac without it.
public struct HelpiiGlassSheet: NSViewRepresentable {
    public var cornerRadius: CGFloat
    /// Laid over the glass so light text stays readable on a bright desktop.
    public var tint: NSColor?

    public init(cornerRadius: CGFloat = 0, tint: NSColor? = nil) {
        self.cornerRadius = cornerRadius
        self.tint = tint
    }

    public func makeNSView(context: Context) -> NSView { HelpiiGlassSheet.makeView(cornerRadius: cornerRadius, tint: tint) }

    public func updateNSView(_ view: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
            glass.tintColor = tint
        }
    }

    /// The AppKit view itself, for a window's content view.
    public static func makeView(cornerRadius: CGFloat = 0, tint: NSColor? = nil) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.tintColor = tint
            return glass
        }
        return NSView()
    }
}

/// A surface colour that is solid in the black look and thinned to `glassOpacity` when glass is on, so the glass behind shows through.
public struct HelpiiGlassAwareFill: View {
    public var color: Color
    public var glassOpacity: Double
    @ObservedObject private var glass = HelpiiGlass.shared

    public init(_ color: Color, glassOpacity: Double) {
        self.color = color
        self.glassOpacity = glassOpacity
    }

    public var body: some View { color.opacity(glass.isActive ? glassOpacity : 1) }
}

public enum HelpiiGlassAwareColor {
    public static func value(_ plain: HelpiiColorValue, onGlass glass: HelpiiColorValue, glassIsDrawn: Bool) -> HelpiiColorValue {
        glassIsDrawn ? glass : plain
    }

    public static func color(_ plain: HelpiiColorValue, onGlass glass: HelpiiColorValue) -> Color {
        let plainColor = plain.nsColor
        let glassColor = glass.nsColor
        return Color(nsColor: NSColor(name: nil) { _ in HelpiiGlass.isDrawnNow ? glassColor : plainColor })
    }
}
