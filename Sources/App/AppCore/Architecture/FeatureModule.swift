import Foundation

/// One part of the app with its own life cycle: voice and drawing, the on-screen surfaces, or the work behind them.
///
/// A feature is built with the shared `AppContext`, publishes its interface in `context.features`, and is then driven
/// by `AppContainer`. Features do not import each other. To add one: make a module in `Sources/App` (or lower), conform
/// its root object to `FeatureModule`, and add it to the container in the app's entry point.
@MainActor
public protocol FeatureModule: AnyObject {
    /// A short name for logs and diagnostics.
    static var featureName: String { get }
    /// Loads stores and installs hooks. Called once for every feature before any of them starts. Opens no window.
    func prepare() async
    /// Begins the feature's work.
    func start() async
    /// Ends it. The app waits for this before it quits.
    func stop() async
}

extension FeatureModule {
    public func prepare() async {}
}

/// Owns the app's features and runs their life cycle in the order they were added.
@MainActor
public final class AppContainer {
    public let context: AppContext
    public private(set) var features: [any FeatureModule] = []

    public init(context: AppContext) {
        self.context = context
    }

    public func add(_ feature: any FeatureModule) {
        guard !features.contains(where: { $0 === feature }) else { return }
        features.append(feature)
    }

    /// The first feature of the given type.
    public func feature<Feature>(_ type: Feature.Type) -> Feature? {
        features.lazy.compactMap { $0 as? Feature }.first
    }

    public func prepareAll() async {
        for feature in features { await feature.prepare() }
    }

    /// Starts one feature. The app's launch starts features one by one where wiring has to happen in between.
    public func start(_ feature: any FeatureModule) async {
        guard features.contains(where: { $0 === feature }) else { return }
        await feature.start()
    }

    /// Starts every feature in the order they were added.
    public func startAll() async {
        for feature in features { await feature.start() }
    }

    /// Stops every feature in the order they were added.
    public func stopAll() async {
        for feature in features { await feature.stop() }
    }
}
