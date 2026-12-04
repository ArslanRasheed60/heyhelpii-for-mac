import AppKit
import SwiftUI
import Testing
@testable import HelpiiDesign

func close(_ a: Double, _ b: Double, tolerance: Double = 0.0005) -> Bool {
    abs(a - b) <= tolerance
}

func close(_ a: CGFloat, _ b: CGFloat, tolerance: CGFloat = 0.5) -> Bool {
    abs(a - b) <= tolerance
}

func sameColor(_ a: HelpiiColorValue, _ b: HelpiiColorValue, tolerance: Double = 0.0005) -> Bool {
    close(a.red, b.red, tolerance: tolerance)
        && close(a.green, b.green, tolerance: tolerance)
        && close(a.blue, b.blue, tolerance: tolerance)
        && close(a.opacity, b.opacity, tolerance: tolerance)
}

/// One color from its `#RRGGBB` text, written out independently of the package's parser.
func rgb(_ red: Int, _ green: Int, _ blue: Int, opacity: Double = 1) -> HelpiiColorValue {
    HelpiiColorValue(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, opacity: opacity)
}

extension Color {
    func resolvedValue(_ scheme: ColorScheme) -> HelpiiColorValue {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let resolved = resolve(in: environment)
        return HelpiiColorValue(
            red: Double(resolved.red),
            green: Double(resolved.green),
            blue: Double(resolved.blue),
            opacity: Double(resolved.opacity)
        )
    }
}

/// A view's ideal size, measured by a real hosting view. No window is shown.
@MainActor
func fittingSize<V: View>(_ view: V) -> CGSize {
    _ = NSApplication.shared
    return NSHostingView(rootView: view).fittingSize
}

/// A rendered view with lookups in points. Colors are the sRGB values the renderer wrote.
struct RenderedImage {
    let bitmap: NSBitmapImageRep
    let scale: CGFloat

    func color(x: CGFloat, y: CGFloat) -> HelpiiColorValue {
        let pixelX = min(Int(x * scale), bitmap.pixelsWide - 1)
        let pixelY = min(Int(y * scale), bitmap.pixelsHigh - 1)
        // The renderer writes sRGB and the bitmap tags it as calibrated RGB, so the components are read as they are.
        let color = bitmap.colorAt(x: pixelX, y: pixelY)
        return HelpiiColorValue(
            red: Double(color?.redComponent ?? -1),
            green: Double(color?.greenComponent ?? -1),
            blue: Double(color?.blueComponent ?? -1),
            opacity: Double(color?.alphaComponent ?? -1)
        )
    }

    var pointSize: CGSize {
        CGSize(width: CGFloat(bitmap.pixelsWide) / scale, height: CGFloat(bitmap.pixelsHigh) / scale)
    }
}

/// Renders offscreen with SwiftUI's own renderer, on an opaque backdrop so that colors compare without alpha rounding.
@MainActor
func render<V: View>(
    _ view: V,
    scale: CGFloat = 4,
    colorScheme: ColorScheme = .dark,
    backdrop: Color = .black
) -> RenderedImage {
    _ = NSApplication.shared
    let renderer = ImageRenderer(
        content: view
            .background(backdrop)
            .environment(\.colorScheme, colorScheme)
    )
    renderer.scale = scale
    let image = renderer.cgImage!
    return RenderedImage(bitmap: NSBitmapImageRep(cgImage: image), scale: scale)
}

/// Renders through a real hosting view. `ImageRenderer` paints a yellow placeholder over AppKit-backed views such as
/// the cursor rect overlay, so a view holding one is rendered this way.
@MainActor
func renderHosted<V: View>(_ view: V, colorScheme: ColorScheme = .dark, backdrop: Color = .black) -> RenderedImage {
    _ = NSApplication.shared
    let hosting = NSHostingView(rootView: view.background(backdrop).environment(\.colorScheme, colorScheme))
    hosting.frame = CGRect(origin: .zero, size: hosting.fittingSize)
    hosting.layoutSubtreeIfNeeded()
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(hosting.frame.width),
        pixelsHigh: Int(hosting.frame.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
    return RenderedImage(bitmap: bitmap, scale: 1)
}

/// A view tree laid out inside an offscreen window that is never ordered front, so geometry readers run.
@MainActor
final class OffscreenLayout {
    let window: NSWindow
    let host: NSView

    init<V: View>(_ view: V, size: CGSize) {
        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: view)
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        self.window = window
        self.host = hosting
    }

    func settle(seconds: TimeInterval = 0.05) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}

/// Collects frames reported from inside a laid-out view tree.
@MainActor
final class FrameRecorder {
    private(set) var frames: [String: CGRect] = [:]

    func record(_ name: String, _ frame: CGRect) {
        frames[name] = frame
    }
}

extension View {
    @MainActor
    func reportFrame(_ name: String, to recorder: FrameRecorder) -> some View {
        background {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .named("probe-root"))
                Color.clear.onAppear { recorder.record(name, frame) }.onChange(of: frame) { _, new in
                    recorder.record(name, new)
                }
            }
        }
    }

    func probeRoot() -> some View {
        coordinateSpace(name: "probe-root")
    }
}
