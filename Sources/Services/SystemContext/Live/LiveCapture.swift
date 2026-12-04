import Foundation
import AppKit
import ScreenCaptureKit

/// ScreenCaptureKit backend. Not exercised by tests: running it needs Screen Recording.
@MainActor
public final class LiveScreenCaptureBackend: ScreenCaptureBackend {
    public init() {}
    public var mouseLocation: CGPoint { NSEvent.mouseLocation }
    public var ownBundleIdentifier: String? { Bundle.main.bundleIdentifier }

    public func shareableContent() async throws -> ShareableSnapshot {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var screens: [UInt32: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                screens[number.uint32Value] = screen
            }
        }
        let displays = content.displays.map { display -> CaptureDisplayInfo in
            let screen = screens[display.displayID]
            return CaptureDisplayInfo(displayID: display.displayID, frame: display.frame, width: display.width, height: display.height,
                                      screenFrame: screen?.frame, backingScale: screen?.backingScaleFactor, isMainScreen: screen == NSScreen.main)
        }
        let windows = content.windows.map { CaptureWindowInfo(windowID: $0.windowID, bundleIdentifier: $0.owningApplication?.bundleIdentifier) }
        return ShareableSnapshot(displays: displays, windows: windows, native: content)
    }

    private func image(_ request: CaptureRequest, in snapshot: ShareableSnapshot) async throws -> CGImage {
        guard let content = snapshot.native as? SCShareableContent,
              let display = content.displays.first(where: { $0.displayID == request.displayID }) else {
            throw CompanionCaptureError.noDisplay
        }
        let excluded = Set(request.excludedWindowIDs)
        let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { excluded.contains($0.windowID) })
        let configuration = SCStreamConfiguration()
        configuration.width = request.width
        configuration.height = request.height
        if let source = request.sourceRect { configuration.sourceRect = source }
        if let cursor = request.showsCursor { configuration.showsCursor = cursor }
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    public func captureJPEG(_ request: CaptureRequest, in content: ShareableSnapshot, quality: Double) async throws -> CapturedJPEG {
        let cgImage = try await image(request, in: content)
        let data = NSBitmapImageRep(cgImage: cgImage).representation(using: .jpeg, properties: [.compressionFactor: quality])
        return CapturedJPEG(data: data, pixelWidth: cgImage.width, pixelHeight: cgImage.height)
    }

    public func captureGray(_ request: CaptureRequest, in content: ShareableSnapshot) async throws -> GrayFrame? {
        guard let frame = FrameComparison.grayFrame(from: try await image(request, in: content)) else {
            throw CompanionCaptureError.unreadableSample
        }
        return frame
    }
}
