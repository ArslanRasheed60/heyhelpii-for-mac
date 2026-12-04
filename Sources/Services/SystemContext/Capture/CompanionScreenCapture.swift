import Foundation
import CoreGraphics

public struct CompanionScreenCapture: Equatable, Sendable {
    public var imageData: Data
    public var label: String
    public var isCursorScreen: Bool
    public var displayWidthInPoints: Int
    public var displayHeightInPoints: Int
    public var displayFrame: CGRect
    public var screenshotWidthInPixels: Int
    public var screenshotHeightInPixels: Int
}

public struct CaptureWindowInfo: Equatable, Sendable {
    public var windowID: UInt32
    public var bundleIdentifier: String?
    public init(windowID: UInt32, bundleIdentifier: String?) {
        self.windowID = windowID
        self.bundleIdentifier = bundleIdentifier
    }
}

public struct ShareableSnapshot {
    public var displays: [CaptureDisplayInfo]
    public var windows: [CaptureWindowInfo]
    /// The backend's own handle (`SCShareableContent` in the live one).
    public var native: AnyObject?
    public init(displays: [CaptureDisplayInfo], windows: [CaptureWindowInfo], native: AnyObject? = nil) {
        self.displays = displays
        self.windows = windows
        self.native = native
    }
}

public struct CaptureRequest: Equatable, Sendable {
    public var displayID: UInt32
    public var excludedWindowIDs: [UInt32]
    public var width: Int
    public var height: Int
    public var sourceRect: CGRect?
    public var showsCursor: Bool?
    public init(displayID: UInt32, excludedWindowIDs: [UInt32], width: Int, height: Int, sourceRect: CGRect? = nil, showsCursor: Bool? = nil) {
        self.displayID = displayID
        self.excludedWindowIDs = excludedWindowIDs
        self.width = width
        self.height = height
        self.sourceRect = sourceRect
        self.showsCursor = showsCursor
    }
}

public struct CapturedJPEG: Equatable, Sendable {
    /// Nil when the encoder returned nothing.
    public var data: Data?
    public var pixelWidth: Int
    public var pixelHeight: Int
    public init(data: Data?, pixelWidth: Int, pixelHeight: Int) {
        self.data = data
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public struct GrayFrame: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var bytes: [UInt8]
    public init(width: Int, height: Int, bytes: [UInt8]) {
        self.width = width
        self.height = height
        self.bytes = bytes
    }
}

/// ScreenCaptureKit behind a protocol. Live: `LiveScreenCaptureBackend`.
@MainActor
public protocol ScreenCaptureBackend: AnyObject {
    var mouseLocation: CGPoint { get }
    var ownBundleIdentifier: String? { get }
    func shareableContent() async throws -> ShareableSnapshot
    func captureJPEG(_ request: CaptureRequest, in content: ShareableSnapshot, quality: Double) async throws -> CapturedJPEG
    func captureGray(_ request: CaptureRequest, in content: ShareableSnapshot) async throws -> GrayFrame?
}

@MainActor
public final class CompanionScreenCaptureService {
    private let backend: ScreenCaptureBackend
    private let exclusionIDs: @MainActor () -> Set<UInt32>
    private let log: ContextLog

    public init(backend: ScreenCaptureBackend, exclusionIDs: @escaping @MainActor () -> Set<UInt32>,
                log: @escaping ContextLog = SystemContextLog.none) {
        self.backend = backend
        self.exclusionIDs = exclusionIDs
        self.log = log
    }

    /// Own windows in A ∪ C only: notch and standalone panels stay in the shot.
    private func excluded(_ content: ShareableSnapshot) -> [UInt32] {
        let ids = exclusionIDs()
        return content.windows.filter { $0.bundleIdentifier == backend.ownBundleIdentifier && ids.contains($0.windowID) }.map(\.windowID)
    }

    /// No preflight, no retries; one failure fails the whole call. A display that fails to encode is skipped.
    public func captureAll(highResolution: Bool) async throws -> [CompanionScreenCapture] {
        let content = try await backend.shareableContent()
        guard !content.displays.isEmpty else { throw CompanionCaptureError.noDisplay }
        let mouse = backend.mouseLocation
        let exclusions = excluded(content)
        var result: [CompanionScreenCapture] = []
        for (index, display) in CaptureGeometry.sorted(content.displays, mouse: mouse).enumerated() {
            let frame = display.captureFrame
            let isCursor = frame.contains(mouse)
            let size = CaptureGeometry.requestSize(highResolution: highResolution, frame: frame)
            let request = CaptureRequest(displayID: display.displayID, excludedWindowIDs: exclusions, width: size.width, height: size.height)
            let shot = try await backend.captureJPEG(request, in: content, quality: CaptureGeometry.screenJPEGQuality)
            guard let data = shot.data else { continue }
            result.append(CompanionScreenCapture(
                imageData: data,
                label: CaptureGeometry.label(index: index, count: content.displays.count, isCursorScreen: isCursor),
                isCursorScreen: isCursor,
                displayWidthInPoints: Int(frame.width),
                displayHeightInPoints: Int(frame.height),
                displayFrame: frame,
                screenshotWidthInPixels: shot.pixelWidth,
                screenshotHeightInPixels: shot.pixelHeight))
        }
        guard !result.isEmpty else { throw CompanionCaptureError.nothingCaptured }
        return result
    }

    public func captureAllOrEmpty(highResolution: Bool) async -> [CompanionScreenCapture] {
        do { return try await captureAll(highResolution: highResolution) } catch {
            log("Capture", "[Screen] capture failed: \(error)")
            return []
        }
    }

    /// Take-over `zoom` passes `CaptureGeometry.zoomMaxLongEdge`. Region is display local, top-left origin.
    public func captureRegion(displayFrame: CGRect, region: CGRect, maxPixelLongEdge: Double) async throws -> (data: Data, width: Int, height: Int) {
        let content = try await backend.shareableContent()
        let matched = content.displays.first { $0.screenFrame == displayFrame }
        guard let display = matched ?? content.displays.first else { throw CompanionCaptureError.noDisplay }
        guard let plan = CaptureGeometry.regionPlan(displayFrame: displayFrame, region: region, maxPixelLongEdge: maxPixelLongEdge,
                                                    backingScale: matched?.backingScale) else {
            throw CompanionCaptureError.regionOutside
        }
        let request = CaptureRequest(displayID: display.displayID, excludedWindowIDs: excluded(content),
                                     width: plan.width, height: plan.height, sourceRect: plan.sourceRect)
        let shot = try await backend.captureJPEG(request, in: content, quality: CaptureGeometry.regionJPEGQuality)
        guard let data = shot.data else { throw CompanionCaptureError.regionEncodeFailed }
        return (data, shot.pixelWidth, shot.pixelHeight)
    }

    /// Screen content probe: first display, no exclusions, 320×240. May raise a system prompt: call only in the consolidated permission pass.
    public func probeScreenContent() async -> Bool {
        do {
            let content = try await backend.shareableContent()
            guard let first = content.displays.first else { return false }
            let size = CaptureGeometry.contentProbeSize
            _ = try await backend.captureJPEG(.init(displayID: first.displayID, excludedWindowIDs: [], width: size.width, height: size.height),
                                              in: content, quality: CaptureGeometry.screenJPEGQuality)
            return true
        } catch { return false }
    }

    /// Sampler: excludes all own windows whatever their role.
    public func makeSampler(x: CGFloat, y: CGFloat) async throws -> SettleSampling {
        let content = try await backend.shareableContent()
        let point = CGPoint(x: x, y: y)
        let display = content.displays.first { $0.screenFrame?.contains(point) == true }
            ?? content.displays.first { $0.isMainScreen }
            ?? content.displays.first
        guard let display else { throw CompanionCaptureError.noDisplayToSample }
        let size = CaptureGeometry.samplerSize(display: display)
        let own = content.windows.filter { $0.bundleIdentifier == backend.ownBundleIdentifier }.map(\.windowID)
        let request = CaptureRequest(displayID: display.displayID, excludedWindowIDs: own, width: size.width, height: size.height, showsCursor: false)
        return BackendSettleSampler(backend: backend, content: content, request: request)
    }
}

@MainActor
private final class BackendSettleSampler: SettleSampling {
    let backend: ScreenCaptureBackend
    let content: ShareableSnapshot
    let request: CaptureRequest
    init(backend: ScreenCaptureBackend, content: ShareableSnapshot, request: CaptureRequest) {
        self.backend = backend
        self.content = content
        self.request = request
    }
    func sample() async throws -> GrayFrame? { try await backend.captureGray(request, in: content) }
}
