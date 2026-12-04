import AppKit
import SwiftUI

/// Namespace for the hidden panel preference.
public enum HelpiiPanelStylePreference {
    /// Read with `@AppStorage(transparentPanesKey) var enabled = defaultTransparentPanes`.
    public static let transparentPanesKey = "HelpiiTransparentPanesEnabled"
    /// Every reader passes true.
    public static let defaultTransparentPanes = true
}

/// Backing of the floating panels. The defaults match five of six call sites.
public struct HelpiiPanelBackground: View {
    public static let classicPanelFill = HelpiiColorValue(hex: "#191A1F")

    public var usesTransparentPanes: Bool
    public var cornerRadius: CGFloat
    public var classicFill: Color
    public var transparentTintOpacity: Double
    public var transparentBorderOpacity: Double
    public var classicBorderOpacity: Double
    public var borderLineWidth: CGFloat
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode

    public init(
        usesTransparentPanes: Bool,
        cornerRadius: CGFloat = 14,
        classicFill: Color = HelpiiPanelBackground.classicPanelFill.color,
        transparentTintOpacity: Double = 0.54,
        transparentBorderOpacity: Double = 0.16,
        classicBorderOpacity: Double = 0.1,
        borderLineWidth: CGFloat = 0.5,
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.usesTransparentPanes = usesTransparentPanes
        self.cornerRadius = cornerRadius
        self.classicFill = classicFill
        self.transparentTintOpacity = transparentTintOpacity
        self.transparentBorderOpacity = transparentBorderOpacity
        self.classicBorderOpacity = classicBorderOpacity
        self.borderLineWidth = borderLineWidth
        self.material = material
        self.blendingMode = blendingMode
    }

    /// The 380-wide panel in `PowerUpPanelWindow.swift`. Radius 16, tint 0.82.
    public static func powerUpWide(usesTransparentPanes: Bool) -> HelpiiPanelBackground {
        HelpiiPanelBackground(usesTransparentPanes: usesTransparentPanes, cornerRadius: 16, transparentTintOpacity: 0.82)
    }

    public var borderOpacity: Double {
        usesTransparentPanes ? transparentBorderOpacity : classicBorderOpacity
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if usesTransparentPanes {
                HelpiiVisualEffectBackground(material: material, blendingMode: blendingMode)
                Color.black.opacity(transparentTintOpacity)
            } else {
                classicFill
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(borderOpacity), lineWidth: borderLineWidth))
        .allowsHitTesting(false)
    }
}

/// Always active and dark.
public struct HelpiiVisualEffectBackground: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode

    public init(material: NSVisualEffectView.Material, blendingMode: NSVisualEffectView.BlendingMode) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NonHitTestingVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    public func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
    }
}

final class NonHitTestingVisualEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
