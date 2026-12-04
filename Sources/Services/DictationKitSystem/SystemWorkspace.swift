import AppKit
import CoreGraphics
import DictationKit

public final class SystemDictationWorkspace: DictationWorkspace {
    public init() {}

    public var ownProcessIdentifier: Int32 {
        ProcessInfo.processInfo.processIdentifier
    }

    public var ownBundleIdentifier: String? {
        Bundle.main.bundleIdentifier
    }

    public func frontmostApplication() -> DictationRunningApp? {
        NSWorkspace.shared.frontmostApplication.map(describe)
    }

    public func runningApplication(pid: Int32) -> DictationRunningApp? {
        NSRunningApplication(processIdentifier: pid).map(describe)
    }

    @discardableResult
    public func activate(pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.activate(options: []) ?? false
    }

    public func onScreenLayerZeroWindowOwnerPIDs() -> [Int32] {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] else { return [] }
        var owners: [Int32] = []
        for window in windows where window[kCGWindowLayer] as? Int == 0 {
            if let pid = window[kCGWindowOwnerPID] as? Int32, !owners.contains(pid) {
                owners.append(pid)
            }
        }
        return owners
    }

    public func firstScreenMaxY() -> CGFloat? {
        NSScreen.screens.first?.frame.maxY
    }

    private func describe(_ app: NSRunningApplication) -> DictationRunningApp {
        DictationRunningApp(
            processIdentifier: app.processIdentifier,
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName,
            hasRegularActivationPolicy: app.activationPolicy == .regular,
            isTerminated: app.isTerminated
        )
    }
}

public final class SystemDictationPasteboard: DictationPasteboard {
    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int {
        pasteboard.changeCount
    }

    public func snapshot() -> DictationPasteboardSnapshot {
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            var values: [String: Data] = [:]
            for type in item.types {
                values[type.rawValue] = item.data(forType: type)
            }
            return values
        }
        return DictationPasteboardSnapshot(items: items)
    }

    public func restore(_ snapshot: DictationPasteboardSnapshot) {
        pasteboard.clearContents()
        let items = snapshot.items.map { values in
            let item = NSPasteboardItem()
            for (type, data) in values {
                item.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }

    public func writeText(_ text: String, source: String, withMarkers: Bool) -> Bool {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setString(source, forType: NSPasteboard.PasteboardType(DictationPasteboardMarker.source))
        if withMarkers {
            item.setString("", forType: NSPasteboard.PasteboardType(DictationPasteboardMarker.transient))
            item.setString("", forType: NSPasteboard.PasteboardType(DictationPasteboardMarker.concealed))
        }
        return pasteboard.writeObjects([item])
    }

    public func copyPlainText(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
