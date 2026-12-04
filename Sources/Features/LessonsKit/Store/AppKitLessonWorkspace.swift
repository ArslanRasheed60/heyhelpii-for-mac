import AppKit

/// `NSWorkspace` behind `LessonWorkspace`.
public struct AppKitLessonWorkspace: LessonWorkspace {
    public init() {}

    public func recycle(_ url: URL) async throws {
        _ = try await NSWorkspace.shared.recycle([url])
    }

    public func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}
