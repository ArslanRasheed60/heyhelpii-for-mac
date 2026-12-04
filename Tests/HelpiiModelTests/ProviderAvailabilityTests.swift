import Foundation
import Testing

@testable import HelpiiModel

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

@Suite struct ProviderAvailabilityTests {
    private let network = ModelError.network("offline", code: -1009)

    @Test func theProbeResultMapsToReasons() {
        typealias D = ProviderAvailabilityDiagnosis
        #expect(D.reason(for: .answered(status: 403, body: #"{"error":{"code":"unsupported_country_region_territory"}}"#), kind: .appCouldNotReachProvider)
            == .regionUnsupported(provider: "OpenAI", location: nil))
        #expect(D.reason(for: .answered(status: 403, body: "Country, region, or territory not supported"), kind: .workerCouldNotReachProvider)
            == .regionUnsupported(provider: "OpenAI", location: nil))
        #expect(D.reason(for: .answered(status: 403, body: "forbidden"), kind: .appCouldNotReachProvider) == nil)
        #expect(D.reason(for: .answered(status: 401, body: "unsupported_country_region_territory"), kind: .appCouldNotReachProvider) == nil)
        for code in -1206 ... -1200 {
            #expect(D.reason(for: .failed(code: code), kind: .workerCouldNotReachProvider) == .networkBlocksProvider(provider: "OpenAI"))
        }
        for code in [-1003, -1004, -1006] {
            #expect(D.reason(for: .failed(code: code), kind: .appCouldNotReachProvider) == .networkBlocksProvider(provider: "OpenAI"))
            #expect(D.reason(for: .failed(code: code), kind: .workerCouldNotReachProvider) == nil)
        }
        #expect(D.reason(for: .failed(code: -1001), kind: .appCouldNotReachProvider) == nil)
        #expect(D.reason(for: .answered(status: 200, body: ""), kind: .appCouldNotReachProvider) == nil)
    }

    @Test func theLinesNameTheProviderAndTheRegion() {
        #expect(ProviderUnavailableReason.regionUnsupported(provider: "OpenAI", location: nil).line
            == "HeyHelpii's voice uses OpenAI, which isn't offered in your region, so I can't answer from here.")
        #expect(ProviderUnavailableReason.networkBlocksProvider(provider: "OpenAI").line
            == "OpenAI can't be reached from this network. Something like a firewall, proxy or DNS filter appears to block it, so I can't answer until that's fixed.")
        #expect(ProviderUnavailableReason.networkBlocksProvider(provider: "OpenAI").event == "provider_blocked_by_network")
    }

    @Test func onlyOpenAIIsDiagnosedAndOnlyAFailureToReachIt() async {
        let probes = Box(0)
        let diagnosis = ProviderAvailabilityDiagnosis(probe: { probes.value += 1; return .failed(code: -1004) })
        #expect(await diagnosis.diagnose(network, provider: .anthropic) == nil)
        #expect(await diagnosis.diagnose(ModelError.api(APIFailure(status: 500, message: "x")), provider: .openai) == nil)
        #expect(probes.value == 0)
        #expect(await diagnosis.diagnose(network, provider: .openai) == .networkBlocksProvider(provider: "OpenAI"))
        #expect(probes.value == 1)
    }

    @Test func aRegionRefusalNeedsNoProbe() async {
        let probes = Box(0)
        let diagnosis = ProviderAvailabilityDiagnosis(probe: { probes.value += 1; return .answered(status: 200, body: "") })
        let refusal = ModelError.api(APIFailure(status: 403, type: "request_forbidden", message: "Country, region, or territory not supported"))
        #expect(await diagnosis.diagnose(refusal, provider: .openai) == .regionUnsupported(provider: "OpenAI", location: nil))
        #expect(probes.value == 0)
    }

    @Test func aFoundReasonIsKeptTenMinutesAndNothingFoundIsNeverKept() async {
        let probes = Box(0)
        let answer = Box(ProviderAvailabilityDiagnosis.ProbeOutcome.failed(code: -1001))
        let clock = Box(Date(timeIntervalSince1970: 0))
        let diagnosis = ProviderAvailabilityDiagnosis(probe: { probes.value += 1; return answer.value }, now: { clock.value })
        #expect(await diagnosis.diagnose(network, provider: .openai) == nil)
        answer.value = .failed(code: -1202)
        #expect(await diagnosis.diagnose(network, provider: .openai) == .networkBlocksProvider(provider: "OpenAI"))
        #expect(probes.value == 2)
        answer.value = .answered(status: 200, body: "")
        clock.value = clock.value.addingTimeInterval(599)
        #expect(await diagnosis.diagnose(network, provider: .openai) == .networkBlocksProvider(provider: "OpenAI"))
        #expect(probes.value == 2)
        clock.value = clock.value.addingTimeInterval(2)
        #expect(await diagnosis.diagnose(network, provider: .openai) == nil)
        #expect(probes.value == 3)
    }

    @Test func theNetworkErrorKeepsItsCode() {
        #expect(ModelFailureCopy.classify(ModelError.network("x", code: -1004)) == .network)
        #expect(ProviderAvailabilityDiagnosis.probeTimeout == 4)
        #expect(ProviderAvailabilityDiagnosis.cacheSeconds == 600)
    }
}
