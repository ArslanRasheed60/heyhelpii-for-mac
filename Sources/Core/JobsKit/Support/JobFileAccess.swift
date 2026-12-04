import Foundation

/// All persistence in this package goes through this protocol. Paths are absolute.
public protocol JobFileAccess: Sendable {
    func fileExists(atPath path: String) -> Bool
    func isDirectory(atPath path: String) -> Bool
    func readData(atPath path: String) throws -> Data
    func writeDataAtomically(_ data: Data, toPath path: String) throws
    func createDirectory(atPath path: String) throws
    func removeItem(atPath path: String) throws
    func contentsOfDirectory(atPath path: String) throws -> [String]
    func modificationDate(atPath path: String) -> Date?
}

extension JobFileAccess {
    public func readText(atPath path: String) -> String? {
        guard let data = try? readData(atPath: path) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func writeText(_ text: String, toPath path: String) throws {
        try createDirectory(atPath: JobText.parent(path))
        try writeDataAtomically(Data(text.utf8), toPath: path)
    }
}

/// FileManager-backed access for the app.
public struct LocalJobFileAccess: JobFileAccess {
    public init() {}

    public func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    public func isDirectory(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    public func readData(atPath path: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path))
    }

    public func writeDataAtomically(_ data: Data, toPath path: String) throws {
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    public func createDirectory(atPath path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    public func removeItem(atPath path: String) throws {
        try FileManager.default.removeItem(atPath: path)
    }

    public func contentsOfDirectory(atPath path: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: path)
    }

    public func modificationDate(atPath path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}

/// Thread-safe in-memory file tree for tests and previews.
public final class InMemoryJobFileAccess: JobFileAccess, @unchecked Sendable {
    public enum Failure: Error { case missing(String), injected(String) }

    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var directories: Set<String> = ["/"]
    private var dates: [String: Date] = [:]
    public var failingWritePaths: Set<String> = []
    public var failingDirectoryPaths: Set<String> = []
    public private(set) var writeCount = 0

    public init() {}

    public func fileExists(atPath path: String) -> Bool {
        lock.withLock { files[path] != nil || directories.contains(path) }
    }

    public func isDirectory(atPath path: String) -> Bool {
        lock.withLock { directories.contains(path) }
    }

    public func readData(atPath path: String) throws -> Data {
        try lock.withLock {
            guard let data = files[path] else { throw Failure.missing(path) }
            return data
        }
    }

    public func writeDataAtomically(_ data: Data, toPath path: String) throws {
        try lock.withLock {
            if failingWritePaths.contains(path) { throw Failure.injected(path) }
            files[path] = data
            writeCount += 1
        }
    }

    public func createDirectory(atPath path: String) throws {
        try lock.withLock {
            if failingDirectoryPaths.contains(path) { throw Failure.injected(path) }
            var current = path
            while current != "/" && !current.isEmpty {
                directories.insert(current)
                current = JobText.parent(current)
            }
        }
    }

    public func removeItem(atPath path: String) throws {
        lock.withLock {
            files[path] = nil
            directories.remove(path)
            for key in files.keys where key.hasPrefix(path + "/") { files[key] = nil }
            for key in directories where key.hasPrefix(path + "/") { directories.remove(key) }
        }
    }

    public func contentsOfDirectory(atPath path: String) throws -> [String] {
        try lock.withLock {
            guard directories.contains(path) else { throw Failure.missing(path) }
            let prefix = path.hasSuffix("/") ? path : path + "/"
            var names = Set<String>()
            for key in Array(files.keys) + Array(directories) where key.hasPrefix(prefix) {
                let rest = key.dropFirst(prefix.count)
                if let first = rest.split(separator: "/").first { names.insert(String(first)) }
            }
            return names.sorted()
        }
    }

    public func modificationDate(atPath path: String) -> Date? {
        lock.withLock { dates[path] }
    }

    public func setModificationDate(_ date: Date, atPath path: String) {
        lock.withLock { dates[path] = date }
    }

    public var allFilePaths: [String] {
        lock.withLock { files.keys.sorted() }
    }
}
