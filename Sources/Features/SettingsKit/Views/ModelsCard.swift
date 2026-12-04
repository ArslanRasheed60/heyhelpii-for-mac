import HelpiiDesign
import SwiftUI

public struct ModelsCard: View {
    @ObservedObject var model: ModelsSettingsModel

    public init(model: ModelsSettingsModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let source = model.source {
                Text(ModelsCopy.using(provider: source.provider)).font(.system(size: 12)).foregroundStyle(.secondary)
                switch model.state {
                case .hidden:
                    EmptyView()
                case .loading:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(ModelsCopy.loading).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                case .failed:
                    HStack(spacing: 8) {
                        Text(ModelsCopy.failed).font(.system(size: 12)).foregroundStyle(.secondary)
                        Button(ModelsCopy.retry) { model.retry() }
                    }
                case .loaded:
                    if model.models.isEmpty {
                        Text(ModelsCopy.noModels).font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        ForEach(model.rows) { row in ModelsRow(row: row, model: model) }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(ModelsCopy.noKey).font(.system(size: 12)).foregroundStyle(.secondary)
                    Button(ModelsCopy.openKeys) { model.services.openAPIKeys() }
                }
            }
        }
        .onAppear { model.refresh() }
    }
}

private struct ModelsRow: View {
    let row: ModelsRowState
    let model: ModelsSettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.group.title).font(.system(size: 13, weight: .semibold))
            HomeSpaceSettingsDropdown(
                ModelsCopy.model,
                options: [.init(id: "", label: row.defaultLabel)] + row.modelOptions.map { .init(id: $0.id, label: $0.label) },
                selectedID: row.selectedModelID, onSelect: { model.setModel($0, group: row.group.id) })
            if !row.effortOptions.isEmpty {
                HomeSpaceSettingsDropdown(
                    ModelsCopy.effort, options: row.effortOptions.map { .init(id: $0.id, label: $0.label) },
                    selectedID: row.selectedEffort ?? "", onSelect: { model.setEffort($0, group: row.group.id) })
            }
            if let warning = row.warning {
                Text(warning).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
