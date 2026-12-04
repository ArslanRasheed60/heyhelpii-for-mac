import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SettingsKit

@MainActor
final class FakeModels: ModelsSettingsServices {
    var source: (provider: String, revision: String)? = ("Anthropic", "r1")
    let effortScale = ["low", "medium", "high", "xhigh", "max"]
    let groups = [
        ModelsPageGroup(id: "voice", title: "Voice", recommendedEffort: "low"),
        ModelsPageGroup(id: "agents", title: "Agents", recommendedEffort: "high"),
        ModelsPageGroup(id: "background", title: "Background tasks", recommendedEffort: "medium"),
    ]
    var catalog = [
        ModelsPageChoice(id: "claude-big", label: "Big", effortLevels: ["low", "medium", "high", "xhigh", "max"]),
        ModelsPageChoice(id: "plain", label: "Plain"),
    ]
    var loads = 0
    var defaultModelID: String? = "claude-big"
    var models: [String: String] = [:]
    var efforts: [String: String] = [:]
    var opened = 0

    func loadModels() async throws -> [ModelsPageChoice] {
        loads += 1
        return catalog
    }
    func groupModelID(_ group: String) -> String? { models[group] }
    func setGroupModel(_ id: String?, group: String) { models[group] = id }
    func groupEffort(_ group: String) -> String? { efforts[group] }
    func setGroupEffort(_ effort: String?, group: String) { efforts[group] = effort }
    func openAPIKeys() { opened += 1 }
}

@MainActor
@Suite struct ModelsPageTests {
    private let scale = ["low", "medium", "high", "xhigh", "max"]
    private let agents = ModelsPageGroup(id: "agents", title: "Agents", recommendedEffort: "high")
    private let voice = ModelsPageGroup(id: "voice", title: "Voice", recommendedEffort: "low")

    @Test func rowsListTheKeysModelsAfterTheDefault() {
        let models = [ModelsPageChoice(id: "a", label: "A", effortLevels: ["low", "high"]), ModelsPageChoice(id: "b", label: "B")]
        let row = ModelsSettingsModel.row(group: agents, models: models, defaultModelID: "b", chosenModelID: nil, chosenEffort: nil, scale: scale)
        #expect(row.defaultLabel == "Same as default (B)")
        #expect(row.modelOptions.map(\.id) == ["a", "b"])
        #expect(row.selectedModelID == "")
        #expect(row.effortOptions.isEmpty)  // B has no effort setting.
        let unlisted = ModelsSettingsModel.row(group: agents, models: models, defaultModelID: "gone", chosenModelID: "gone", chosenEffort: nil, scale: scale)
        #expect(unlisted.defaultLabel == "Same as default (A)")
        #expect(unlisted.selectedModelID == "")
    }

    @Test func theRecommendedEffortIsMarkedOrTheNearest() {
        let models = [ModelsPageChoice(id: "a", label: "A", effortLevels: ["low", "medium", "high"]), ModelsPageChoice(id: "g", label: "G", effortLevels: ["low", "high"])]
        let row = ModelsSettingsModel.row(group: agents, models: models, defaultModelID: "a", chosenModelID: nil, chosenEffort: nil, scale: scale)
        #expect(row.effortOptions.map(\.label) == ["Low", "Medium", "High (recommended)"])
        #expect(row.selectedEffort == "high")
        #expect(row.warning == nil)
        let background = ModelsPageGroup(id: "background", title: "Background tasks", recommendedEffort: "medium")
        let nearest = ModelsSettingsModel.row(group: background, models: models, defaultModelID: "a", chosenModelID: "g", chosenEffort: nil, scale: scale)
        #expect(nearest.recommendedEffort == "low")  // A tie goes to the lower one.
        #expect(ModelsSettingsModel.nearest("max", in: ["low", "high"], scale: scale) == "high")
    }

    @Test func warningsFollowTheDirection() {
        #expect(ModelsSettingsModel.warning(group: "voice", effort: "high", recommended: "low", scale: scale) == ModelsCopy.slowerVoice)
        #expect(ModelsSettingsModel.warning(group: "background", effort: "high", recommended: "medium", scale: scale) == ModelsCopy.slower)
        #expect(ModelsSettingsModel.warning(group: "agents", effort: "low", recommended: "high", scale: scale) == ModelsCopy.fasterAgents)
        #expect(ModelsSettingsModel.warning(group: "background", effort: "low", recommended: "medium", scale: scale) == nil)
        let models = [ModelsPageChoice(id: "a", label: "A", effortLevels: scale)]
        let row = ModelsSettingsModel.row(group: voice, models: models, defaultModelID: "a", chosenModelID: nil, chosenEffort: "max", scale: scale)
        #expect(row.warning == ModelsCopy.slowerVoice)
        #expect(row.selectedEffort == "max")
    }

    @Test func choosingTheRecommendedEffortStoresTheDefault() async {
        let services = FakeModels()
        let model = ModelsSettingsModel(services: services)
        model.refresh()
        await model.modelsLoaded()
        #expect(model.rows.map(\.group.id) == ["voice", "agents", "background"])
        model.setEffort("max", group: "agents")
        #expect(services.efforts["agents"] == "max")
        #expect(model.rows[1].warning == ModelsCopy.slower)
        model.setEffort("high", group: "agents")
        #expect(services.efforts["agents"] == nil)
        model.setModel("plain", group: "voice")
        #expect(services.models["voice"] == "plain")
        #expect(model.rows[0].effortOptions.isEmpty)
        model.setModel("", group: "voice")
        #expect(services.models["voice"] == nil)
        model.refresh()
        await model.modelsLoaded()
        #expect(services.loads == 1)
    }

    @Test func noKeyShowsTheWayToAPIKeys() async {
        let services = FakeModels()
        services.source = nil
        let model = ModelsSettingsModel(services: services)
        model.refresh()
        #expect(model.state == .hidden)
        #expect(model.rows.isEmpty)
        #expect(services.loads == 0)
        #expect(fittingSize(ModelsCard(model: model)).height > 0)
        services.source = ("OpenAI", "r2")
        model.refresh()
        await model.modelsLoaded()
        #expect(services.loads == 1)
        #expect(fittingSize(ModelsCard(model: model)).height > 0)
    }
}
