import Foundation

public enum WindowSharing: Equatable, Sendable { case none, readOnly }

/// The policy's view of a window. `NSWindow` conforms in `Live/LiveWindowPolicy.swift`.
@MainActor
public protocol CapturePolicyWindow: AnyObject {
    var captureWindowNumber: Int { get }
    var captureSharing: WindowSharing { get set }
}

/// Weak sets A (own-capture exclusion), B (always shareable), C (temporary exclusion) and one global bool.
@MainActor
public final class WindowCapturePolicy {
    public enum Role: Int, Sendable { case ambientChrome = 0, cursorChromeHiddenFromOwnCapture = 1, standalonePanel = 2 }

    /// Assign at panel creation.
    public enum Panel: CaseIterable, Sendable {
        case notch, placeDetail
        case overlay, detachedCursorClick, edgeShelf, drawingSaveOffer, takeover, launchFlight, drawingEngineClickThrough,
             handoffIndicator, handoffVoiceStop, handoffRegionSelect, introHatchFlight, permissionGuide, responseCard, screenAnnotation
        case dictationAnnouncement, preSignInIntro, onboardingTutorial, powerUp

        public var role: Role {
            switch self {
            case .notch, .placeDetail: return .ambientChrome
            case .dictationAnnouncement, .preSignInIntro, .onboardingTutorial, .powerUp:
                return .standalonePanel
            default: return .cursorChromeHiddenFromOwnCapture
            }
        }
    }

    private let excluded = NSHashTable<AnyObject>.weakObjects()
    private let shareable = NSHashTable<AnyObject>.weakObjects()
    private let temporaryExcluded = NSHashTable<AnyObject>.weakObjects()
    public private(set) var showInRecordings = false
    private let allWindows: @MainActor () -> [CapturePolicyWindow]

    public init(allWindows: @escaping @MainActor () -> [CapturePolicyWindow]) { self.allWindows = allWindows }

    public func assign(_ window: CapturePolicyWindow, role: Role) {
        switch role {
        case .ambientChrome: excluded.remove(window); shareable.remove(window)
        case .cursorChromeHiddenFromOwnCapture: excluded.add(window); shareable.remove(window)
        case .standalonePanel: shareable.add(window); excluded.remove(window)
        }
        apply(window)
    }

    public func apply(_ window: CapturePolicyWindow) {
        window.captureSharing = shareable.contains(window) || showInRecordings ? .readOnly : .none
    }

    public func setShowInRecordings(_ value: Bool) {
        showInRecordings = value
        reapplyToAllWindows()
    }

    public func reapplyToAllWindows() { allWindows().forEach(apply) }

    public func setTemporarilyExcluded(_ window: CapturePolicyWindow, _ excludedNow: Bool) {
        if excludedNow { temporaryExcluded.add(window) } else { temporaryExcluded.remove(window) }
    }

    /// `windowNumber` of A ∪ C.
    public var ownCaptureExclusionIDs: Set<UInt32> {
        var ids = Set<UInt32>()
        for table in [excluded, temporaryExcluded] {
            for case let window as CapturePolicyWindow in table.allObjects {
                ids.insert(UInt32(truncatingIfNeeded: window.captureWindowNumber))
            }
        }
        return ids
    }
}
