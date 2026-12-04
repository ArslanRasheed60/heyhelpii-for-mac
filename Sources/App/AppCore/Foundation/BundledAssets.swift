import CoreText
import DrawingRender
import Foundation

/// Finds bundled files by name. A packaged app has them flat in `Contents/Resources` (`scripts/build-app.sh`);
/// a development build or a test passes `Resources/Fonts` as a root.
public struct BundledAssets: Sendable, DrawFontProviding {
    public static let drawingFontNames = [
        "HelpiiDraw-PatrickHand", "HelpiiDraw-Barlow-Regular", "HelpiiDraw-Barlow-Medium", "HelpiiDraw-Barlow-SemiBold",
    ]

    public let roots: [URL]

    public init(roots: [URL]) {
        self.roots = roots
    }

    /// The packaged app's resources.
    public static func live(bundle: Bundle = .main) -> BundledAssets {
        BundledAssets(roots: bundle.resourceURL.map { [$0] } ?? [])
    }

    /// `fileName` with its extension, such as `HelpiiDraw-PatrickHand.ttf`. Nil when it is not bundled.
    public func url(fileName: String) -> URL? {
        for root in roots {
            let candidate = root.appendingPathComponent(fileName, isDirectory: false)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// By base name, trying `extensions` in order.
    public func url(named name: String, extensions: [String]) -> URL? {
        for fileExtension in extensions {
            if let found = url(fileName: "\(name).\(fileExtension)") { return found }
        }
        return nil
    }

    // DrawFontProviding, for `CoreTextShaper` and through it `CanvasHost.textMeasure`.
    public func fontData(named name: String) -> Data? {
        url(fileName: "\(name).ttf").flatMap { try? Data(contentsOf: $0) }
    }

    /// Registers the drawing fonts for this process, so name lookups such as `CoreTextLabelMeasure`'s "Patrick Hand" and the
    /// lesson print title resolve. Needs no permission and touches nothing outside the process. Returns the names found.
    @discardableResult
    public func registerDrawingFontsForProcess() -> [String] {
        Self.drawingFontNames.filter { name in
            guard let url = url(fileName: "\(name).ttf") else { return false }
            var error: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { return true }
            // Already registered by an earlier call counts as found.
            guard let failure = error?.takeRetainedValue() else { return false }
            return CFErrorGetCode(failure) == CTFontManagerError.alreadyRegistered.rawValue
        }
    }
}
