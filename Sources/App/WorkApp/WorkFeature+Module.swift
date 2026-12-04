import AppCore

extension WorkFeature: FeatureModule {
    public static var featureName: String { "work" }

    public func stop() async { await shutdown() }
}
