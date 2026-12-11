#if os(iOS)
    import FunctionContracts
    import ModelKit
    import ModelKitDefaults
    import ModelKitRuntime
    import StorageCore
    import StorageFiles

    @MainActor struct SettingsAssembly {
        let preferences: ModelResourcePreferencesService
        let providerService: ProviderSettingsService
        let providerSettings: ProviderSettingsRequests
        let discovery: ProviderDiscoveryRequests
        let resources: ModelResourceCapabilityAdapter

        init(
            files: FilesContainer, model: ModelContainer,
            maintenance: ActionMaintenancePorts<any ModelArtifactsManaging>
        ) {
            let preferences = ModelResourcePreferencesService(
                store: {
                    try files.document(
                        ModelResourcePreferences.self, in: files.settings, name: "download-source.json",
                        maximumBytes: 4096)
                }, validate: { try await SettingsModelResourcesAdapter.validatePreferences($0) },
                installed: {
                    let manager = try await maintenance.artifacts()
                    return Set(
                        try await manager.artifactSnapshots().filter { $0.phase == .installed }.map { $0.artifact.id })
                }, beginModelChange: maintenance.beginModelChange,
                endModelChange: maintenance.endModelChange)
            let language = model.language
            let languageModels: @Sendable () async throws -> [LocalModelFact] = {
                try await SettingsModelResourcesAdapter.localLanguageModels(using: language)
            }
            let providerService = ProviderSettingsService(
                store: ProviderSettingsStore(
                    credentials: SettingsCredentialAdapter(),
                    document: {
                        try files.document(UserSettingsDocument.self, in: files.settings, name: "settings.json")
                    }),
                runtime: SettingsProviderAdapter.runtime(
                    language: model.language,
                    beginChange: maintenance.beginSettings, endChange: maintenance.endSettings),
                legacyDecision: { try await preferences.legacyDecisionSelection() },
                localModels: languageModels, beginModelChange: maintenance.beginModelChange,
                endModelChange: maintenance.endModelChange)
            let providerSettings = ProviderSettingsRequests(service: providerService)
            let discovery = ProviderDiscoveryRequests(discover: SettingsProviderAdapter.discoverModels)
            let resourceAdapter = ModelResourceCapabilityAdapter(
                artifacts: maintenance.artifacts,
                quiesce: maintenance.quiesce, bindSpeech: maintenance.bindSpeech,
                bindSpeechModels: maintenance.bindSpeechModels,
                languageModels: languageModels)
            self.preferences = preferences
            self.providerService = providerService
            self.providerSettings = providerSettings
            self.discovery = discovery
            self.resources = resourceAdapter
        }
    }
#endif
