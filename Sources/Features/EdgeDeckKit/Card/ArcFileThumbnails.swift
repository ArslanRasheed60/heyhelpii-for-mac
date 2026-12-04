import AppKit
import HelpiiDesign
import SwiftUI

/// What file chips and file choices draw, injected because QuickLook and `NSWorkspace` belong to the host.
@MainActor
public protocol ArcFileThumbnailLoading: AnyObject {
    /// `NSWorkspace` icon for a local path.
    func icon(forPath path: String) -> NSImage?
    /// QuickLook thumbnail at `ArcFileThumbnailSpec`, delivered on main; nil when none can be made.
    func loadThumbnail(path: String, completion: @escaping @MainActor (NSImage?) -> Void)
}

/// Type mask 4, 180 × 124 at scale 2, shown 56 high with radius 4.
public enum ArcFileThumbnailSpec {
    public static let requestSize = CGSize(width: 180, height: 124)
    public static let scale: CGFloat = 2
    public static let typeMask = 4
    public static let displayHeight: CGFloat = 56
    public static let cornerRadius: CGFloat = 4
}

private struct ArcFileThumbnailsKey: EnvironmentKey {
    static let defaultValue: (any ArcFileThumbnailLoading)? = nil
}

extension EnvironmentValues {
    public var arcFileThumbnails: (any ArcFileThumbnailLoading)? {
        get { self[ArcFileThumbnailsKey.self] }
        set { self[ArcFileThumbnailsKey.self] = newValue }
    }
}

/// The 26 pt chip icon: the file's own icon, else the plain glyph.
struct ArcFileChipIcon: View {
    let file: ArcFile
    @Environment(\.arcFileThumbnails) private var loader

    var body: some View {
        if !file.isLink, let icon = loader?.icon(forPath: file.path) {
            Image(nsImage: icon).resizable().scaledToFit().padding(2)
        } else {
            Image(systemName: file.isLink ? "link" : "doc")
        }
    }
}

/// Thumbnail of a file choice, loading once per path.
public struct ArcFileChoiceThumbnail: View {
    let path: String
    @Environment(\.arcFileThumbnails) private var loader
    @ViewState private var image: NSImage?

    public init(path: String) { self.path = path }

    public var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.black.opacity(0.05)
            }
        }
        .frame(height: ArcFileThumbnailSpec.displayHeight)
        .clipShape(RoundedRectangle(cornerRadius: ArcFileThumbnailSpec.cornerRadius))
        .onAppear { loader?.loadThumbnail(path: path) { image = $0 } }
    }
}

/// The hold label's press: down starts voice follow-up, up ends it.
struct ArcHoldFollowUpLabel: View {
    let state: HoldFollowUpState
    let voiceFollowUp: (Bool) -> Void
    @ViewState private var isDown = false

    var body: some View {
        Text(state.label)
            .font(.system(size: 12))
            .foregroundStyle(Color.black.opacity(0.55))
            .frame(height: 34)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isDown else { return }
                        isDown = true
                        voiceFollowUp(true)
                    }
                    .onEnded { _ in
                        isDown = false
                        voiceFollowUp(false)
                    }
            )
            .animation(.easeOut(duration: 0.2), value: state)
    }
}
