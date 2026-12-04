import AppKit
import CoreGraphics

/// The real system calls behind delivery. Posts input and rewrites the pasteboard, so nothing here runs in tests.
@MainActor
public final class AppKitHandoffSystem: HandoffSystem {
    private final class Snapshot: HandoffPasteboardSnapshot {
        let items: [[(NSPasteboard.PasteboardType, Data)]]
        init(items: [[(NSPasteboard.PasteboardType, Data)]]) { self.items = items }
    }

    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public func writeImages(_ images: [HandoffPayloadImage]) throws -> [String] {
        guard !images.isEmpty else { return [] }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("helpii-handoff", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw HandoffDeliveryError.tempDirectoryUnavailable
        }
        let identifier = UUID().uuidString
        var paths: [String] = []
        for (index, image) in images.enumerated() {
            let url = directory.appendingPathComponent("handoff-\(identifier)-\(index).\(image.preferredFileExtension)")
            do {
                try image.imageData.write(to: url)
            } catch {
                throw HandoffDeliveryError.imageWriteFailed
            }
            paths.append(url.path)
        }
        return paths
    }

    public var frontmostProcessIdentifier: Int32? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    public func activate(processIdentifier: Int32) -> Bool {
        NSRunningApplication(processIdentifier: processIdentifier)?.activate(options: []) ?? false
    }

    public func snapshotPasteboard() -> any HandoffPasteboardSnapshot {
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        return Snapshot(items: items)
    }

    public func writePasteboard(text: String) -> Int {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        pasteboard.writeObjects([item])
        return pasteboard.changeCount
    }

    public var pasteboardChangeCount: Int { pasteboard.changeCount }

    public func restorePasteboard(_ snapshot: any HandoffPasteboardSnapshot) {
        guard let snapshot = snapshot as? Snapshot else { return }
        pasteboard.clearContents()
        let items = snapshot.items.map { pairs -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    private var primaryHeight: CGFloat {
        (NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.main)?.frame.height ?? 0
    }

    public func postRefocusClick(atAppKitPoint point: CGPoint) {
        let location = CGPoint(x: point.x, y: primaryHeight - point.y)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
    }

    public func postPaste(toProcess processIdentifier: Int32) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: KeyTable.vKeyCode, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: KeyTable.vKeyCode, keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(processIdentifier)
        up.postToPid(processIdentifier)
        return true
    }

    public func postTypedText(_ text: String) -> Bool {
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty else { return true }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
        else { return false }
        utf16.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
            up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    public func postReturn(toProcess processIdentifier: Int32, atFrontmost: Bool) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: KeyTable.returnKeyCode, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: KeyTable.returnKeyCode, keyDown: false)
        else { return false }
        if atFrontmost {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        } else {
            down.postToPid(processIdentifier)
            up.postToPid(processIdentifier)
        }
        return true
    }
}
