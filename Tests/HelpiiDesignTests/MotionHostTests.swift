import AppKit
import SwiftUI
import Testing
@testable import HelpiiDesign

@MainActor private func hostedSubviews(_ view: some View) -> [NSView] {
    // No window: only the tree is built, nothing is shown. The hosted representables are what the screen would use.
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    host.layoutSubtreeIfNeeded()
    var found: [NSView] = [], stack: [NSView] = [host]
    while let next = stack.popLast() {
        found.append(next)
        stack.append(contentsOf: next.subviews)
    }
    return found
}

private final class SeenScheme { var value: ColorScheme? }

private struct SchemeProbe: View {
    let seen: SeenScheme
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let _ = (seen.value = scheme)
        Color.clear
    }
}

@MainActor @Suite(.serialized) struct MotionHostTests {
    /// Fails if a host drops the environment for its hosted content.
    @Test func pingPongAndOrbitHostsCarryTheEnvironment() {
        let pingPong = SeenScheme(), orbit = SeenScheme()
        _ = hostedSubviews(
            VStack {
                CoreAnimationPingPongLoop(size: CGSize(width: 8, height: 8), tracks: CoreAnimationPingPongTrack.handoffDot) { SchemeProbe(seen: pingPong) }
                CoreAnimationOrbitLoop(size: CGSize(width: 58, height: 58), path: .skill(index: 0, count: 1, baseOffset: 0), isRunning: false) { SchemeProbe(seen: orbit) }
            }
            .environment(\.colorScheme, .dark))
        #expect(pingPong.value == .dark)
        #expect(orbit.value == .dark)
    }
}
