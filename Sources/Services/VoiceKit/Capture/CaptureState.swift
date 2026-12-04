import Foundation

/// Accumulates PCM16 and emits once at least 4800 bytes are waiting. The emitted chunk is everything accumulated, so it
/// can be longer than 100 ms when a sample buffer is. Stop flushes the tail.
public struct PCM16Chunker: Sendable, Equatable {
    public static let chunkBytes = VoiceAudioMath.captureChunkBytes

    private var accumulated = Data()

    public init() {}

    public var pendingByteCount: Int { accumulated.count }

    public mutating func append(_ bytes: Data) -> Data? {
        accumulated.append(bytes)
        guard accumulated.count >= Self.chunkBytes else { return nil }
        defer { accumulated = Data() }
        return accumulated
    }

    public mutating func flush() -> Data? {
        guard !accumulated.isEmpty else { return nil }
        defer { accumulated = Data() }
        return accumulated
    }
}

/// The capture watchdog: a 0.5 s tick, a 1.0 s stall, then a ladder of three rebuilds at least 1.5 s apart.
public struct CaptureLiveness: Sendable, Equatable {
    public static let tickSeconds = 0.5
    public static let stallSeconds = 1.0
    public static let rebuildSpacingSeconds = 1.5
    public static let maximumRebuildAttempts = 3

    public enum Decision: Sendable, Equatable {
        case none
        case rebuild(attempt: Int, reason: String)
        /// Reported once, until audio flows again.
        case gaveUp
    }

    public var isCaptureDesired = false
    public private(set) var lastSampleDeliveredAt: TimeInterval?
    public private(set) var rebuildAttempts = 0
    public private(set) var lastRebuildAt: TimeInterval?
    public private(set) var hasReportedRebuildGaveUp = false

    public init() {}

    public mutating func beginCapture() {
        isCaptureDesired = true
        lastSampleDeliveredAt = nil
        rebuildAttempts = 0
        lastRebuildAt = nil
        hasReportedRebuildGaveUp = false
    }

    public mutating func endCapture() {
        isCaptureDesired = false
    }

    public mutating func sampleDelivered(at now: TimeInterval) {
        lastSampleDeliveredAt = now
    }

    public mutating func tick(now: TimeInterval) -> Decision {
        guard isCaptureDesired, let lastSampleDeliveredAt else { return .none }
        guard now - lastSampleDeliveredAt > Self.stallSeconds else {
            rebuildAttempts = 0
            hasReportedRebuildGaveUp = false
            return .none
        }
        if let lastRebuildAt, now - lastRebuildAt < Self.rebuildSpacingSeconds { return .none }
        guard rebuildAttempts < Self.maximumRebuildAttempts else {
            guard !hasReportedRebuildGaveUp else { return .none }
            hasReportedRebuildGaveUp = true
            return .gaveUp
        }
        rebuildAttempts += 1
        lastRebuildAt = now
        return .rebuild(attempt: rebuildAttempts, reason: "stall")
    }
}

/// Windows of 2.5 s without an audible chunk, for the hands-free lane's legacy capture: rebuild, then try the built-in,
/// then give up.
public struct LegacyCaptureLiveness: Sendable, Equatable {
    public static let windowSeconds = 2.5

    public enum Decision: Sendable, Equatable {
        case none, rebuild, failOverToBuiltIn
        /// `legacy_capture_dead`, then `transportDidFail("no audio came from the microphone capture")`.
        case dead
    }

    public static let deadTransportMessage = "no audio came from the microphone capture"

    private var windowStart: TimeInterval?
    private var sawAudibleChunk = false
    private var silentWindows = 0

    public init() {}

    public mutating func chunk(level: Double) {
        if level > 0 { sawAudibleChunk = true }
    }

    public mutating func tick(now: TimeInterval) -> Decision {
        guard let start = windowStart else {
            windowStart = now
            return .none
        }
        guard now - start >= Self.windowSeconds else { return .none }
        windowStart = now
        defer { sawAudibleChunk = false }
        guard !sawAudibleChunk else {
            silentWindows = 0
            return .none
        }
        silentWindows += 1
        switch silentWindows {
        case 1: return .rebuild
        case 2: return .failOverToBuiltIn
        default: return .dead
        }
    }
}

/// While a reply is coming on a Bluetooth microphone, capture stays open with deliveries muted so the headset does not
/// change profile.
public struct BluetoothHold: Sendable, Equatable {
    public static let pollSeconds = 0.25
    public static let playedOutIdleSeconds = 5.0
    public static let noReplySeconds = 20.0
    public static let hardCapSeconds = 300.0

    public enum Lane: Sendable, Equatable { case brain, fullVoice }

    public enum CloseReason: Sendable, Equatable {
        case playedOut, noReply, hardCap, newPress, replacedByNewerPress, newCaptureStarting

        public func logText(lane: Lane) -> String {
            switch self {
            case .playedOut: lane == .brain ? "the reply played out" : "turn played out"
            case .noReply: lane == .brain ? "no reply came" : "no response for this hold"
            case .hardCap: "hard cap"
            case .newPress: "a new press"
            case .replacedByNewerPress: "replaced by a newer press"
            case .newCaptureStarting: "new capture starting"
            }
        }
    }

    public let startedAt: TimeInterval
    private var idleSince: TimeInterval?

    public init(startedAt: TimeInterval) {
        self.startedAt = startedAt
    }

    /// `replyStarted`: some reply audio has begun for this hold. `audioIsPlaying`: anything is still queued or playing.
    public mutating func poll(now: TimeInterval, replyStarted: Bool, audioIsPlaying: Bool) -> CloseReason? {
        let total = now - startedAt
        if total >= Self.hardCapSeconds { return .hardCap }
        guard replyStarted else {
            return total >= Self.noReplySeconds ? .noReply : nil
        }
        guard !audioIsPlaying else {
            idleSince = nil
            return nil
        }
        let since = idleSince ?? now
        idleSince = since
        return now - since >= Self.playedOutIdleSeconds ? .playedOut : nil
    }
}

/// The soft cap on chunks waiting for a consumer that is not ready yet: 600 chunks, 60 s. Overflow logs once and drops.
public struct PendingAudioChunks: Sendable, Equatable {
    public static let softCap = 600
    public static let overflowLog = "mic buffer overflow — dropping chunks past 600"

    public private(set) var chunks: [Data] = []
    public private(set) var hasLoggedOverflow = false

    public init() {}

    /// `true` when this call crossed the cap for the first time, so the caller logs it.
    public mutating func append(_ chunk: Data) -> Bool {
        guard chunks.count < Self.softCap else {
            defer { hasLoggedOverflow = true }
            return !hasLoggedOverflow
        }
        chunks.append(chunk)
        return false
    }

    public mutating func drain() -> [Data] {
        defer {
            chunks = []
            hasLoggedOverflow = false
        }
        return chunks
    }
}
