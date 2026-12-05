import Foundation

/// Root-owned form state; business effects cross injected UI-owned operation ports.
@MainActor public final class SettingsFormController: SettingsControlling {
    public let state: any SettingsPresenting
    private let operations: any SettingsOperating
    private let defaultModel: String
    private var providerRequests: [String: UUID] = [:]
    private var restored = false
    private var stopped = false
    private var discoveries: [UUID: Task<Void, Never>] = [:]
    public init(state: any SettingsPresenting, operations: any SettingsOperating, defaultModel: String) {
        self.state = state
        self.operations = operations
        self.defaultModel = defaultModel
    }
    private var draft: CloudSettingsDraft {
        .init(
            enabled: state.isEnabled, url: state.url.trimmingCharacters(in: .whitespacesAndNewlines),
            key: state.key.trimmingCharacters(in: .whitespacesAndNewlines), model: state.selectedModel,
            providers: state.providers, writerProviderID: state.writerProviderID, writerModel: state.writerModel,
            writerThinking: state.writerThinking, writerUsesLocal: state.writerUsesLocal,
            writerLocalModelID: state.writerLocalModelID,
            decisionProviderID: state.decisionProviderID, decisionModel: state.decisionModel,
            decisionUsesLocal: state.decisionUsesLocal, decisionLocalModelID: state.decisionLocalModelID,
            assistantLocalModelID: state.assistantLocalModelID)
    }
    public func restore() async throws {
        guard !stopped else { throw CancellationError() }
        guard !restored else { return }
        let revision = state.revision
        var value = try await operations.restore()
        guard !stopped, !restored else { return }
        if value.providers.isEmpty, value.enabled, !value.url.isEmpty {
            value.providers = [.init(enabled: false, url: value.url, key: value.key, model: value.model)]
        }
        if value.model.isEmpty { value.model = defaultModel }
        guard state.presentRestored(value, revision: revision) else { return }
        restored = true
    }
    /// Only a successful restore can establish that no cloud provider is configured.
    public var needsWelcome: Bool { restored && !stopped && state.providers.isEmpty }

    public func saveWelcomeProvider(url: String, key: String) async -> Bool {
        guard needsWelcome, !state.isSaving else { return false }
        do {
            var editor = ProviderEditorDraft(provider: nil, existing: state.providers)
            editor.url = url
            editor.key = key
            var provider = try editor.validated(existing: state.providers)
            guard !provider.key.isEmpty else { throw ProviderEditorError.missingKey }
            if let host = URL(string: provider.url)?.host, host.utf8.count <= 128 { provider.name = host }
            var value = draft
            value.providers = [provider]
            let revision = state.revision
            guard await save(value) else { return false }
            // Publish only after the existing configuration/credential transaction succeeds.
            guard !stopped, revision == state.revision, state.isPresentationAvailable else { return true }
            state.providers = value.providers
            state.invalidateRevision()
            return true
        } catch {
            state.present(.error(error.localizedDescription))
            return false
        }
    }

    public func refreshModels() {
        var ids = Set<String>()
        if state.isEnabled, let provider = state.providers.first(where: { $0.url == state.url }) {
            ids.insert(provider.id)
        }
        if let id = state.decisionProviderID { ids.insert(id) }
        if let id = state.writerProviderID { ids.insert(id) }
        for id in ids { loadModels(providerID: id) }
    }
    public func loadModels(providerID: String) {
        guard !stopped, !state.isSaving,
            let provider = state.providers.first(where: { $0.id == providerID })
        else { return }
        if let prior = providerRequests[providerID] { discoveries[prior]?.cancel() }
        guard discoveries.count < 32 else {
            state.modelErrors[providerID] = "Model search is busy. Try again shortly."
            return
        }
        let id = UUID()
        providerRequests[providerID] = id
        state.loadingProviderIDs.insert(providerID)
        state.modelErrors[providerID] = nil
        state.present(.isLoading(true))
        let worker = Task { [weak self, operations] in
            defer {
                self?.discoveries[id] = nil
                if let self, self.providerRequests[providerID] == id {
                    self.providerRequests[providerID] = nil
                    self.state.loadingProviderIDs.remove(providerID)
                    self.state.present(.isLoading(!self.state.loadingProviderIDs.isEmpty))
                }
            }
            do {
                let result = try await operations.discover(provider)
                try Task.checkCancellation()
                guard let self, self.providerRequests[providerID] == id,
                    let current = self.state.providers.first(where: { $0.id == providerID }),
                    current.url == provider.url, current.key == provider.key
                else { return }
                self.state.modelCatalogs[providerID] = result
                if result.isEmpty {
                    self.state.modelErrors[providerID] = "No chat models found for this service."
                }
            } catch {
                guard let self, !Task.isCancelled, self.providerRequests[providerID] == id,
                    let current = self.state.providers.first(where: { $0.id == providerID }),
                    current.url == provider.url, current.key == provider.key
                else { return }
                self.state.modelErrors[providerID] = error.localizedDescription
            }
        }
        discoveries[id] = worker
    }
    public func shutdown() async {
        stopped = true
        cancelDiscovery()
        let workers = Array(discoveries.values)
        for worker in workers { worker.cancel() }
        for worker in workers { await worker.value }
    }
    public func save() async -> Bool {
        guard !stopped, state.canSave else { return false }
        var value = draft
        if value.enabled, let index = value.providers.firstIndex(where: { $0.url == value.url }) {
            value.providers[index].key = value.key
            value.providers[index].model = value.model
        }
        return await save(value)
    }
    public func save(_ change: BrainSettingsChange) async -> Bool {
        guard restored, !stopped, !state.isSaving else { return false }
        let previous = draft
        var candidate = previous
        switch change {
        case .providers(let providers):
            candidate.providers = providers
            if candidate.enabled {
                let selectedID = previous.providers.first { $0.url == previous.url }?.id
                let selected = providers.first { $0.id == selectedID }
                Self.setAssistant(&candidate, provider: selected, model: selected == nil ? "" : previous.model)
            }
            if !providers.contains(where: { $0.id == candidate.writerProviderID }) {
                candidate.writerProviderID = nil
                candidate.writerModel = ""
            }
            if !providers.contains(where: { $0.id == candidate.decisionProviderID }) {
                candidate.decisionProviderID = nil
                candidate.decisionModel = ""
            }
        case .brain(let brain, let choice):
            let selected = previous.providers.first { $0.id == choice.providerID }
            let model = choice.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard choice.usesLocal || choice.providerID == nil || (selected != nil && !model.isEmpty) else {
                state.present(.error("Select a saved provider and model."))
                return false
            }
            switch brain {
            case .assistant:
                guard choice.usesLocal || selected != nil else {
                    state.present(.error("Select a provider."))
                    return false
                }
                if choice.usesLocal { candidate.assistantLocalModelID = choice.assistantLocalModelID }
                Self.setAssistant(
                    &candidate, provider: choice.usesLocal ? nil : selected, model: choice.usesLocal ? "" : model)
            case .writer:
                candidate.writerUsesLocal = choice.usesLocal
                if choice.usesLocal { candidate.writerLocalModelID = choice.writerLocalModelID }
                candidate.writerProviderID = choice.usesLocal ? nil : selected?.id
                candidate.writerModel = choice.usesLocal || selected == nil ? "" : model
                candidate.writerThinking = choice.writerThinking
            case .decision:
                candidate.decisionUsesLocal = choice.usesLocal
                candidate.decisionLocalModelID = choice.decisionLocalModelID
                candidate.decisionProviderID = choice.usesLocal ? nil : selected?.id
                candidate.decisionModel = choice.usesLocal || selected == nil ? "" : model
            }
        }
        let revision = state.revision
        guard await save(candidate) else { return false }
        guard !stopped, revision == state.revision, state.isPresentationAvailable else { return true }
        for provider in previous.providers {
            let current = candidate.providers.first { $0.id == provider.id }
            if provider.url != current?.url || provider.key != current?.key {
                state.modelCatalogs[provider.id] = nil
                state.modelErrors[provider.id] = nil
            }
        }
        _ = state.presentRestored(candidate, revision: state.revision)
        return true
    }
    private static func setAssistant(_ draft: inout CloudSettingsDraft, provider: CloudSettingsDraft?, model: String) {
        draft.enabled = provider != nil
        draft.url = provider?.url ?? ""
        draft.key = provider?.key ?? ""
        draft.model = model
    }
    private func save(_ value: CloudSettingsDraft) async -> Bool {
        state.present(.isSaving(true))
        state.present(.error(nil))
        state.present(.notice(nil))
        defer { state.present(.isSaving(false)) }
        let revision = state.revision
        do {
            try await operations.save(value)
            if !stopped, state.presentNotice("Model settings saved", revision: revision) { restored = true }
            return true
        } catch {
            if !stopped { _ = state.presentFailure(error.localizedDescription, revision: revision) }
            return false
        }
    }
    public func cancelDiscovery() {
        state.invalidateRevision()
        for worker in discoveries.values { worker.cancel() }
        providerRequests.removeAll()
        state.loadingProviderIDs.removeAll()
        state.present(.isLoading(false))
    }
}
