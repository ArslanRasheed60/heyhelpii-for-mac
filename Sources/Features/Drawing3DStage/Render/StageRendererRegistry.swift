import Foundation
import Metal

/// Where the registry reports. The app wires its log and analytics.
public protocol StageRendererReporting: AnyObject {
    func log(_ line: String)
    func track(event: String, detail: String)
}

public final class SilentStageReporter: StageRendererReporting {
    public init() {}
    public func log(_ line: String) {}
    public func track(event: String, detail: String) {}
}

/// One renderer per process: default GPU first, then the others.
public final class StageRendererRegistry {
    public static let unavailableBuildKey = "helpii.screenDrawing.3dUnavailableBuild.v1"

    private let lock = NSLock()
    private var attempted = false
    private var renderer: StageRenderer?

    private let devices: () -> [MTLDevice]
    private let make: (MTLDevice) throws -> StageRenderer
    private let reporter: StageRendererReporting
    private let defaults: UserDefaults
    private let buildVersion: String

    public init(devices: @escaping () -> [MTLDevice] = StageRendererRegistry.systemDevices,
                make: @escaping (MTLDevice) throws -> StageRenderer = { try StageRenderer(device: $0) },
                reporter: StageRendererReporting = SilentStageReporter(), defaults: UserDefaults = .standard,
                buildVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown") {
        self.devices = devices
        self.make = make
        self.reporter = reporter
        self.defaults = defaults
        self.buildVersion = buildVersion
    }

    public static func systemDevices() -> [MTLDevice] {
        var list = MTLCopyAllDevices()
        if let preferred = MTLCreateSystemDefaultDevice() {
            list.removeAll { $0.registryID == preferred.registryID }
            list.insert(preferred, at: 0)
        }
        return list
    }

    /// True when this build already found no usable GPU: the model is told not to call figure or scene3d. Read back at.
    public var isUnavailableForThisBuild: Bool { defaults.string(forKey: Self.unavailableBuildKey) == buildVersion }

    /// Start building early on a background queue: each drawing stream calls it as it begins.
    public func warmUp() {
        DispatchQueue.global(qos: .userInitiated).async { _ = self.sharedRenderer() }
    }

    public func sharedRenderer() -> StageRenderer? {
        lock.lock()
        defer { lock.unlock() }
        if attempted { return renderer }
        attempted = true
        let list = devices()
        let names = list.map(\.name).joined(separator: ", ")
        var tried: [String] = []
        for (index, device) in list.enumerated() {
            tried.append(device.name)
            do {
                let made = try make(device)
                renderer = made
                if index > 0 {
                    reporter.log("3D renderer: \(device.name) after the default GPU failed")
                    reporter.track(event: "3d_renderer_default_gpu_failed", detail: "used=\(device.name) gpus=[\(names)] tried=[\(tried.joined(separator: ", "))]")
                }
                if let error = made.studioError {
                    reporter.track(event: "3d_studio_renderer_unavailable", detail: "gpu=\(device.name) gpus=[\(names)] error=\(error)")
                }
                return made
            } catch {
                reporter.log("3D renderer failed on \(device.name): \(error)")
            }
        }
        reporter.track(event: "3d_renderer_unavailable", detail: "gpus=[\(names)] tried=[\(tried.joined(separator: ", "))]")
        defaults.set(buildVersion, forKey: Self.unavailableBuildKey)
        return nil
    }
}
