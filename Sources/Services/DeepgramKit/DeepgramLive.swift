import Foundation

public enum DeepgramError: LocalizedError, Equatable {
    case rejected(status: Int)
    case noAudio
    case connection

    public var errorDescription: String? {
        switch self {
        case .rejected(let status):
            status == 401 || status == 403 ? "Deepgram didn't accept that key." : "Deepgram returned an error (\(status))."
        case .noAudio: "Deepgram returned no audio."
        case .connection: "Can't reach Deepgram right now."
        }
    }
}

/// Compiled and not run by tests: it needs the network and a key. `finish` flushes with `Finalize` and always ends: on
/// the flushed result, a failure, or the time limit.
@MainActor
public final class DeepgramListenSession {
    public var onText: ((String) -> Void)?
    public var onEnded: ((Result<String, DeepgramError>) -> Void)?

    private let task: URLSessionWebSocketTask
    private var transcript = DeepgramTranscript()
    private var hasEnded = false
    private var isFinishing = false
    private var limit: Task<Void, Never>?

    public var text: String { transcript.text }

    public init(key: String, sampleRate: Int, language: String?, keyterms: [String], session: URLSession = .shared) {
        var request = URLRequest(url: DeepgramAPI.listenURL(sampleRate: sampleRate, language: language, keyterms: keyterms))
        request.setValue(DeepgramAPI.authorization(key: key), forHTTPHeaderField: "Authorization")
        task = session.webSocketTask(with: request)
    }

    public func start() {
        task.resume()
        receive()
    }

    public func append(_ pcm16: Data) {
        guard !hasEnded, !isFinishing, !pcm16.isEmpty else { return }
        task.send(.data(pcm16)) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor [weak self] in self?.failed() }
        }
    }

    public func finish(limitSeconds: Double) {
        guard !hasEnded, !isFinishing else { return }
        isFinishing = true
        task.send(.string(#"{"type":"Finalize"}"#)) { _ in }
        limit = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(limitSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.end(.success(self.transcript.text))
        }
    }

    public func cancel() {
        hasEnded = true
        limit?.cancel()
        task.cancel(with: .normalClosure, reason: nil)
    }

    private func receive() {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, !self.hasEnded else { return }
                switch result {
                case .failure:
                    self.failed()
                case .success(let message):
                    self.handle(message)
                    if !self.hasEnded { self.receive() }
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data?
        switch message {
        case .data(let value): data = value
        case .string(let value): data = Data(value.utf8)
        @unknown default: data = nil
        }
        guard let data, let result = DeepgramResult.parse(data) else { return }
        transcript.apply(result)
        onText?(transcript.text)
        if isFinishing, result.fromFinalize { end(.success(transcript.text)) }
    }

    /// What the service said when it refused or closed: the HTTP status phrase (a 402 reads "payment required") and the
    /// close reason, for the account-refusal check.
    public private(set) var failureDetail: String?

    private func failed() {
        // What arrived before a drop at the end of a press is still the answer.
        if isFinishing, !transcript.text.isEmpty { return end(.success(transcript.text)) }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
        failureDetail = [status.map { HTTPURLResponse.localizedString(forStatusCode: $0) }, reason].compactMap { $0 }.joined(separator: " ")
        end(.failure(status.map { $0 >= 400 ? .rejected(status: $0) : .connection } ?? .connection))
    }

    private func end(_ result: Result<String, DeepgramError>) {
        guard !hasEnded else { return }
        hasEnded = true
        limit?.cancel()
        task.send(.string(#"{"type":"CloseStream"}"#)) { _ in }
        task.cancel(with: .normalClosure, reason: nil)
        onEnded?(result)
    }
}

/// `POST /v1/speak`, streamed. Compiled and not run by tests: it needs the network and a key.
public enum DeepgramSpeak {
    static let chunkBytes = 4_800

    /// One line to speak. The key goes only in the `Authorization` header.
    public static func request(text: String, voice: String?, key: String) throws -> URLRequest {
        var request = URLRequest(url: DeepgramAPI.speakURL(voice: voice))
        request.httpMethod = "POST"
        request.setValue(DeepgramAPI.authorization(key: key), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
        return request
    }

    public static func stream(text: String, voice: String?, key: String, session: URLSession = .shared, chunk: (Data) async -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: try request(text: text, voice: voice, key: key))
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw DeepgramError.rejected(status: status) }
        var pending = Data()
        var sent = false
        for try await byte in bytes {
            pending.append(byte)
            if pending.count >= chunkBytes {
                await chunk(pending)
                sent = true
                pending = Data()
            }
        }
        // PCM16: never a half sample.
        if pending.count % 2 == 1 { pending.removeLast() }
        if !pending.isEmpty {
            await chunk(pending)
            sent = true
        }
        if !sent { throw DeepgramError.noAudio }
    }
}
