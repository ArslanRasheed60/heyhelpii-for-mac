import Combine
import CoreGraphics
import Foundation

/// AX and app lookups for attaching. `AXHandoffAccessibility` is the real one.
@MainActor
public protocol HandoffAccessibilityProviding: AnyObject {
    /// The element under an AppKit global point. The AX y flip is the provider's job.
    func element(atAppKitPoint point: CGPoint) -> (any HandoffUIElement)?
    func application(processIdentifier: Int32) -> (name: String?, bundleIdentifier: String?)
    /// An AX frame in AppKit global coordinates.
    func appKitFrame(fromAXFrame frame: CGRect) -> CGRect
}

/// The chip next to the attached field.
@MainActor
public protocol HandoffIndicatorPresenting: AnyObject {
    func show(anchor: CGRect, appName: String, onDetach: @escaping @MainActor () -> Void)
    func hide()
    func pulse()
}

/// The dim overlay and drag on every screen.
@MainActor
public protocol HandoffRegionOverlayPresenting: AnyObject {
    func show(
        hideQueueOnly: Bool,
        onCaptured: @escaping @MainActor (_ rect: CGRect, _ png: Data, _ action: HandoffPostDragAction) -> Void,
        onCancelled: @escaping @MainActor () -> Void)
    func hide()
}

/// Handoff: attach to a text field in another app, gather region screenshots and a comment, paste them in and press
/// Return. A separate feature from driving: it never takes control.
@MainActor
public final class HandoffManager: ObservableObject {
    @Published public private(set) var isAttached = false
    @Published public private(set) var attachedAppDisplayName: String?
    @Published public private(set) var attachedAppBundleIdentifier: String?
    @Published public private(set) var queuedRegionScreenshots: [HandoffQueuedRegionScreenshot] = []
    @Published public private(set) var isDeliveringPayload = false

    /// The display name each time a payload lands.
    public let payloadDeliveredSubject = PassthroughSubject<String, Never>()

    public var onPayloadDelivered: (@MainActor (String) -> Void)?
    public var onDetached: (@MainActor () -> Void)?
    public var onPostDragActionRequested: (@MainActor (HandoffPostDragAction) -> Void)?

    private var attachedElement: (any HandoffUIElement)?
    public private(set) var attachedElementInitialFrame: CGRect?
    public private(set) var attachedProcessIdentifier: Int32?
    public private(set) var attachedClickPoint: CGPoint?

    private let accessibility: any HandoffAccessibilityProviding
    private let indicator: any HandoffIndicatorPresenting
    private let regionOverlay: any HandoffRegionOverlayPresenting
    private let delivery: HandoffDelivery
    private let analytics: (any TakeOverAnalyticsRecording)?
    private let log: @MainActor (String) -> Void

    public init(
        accessibility: any HandoffAccessibilityProviding, indicator: any HandoffIndicatorPresenting,
        regionOverlay: any HandoffRegionOverlayPresenting, delivery: HandoffDelivery,
        analytics: (any TakeOverAnalyticsRecording)? = nil, log: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.accessibility = accessibility
        self.indicator = indicator
        self.regionOverlay = regionOverlay
        self.delivery = delivery
        self.analytics = analytics
        self.log = log
    }

    // MARK: Gestures

    /// Option-click (`optionClickPublisher`): attach at the point, or detach when already attached.
    public func attachGesture(atAppKitPoint point: CGPoint) {
        if isAttached {
            detach()
            return
        }
        attach(atAppKitPoint: point)
    }

    /// Shift+Option tap (`shiftOptionTapPublisher`): the region overlay, only while attached.
    public func regionGesture(hideQueueOnly: Bool = false) {
        beginRegionSelect(hideQueueOnly: hideQueueOnly)
    }

    // MARK: Attach

    public func attach(atAppKitPoint point: CGPoint) {
        guard let hit = accessibility.element(atAppKitPoint: point),
            let element = HandoffTextInput.nearest(from: hit),
            let pid = element.processIdentifier
        else {
            detach()
            return
        }
        let application = accessibility.application(processIdentifier: pid)
        let name = application.name ?? HandoffCopy.targetAppFallback
        attachedElement = element
        attachedProcessIdentifier = pid
        attachedClickPoint = point
        attachedAppDisplayName = name
        attachedAppBundleIdentifier = application.bundleIdentifier
        isAttached = true
        attachedElementInitialFrame = element.axFrame.map(accessibility.appKitFrame(fromAXFrame:))
        log("Handoff attached to \(name) bundle=\(application.bundleIdentifier ?? HandoffCopy.unknownBundle) pid=\(pid)")
        analytics?.record(TakeOverAnalyticsEvent(action: "handoff_attached", properties: ["app": .string(name)]))
        indicator.show(anchor: CGRect(origin: point, size: CGSize(width: 1, height: 1)), appName: name) { [weak self] in
            self?.detach()
        }
    }

    public func detach() {
        let wasAttached = isAttached
        attachedElement = nil
        attachedProcessIdentifier = nil
        attachedClickPoint = nil
        attachedAppDisplayName = nil
        attachedAppBundleIdentifier = nil
        attachedElementInitialFrame = nil
        isAttached = false
        queuedRegionScreenshots = []
        indicator.hide()
        regionOverlay.hide()
        if wasAttached {
            analytics?.record(TakeOverAnalyticsEvent(action: "handoff_detached"))
        }
        onDetached?()
    }

    /// Re-shows the chip after a compatibility mode ended.
    public func reannounceAttachState() {
        guard isAttached, let name = attachedAppDisplayName, let point = attachedClickPoint else { return }
        indicator.show(anchor: CGRect(origin: point, size: CGSize(width: 1, height: 1)), appName: name) { [weak self] in
            self?.detach()
        }
    }

    /// Hides every Handoff surface for secure commerce or system capture compatibility.
    public func hideForCompatibility() {
        indicator.hide()
        regionOverlay.hide()
    }

    // MARK: Regions

    /// Runs only while attached.
    public func beginRegionSelect(hideQueueOnly: Bool = false) {
        guard isAttached else { return }
        regionOverlay.show(
            hideQueueOnly: hideQueueOnly,
            onCaptured: { [weak self] rect, png, action in
                self?.regionCaptured(rect: rect, png: png, action: action)
            },
            onCancelled: {})
    }

    private func regionCaptured(rect: CGRect, png: Data, action: HandoffPostDragAction) {
        queuedRegionScreenshots.append(HandoffQueuedRegionScreenshot(rectInAppKitGlobalCoords: rect, pngImageData: png))
        analytics?.record(TakeOverAnalyticsEvent(action: "handoff_rect_queued", properties: [
            "width": .number(rect.width), "height": .number(rect.height),
        ]))
        onPostDragActionRequested?(action)
    }

    // MARK: Delivery

    public var routesNextInputToTarget: Bool { isAttached }

    /// Sends the queue and a comment to the attached field. False when not attached or already delivering.
    @discardableResult
    public func deliver(commentText: String, source: HandoffCommentSource) async -> Bool {
        guard isAttached, !isDeliveringPayload, let element = attachedElement, let pid = attachedProcessIdentifier,
            let name = attachedAppDisplayName
        else { return false }
        isDeliveringPayload = true
        defer { isDeliveringPayload = false }

        let images = queuedRegionScreenshots.map { HandoffPayloadImage(imageData: $0.pngImageData) }
        do {
            let result = try await delivery.deliver(
                payload: HandoffPayload(images: images, commentText: commentText), element: element,
                processIdentifier: pid, targetAppDisplayName: name, targetAppBundleIdentifier: attachedAppBundleIdentifier,
                attachPoint: attachedClickPoint)
            queuedRegionScreenshots = []
            onPayloadDelivered?(result.deliveredToAppDisplayName)
            payloadDeliveredSubject.send(result.deliveredToAppDisplayName)
            analytics?.record(TakeOverAnalyticsEvent(action: "handoff_sent", properties: [
                "image_count": .number(Double(images.count)),
                "source": .string(source.rawValue),
                "did_synthesize": .bool(result.didSynthesizeSubmitKeystroke),
                "app": .string(result.deliveredToAppDisplayName),
            ]))
            indicator.pulse()
            return true
        } catch {
            log("Handoff delivery failed: \(error)")
            analytics?.record(TakeOverAnalyticsEvent(action: "handoff_delivery_failed", properties: ["error": .string("\(error)")]))
            return false
        }
    }
}
