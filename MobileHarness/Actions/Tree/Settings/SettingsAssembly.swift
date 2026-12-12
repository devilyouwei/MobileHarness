#if os(iOS)
    import FunctionContracts
    import ModelKit
    import ModelKitOpenAI
    import ModelKitDefaults
    import ModelKitRuntime
    import StorageCore
    import StorageFiles

    @MainActor struct SettingsAssembly {
        let model: ModelContainer
        let preferences: ModelResourcePreferencesService
        let providerService: ProviderSettingsService
        let providerSettings: ProviderSettingsRequests
        let discovery: ProviderDiscoveryRequests
        let resources: ModelResourceCapabilityAdapter

        init(
            files: FilesContainer, model: ModelContainer,
            maintenance: ActionMaintenancePorts<any ModelArtifactsManaging>
        ) {
            self.model = model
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

        @available(iOS 27, *)
        func writerModel() async throws -> ChatModel {
            let selected = try await providerService.writerConfiguration()
            if !selected.enabled {
                return try await model.language.localChatModel(selected.resolvedWriterLocalModelID)
            }
            let configuration = try OpenAIChatConfiguration(
                baseURL: OpenAIChatConfiguration.endpoint(selected.url), apiKey: selected.key,
                model: selected.model, thinking: selected.writerThinking ? .enabled : .minimum)
            return try await model.language.chatModel(configuration: configuration)
        }

        @available(iOS 27, *)
        func homeModelSelections() async throws -> (ManagedModelResource?, ManagedModelResource?) {
            let voice = try await preferences.configuredSource()
            try Task.checkCancellation()
            if let choices = voice.speechModels {
                try await model.speech.configureSpeechModels(choices, synthesisVoice: voice.synthesisVoice)
            }
            let value = try await providerService.decisionSnapshot()
            try Task.checkCancellation()
            func cloud(_ selected: ProviderSettings, thinking: Bool = false) async throws
                -> ManagedModelResource
            {
                let configuration = try OpenAIChatConfiguration(
                    baseURL: OpenAIChatConfiguration.endpoint(selected.url), apiKey: selected.key,
                    model: selected.model, thinking: thinking ? .enabled : .minimum)
                return try await model.cloudResource(configuration)
            }
            let writer: ManagedModelResource?
            if value.writerUsesLocal {
                writer = try await model.resource(value.resolvedWriterLocalModelID)
            } else if value.writerProviderID != nil {
                writer = try await cloud(
                    ProviderSettingsService.writerConfiguration(value), thinking: value.writerThinking)
            } else {
                writer = nil
            }
            let decision: ManagedModelResource?
            if value.decisionUsesLocal == true {
                decision = try await model.resource(value.resolvedDecisionLocalModelID)
            } else if value.decisionProviderID != nil {
                decision = try await cloud(ProviderSettingsService.decisionConfiguration(value))
            } else {
                decision = nil
            }
            return (writer, decision)
        }

        @available(iOS 27, *)
        func decisionConfiguration() async throws -> (String?, (@Sendable () async throws -> ChatModel)?) {
            let saved = try await providerService.decisionSnapshot()
            let localID = saved.decisionUsesLocal == true ? saved.resolvedDecisionLocalModelID : nil
            guard localID == nil, saved.decisionProviderID != nil else { return (localID, nil) }
            return (
                localID,
                { [model] in
                    let selected = try await ProviderSettingsService.decisionConfiguration(saved)
                    let configuration = try OpenAIChatConfiguration(
                        baseURL: OpenAIChatConfiguration.endpoint(selected.url), apiKey: selected.key,
                        model: selected.model, thinking: .minimum)
                    return try await model.language.chatModel(configuration: configuration)
                }
            )
        }
    }
#endif
