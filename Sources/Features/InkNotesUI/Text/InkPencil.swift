import AppKit
import SwiftUI

/// The pencil at rest beside a note that is working.
struct InkRestingPencil: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isTapping = false

    var body: some View {
        if reduceMotion {
            Image(systemName: "pencil")
                .font(.system(size: 22))
                .offset(y: 6)
        } else {
            InkPencilLayers(isTapping: isTapping)
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
        }
    }
}

struct InkPencilLayers: NSViewRepresentable {
    var isTapping: Bool

    func makeNSView(context: Context) -> InkPencilLayerView {
        let view = InkPencilLayerView()
        view.motion = isTapping ? .tapping : .resting
        return view
    }

    func updateNSView(_ view: InkPencilLayerView, context: Context) {
        view.motion = isTapping ? .tapping : .resting
    }
}

final class InkPencilLayerView: NSView {
    enum Motion { case resting, tapping }

    var motion: Motion = .resting {
        didSet {
            guard motion != oldValue else { return }
            installAnimations()
        }
    }

    private let pencilLayer = CALayer()
    private var dotLayers: [CALayer] = []

    // Dots 2.8 to 5.5 radius.
    private static let dotRadii: [CGFloat] = [2.8, 3.4, 4.0, 4.6, 5.5]
    private static let dotPeriod: CFTimeInterval = 2
    private static let dotStagger: CFTimeInterval = 0.22 / 0.9

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        let image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 22, weight: .regular))
        pencilLayer.contents = image
        pencilLayer.contentsGravity = .resizeAspect
        layer?.addSublayer(pencilLayer)
        for (index, radius) in Self.dotRadii.enumerated() {
            let dot = CALayer()
            dot.backgroundColor = NSColor(calibratedRed: 0.17, green: 0.15, blue: 0.13, alpha: 0.5).cgColor
            dot.cornerRadius = radius / 2
            dot.frame = CGRect(x: 4 + CGFloat(index) * 5, y: 2, width: radius, height: radius)
            dot.opacity = 0
            layer?.addSublayer(dot)
            dotLayers.append(dot)
        }
        installAnimations()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        pencilLayer.frame = CGRect(x: 6, y: 6, width: 22, height: 22)
    }

    private func installAnimations() {
        pencilLayer.removeAllAnimations()
        switch motion {
        case .resting:
            let rock = CABasicAnimation(keyPath: "transform.rotation.z")
            rock.fromValue = -0.05
            rock.toValue = 0.05
            rock.duration = 1.6
            rock.autoreverses = true
            rock.repeatCount = .infinity
            pencilLayer.add(rock, forKey: "rock")
            let lift = CABasicAnimation(keyPath: "transform.translation.y")
            lift.fromValue = 0
            lift.toValue = 2.2
            lift.duration = 0.32
            lift.autoreverses = true
            lift.repeatCount = .infinity
            pencilLayer.add(lift, forKey: "lift")
        case .tapping:
            let taps = CAKeyframeAnimation(keyPath: "transform.translation.y")
            taps.values = [0, 2.2, 0, -2.2, 0]
            taps.keyTimes = [0, 0.125, 0.25, 0.375, 0.5]
            taps.duration = 2.4
            taps.beginTime = CACurrentMediaTime() + 2.4
            taps.repeatCount = .infinity
            pencilLayer.add(taps, forKey: "taps")
        }
        let base = CACurrentMediaTime()
        for (index, dot) in dotLayers.enumerated() {
            dot.removeAllAnimations()
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            let start = Double(index) / 12 * 1.2
            fade.values = [0, 0.55, 0]
            fade.keyTimes = [0, NSNumber(value: min(0.9, start + 0.2)), 1]
            fade.duration = Self.dotPeriod
            fade.repeatCount = .infinity
            fade.beginTime = base + Double(index) * Self.dotStagger
            dot.add(fade, forKey: "dot")
        }
    }

    /// `settle-fade` and `settle-drop`, 0.5 s, for when the pencil is put down.
    func settle() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.5
        fade.isRemovedOnCompletion = false
        fade.fillMode = .forwards
        layer?.add(fade, forKey: "settle-fade")
        let drop = CABasicAnimation(keyPath: "transform.translation.y")
        drop.toValue = -6
        drop.duration = 0.5
        drop.isRemovedOnCompletion = false
        drop.fillMode = .forwards
        layer?.add(drop, forKey: "settle-drop")
    }

    /// Animation keys now installed, so tests can read them.
    var animationKeys: [String] { pencilLayer.animationKeys() ?? [] }
}

/// Pen marks. `HelpiiInkTick`, `HelpiiInkBox`, `HelpiiInkCrossOut`, `HelpiiInkSquiggle`.
struct InkBox: View {
    var isChecked: Bool
    var color: Color
    var size: CGFloat = 14

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2.5)
                .stroke(color.opacity(0.6), lineWidth: 1.2)
                .frame(width: size, height: size)
            if isChecked { InkTick(color: color).frame(width: size + 2, height: size + 2) }
        }
        .frame(width: size + 4, height: size + 4)
    }
}

struct InkTick: View {
    var color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: size.width * 0.18, y: size.height * 0.55))
            path.addQuadCurve(to: CGPoint(x: size.width * 0.42, y: size.height * 0.82), control: CGPoint(x: size.width * 0.3, y: size.height * 0.72))
            path.addQuadCurve(to: CGPoint(x: size.width * 0.9, y: size.height * 0.14), control: CGPoint(x: size.width * 0.6, y: size.height * 0.42))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
    }
}

struct InkCrossOut: View {
    var color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height * 0.56))
            path.addQuadCurve(to: CGPoint(x: size.width, y: size.height * 0.46), control: CGPoint(x: size.width / 2, y: size.height * 0.62))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
        .allowsHitTesting(false)
    }
}

/// Squiggle 100 wide, 0.5, 0.2..
struct InkSquiggle: View {
    var color: Color
    var width: CGFloat = 100

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height / 2))
            var x: CGFloat = 0
            while x < size.width {
                x += 2
                path.addLine(to: CGPoint(x: x, y: size.height / 2 + sin(x * 0.5) * size.height * 0.2))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
        .frame(width: width, height: 6)
    }
}
