import HelpiiDesign
import SwiftUI

/// A saved key shows its ending with Replace and Remove; Replace opens the key field again. The secret is typed into a
/// secure field, saved, and cleared; it never shows again.
public struct KeyRingCard: View {
    @ObservedObject var model: KeyRingCardModel
    @ViewState private var text = ""
    @ViewState private var replacing = false
    @ViewState private var confirmingRemoval = false
    @ViewState private var address = ""
    @ViewState private var changingAddress = false
    @ViewState private var typedModel = ""

    public init(model: KeyRingCardModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text(model.title).font(.system(size: 13, weight: .semibold))
                if !model.detail.isEmpty { HomeSpaceSettingsInfoButton(model.detail, topic: model.title) }
            }
            HStack(spacing: 6) {
                HomeSpaceSettingsDropdown(
                    KeyRingCopy.providerLabel, options: model.providers.map { .init(id: $0.id, label: $0.name) },
                    selectedID: model.providerID, onSelect: { select($0) })
                if let provider = model.selectedProvider, !provider.detail.isEmpty {
                    HomeSpaceSettingsInfoButton(provider.detail, topic: provider.name)
                }
            }
            if model.usesEndpoint { endpointRow }
            keyRow
            if let failure = model.failureLine {
                Text(failure).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if model.services.offersModels { modelRow }
            if let check = model.modelCheck, model.isConnected { KeyCheckLine(check: check) }
            // A voice provider's speech model, once it can speak.
            if !model.speechModels.isEmpty, model.saved != nil {
                HomeSpaceSettingsDropdown(
                    KeyRingCopy.speechModelLabel, options: model.speechModels.map { .init(id: $0.id, label: $0.label) },
                    selectedID: model.chosenSpeechModelID ?? model.speechModels[0].id, onSelect: { model.chooseSpeechModel($0) })
            }
            // The speaking voice's check, once this provider has its key.
            if let check = model.voiceCheck, model.saved != nil { KeyCheckLine(check: check) }
        }
        .onAppear { model.refresh() }
        // The provider can change from outside this card: the first-run setup shows the same model. Whoever changed
        // it, what was typed for the last provider goes, so a key is never saved under another provider.
        .onChange(of: model.providerID) { _, _ in clearTyped() }
        .confirmationDialog(
            KeyRingCopy.removeTitle(model.selectedProvider?.name ?? ""),
            isPresented: $confirmingRemoval
        ) {
            Button(KeyRingCopy.remove, role: .destructive) { model.removeKey() }
            Button(KeyRingCopy.cancel, role: .cancel) {}
        } message: {
            Text(KeyRingCopy.removeMessage)
        }
    }

    private func select(_ id: String) {
        clearTyped()
        model.selectProvider(id)
    }

    /// Another provider starts clean: nothing typed for the last one carries over.
    private func clearTyped() {
        text = ""
        replacing = false
        address = ""
        changingAddress = false
        typedModel = ""
    }

    /// The address of a provider reached at one. Saved, it shows with Change; an address is not a secret, so it stays
    /// readable.
    @ViewBuilder private var endpointRow: some View {
        if let saved = model.endpoint, !changingAddress {
            HStack(spacing: 8) {
                Image(systemName: "network").foregroundStyle(.secondary)
                Text(saved).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button(KeyRingCopy.change) {
                    address = saved
                    changingAddress = true
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(KeyRingCopy.endpointLabel), \(saved)")
        } else {
            HStack {
                TextField(model.selectedProvider?.endpointPlaceholder ?? KeyRingCopy.endpointLabel, text: $address)
                Button(KeyRingCopy.save) {
                    guard model.saveEndpoint(address) else { return }
                    address = ""
                    changingAddress = false
                }
                .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if changingAddress {
                    Button(KeyRingCopy.cancel) {
                        address = ""
                        changingAddress = false
                    }
                }
            }
        }
    }

    /// A model's name typed by hand, under the list of an address provider.
    @ViewBuilder private var typedModelRow: some View {
        HStack {
            TextField(KeyRingCopy.typedModelPlaceholder, text: $typedModel)
            Button(KeyRingCopy.useModel) {
                if model.chooseTypedModel(typedModel) { typedModel = "" }
            }
            .disabled(typedModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if let chosen = model.chosenModelID, !model.models.contains(where: { $0.id == chosen }) {
            Text(KeyRingCopy.usingModel(chosen)).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var keyRow: some View {
        if let saved = model.saved, !replacing {
            HStack(spacing: 8) {
                Image(systemName: "key.fill").foregroundStyle(.secondary)
                Text(KeyRingCopy.saved(hint: saved.hint)).font(.system(size: 12))
                Spacer()
                Button(KeyRingCopy.replace) { replacing = true }
                Button(KeyRingCopy.remove) { confirmingRemoval = true }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(model.selectedProvider?.name ?? "") \(KeyRingCopy.keyLabel), \(KeyRingCopy.saved(hint: saved.hint))")
        } else {
            HStack {
                SecureField(model.selectedProvider?.placeholder ?? KeyRingCopy.keyLabel, text: $text)
                Button(KeyRingCopy.save) {
                    guard model.saveKey(text) else { return }
                    text = ""
                    replacing = false
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if replacing {
                    Button(KeyRingCopy.cancel) {
                        text = ""
                        replacing = false
                    }
                }
            }
        }
    }

    @ViewBuilder private var modelRow: some View {
        if !model.isConnected {
            HomeSpaceSettingsDropdown(
                KeyRingCopy.modelLabel, options: [], selectedID: nil,
                placeholder: model.usesEndpoint ? KeyRingCopy.needsEndpoint : KeyRingCopy.needsKey, onSelect: { _ in }
            )
            .disabled(true)
        } else {
            switch model.modelsState {
            case .hidden:
                EmptyView()
            case .loading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(KeyRingCopy.loadingModels).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .failed:
                HStack(spacing: 8) {
                    Text(model.usesEndpoint ? KeyRingCopy.endpointModelsFailed : KeyRingCopy.modelsFailed).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { model.retryModels() }
                }
                if model.usesEndpoint { typedModelRow }
            case .loaded:
                if model.models.isEmpty {
                    Text(model.usesEndpoint ? KeyRingCopy.endpointNoModels : KeyRingCopy.noModels).font(.system(size: 12)).foregroundStyle(.secondary)
                    if model.usesEndpoint { typedModelRow }
                } else {
                    HomeSpaceSettingsDropdown(
                        KeyRingCopy.modelLabel, options: model.models.map { .init(id: $0.id, label: $0.label) },
                        selectedID: model.chosenModelID, placeholder: KeyRingCopy.chooseModel, onSelect: { model.chooseModel($0) })
                    if model.usesEndpoint { typedModelRow }
                }
            }
        }
    }
}
