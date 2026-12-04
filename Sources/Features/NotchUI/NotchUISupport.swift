import AppKit
import HelpiiDesign
import NotchCore
import SwiftUI

// Both dependencies define `DS` and `NotchAnimation`: curves and logic come from NotchCore, SwiftUI tokens from HelpiiDesign.
typealias Tokens = HelpiiDesign.DS
typealias CoreCurves = NotchCore.NotchAnimation
typealias Gel<S: Shape> = HelpiiDesign.HelpiiGelSurface<S>

extension NotchRGBA {
    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

extension NotchAnimationCurve {
    public var animation: Animation {
        switch self {
        case .spring(let response, let fraction): .spring(response: response, dampingFraction: fraction, blendDuration: 0)
        case .timing(let x1, let y1, let x2, let y2, let duration): .timingCurve(x1, y1, x2, y2, duration: duration)
        case .easeOut(let duration): .easeOut(duration: duration)
        case .linear(let duration): .linear(duration: duration)
        }
    }

    /// `CASpringAnimation.settlingDuration` for springs, the curve's own duration otherwise.
    public var settlingDuration: TimeInterval {
        switch self {
        case .spring:
            guard let p = springParameters else { return 0 }
            let spring = CASpringAnimation()
            spring.mass = p.mass
            spring.stiffness = p.stiffness
            spring.damping = p.damping
            spring.initialVelocity = 0
            return spring.settlingDuration
        case .timing(_, _, _, _, let duration), .easeOut(let duration), .linear(let duration):
            return duration
        }
    }

    /// Nil for curves the glow never bridges to.
    func caAnimation(keyPath: String) -> CAPropertyAnimation? {
        switch self {
        case .spring:
            guard let p = springParameters else { return nil }
            let spring = CASpringAnimation(keyPath: keyPath)
            spring.mass = p.mass
            spring.stiffness = p.stiffness
            spring.damping = p.damping
            spring.initialVelocity = 0
            spring.duration = spring.settlingDuration
            return spring
        case .timing(let x1, let y1, let x2, let y2, let duration):
            let basic = CABasicAnimation(keyPath: keyPath)
            basic.timingFunction = CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
            basic.duration = duration
            return basic
        case .easeOut, .linear:
            return nil
        }
    }
}

enum NotchLayerTransaction {
    static func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

/// `NSScreen` to the description NotchCore reads.
extension NotchScreenDescription {
    @MainActor
    public init?(screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let isScreen = (screen.deviceDescription[NSDeviceDescriptionKey("NSDeviceIsScreen")] as? String) == "YES"
        self.init(
            displayIdentifier: number.uint32Value,
            frame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea,
            isScreenDevice: isScreen,
            statusBarThickness: NSStatusBar.system.thickness
        )
    }
}

/// The `NotchTextMeasuring` NotchCore asks the app for, through AppKit.
public struct NotchAppKitTextMeasuring: NotchTextMeasuring {
    public init() {}

    private func font(_ font: NotchMeasuredFont) -> NSFont {
        .systemFont(ofSize: font.size, weight: font.weight == .semibold ? .semibold : .regular)
    }

    public func width(of text: String, font measured: NotchMeasuredFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font(measured)]).width
    }

    public func boundingHeight(of text: String, font measured: NotchMeasuredFont, constrainedToWidth width: CGFloat) -> CGFloat {
        (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font(measured)]
        ).height
    }

    public func defaultLineHeight(of measured: NotchMeasuredFont) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: font(measured))
    }

    public func metrics(of measured: NotchMeasuredFont) -> NotchFontMetrics {
        let f = font(measured)
        return NotchFontMetrics(ascender: f.ascender, descender: f.descender, leading: f.leading)
    }
}
