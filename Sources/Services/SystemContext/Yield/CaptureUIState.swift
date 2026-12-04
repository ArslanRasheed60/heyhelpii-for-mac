import Foundation
import CoreGraphics

public struct CaptureUIWindowDescription: Equatable, Sendable {
    public var ownerName: String
    public var layer: Int
    public var bounds: CGRect
    public init(ownerName: String, layer: Int, bounds: CGRect) {
        self.ownerName = ownerName
        self.layer = layer
        self.bounds = bounds
    }
}

public struct CaptureUIState: Equatable, Sendable {
    public var isCaptureUIOnScreen: Bool
    public var isWindowSelectionActive: Bool
    public init(isCaptureUIOnScreen: Bool = false, isWindowSelectionActive: Bool = false) {
        self.isCaptureUIOnScreen = isCaptureUIOnScreen
        self.isWindowSelectionActive = isWindowSelectionActive
    }
}

public struct CaptureUISnapshot: Equatable, Sendable {
    public var state: CaptureUIState
    public var layout: String
    public init(state: CaptureUIState = .init(), layout: String = "") {
        self.state = state
        self.layout = layout
    }
}

public protocol CaptureUIReading: Sendable {
    func read() async -> CaptureUISnapshot
}

public enum CaptureUIAnalyzer {
    public static let coverage: CGFloat = 0.9
    public static let maxDisplays = 16

    /// Exact owner `screencapture` only, unlike the tool list. Requires parseable bounds.
    public static func captureWindows(in windows: [WindowListEntry]) -> [CaptureUIWindowDescription] {
        windows.compactMap { window in
            guard let owner = window.ownerName, owner.lowercased() == "screencapture", let bounds = window.bounds
            else { return nil }
            return CaptureUIWindowDescription(ownerName: owner, layer: window.layer ?? 0, bounds: bounds)
        }
    }

    public static func state(windows: [CaptureUIWindowDescription], displays: [CGRect]) -> CaptureUIState {
        let covering = windows.filter { window in
            displays.contains { display in
                let area = display.width * display.height
                let overlap = display.intersection(window.bounds)
                return area > 0 && !overlap.isNull && overlap.width * overlap.height >= coverage * area
            }
        }
        guard let maxLayer = covering.map(\.layer).max() else { return .init() }
        let selection = windows.contains { !($0.layer == maxLayer && covering.contains($0)) }
        return .init(isCaptureUIOnScreen: true, isWindowSelectionActive: selection)
    }

    public static func layout(windows: [CaptureUIWindowDescription], displays: [CGRect]) -> String {
        let windowText = windows.map { "\($0.layer):\(rectText($0.bounds))" }.joined(separator: " | ")
        return windowText + " / displays " + displays.map(rectText).joined(separator: " | ")
    }

    private static func rectText(_ r: CGRect) -> String {
        "\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))"
    }

    /// `windows` nil or `displays` nil (display list error) give the default state and empty layout.
    public static func read(windows: [WindowListEntry]?, displays: [CGRect]?) -> CaptureUISnapshot {
        guard let windows else { return .init() }
        let capture = captureWindows(in: windows)
        guard !capture.isEmpty, let displays else { return .init() }
        return .init(state: state(windows: capture, displays: displays), layout: layout(windows: capture, displays: displays))
    }
}
