import Foundation
import SystemContext
import Testing
@testable import AppCore

@MainActor private protocol GreetingInterface: AnyObject {
    func greet() -> String
}

@MainActor private final class Greeter: GreetingInterface {
    func greet() -> String { "hello" }
}

@MainActor private final class Recorder {
    var events: [String] = []
}

@MainActor private final class SampleFeature: FeatureModule {
    static var featureName: String { "sample" }
    let name: String
    let recorder: Recorder

    init(_ name: String, _ recorder: Recorder) {
        self.name = name
        self.recorder = recorder
    }

    func prepare() async { recorder.events.append("prepare \(name)") }
    func start() { recorder.events.append("start \(name)") }
    func stop() async { recorder.events.append("stop \(name)") }
}

@MainActor private final class QuietFeature: FeatureModule {
    static var featureName: String { "quiet" }
    var started = false
    func start() async { started = true }
    func stop() async { started = false }
}

@MainActor @Suite struct FeatureRegistryTests {
    @Test func anInterfaceIsFoundOnlyWhileItsProviderLives() {
        let registry = FeatureRegistry()
        #expect(registry.resolve((any GreetingInterface).self) == nil)
        var greeter: Greeter? = Greeter()
        registry.provide((any GreetingInterface).self, by: greeter)
        #expect(registry.resolve((any GreetingInterface).self)?.greet() == "hello")
        // Held weakly: the registry does not keep a feature alive.
        greeter = nil
        #expect(registry.resolve((any GreetingInterface).self) == nil)
    }

    @Test func providingNilWithdrawsAndInterfacesDoNotMix() {
        let registry = FeatureRegistry()
        let greeter = Greeter()
        registry.provide((any GreetingInterface).self, by: greeter)
        #expect(registry.work == nil && registry.companion == nil && registry.surfaces == nil)
        registry.provide((any GreetingInterface).self, by: nil)
        #expect(registry.resolve((any GreetingInterface).self) == nil)
    }
}

@MainActor @Suite struct AppContainerTests {
    private func context() -> AppContext {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("container-\(UUID().uuidString)")
        let ring = APIKeyRing(defaults: UserDefaults(suiteName: "container-\(UUID().uuidString)") ?? .standard, secrets: InMemoryKeyRingSecretStore())
        return AppContext(
            paths: AppPaths(support: folder), defaults: .standard, assets: BundledAssets(roots: []),
            keys: CachedAPIKeyProvider(ring: ring), capture: CaptureRegistry(policy: WindowCapturePolicy { [] }))
    }

    @Test func featuresPrepareStartAndStopInTheOrderAdded() async {
        let recorder = Recorder()
        let container = AppContainer(context: context())
        let first = SampleFeature("a", recorder), second = SampleFeature("b", recorder)
        container.add(first)
        container.add(second)
        container.add(first)  // Adding twice changes nothing.
        #expect(container.features.count == 2)
        await container.prepareAll()
        await container.startAll()
        await container.stopAll()
        #expect(recorder.events == ["prepare a", "prepare b", "start a", "start b", "stop a", "stop b"])
    }

    @Test func oneFeatureCanBeStartedByItselfAndFoundByType() async {
        let recorder = Recorder()
        let container = AppContainer(context: context())
        let sample = SampleFeature("a", recorder), quiet = QuietFeature()
        container.add(sample)
        container.add(quiet)
        await container.start(quiet)
        #expect(quiet.started)
        #expect(recorder.events.isEmpty)
        #expect(container.feature(QuietFeature.self) === quiet)
        // A feature that was never added is not started.
        let stranger = QuietFeature()
        await container.start(stranger)
        #expect(!stranger.started)
        // `prepare` is optional: a feature without one is skipped quietly.
        await container.prepareAll()
        #expect(recorder.events == ["prepare a"])
    }
}
