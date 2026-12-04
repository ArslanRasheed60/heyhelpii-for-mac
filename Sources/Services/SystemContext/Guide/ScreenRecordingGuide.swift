import Foundation
import CoreGraphics

public struct ScreenRecordingGuideBoundary: Equatable, Sendable {
    public var topOffset: CGFloat
    public var dropTargetOffset: CGFloat
    public init(topOffset: CGFloat, dropTargetOffset: CGFloat) {
        self.topOffset = topOffset
        self.dropTargetOffset = dropTargetOffset
    }
}

/// Geometry, AX coordinates, y down, window-relative rects.
public enum ScreenRecordingGuideGeometry {
    public static let labelText = "system audio recording only"

    public static func boundary(width w: CGFloat, height h: CGFloat, buttons: [CGRect], checkboxes: [CGRect], labels: [CGRect]) -> ScreenRecordingGuideBoundary? {
        let content = CGRect(x: 170, y: 80, width: max(0, w - 170), height: max(0, h - 80))
        let candidates = buttons.filter { (8...45).contains($0.width) && (8...45).contains($0.height) && content.contains($0) }

        var rows: [CGRect] = []
        for i in candidates.indices {
            for j in candidates.indices where j > i {
                let a = candidates[i], b = candidates[j]
                let dx = abs(b.midX - a.midX)
                guard abs(b.midY - a.midY) <= 3, dx >= 12, dx <= 50, abs(b.height - a.height) <= 6 else { continue }
                let union = a.union(b)
                if !rows.contains(where: { abs($0.midY - union.midY) < 5 }) { rows.append(union) }
            }
        }
        rows.sort { $0.minY < $1.minY }

        let label = labels.filter { content.contains($0) }.min { $0.minY < $1.minY }
        var row: CGRect?
        if let label {
            row = rows.last { label.minY > $0.maxY && label.minY - $0.maxY < 100 }
        } else if rows.count == 2, abs(rows[0].minX - rows[1].minX) < 12 {
            let boxes = checkboxes.filter { content.contains($0) }
            if boxes.contains(where: { $0.maxY < rows[0].minY }),
               boxes.contains(where: { $0.minY > rows[0].maxY && $0.maxY < rows[1].minY }) {
                row = rows[0]
            }
        }

        let top: CGFloat
        if let row { top = row.maxY + 8 } else if let label { top = label.minY - 12 } else { return nil }
        guard top >= 120, top + 112 <= h - 12 else { return nil }
        return .init(topOffset: top, dropTargetOffset: row.map { $0.minY - 24 } ?? top - 48)
    }

    // MARK placement, AppKit coordinates

    public static func panelOrigin(windowFrame f: CGRect, visibleFrame v: CGRect, panelSize: CGSize, boundary: ScreenRecordingGuideBoundary?) -> CGPoint {
        let pw = panelSize.width, ph = panelSize.height
        let x0 = f.minX + 170 + (max(f.width - 170, pw) - pw) * 0.5 - 8
        let y0 = boundary.map { f.maxY - $0.topOffset - ph } ?? f.minY + 14
        return CGPoint(x: min(max(x0, v.minX + 12), v.maxX - pw - 12), y: min(max(y0, v.minY + 12), v.maxY - ph - 12))
    }

    public enum GuideStyle: Int, Sendable { case dragToAllow = 0, callout = 1 }

    public static func dragTarget(panel p: CGRect, windowFrame f: CGRect, style: GuideStyle, boundary: ScreenRecordingGuideBoundary?) -> CGPoint {
        if let boundary { return CGPoint(x: p.midX, y: f.maxY - boundary.dropTargetOffset) }
        if style == .callout { return CGPoint(x: p.minX + 14 + 104, y: min(f.maxY - 184, p.maxY + 170)) }
        return CGPoint(x: p.midX, y: min(f.maxY - 184, p.maxY + 208))
    }
}

/// An Accessibility element of System Settings, for the bounded walk.
public protocol GuideAXNode {
    var role: String? { get }
    var frame: CGRect? { get }
    var textValue: String? { get }
    var textTitle: String? { get }
    var children: [GuideAXNode] { get }
}

public enum ScreenRecordingGuideProber {
    public static let axTimeoutSeconds = 0.1
    public static let nodeLimit = 900
    public static let depthLimit = 26
    public static let deadlineSeconds = 1.0
    public static let windowMatchTolerance: CGFloat = 4

    public static func matchingWindow(_ windows: [GuideAXNode], frame: CGRect) -> GuideAXNode? {
        windows.first { window in
            guard let r = window.frame else { return false }
            return abs(r.minX - frame.minX) < windowMatchTolerance && abs(r.minY - frame.minY) < windowMatchTolerance
                && abs(r.width - frame.width) < windowMatchTolerance && abs(r.height - frame.height) < windowMatchTolerance
        }
    }

    /// Document-order walk; returns nil on cancellation, node budget or deadline. Rects outside the window are dropped [I].
    public static func walk(window: GuideAXNode, isCancelled: () -> Bool = { false }, uptime: () -> TimeInterval) -> ScreenRecordingGuideBoundary? {
        guard let windowRect = window.frame else { return nil }
        let deadline = uptime() + deadlineSeconds
        var stack: [(node: GuideAXNode, depth: Int)] = [(window, 0)]
        var visited = 0
        var buttons: [CGRect] = [], checkboxes: [CGRect] = [], labels: [CGRect] = []
        while let (node, depth) = stack.popLast() {
            if isCancelled() || visited >= nodeLimit || uptime() >= deadline { return nil }
            visited += 1
            guard depth < depthLimit else { continue }
            let role = node.role
            if role == "AXButton" || role == "AXCheckBox" || role == "AXStaticText",
               let rect = node.frame, windowRect.contains(rect) {
                let local = rect.offsetBy(dx: -windowRect.minX, dy: -windowRect.minY)
                switch role {
                case "AXButton": buttons.append(local)
                case "AXCheckBox": checkboxes.append(local)
                default:
                    let text = (node.textValue ?? node.textTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if text == ScreenRecordingGuideGeometry.labelText { labels.append(local) }
                }
            }
            for child in node.children.reversed() { stack.append((child, depth + 1)) }
        }
        return ScreenRecordingGuideGeometry.boundary(width: windowRect.width, height: windowRect.height,
                                                     buttons: buttons, checkboxes: checkboxes, labels: labels)
    }
}

public protocol GuideProbing: Sendable {
    func probe(windowFrame: CGRect, pid: Int32) async -> ScreenRecordingGuideBoundary?
}

/// Tracker, fed from the guide's 0.15 s timer.
@MainActor
public final class ScreenRecordingGuideBoundaryTracker {
    public struct Key: Equatable, Sendable {
        public var pid: Int32
        public var windowID: UInt32
        public var size: CGSize
        public init(pid: Int32, windowID: UInt32, size: CGSize) {
            self.pid = pid
            self.windowID = windowID
            self.size = size
        }
    }

    public static let reprobeSeconds = 0.75
    public static let freshnessSeconds = 3.0

    private let prober: GuideProbing
    private let clock: SystemClock
    private var key: Key?
    private var boundary: ScreenRecordingGuideBoundary?
    private var generation = UUID()
    private var lastProbeUptime: TimeInterval = 0
    var task: Task<Void, Never>?

    public init(prober: GuideProbing, clock: SystemClock) {
        self.prober = prober
        self.clock = clock
    }

    public func reset() {
        generation = UUID()
        task?.cancel()
        task = nil
        key = nil
        boundary = nil
        lastProbeUptime = 0
    }

    public func update(key newKey: Key, frame: CGRect) {
        if key != newKey {
            reset()
            key = newKey
        }
        guard task == nil, clock.uptime() - lastProbeUptime >= Self.reprobeSeconds else { return }
        let started = generation
        let prober = self.prober
        task = Task { @MainActor [weak self] in
            let work = Task.detached(priority: .utility) { await prober.probe(windowFrame: frame, pid: newKey.pid) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, self.generation == started, self.key == newKey else { return }
            self.boundary = result
            self.lastProbeUptime = self.clock.uptime()
            self.task = nil
        }
    }

    /// While true and the guide is not yet visible, the timer returns without showing it.
    public func isAwaitingFirstProbe(key candidate: Key) -> Bool {
        key == candidate && task != nil && lastProbeUptime == 0
    }

    public func boundary(for candidate: Key) -> ScreenRecordingGuideBoundary? {
        guard key == candidate, clock.uptime() - lastProbeUptime < Self.freshnessSeconds else { return nil }
        return boundary
    }
}
