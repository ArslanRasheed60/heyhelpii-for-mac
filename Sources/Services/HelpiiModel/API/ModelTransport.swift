import Foundation

/// A streamed HTTP response as raw lines. Blank lines are preserved because Server-Sent Events use them as delimiters.
public struct ModelEventStream: Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var lines: AsyncThrowingStream<String, Error>

    public init(statusCode: Int, headers: [String: String] = [:], lines: AsyncThrowingStream<String, Error>) {
        self.statusCode = statusCode
        self.headers = headers
        self.lines = lines
    }
}

/// All network traffic goes through this, so tests can run without a real request.
public protocol ModelTransport: Sendable {
    func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func stream(for request: URLRequest) async throws -> ModelEventStream
}

public final class URLSessionModelTransport: ModelTransport, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ModelError.invalidResponse }
        return (data, http)
    }

    public func stream(for request: URLRequest) async throws -> ModelEventStream {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ModelError.invalidResponse }
        let lines = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                do {
                    // AsyncBytes.lines drops blank delimiter lines on this runtime, so frame the raw bytes.
                    var framer = SSELineFramer()
                    for try await byte in bytes {
                        try Task.checkCancellation()
                        if let line = try framer.append(byte) { continuation.yield(line) }
                    }
                    if let last = framer.finish() { continuation.yield(last) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value }
        }
        return ModelEventStream(statusCode: http.statusCode, headers: headers, lines: lines)
    }
}

/// Splits raw bytes into lines on LF, CR or CRLF and yields empty lines too. The behavior the existing client verified.
public struct SSELineFramer: Sendable {
    public static let maximumLineBytes = 8_388_608

    private var line = Data()
    private var sawCarriageReturn = false

    public init() {}

    public mutating func append(_ byte: UInt8) throws -> String? {
        if sawCarriageReturn {
            sawCarriageReturn = false
            if byte == 10 { return nil }
        }
        if byte == 10 || byte == 13 {
            let text = String(decoding: line, as: UTF8.self)
            line.removeAll(keepingCapacity: true)
            sawCarriageReturn = byte == 13
            return text
        }
        line.append(byte)
        guard line.count <= Self.maximumLineBytes else { throw ModelError.streamLineTooLong }
        return nil
    }

    public mutating func finish() -> String? {
        guard !line.isEmpty else { return nil }
        defer { line.removeAll() }
        return String(decoding: line, as: UTF8.self)
    }
}

/// Collects `data:` lines into one event payload per blank-line delimiter. Other SSE fields are ignored.
public struct SSEDataFramer: Sendable {
    private var dataLines: [String] = []

    public init() {}

    public mutating func consume(line: String) -> String? {
        if line.isEmpty { return flush() }
        guard line.hasPrefix("data:") else { return nil }
        var value = String(line.dropFirst(5))
        if value.hasPrefix(" ") { value.removeFirst() }
        dataLines.append(value)
        return nil
    }

    /// A stream can end without a final delimiter.
    public mutating func flush() -> String? {
        guard !dataLines.isEmpty else { return nil }
        defer { dataLines.removeAll(keepingCapacity: true) }
        return dataLines.joined(separator: "\n")
    }
}

/// Time and waiting are injected so watchdogs and backoff can be tested without real delays.
public protocol ModelClock: Sendable {
    func now() -> Date
    func sleep(seconds: TimeInterval) async throws
}

public struct SystemModelClock: ModelClock {
    public init() {}

    public func now() -> Date { Date() }

    public func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}
