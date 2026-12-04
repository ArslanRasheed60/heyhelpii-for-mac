import Foundation

/// The app's chimes.
public enum Chime: Int, Sendable, Hashable, CaseIterable {
    case textOpen = 0
    case textSend
    case textReceive
    case textClose
    case agentDone
    case agentClose
    case agentLaunch
    case hatching
    case helpiiQuestion
    case agentNeedsYou
    case helpiiSurprised
    case connectionQuestion
    case skillUp
    case skillDown
    case steerTapback
    case homeReveal
    case helpiiReveal
    case integrationPop
    case revealBoot

    public static let resourceExtension = "wav"

    public var resourceName: String {
        switch self {
        case .textOpen: "helpii-text-open"
        case .textSend: "helpii-text-send"
        case .textReceive: "helpii-text-receive"
        case .textClose: "helpii-text-close"
        case .agentDone: "agent-done"
        case .agentClose: "agent-close"
        case .agentLaunch: "agent-launch"
        case .hatching: "hatching"
        case .helpiiQuestion: "helpii-question"
        case .agentNeedsYou: "agent-needs-you"
        case .helpiiSurprised: "helpii-surprised"
        case .connectionQuestion: "connection-question"
        case .skillUp: "skill-up"
        case .skillDown: "skill-down"
        case .steerTapback: "tapback-thumbs-up"
        case .homeReveal: "home-reveal"
        case .helpiiReveal: "helpii-reveal"
        case .integrationPop: "integration-pop"
        case .revealBoot: "reveal-boot"
        }
    }

    public var fileName: String { "\(resourceName).\(Self.resourceExtension)" }

    /// What plays when this chime's own file is missing. The other chimes just log.
    public var missingFileFallback: Chime? {
        switch self {
        case .homeReveal: .hatching
        case .helpiiReveal, .integrationPop: .skillUp
        default: nil
        }
    }
}

/// When a chime may start relative to the output waking up.
public enum ChimeLeadIn {
    public static let standardSeconds = 0.09
    public static let bluetoothSeconds = 0.5
    public static let warmupFreshnessSeconds = 3.0

    public static func base(outputIsBluetooth: Bool) -> TimeInterval {
        outputIsBluetooth ? bluetoothSeconds : standardSeconds
    }

    /// Seconds to wait before playing, or nil to play now. `warmupAge` is nil when no warm-up is recorded.
    public static func delay(alreadyRendering: Bool, base: TimeInterval, warmupAge: TimeInterval?, needsWarmUp: Bool) -> TimeInterval? {
        if alreadyRendering { return nil }
        guard let warmupAge, warmupAge <= warmupFreshnessSeconds else { return base }
        if warmupAge < base { return base - warmupAge }
        return needsWarmUp ? base : nil
    }
}

/// The silent file played at volume 0 to wake the output: 0.75 s, 48 kHz, mono, 16-bit PCM.
public enum ChimeSilence {
    public static let warmupSeconds = 0.75
    public static let warmupSampleRate = 48_000

    public static let warmupWAV = wav(seconds: warmupSeconds, sampleRate: warmupSampleRate)

    static func wav(seconds: Double, sampleRate: Int) -> Data {
        let dataSize = UInt32(Int(Double(sampleRate) * seconds) * 2)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(dataSize + 36)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}
