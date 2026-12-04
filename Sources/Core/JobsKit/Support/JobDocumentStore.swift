import Foundation

public struct JobDocumentStore: Sendable {
    public let directory: String
    public let files: any JobFileAccess

    public init(directory: String, files: any JobFileAccess) {
        self.directory = directory
        self.files = files
    }

    public func path(forKey key: String) -> String {
        JobText.join(directory, key + ".json")
    }

    public func data(forKey key: String) -> Data? {
        try? files.readData(atPath: path(forKey: key))
    }

    public func set(_ data: Data?, forKey key: String) throws {
        let target = path(forKey: key)
        guard let data else {
            if files.fileExists(atPath: target) { try files.removeItem(atPath: target) }
            return
        }
        try files.createDirectory(atPath: directory)
        try files.writeDataAtomically(data, toPath: target)
    }

    public func bool(forKey key: String) -> Bool {
        guard let data = data(forKey: key) else { return false }
        return (try? JSONDecoder().decode(Bool.self, from: data)) ?? false
    }

    public func setBool(_ value: Bool, forKey key: String) throws {
        try set(try JSONEncoder().encode(value), forKey: key)
    }
}

public struct JobPaths: Sendable, Equatable {
    /// `~/Library/Application Support/HeyHelpii` in the app.
    public let support: String

    public init(support: String) {
        self.support = support
    }

    public static func applicationSupport() -> JobPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return JobPaths(support: base.appendingPathComponent("HeyHelpii", isDirectory: true).path)
    }

    public var defaults: String { JobText.join(support, "JobState") }
    public var defaultProjectsRoot: String { JobText.join(support, "projects") }
    public var helpiiApps: String { JobText.join(support, "HelpiiApps") }
}

/// JSON coding used by every job document: ISO-8601 dates.
public enum JobJSON {
    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
