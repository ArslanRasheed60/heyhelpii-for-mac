import AppKit
import HelpiiDesign
import Combine
import SwiftUI

/// One modifier key, drawn as a light key with a darker lip under it. Held down, it sinks onto the lip and takes
/// the person's colour.
public struct TutorialKeyCap: View {
    public enum CapSize: Sendable, CaseIterable {
        case regular, compact, mini

        public var side: CGFloat {
            switch self {
            case .regular: return 84
            case .compact: return 56
            case .mini: return 44
            }
        }

        var symbolFont: CGFloat { self == .regular ? 26 : self == .compact ? 18 : 14 }
        var nameFont: CGFloat { self == .regular ? 11 : 9 }
        var spacing: CGFloat { self == .regular ? 6 : 3 }
        public var radius: CGFloat { self == .mini ? 8 : 14 }
    }

    /// How far the cap sits above its lip, and so how far it travels when pressed.
    static let travel: CGFloat = 2.5
    static let faceTop = Color.white
    static let faceBottom = TourPalette.hex(0xD9DBE2)
    static let lip = TourPalette.hex(0x9A9DAA)
    static let legend = TourPalette.hex(0x1B1C20)

    public var symbol: String
    public var name: String
    public var isPressed: Bool
    public var accent: Color
    public var size: CapSize

    public init(symbol: String, name: String, isPressed: Bool, accent: Color, size: CapSize) {
        self.symbol = symbol
        self.name = name
        self.isPressed = isPressed
        self.accent = accent
        self.size = size
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        let ink = isPressed ? OnboardingStyle.ink(on: accent) : Self.legend
        VStack(spacing: size.spacing) {
            Text(symbol)
                .font(.system(size: size.symbolFont, weight: .semibold, design: .rounded))
                .foregroundStyle(ink)
            Text(name)
                .font(.system(size: size.nameFont, weight: .medium, design: .rounded))
                .foregroundStyle(ink.opacity(0.7))
        }
        .frame(width: size.side, height: size.side)
        .background {
            // The accent fades in over the light face, so the change animates instead of snapping.
            ZStack {
                shape.fill(LinearGradient(colors: [Self.faceTop, Self.faceBottom], startPoint: .top, endPoint: .bottom))
                shape.fill(accent).opacity(isPressed ? 1 : 0)
            }
        }
        .overlay(shape.strokeBorder(.white.opacity(isPressed ? 0.28 : 0.9), lineWidth: 1))
        .offset(y: isPressed ? Self.travel : 0)
        // The lip is a background, so it shows below the cap without adding to the cap's layout size.
        .background(shape.fill(Self.lip).offset(y: Self.travel).opacity(isPressed ? 0 : 1))
        .animation(.spring(response: 0.18, dampingFraction: 0.7), value: isPressed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) key\(isPressed ? ", pressed" : "")")
    }
}

/// The caps of a shortcut side by side, in the order the keys sit on a keyboard.
struct TutorialKeyCapRow: View {
    var keys: Set<TutorialModifierKey>
    var state: TutorialModifierKeyState
    var pulse = false
    var accent: Color
    var size: TutorialKeyCap.CapSize
    var spacing: CGFloat = 10

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(TutorialModifierKey.keycapOrder(for: keys), id: \.self) { key in
                TutorialKeyCap(symbol: key.symbol, name: key.name, isPressed: state.isPressed(key) || pulse, accent: accent, size: size)
            }
        }
    }
}

/// The microphone level meter: sixteen bars, each its own layer, lit from the middle outwards as the level rises.
public final class TutorialMicLevelMeterView: NSView {
    public private(set) var barLayers: [CALayer] = []
    private var appliedEffective = -1.0
    private var subscription: AnyCancellable?
    private var litColor: CGColor = NSColor.systemBlue.cgColor

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for _ in 0..<MicMeterGeometry.barCount {
            let bar = CALayer()
            bar.bounds = CGRect(x: 0, y: 0, width: MicMeterGeometry.barWidth, height: MicMeterGeometry.idleBarHeight)
            bar.cornerRadius = MicMeterGeometry.cornerRadius
            layer?.addSublayer(bar)
            barLayers.append(bar)
        }
        apply(effective: 0)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    public override var intrinsicContentSize: NSSize { NSSize(width: MicMeterGeometry.totalWidth, height: MicMeterGeometry.height) }

    public func bind(levels: AnyPublisher<Double, Never>, litColor: CGColor) {
        self.litColor = litColor
        subscription = levels.receive(on: DispatchQueue.main).sink { [weak self] in self?.update(level: $0) }
    }

    public func update(level: Double) {
        let effective = MicMeterGeometry.effectiveLevel(level)
        guard abs(effective - appliedEffective) > MicMeterGeometry.redrawThreshold else { return }
        apply(effective: effective)
    }

    private func apply(effective: Double) {
        appliedEffective = effective
        let unlit = NSColor(white: 1, alpha: MicMeterGeometry.unlitAlpha).cgColor
        CATransaction.begin()
        CATransaction.setAnimationDuration(MicMeterGeometry.transactionDuration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (i, layer) in barLayers.enumerated() {
            let bar = MicMeterGeometry.bar(index: i, effective: effective)
            layer.position = bar.center
            layer.bounds.size.height = bar.height
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.backgroundColor = bar.isLit ? litColor : unlit
            CATransaction.commit()
        }
        CATransaction.commit()
    }
}

struct TutorialMicLevelLayerMeter: NSViewRepresentable {
    var levels: AnyPublisher<Double, Never>
    var litColor: CGColor

    func makeNSView(context: Context) -> TutorialMicLevelMeterView {
        let view = TutorialMicLevelMeterView(frame: CGRect(x: 0, y: 0, width: MicMeterGeometry.totalWidth, height: MicMeterGeometry.height))
        view.bind(levels: levels, litColor: litColor)
        return view
    }

    func updateNSView(_ view: TutorialMicLevelMeterView, context: Context) {}
}

/// Fades and lifts its content in after a delay, so the parts of a page arrive one after another.
struct TutorialStaggeredReveal<Content: View>: View {
    var delaySeconds: Double
    @ViewBuilder var content: Content
    @ViewState private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : 8)
            .scaleEffect(revealed ? 1 : 0.97)
            .onAppear {
                if reduceMotion {
                    revealed = true
                } else {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85).delay(delaySeconds)) { revealed = true }
                }
            }
    }
}

/// The three coloured dots of a drawn window's title bar, 10 points each.
struct MockTrafficLights: View {
    var body: some View {
        HStack(spacing: 6) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { value in
                Circle().fill(TourPalette.hex(value)).frame(width: 10, height: 10)
            }
        }
    }
}

/// A small drawing for the circle-and-ask step: a window with a few lines of text and a picture, one line circled in
/// the person's colour the way they would circle something on their own screen.
struct CircleAndAskIllustration: View {
    var accent: Color

    static let size = CGSize(width: 300, height: 150)

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 0) {
            HStack { MockTrafficLights(); Spacer() }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(.white.opacity(0.07))
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 18) {
                    textLine(width: 148)
                    textLine(width: 104).overlay { ring }
                    textLine(width: 128)
                }
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.white.opacity(0.1))
                    .frame(width: 66, height: 60)
            }
            .padding(.horizontal, 22)
            .frame(maxHeight: .infinity)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(frame.fill(TourPalette.hex(0x1E1E1E)))
        .clipShape(frame)
        .overlay(frame.strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private func textLine(width: CGFloat) -> some View {
        Capsule().fill(.white.opacity(0.22)).frame(width: width, height: 8)
    }

    /// Wider than the line it goes round. It stops just short of closing and leans a little, so it looks drawn by hand.
    private var ring: some View {
        Ellipse()
            .trim(from: 0, to: 0.96)
            .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .frame(width: 132, height: 34)
            .rotationEffect(.degrees(-5))
    }
}
