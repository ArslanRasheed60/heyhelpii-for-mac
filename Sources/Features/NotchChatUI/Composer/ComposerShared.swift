import AppKit
import HelpiiDesign
import SwiftUI

public struct NotchTextInputIconButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Files only, multi-select; suspends follow-up auto-dismiss while modal; reactivates the frontmost app.
@MainActor
public enum NotchAttachFilePicker {
    public static func pick(setSuspended: (Bool) -> Void = { _ in }) -> [URL] {
        let frontmost = NSWorkspace.shared.frontmostApplication
        setSuspended(true)
        defer {
            setSuspended(false)
            frontmost?.activate()
        }
        let panel = NSOpenPanel()
        panel.title = "Attach files"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }
}

/// Chip with a 40 thumb. Thumb corner 8, padding 3, background corner 11 white 0.3.
struct NotchAttachmentChip: View {
    let url: URL
    let thumbnail: NSImage?
    let remove: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.08)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.3)))
            if isHovered {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(Circle().fill(Color.black.opacity(0.6)))
                }
                .buttonStyle(.plain)
            }
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help(url.lastPathComponent)
    }
}

/// Loads thumbnails for a list of URLs, off main.
struct NotchAttachmentThumbnails: ViewModifier {
    let urls: [URL]
    let maxSide: CGFloat
    @Binding var thumbnails: [String: NSImage]

    func body(content: Content) -> some View {
        content.task(id: urls) {
            for url in urls where thumbnails[url.path] == nil {
                let side = maxSide
                let image = await Task.detached(priority: .userInitiated) {
                    NotchThumbnailLoader.thumbnail(for: url, maxSide: side)
                }.value
                thumbnails[url.path] = image
            }
        }
    }
}

/// Local keyDown monitor for Command-V.
struct NotchPasteMonitor: ViewModifier {
    let attach: ([URL]) -> Void
    @ViewState private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                          event.charactersIgnoringModifiers?.lowercased() == "v" else { return event }
                    let urls = NotchClipboardImageAttachments.writeImages(
                        from: .general, directory: FileManager.default.temporaryDirectory, now: Date())
                    guard !urls.isEmpty else { return event }
                    attach(urls)
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}
