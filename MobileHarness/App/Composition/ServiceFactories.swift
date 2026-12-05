import Actions
import Agents
import AppLifecycle
import AppStorage
import Foundation
import Gateway
import ModelKitDefaults
import PlatformKit
import Storage
import StorageCache
import StorageCore
import UI

@MainActor enum ServiceFactories {
    struct Services {
        let registry: ApplicationContainer
        let containerFailures: ContainerFailureChannel
        let uiContainer: UIContainer
        let platform: PlatformContainer
        let storage: StorageContainer
        let model: ModelContainer
        let actions: ActionsContainer
        let gateway: GatewayContainer
        let agents: AgentContainer
        let actionAssembly: ApplicationActionAssembly
        let ui: ApplicationPresentation
        let homePreparation: ForegroundPreparation
        let memoryPressure: MemoryPressureRelay
    }
    static func make(
        root: URL = URL.applicationSupportDirectory.appendingPathComponent("MobileHarness", isDirectory: true),
        language: @escaping @Sendable () -> AppLanguage = { .english }
    ) -> Services {
        let registry = ApplicationContainer(
            root: root, uiConfiguration: .init(settings: SettingsProviderAdapter.initial),
            recognitionLocale: { language().speechRecognitionLocale })
        let containerFailures = registry.containerFailures()
        let storage = registry.storage()
        let files = storage.files
        let uiContainer = registry.ui()
        let presentation = registry.cameraPresentation()
        let platform = registry.platform()
        let camera = platform.vision.camera
        let model = registry.model()
        let gateway = registry.gateway()
        let actionAssembly = ApplicationActionAssembly(language: language)
        actionAssembly.gateway = gateway
        let actionHost = ActionsContainer.makeBusiness(
            dependencies: actionAssembly.dependencies(
                storage: storage, model: model, platform: platform, ui: uiContainer, language: language),
            onFailure: { [containerFailures] failure in
                containerFailures.report(
                    module: "actions", component: "container", operation: failure.operation,
                    error: failure, details: .init(code: failure.code.rawValue, isCancellation: failure.isCancellation))
            })
        let actions = actionHost.container
        actionAssembly.actions = actions
        registry.registerActions(actions)
        let hosts = actionHost.capabilities
        let agents = registry.agents {
            AgentContainer(
                containerFailures: containerFailures,
                home: uiContainer.home, settings: uiContainer.settings, modelResources: uiContainer.modelResources,
                history: uiContainer.history, devices: uiContainer.devices,
                diagnostics: uiContainer.diagnostics, runtimeLog: uiContainer.runtimeLog,
                repositories: {
                    return try AgentRepositories(
                        assistantConversations: storage.database.assistantConversations,
                        assistantMessages: storage.database.assistantMessages,
                        assistantTasks: storage.database.assistantTasks,
                        writerMessages: storage.database.writerMessages,
                        writerExecutions: storage.database.writerExecutions,
                        agentMessages: storage.database.agentMessages, logs: storage.database.logs,
                        media: storage.database.media,
                        devices: storage.database.devices,
                        listeningDialogs: storage.database.listeningDialogs)
                }, cache: storage.cache, files: files, camera: camera,
                cameraPresentation: presentation,
                cameraUI: uiContainer.camera, albumUI: uiContainer.album, windows: uiContainer.windows,
                island: uiContainer.island,
                cameraAccess: AppCameraAccess(hosts.camera),
                deviceAccess: AppDeviceAccess(hosts.device),
                facades: hosts.facades,
                audio: platform.audio,
                languageModels: model.language, speechModels: model.speech, visionModels: model.vision,
                modelArtifacts: model.artifacts,
                language: { language().rawValue })
        }

        actionAssembly.agents = agents
        let home = uiContainer.home
        let homePreparation = ForegroundPreparation(
            steps: {
                let selections = try await actionAssembly.homeModels(
                    using: model, vision: agents.foregroundModelRequirements.contains(.vision))
                return selections.map { resource in
                    ForegroundPreparation.Step(
                        id: resource.identity.displayName ?? resource.identity.modelID,
                        isReady: {
                            let state = try await resource.status()
                            return state == .ready || state == .unmanaged
                        },
                        prepare: { report in
                            if resource.isLocal { report(true) }
                            try await resource.load()
                        })
                }
            }, canPrepare: { !home.conversation.hasActiveInteraction },
            project: { [weak home] state in
                let value: HomeModelPreparation
                switch state {
                case .inactive: value = .inactive
                case .checking: value = .checking
                case .preparing(let component): value = .preparing(component)
                case .ready:
                    value = .ready
                    actionAssembly.releaseModelConsumers(using: model)
                case .deferred: value = .deferred
                case .failed(let component, let message): value = .failed(component: component, message: message)
                }
                home?.presentModelPreparation(value)
                if case .preparing(let modelName) = value {
                    agents.reportModelPreparation(modelName: modelName)
                } else {
                    agents.reportModelPreparation(modelName: nil)
                }
            },
            onValidationFailure: { component, error in
                containerFailures.report(
                    module: "app", component: "homePreparation", operation: "verify." + component, error: error)
            })
        actionAssembly.homePreparation = homePreparation
        agents.beginModelConfigurationChange = { [weak actionAssembly] change in
            guard let actionAssembly else { throw CancellationError() }
            try await actionAssembly.beginModelChange(change, using: model)
        }
        agents.endModelConfigurationChange = { [weak actionAssembly] in
            actionAssembly?.finishModelChange(using: model)
        }
        return Services(
            registry: registry, containerFailures: containerFailures,
            uiContainer: uiContainer, platform: platform, storage: storage, model: model,
            actions: actions, gateway: gateway, agents: agents, actionAssembly: actionAssembly,
            ui: ApplicationPresentation(
                features: agents, nativeUI: uiContainer,
                speechDiagnostic: uiContainer.diagnostics.speech,
                language: language),
            homePreparation: homePreparation,
            memoryPressure: MemoryPressureRelay(
                listen: { try platform.listenMemoryWarnings() },
                release: { await model.handleMemoryPressure() },
                failed: { [containerFailures] error in
                    containerFailures.report(
                        module: "app", component: "memoryPressure", operation: "observe", error: error)
                }))
    }
}
