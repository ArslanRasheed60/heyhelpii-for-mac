import AppKit
import CompanionApp
import Foundation
import HomeWindowKit
import InkNotesUI

/// `HelpiiInkImages`: a note's photos and thumbnails. A query goes to the companion's photo search; a local path is
/// read from disk; a web address is fetched with the photo loader's limits.
@MainActor
final class ShellInkImages: InkImageLoading {
    private weak var companion: CompanionFeature?
    private let loader: any CompanionPhotoLoading

    init(companion: CompanionFeature, loader: any CompanionPhotoLoading = BoundedPhotoLoader()) {
        self.companion = companion
        self.loader = loader
    }

    func photo(query: String) async -> NSImage? {
        guard let provider = companion?.photoProvider else { return nil }
        let image: CGImage? = await withCheckedContinuation { continuation in provider.image(for: query) { continuation.resume(returning: $0) } }
        return image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    func image(at location: String) async -> NSImage? {
        if let url = URL(string: location), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            guard let data = try? await loader.data(from: url) else { return nil }
            return NSImage(data: data)
        }
        let path = ((location.hasPrefix("file://") ? (URL(string: location)?.path ?? location) : location) as NSString).expandingTildeInPath
        if let image = NSImage(contentsOfFile: path) { return image }
        // A file that isn't a picture (a page, a sheet, a web page file) shows its Quick Look or page thumbnail, from
        // the loader the artifact cards use (`HomeSpaceArtifactThumbnailLoader`.
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return await HeyHelpiiThumbnailLoader.shared.thumbnail(path: path, scale: 2)
    }
}
