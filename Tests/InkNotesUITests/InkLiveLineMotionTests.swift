import AppKit
import HelpiiDesign
import InkNotesKit
import SwiftUI
import Testing
@testable import InkNotesUI

@MainActor private func hostedSubviews(_ view: some View) -> [NSView] {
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

@MainActor @Suite(.serialized) struct InkLiveLineMotionTests {
    @Test func liveLineUsesBreathingText() {
        let line = InkLiveLine(kind: .read, text: "Reading", at: 0, shownAt: 0)
        #expect(hostedSubviews(InkLiveLineView(line: line)).contains { $0 is HelpiiBreathingTextView })
    }
}
