import Foundation
import OSLog
import IOKit

public struct LiveLogRunner: DiagnosticsLogRunning {
    public init() {}
    public func run(arguments: [String], timeout: Double) -> LogRunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .launchFailed(error) }
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return .timedOut
        }
        process.waitUntilExit()
        return .exited(status: process.terminationStatus, output: box.data)
    }
}

public struct LiveFallbackLogReader: FallbackLogReading {
    public init() {}
    public func entries(since: Date) -> [FallbackLogEntry] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let items = try? store.getEntries(at: store.position(date: since)) else { return [] }
        return items.compactMap { item in
            guard let log = item as? OSLogEntryLog else { return nil }
            return FallbackLogEntry(date: log.date, level: log.level.rawValue, subsystem: log.subsystem,
                                    category: log.category, message: log.composedMessage)
        }
    }
}

public enum LiveSystemInfo {
    public static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }

    /// `AppleClamshellState` of `IOPMrootDomain`; nil when absent.
    public static func laptopLidClosed() -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    public static var macOSVersionText: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}
