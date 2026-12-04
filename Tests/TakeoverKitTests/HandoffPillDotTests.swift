import AppKit
import HelpiiDesign
import SwiftUI
import Testing
@testable import TakeoverKit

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

@MainActor @Suite(.serialized) struct HandoffPillDotTests {
    /// The pill hosts the ping-pong loop with the dot's tracks, whatever the level.
    @Test func listeningPillHostsThePingPongDot() throws {
        let model = HandoffVoiceStopPillModel()
        model.level = 1
        let c = Color.black
        let theme = HandoffTheme(chipFill: c, chipStroke: c, pointerColor: c, textColor: c, barFill: c, barStroke: c, primaryButtonFill: c, secondaryButtonFill: c, pillFill: c, pillStroke: c)
        let hosts = hostedSubviews(HandoffVoiceStopPillView(model: model, theme: theme)).compactMap { $0 as? CoreAnimationPingPongHostView }
        #expect(hosts.count == 1)
        #expect(hosts.first?.bounds.size == CGSize(width: 8, height: 8))
    }
}
