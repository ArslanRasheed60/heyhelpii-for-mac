import Foundation
import AppKit
import ApplicationServices
import CoreAudio
import CoreMediaIO

/// Real machine reads. Never used by tests.
public struct LiveCallPresenceProbes: CallPresenceProbing {
    public init() {}

    public func isCameraRunningSomewhere() -> Bool {
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: 0)
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return false }
        return ids.contains { id in
            var running = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                                    mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: 0)
            var value: UInt32 = 0
            var valueUsed: UInt32 = 0
            return CMIOObjectGetPropertyData(id, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &valueUsed, &value) == noErr && value != 0
        }
    }

    public func isInputDeviceRunningSomewhere() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return false }
        return ids.contains { hasInputChannels($0) && isRunningInput($0) }
    }

    private func hasInputChannels(_ device: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return false }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).contains { $0.mNumberChannels != 0 }
    }

    private func isRunningInput(_ device: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioDevicePropertyScopeInput, mElement: 0)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    public func onScreenWindows() -> [WindowListEntry]? { LiveWindowList.onScreen() }

    /// macOS 14.2's process objects: each one running input, with its bundle and pid. Nil before 14.2 or when the list can't be read.
    public func microphoneHolders() -> [MicrophoneHolder]? {
        guard #available(macOS 14.2, *) else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard ids.isEmpty || AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.compactMap { process in
            var running = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var valueSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(process, &running, 0, nil, &valueSize, &value) == noErr, value != 0 else { return nil }
            var pidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            _ = AudioObjectGetPropertyData(process, &pidAddress, 0, nil, &pidSize, &pid)
            var bundleAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var bundle: Unmanaged<CFString>?
            var bundleSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let read = AudioObjectGetPropertyData(process, &bundleAddress, 0, nil, &bundleSize, &bundle)
            let identifier = read == noErr ? bundle?.takeRetainedValue() as String? : nil
            return MicrophoneHolder(bundleIdentifier: identifier?.isEmpty == false ? identifier : nil, pid: pid)
        }
    }
}

public enum LiveWindowList {
    public static func onScreen() -> [WindowListEntry]? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] else { return nil }
        return list.map(WindowListEntry.init(windowInfo:))
    }

    /// `CGGetActiveDisplayList(16, …)`; nil on error.
    public static func activeDisplayBounds() -> [CGRect]? {
        var ids = [CGDirectDisplayID](repeating: 0, count: CaptureUIAnalyzer.maxDisplays)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(CaptureUIAnalyzer.maxDisplays), &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }
}

public struct LiveCaptureUIReader: CaptureUIReading {
    public init() {}
    public func read() async -> CaptureUISnapshot {
        await Task.detached(priority: .userInitiated) {
            CaptureUIAnalyzer.read(windows: LiveWindowList.onScreen(), displays: LiveWindowList.activeDisplayBounds())
        }.value
    }
}

public struct LiveIdleTimeProvider: IdleTimeProviding {
    public init() {}
    public func secondsSinceLastPointerEvents() -> [Double] {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                    .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        return types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
    }
}

enum AXRead {
    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    static func string(_ element: AXUIElement, _ name: String) -> String? {
        let value = attribute(element, name)
        if let text = value as? String { return text }
        return (value as? NSNumber)?.stringValue
    }
    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        (attribute(element, name) as? [AXUIElement]) ?? []
    }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, "AXPosition"), let size = attribute(element, "AXSize"),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}

private struct LiveMenuBarNode: MenuBarNode {
    let element: AXUIElement
    var identifier: String? { AXRead.string(element, "AXIdentifier") }
    var children: [MenuBarNode] { AXRead.elements(element, "AXChildren").map(LiveMenuBarNode.init) }
    var textAttributes: [String?] {
        ["AXDescription", "AXTitle", "AXValue", "AXHelp", "AXValueDescription"].map { AXRead.string(element, $0) }
    }
}

public struct LiveControlCenterFocus: ControlCenterFocusReading {
    public init() {}
    public func menuBarRoots() -> [MenuBarNode]? {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        return ["AXExtrasMenuBar", "AXMenuBar"].compactMap { name -> MenuBarNode? in
            guard let value = AXRead.attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return LiveMenuBarNode(element: value as! AXUIElement)
        }
    }
    public var localizedDefaultModeName: String { Self.modeName }
    private static let modeName: String = {
        let fallback = "Do Not Disturb"
        guard let bundle = Bundle(path: "/System/Library/PrivateFrameworks/DoNotDisturb.framework") else { return fallback }
        let name = bundle.localizedString(forKey: "MODE_NAME_DEFAULT", value: fallback, table: nil)
        return name.isEmpty ? fallback : name
    }()
}

public struct LiveMissionControlProbe: MissionControlProbing {
    public init() {}
    public func dockChildren() async -> [DockChildIdentifierRead]? {
        await Task.detached(priority: .userInitiated) { () -> [DockChildIdentifierRead]? in
            guard AXIsProcessTrusted(),
                  let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
            let app = AXUIElementCreateApplication(dock.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 0.25)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, "AXChildren" as CFString, &value) == .success,
                  let children = value as? [AXUIElement] else { return nil }
            return children.map { child in
                AXUIElementSetMessagingTimeout(child, 0.25)
                var id: CFTypeRef?
                switch AXUIElementCopyAttributeValue(child, "AXIdentifier" as CFString, &id) {
                case .success: return (id as? String).map(DockChildIdentifierRead.identifier) ?? .failure
                case .noValue, .attributeUnsupported: return .ignored
                default: return .failure
                }
            }
        }.value
    }
}

private struct LiveGuideNode: GuideAXNode {
    let element: AXUIElement
    var role: String? { AXRead.string(element, "AXRole") }
    var frame: CGRect? { AXRead.frame(element) }
    var textValue: String? { AXRead.attribute(element, "AXValue") as? String }
    var textTitle: String? { AXRead.attribute(element, "AXTitle") as? String }
    var children: [GuideAXNode] { AXRead.elements(element, "AXChildren").map(LiveGuideNode.init) }
}

public struct LiveGuideProber: GuideProbing {
    public init() {}
    public func probe(windowFrame: CGRect, pid: Int32) async -> ScreenRecordingGuideBoundary? {
        guard !Task.isCancelled, AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(ScreenRecordingGuideProber.axTimeoutSeconds))
        let windows: [GuideAXNode] = AXRead.elements(app, "AXWindows").map(LiveGuideNode.init)
        guard let window = ScreenRecordingGuideProber.matchingWindow(windows, frame: windowFrame) else { return nil }
        return ScreenRecordingGuideProber.walk(window: window, isCancelled: { Task.isCancelled },
                                               uptime: { ProcessInfo.processInfo.systemUptime })
    }
}
