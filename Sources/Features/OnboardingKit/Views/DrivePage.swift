import AppKit
import SwiftUI

/// An invisible marker behind one part of the mock list window. It reports where that part is on the screen under
/// its id, so the drive demo knows where to move the pointer and click.
struct OnboardingDriveTarget: NSViewRepresentable {
    var id: String
    var register: (String, CGRect) -> Void

    func makeNSView(context: Context) -> NSView { PassThrough() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            register(id, window.convertToScreen(view.convert(view.bounds, to: nil)))
        }
    }

    private final class PassThrough: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The screen rectangles of the mock list window's parts, by id.
@MainActor public final class OnboardingDriveTargets {
    public private(set) var rects: [String: CGRect] = [:]
    public init() {}
    public func register(_ id: String, _ rect: CGRect) { rects[id] = rect }
    public static let shared = OnboardingDriveTargets()
}

/// The drive step: what to hold and say, then a small list window the demo fills in and ticks off by itself.
struct OnboardingHelpiiDriveStepContent: View {
    @ObservedObject var demo: OnboardingDriveDemo
    var accent: Color
    var keys: Set<TutorialModifierKey>
    var modifiers: TutorialModifierKeyState

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 10) {
                HStack(spacing: 7) {
                    Text("Hold").font(.system(size: 11.5, weight: .medium)).foregroundStyle(OnboardingStyle.secondaryText)
                    TutorialKeyCapRow(keys: keys, state: modifiers, accent: accent, size: .mini, spacing: 7)
                    Text("and say").font(.system(size: 11.5, weight: .medium)).foregroundStyle(OnboardingStyle.secondaryText)
                }
                OnboardingSayCard(text: TourCopy.driveLine, accent: accent)
            }
            .opacity(demo.state == .driving ? 0 : 1)
            .animation(.easeOut(duration: 0.25), value: demo.state)
            mockWindow
            ZStack {
                Text(Self.status(demo.state))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(OnboardingStyle.secondaryText)
            }
            .frame(height: 14)
        }
    }

    /// The words under the list window: a prompt while idle, how to take over while driving, nothing otherwise.
    static func status(_ state: OnboardingDriveDemo.State) -> String {
        switch state {
        case .driving: return "driving… press esc to take it back"
        case .idle: return "waiting for you…"
        default: return ""
        }
    }

    private var mockWindow: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack { MockTrafficLights(); Spacer(); Color.clear.frame(width: 42, height: 1) }.padding(.horizontal, 10)
                Text("Your list").font(.system(size: 12, weight: .semibold)).foregroundStyle(.black.opacity(0.55))
            }
            .frame(height: 26)
            .background(Color(white: 0.92))
            VStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { row($0) }
            }
            .padding(10)
        }
        .frame(width: 340)
        .background(Color(white: 0.98))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.black.opacity(0.12)))
        .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: demo.checks[index] ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(demo.checks[index] ? accent : .black.opacity(0.3))
                .background(OnboardingDriveTarget(id: "row\(index).check", register: OnboardingDriveTargets.shared.register))
            ZStack(alignment: .leading) {
                if demo.rows[index].isEmpty {
                    Text("New item").font(.system(size: 14, weight: .medium)).foregroundStyle(.black.opacity(0.3))
                }
                Text(demo.rows[index])
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.black.opacity(demo.checks[index] ? 0.4 : 0.85))
                    .strikethrough(demo.checks[index], color: .black.opacity(0.4))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OnboardingDriveTarget(id: "row\(index).field", register: OnboardingDriveTargets.shared.register))
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.04)))
    }
}
