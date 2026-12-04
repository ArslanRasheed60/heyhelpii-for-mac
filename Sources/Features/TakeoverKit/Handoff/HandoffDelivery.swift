import CoreGraphics
import Foundation

/// A focused-or-focusable UI element in another app. `AXHandoffElement` is the real one.
public protocol HandoffUIElement: AnyObject {
    var role: String? { get }
    /// `AXFocused` can be read, so the element takes focus.
    var canReadFocusedAttribute: Bool { get }
    var parentElement: (any HandoffUIElement)? { get }
    var processIdentifier: Int32? { get }
    /// Element frame from `AXPosition` and `AXSize`, top-left origin.
    var axFrame: CGRect? { get }
    /// Asks the element to take focus.
    func requestFocus()
}

public enum HandoffTextInput {
    public static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    public static let maximumParentWalk = 6

    /// A text role, or any other element that can report focus.
    public static func accepts(_ element: any HandoffUIElement) -> Bool {
        guard let role = element.role else { return false }
        return textRoles.contains(role) || element.canReadFocusedAttribute
    }

    /// Walks up from the hit element to the nearest text input.
    public static func nearest(from element: any HandoffUIElement) -> (any HandoffUIElement)? {
        var current: (any HandoffUIElement)? = element
        for _ in 0..<maximumParentWalk {
            guard let candidate = current else { return nil }
            if accepts(candidate) { return candidate }
            current = candidate.parentElement
        }
        return nil
    }
}

/// A snapshot of the general pasteboard, opaque to the delivery flow.
public protocol HandoffPasteboardSnapshot: AnyObject {}

/// The system calls delivery makes, each one thin. `AppKitHandoffSystem` is the real one.
@MainActor
public protocol HandoffSystem: AnyObject {
    /// Writes images under the temp `helpii-handoff` folder as `handoff-<uuid>-<i>.<ext>`, returning paths.
    func writeImages(_ images: [HandoffPayloadImage]) throws -> [String]

    var frontmostProcessIdentifier: Int32? { get }
    func activate(processIdentifier: Int32) -> Bool

    func snapshotPasteboard() -> any HandoffPasteboardSnapshot
    /// Replaces the pasteboard with `text` and returns its new change count.
    func writePasteboard(text: String) -> Int
    var pasteboardChangeCount: Int { get }
    func restorePasteboard(_ snapshot: any HandoffPasteboardSnapshot)

    /// Clicks at an AppKit global point.
    func postRefocusClick(atAppKitPoint point: CGPoint)
    /// Cmd+V to `processIdentifier`. False when the events could not be built.
    func postPaste(toProcess processIdentifier: Int32) -> Bool
    /// Types through a single Unicode event pair at the session.
    func postTypedText(_ text: String) -> Bool
    /// Return, to the process or the front.
    func postReturn(toProcess processIdentifier: Int32, atFrontmost: Bool) -> Bool
}

/// Sends a payload into another app's text field.
@MainActor
public final class HandoffDelivery {
    public static let afterActivatePause: TimeInterval = 0.08
    public static let afterRefocusClickPause: TimeInterval = 0.18
    public static let beforeReturnPause: TimeInterval = 0.08
    public static let pasteboardRestoreDelay: TimeInterval = 0.6

    private let system: any HandoffSystem
    private let clock: any TakeoverClock

    public init(system: any HandoffSystem, clock: any TakeoverClock) {
        self.system = system
        self.clock = clock
    }

    public func deliver(
        payload: HandoffPayload, element: any HandoffUIElement, processIdentifier: Int32,
        targetAppDisplayName: String, targetAppBundleIdentifier: String?, attachPoint: CGPoint?
    ) async throws -> HandoffDeliveryResult {
        let strategy = HandoffDeliveryStrategy.strategy(forBundleIdentifier: targetAppBundleIdentifier)
        let paths = try system.writeImages(payload.images)
        let pasteText = HandoffPayloadText.pasted(comment: payload.commentText, paths: paths)
        let typedText = HandoffPayloadText.typed(comment: payload.commentText, paths: paths)

        let previousFrontmost = system.frontmostProcessIdentifier
        let snapshot = system.snapshotPasteboard()
        let changeCount = system.writePasteboard(text: pasteText)

        guard system.activate(processIdentifier: processIdentifier) else {
            system.restorePasteboard(snapshot)
            throw HandoffDeliveryError.targetActivationFailed
        }
        try? await clock.sleep(seconds: Self.afterActivatePause)

        element.requestFocus()
        if strategy == .frontmostTypeTextAndReturn {
            if let attachPoint { system.postRefocusClick(atAppKitPoint: attachPoint) }
            try? await clock.sleep(seconds: Self.afterRefocusClickPause)
        }

        let didSynthesize = await synthesize(strategy: strategy, processIdentifier: processIdentifier, typedText: typedText)

        if let previousFrontmost, previousFrontmost != processIdentifier {
            _ = system.activate(processIdentifier: previousFrontmost)
        }

        let clock = clock
        let system = system
        Task {
            try? await clock.sleep(seconds: Self.pasteboardRestoreDelay)
            if system.pasteboardChangeCount == changeCount {
                system.restorePasteboard(snapshot)
            }
        }

        return HandoffDeliveryResult(
            writtenImageFilePaths: paths, didSynthesizeSubmitKeystroke: didSynthesize,
            deliveredToAppDisplayName: targetAppDisplayName)
    }

    private func synthesize(strategy: HandoffDeliveryStrategy, processIdentifier: Int32, typedText: String) async -> Bool {
        let entered: Bool
        switch strategy {
        case .frontmostTypeTextAndReturn: entered = system.postTypedText(typedText)
        case .pidTargetedPasteAndReturn: entered = system.postPaste(toProcess: processIdentifier)
        }
        guard entered else { return false }
        try? await clock.sleep(seconds: Self.beforeReturnPause)
        return system.postReturn(toProcess: processIdentifier, atFrontmost: strategy == .frontmostTypeTextAndReturn)
    }
}
