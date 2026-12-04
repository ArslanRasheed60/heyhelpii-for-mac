import Foundation

/// The app supplies `configuredPath`.
public final class JobRootResolver: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: (path: String, at: Date)?
    private let paths: JobPaths
    private let files: any JobFileAccess
    private let configuredPath: @Sendable () -> String?
    private let now: @Sendable () -> Date

    public init(paths: JobPaths, files: any JobFileAccess, configuredPath: @escaping @Sendable () -> String? = { nil }, now: @escaping @Sendable () -> Date = { Date() }) {
        self.paths = paths
        self.files = files
        self.configuredPath = configuredPath
        self.now = now
    }

    public func root() -> String {
        lock.withLock {
            let time = now()
            if let cached, time.timeIntervalSince(cached.at) < JobLimits.workingDirectoryCacheSeconds { return cached.path }
            let path: String
            if let configured = JobText.nonEmpty(configuredPath()), files.isDirectory(atPath: configured) {
                path = configured
            } else {
                path = paths.defaultProjectsRoot
                try? files.createDirectory(atPath: path)
            }
            cached = (path, time)
            return path
        }
    }
}
