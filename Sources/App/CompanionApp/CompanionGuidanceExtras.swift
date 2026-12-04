import HelpiiModel
import CoreGraphics
import DrawingHost
import Foundation
import GuidanceKit
import AppCore

/// The control under a target, for `GuidedControlSnap`. Live: Accessibility hit test near the model's box, matching the label.
public protocol CompanionControlLookup: Sendable {
    /// Global AppKit rect of the control under `box` that the snap rules accept, or nil. The label is only for the log.
    func control(label: String?, near box: CGRect) async -> CGRect?
}

extension CompanionFeature {
    /// The wait answers "do more beats follow", so it runs only while that is open, for at most 8 s.
    func beatKnowsItsPlace(_ index: Int) -> Bool {
        driver.state.finished || index + 1 < driver.state.lines.count
    }

    func waitForBeat(_ index: Int, upTo seconds: TimeInterval) async {
        let sleeper = system.driverTime
        var waited = 0.0
        while waited < seconds, !Task.isCancelled, !beatKnowsItsPlace(index) {
            await sleeper.sleep(0.04)
            waited += 0.04
        }
    }

    /// Model box snapped to the control the label names. A missing control keeps the model's box. The lookup works in
    /// global AppKit points, so the box goes out through `mapping` and the control's frame comes back through its
    /// inverse: both sides stay in model (screenshot pixel) units, which the target's own mapping then places on
    /// screen.
    func snapped(box: CGRect, label: String?, mapping: GuidedCoordinateMapping) async -> (box: CGRect, log: String?) {
        // Any box target snaps, named or not; one under 6 points is left for the point.
        guard let lookup = system.controlLookup, let onScreen = mapping.boxRect(box) else { return (box, nil) }
        let started = system.uptime()
        let control = await lookup.control(label: label, near: onScreen).map(mapping.modelRect)
        let result = GuidedControlSnap.resolve(
            label: label ?? GuidanceConstants.logLabelFallback, modelBox: box, control: control, lookupMilliseconds: Int((system.uptime() - started) * 1000))
        return (result.box, result.logLine)
    }

    /// Display configuration changed: clear guidance, and re-route flights.
    public func displayConfigurationChanged() {
        clearGuidance(reason: "display configuration changed")
    }

    /// Guided narration brackets each voiced drawing.
    func noteGuidedNarration(active: Bool) {
        guidance.setNarration(active: active, foregroundBundleIdentifier: active ? system.frontmostApplication().bundleID : nil)
    }
}
