import Foundation

public enum ProviderUnavailableReason: Sendable, Equatable {
    case regionUnsupported(provider: String, location: String?)
    case networkBlocksProvider(provider: String)

    /// The line the person reads, with the app's own name.
    public var line: String {
        switch self {
        case .regionUnsupported(let provider, let location):
            "HeyHelpii's voice uses \(provider), which isn't offered in \(location ?? "your region"), so I can't answer from here."
        case .networkBlocksProvider(let provider):
            "\(provider) can't be reached from this network. Something like a firewall, proxy or DNS filter appears to block it, so I can't answer until that's fixed."
        }
    }

    /// The internal-error report's event: stage `provider_unavailable`.
    public var event: String {
        switch self {
        case .regionUnsupported: "provider_region_unsupported"
        case .networkBlocksProvider: "provider_blocked_by_network"
        }
    }
}

/// - Only OpenAI is ever diagnosed, and the provider is named "OpenAI".
/// - A refusal that already says the region is unsupported needs no probe.
/// - Otherwise only a failure to reach OpenAI is diagnosed.
/// - The probe: `GET https://api.openai.com/v1/models`, no key, an ephemeral session, 4 s request and resource
///   timeouts, no waiting for connectivity. A 403 whose body names the unsupported region is that reason; a TLS failure
///   (-1200…-1206) or, when the app itself could not reach OpenAI, a missing host, refused connection or failed DNS
///   lookup (-1003, -1004, -1006) is a blocking network. Anything else, a timeout included, explains nothing.
/// - A found reason is kept for 600 s in one slot; nothing found is never kept.
public actor ProviderAvailabilityDiagnosis {
    public enum ProbeOutcome: Sendable, Equatable {
        case answered(status: Int, body: String)
        case failed(code: Int)
    }

    public enum FailureKind: Sendable, Equatable {
        case appCouldNotReachProvider
        case workerCouldNotReachProvider
    }

    public static let providerName = "OpenAI"
    public static let probeURL = URL(string: "https://api.openai.com/v1/models")!
    public static let probeTimeout: TimeInterval = 4
    public static let cacheSeconds: TimeInterval = 600
    public static let bodyLimit = 2000
    public static let tlsCodes: Set<Int> = Set(-1206 ... -1200)
    public static let unreachableCodes: Set<Int> = [-1003, -1004, -1006]
    static let regionMarkers = ["unsupported_country_region_territory", "country, region, or territory not supported"]

    public static let shared = ProviderAvailabilityDiagnosis()

    private let probe: @Sendable () async -> ProbeOutcome
    private let now: @Sendable () -> Date
    private var cached: (reason: ProviderUnavailableReason, at: Date)?

    public init(probe: @escaping @Sendable () async -> ProbeOutcome = ProviderAvailabilityDiagnosis.liveProbe, now: @escaping @Sendable () -> Date = Date.init) {
        self.probe = probe
        self.now = now
    }

    /// The reason a failed request to `provider` could not answer, or nil when there is none to tell.
    public func diagnose(_ error: Error, provider: LLMProvider) async -> ProviderUnavailableReason? {
        guard provider == .openai else { return nil }
        if let refusal = Self.regionRefusal(in: error) {
            cached = (refusal, now())
            return refusal
        }
        guard let kind = Self.failureKind(error) else { return nil }
        if let cached, now().timeIntervalSince(cached.at) < Self.cacheSeconds { return cached.reason }
        guard let reason = Self.reason(for: await probe(), kind: kind) else { return nil }
        cached = (reason, now())
        return reason
    }

    /// A refusal from OpenAI that already names the unsupported region.
    static func regionRefusal(in error: Error) -> ProviderUnavailableReason? {
        guard case .api(let failure) = error as? ModelError, failure.status == 403 else { return nil }
        let text = [failure.type, failure.message].compactMap { $0 }.joined(separator: " ").lowercased()
        guard regionMarkers.contains(where: text.contains) else { return nil }
        return .regionUnsupported(provider: providerName, location: nil)
    }

    static func failureKind(_ error: Error) -> FailureKind? {
        if case .network = error as? ModelError { return .appCouldNotReachProvider }
        if let urlError = error as? URLError, urlError.code != .cancelled { return .appCouldNotReachProvider }
        return nil
    }

    public static func reason(for outcome: ProbeOutcome, kind: FailureKind) -> ProviderUnavailableReason? {
        switch outcome {
        case .answered(let status, let body):
            let lowered = body.lowercased()
            guard status == 403, regionMarkers.contains(where: lowered.contains) else { return nil }
            return .regionUnsupported(provider: providerName, location: nil)
        case .failed(let code):
            if tlsCodes.contains(code) { return .networkBlocksProvider(provider: providerName) }
            if kind == .appCouldNotReachProvider, unreachableCodes.contains(code) { return .networkBlocksProvider(provider: providerName) }
            return nil
        }
    }

    public static let liveProbe: @Sendable () async -> ProbeOutcome = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = probeTimeout
        configuration.timeoutIntervalForResource = probeTimeout
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(from: probeURL)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return .answered(status: status, body: String(decoding: data.prefix(bodyLimit), as: UTF8.self))
        } catch {
            return .failed(code: (error as NSError).code)
        }
    }
}
