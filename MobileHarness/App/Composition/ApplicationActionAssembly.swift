import Actions
import AgentCore
import Agents
import AppLifecycle
import Foundation
import FunctionContracts
import Gateway
import ModelKitDefaults
import ModelKitRuntime
import PlatformKit
import Storage
import StorageCore
import UI

@MainActor @available(iOS 27, *)
final class ApplicationActionAssembly {
    weak var gateway: GatewayContainer?
    weak var actions: ActionsContainer?
    weak var agents: AgentContainer?
    private let actionSnapshots = AsyncStream<ActionExecutionSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var actionLog: Task<Void, Never>?
    weak var homePreparation: ForegroundPreparation?
    private var selectHomeModels:
        (@MainActor () async throws -> (writer: ManagedModelResource?, decision: ManagedModelResource?))?
    private var roleModels: [ModelSettingsChange.Role: ManagedModelResource] = [:]
    private var changing: Set<ModelSettingsChange.Role>?
    private var heldRoles: Set<ModelSettingsChange.Role> = []
    private var changeCleanup: Task<Void, Never>?
    private var languageWorker: Task<Void, Never>?
    private var pendingLanguageChange = false
    private var closed = false
    private let language: @Sendable () -> AppLanguage
    init(language: @escaping @Sendable () -> AppLanguage) {
        self.language = language
    }

    func connectActionLog(to log: any RuntimeLogWriting) -> @Sendable (ActionExecutionSnapshot) -> Void {
        let (stream, continuation) = actionSnapshots
        let language = language
        actionLog = Task {
            for await snapshot in stream {
                log.record(
                    .actions(
                        revision: snapshot.revision,
                        records: snapshot.records.map { ActionActivityItem(execution: $0, language: language()) },
                        evictedCount: snapshot.evictedCount))
            }
        }
        return { snapshot in continuation.yield(snapshot) }
    }

    func stopActionLog() async {
        closed = true
        pending = nil
        languageWorker?.cancel()
        await languageWorker?.value
        await changeCleanup?.value
        actionSnapshots.continuation.finish()
        await actionLog?.value
        actionLog = nil
    }
    func dependencies(
        storage: StorageContainer, model: ModelContainer, platform: PlatformContainer,
        ui: UIContainer, language: @escaping @Sendable () -> AppLanguage
    ) -> ActionsDependencies {
        ActionsDependencies(
            diagnostics: diagnosticsSources(storage: storage, model: model, platform: platform, ui: ui),
            files: storage.files, model: model, platform: platform, ui: ui,
            presentationLanguage: language,
            tasks: {
                let database = storage.database
                let tasks = try database.agentTasks
                guard try tasks.storageScope == database.writerExecutions.storageScope,
                    try tasks.storageScope == database.agentMessages.storageScope
                else { throw RecordStorageError.invalidRecord }
                return tasks
            }, assistantType: AssistantAgent.self, writerType: WriterAgent.self,
            workspaces: { try storage.database.workspaces },
            media: { try storage.database.media }, devices: { try storage.database.devices })
    }
    private func diagnosticsSources(
        storage: StorageContainer, model: ModelContainer, platform: PlatformContainer, ui: UIContainer
    ) -> DiagnosticsSources {
        DiagnosticsSources(
            model: { [weak model] in
                guard let model else { throw DiagnosticsReadError.unavailable }
                let value = try await model.usage()
                let transfers = value.transfers.map {
                    DiagnosticModelTransfers(
                        restored: $0.restored, queued: $0.queued, transfers: $0.transfers, deleting: $0.deleting,
                        failures: $0.failures, closed: $0.closed)
                }
                return .init(
                    started: value.started, stopped: value.stopped, cleanupJoined: value.cleanupJoined,
                    failureCode: value.failureCode, assembled: value.assembled, closed: value.closed,
                    preparationWaiters: value.preparationWaiters, updating: value.updating,
                    preferCustomRecognition: value.preferCustomRecognition,
                    preferCustomSynthesis: value.preferCustomSynthesis,
                    resources: value.resources.map {
                        .init(id: $0.id, phase: $0.phase, inferenceActive: $0.inferenceActive)
                    }, transfers: transfers)
            },
            storage: { [weak storage] in
                guard let storage else { throw DiagnosticsReadError.unavailable }
                let value = await storage.statistics()
                return .init(
                    ready: value.ready, closed: value.closed, stopped: value.stopped, failed: value.failed,
                    fileHandles: value.fileHandles,
                    documents: value.documents, filesClosed: value.filesClosed, databasePhase: value.databasePhase)
            },
            gateway: { [weak self] in
                guard let gateway = self?.gateway else { throw DiagnosticsReadError.unavailable }
                let value = await gateway.signals.statistics()
                return .init(
                    phase: gateway.state.rawValue, available: gateway.isAvailable,
                    observationScopes: gateway.observationScopeCount, channels: value.channels,
                    endpoints: value.endpoints, deliveries: value.deliveries, active: value.active, bytes: value.bytes,
                    closed: value.closed, eventFacility: value.eventFacility,
                    eventPublications: value.eventPublications, eventProducers: value.eventProducers,
                    eventSubscriptions: value.eventSubscriptions, eventBranches: value.eventBranches,
                    eventBytes: value.eventBytes, eventObservers: value.eventObservers)
            },
            application: { [weak self, weak ui, weak platform] in
                guard let actions = self?.actions, let ui, let platform else { throw DiagnosticsReadError.unavailable }
                let value = actions.statistics()
                let audio = platform.audio.usage()
                return .init(
                    platformStarted: platform.isStarted, platformAvailable: platform.isAvailable,
                    platformStopped: platform.isStopped,
                    platformCleanupJoined: platform.hasJoinedCleanup,
                    platformFailureCode: platform.lastFailure?.code.rawValue, audioOwner: audio.owner,
                    audioInstances: audio.instances,
                    uiStarted: ui.isStarted, uiAvailable: ui.isAvailable, uiStopped: ui.isStopped,
                    uiCleanupJoined: ui.hasJoinedCleanup,
                    rejectedUIUpdates: ui.rejectedUpdates, actionsPhase: value.phase, preparedActions: value.prepared,
                    executingActions: value.executing, actionWorkers: value.workers)
            },
            agents: { [weak self] in
                guard let agents = self?.agents else { throw DiagnosticsReadError.unavailable }
                let value = await agents.activity()
                return .init(
                    available: value.available, stopped: value.stopped, foregroundRequested: value.foregroundRequested,
                    failureCode: value.failureCode,
                    roles: value.roles.map {
                        .init(
                            id: $0.id, phase: $0.phase, queuedInputs: $0.queuedInputs,
                            processedInputs: $0.processedInputs, installed: $0.installed, closed: $0.closed)
                    })
            })
    }
    private var pending:
        (business: AgentBusinessBindings, history: AssistantHistoryBinding, activity: AgentRuntimeLogWorkflow)?

    func prepare(
        storage: StorageContainer, ui: UIContainer, actions: ActionsContainer
    ) throws -> (
        resources: [ResourceDefinition],
        writerArtifacts: (any WriterArtifactsControlling)?
    ) {
        let database = storage.database
        let history = try AssistantHistoryBinding(
            messages: database.assistantMessages, conversations: database.assistantConversations, logs: database.logs)
        let activity = AgentRuntimeLogWorkflow(log: ui.runtimeLog, language: language)
        let request = ActionsBusinessRequest(
            manualMotorControllers: [AgentID.assistant.rawValue, AgentID.applicationControl.rawValue],
            conversations: history.store, failures: activity,
            maintenance: AgentContainer.maintenance { [weak self] in self?.agents },
            summarizeTitle: { [weak self] conversation in
                guard let agents = await self?.agents else { throw CancellationError() }
                return try await agents.summarizeTitle(conversation)
            },
            titlePositions: { ConversationTitleGenerator.samplePositions(count: $0) })
        let ports = try actions.configureBusiness(request: request)
        selectHomeModels = ports.homeModelSelections
        let agent = AgentBusinessBindings(
            catalog: ports.catalog, capabilityDirectory: ports.capabilityDirectory,
            editorRequests: ports.editorRequests, artifactStreaming: ports.artifactStreaming,
            vimStreaming: ports.vimStreaming,
            writerModel: ports.writerModel, decisionConfiguration: ports.decisionConfiguration,
            decisionStatus: ports.decisionStatus,
            inputQueueStatus: ports.inputQueueStatus, settings: ports.settings,
            discovery: ports.discovery,
            connectionFacts: ports.connectionFacts,
            personPose: ports.personPose,
            bindDeferredFailure: ports.bindDeferredFailure,
            observeTranscript: ports.observeTranscript, output: ports.output,
            speechEnhancementEnabled: ports.speechEnhancementEnabled,
            keywordDetection: ports.keywordDetection, speechDetection: ports.speechDetection,
            decodeResources: ports.decodeResources,
            makeVoice: { host in
                let voice = try ports.makeVoice(
                    ActionsVoiceHost(
                        sessionID: host.sessionID, cancelReply: host.cancelReply,
                        detection: host.detection, adaptFailure: SpeechPlaybackFailure.adapting))
                return AgentVoiceExecution(
                    lifecycle: AppVoiceLifecycle(value: voice.lifecycle), spectrum: voice.spectrum,
                    diagnostic: voice.diagnostic, stopDiagnostic: voice.stopDiagnostic,
                    detection: AppDetectionControl(value: voice.detection), validate: voice.validate)
            })
        pending = (agent, history, activity)
        return (ports.resources, ports.writerArtifacts)
    }

    func prepareAgents(_ agents: AgentContainer) throws -> AgentExecutionBinding {
        guard let pending, actions?.state == .running else { throw ActionsContainerError.unavailable }
        self.pending = nil
        let declarations = CapabilityModules.declarations
        return try agents.prepareExecutionBindings(
            business: pending.business, history: pending.history, activity: pending.activity,
            declarations: declarations,
            translations: try ActionLocalization.translations(for: declarations))
    }

    func homeModels(using model: ModelContainer, vision: Bool) async throws -> [ManagedModelResource] {
        guard let selectHomeModels else { throw ActionsContainerError.unavailable }
        let selection = try await selectHomeModels()
        var models = [try await model.configuredAssistantResource()]
        models += [selection.writer, selection.decision].compactMap { $0 }
        let speechCapabilities: [ProvidedCapability] = [
            .recognition, .synthesis, .voiceActivity, .enhancement, .keywordSpotting, .endpointConfirmation,
        ]
        for capability in speechCapabilities {
            if let selected = try await model.configuredSpeechResource(capability) { models.append(selected) }
        }
        if vision { models.append(try await model.resource("yolo26n-pose")) }
        try Task.checkCancellation()
        roleModels[.writer] = selection.writer
        roleModels[.decision] = selection.decision
        var seen: Set<String> = []
        return models.filter { seen.insert($0.identity.modelID).inserted }
    }

    func beginModelChange(
        _ change: ModelSettingsChange, using model: ModelContainer, forLanguage: Bool = false
    ) async throws {
        guard !closed else { throw CancellationError() }
        guard changing == nil, changeCleanup == nil, forLanguage || languageWorker == nil else {
            throw ActionsContainerError.unavailable
        }
        changing = change.roles
        homePreparation?.beginConfigurationChange()
        do {
            var resources: [String: ManagedModelResource] = [:]
            for id in change.modelIDs {
                let resource =
                    if id == "apple-recognition", !forLanguage {
                        try await model.appleRecognitionResource()
                    } else { try await model.resource(id) }
                resources[resource.identity.modelID] = resource
            }
            for role in change.roles {
                let selected: ManagedModelResource?
                switch role {
                case .assistant: selected = try await model.configuredAssistantResource()
                case .writer, .decision: selected = roleModels[role]
                case .vision: selected = try await model.resource("yolo26n-pose")
                default:
                    if let capability = ProvidedCapability(rawValue: role.rawValue) {
                        selected = try await model.configuredSpeechResource(capability)
                    } else {
                        selected = nil
                    }
                }
                if let selected { resources[selected.identity.modelID] = selected }
            }
            var roles = change.roles
            if let writer = roleModels[.writer], resources[writer.identity.modelID] != nil { roles.insert(.writer) }
            if let decision = roleModels[.decision], resources[decision.identity.modelID] != nil {
                roles.insert(.decision)
            }
            let assistant = try await model.configuredAssistantResource()
            if resources[assistant.identity.modelID] != nil {
                roles.insert(.assistant)
            }
            changing = roles
            let newRoles = roles.subtracting(heldRoles)
            heldRoles.formUnion(roles)
            try await agents?.cancelWorkForModelChange(newRoles)
            for id in resources.keys.sorted() {
                try await resources[id]?.unload(cancelActive: true)
            }
        } catch {
            finishModelChange(using: model)
            throw error
        }
    }

    func finishModelChange(using model: ModelContainer) {
        guard changing != nil else { return }
        changing = nil
        if pendingLanguageChange, !closed, languageWorker == nil {
            startLanguageChange(using: model)
        } else {
            homePreparation?.endConfigurationChange()
        }
    }

    func releaseModelConsumers(using model: ModelContainer) {
        guard changing == nil, changeCleanup == nil, !heldRoles.isEmpty else { return }
        let roles = heldRoles
        heldRoles.removeAll()
        changeCleanup = Task {
            await agents?.endModelChange(roles)
            changeCleanup = nil
            startLanguageChange(using: model)
        }
    }

    func languageChanged(using model: ModelContainer, report: @escaping @MainActor (any Error) -> Void) {
        reportLanguageFailure = report
        pendingLanguageChange = true
        startLanguageChange(using: model)
    }

    private var reportLanguageFailure: (@MainActor (any Error) -> Void)?
    private func startLanguageChange(using model: ModelContainer) {
        guard !closed, pendingLanguageChange, changing == nil, changeCleanup == nil, languageWorker == nil
        else { return }
        pendingLanguageChange = false
        homePreparation?.beginConfigurationChange()
        languageWorker = Task {
            var began = false
            do {
                try await beginModelChange(
                    .init(
                        roles: [.recognition, .synthesis, .assistant, .writer, .decision],
                        modelIDs: ["apple-recognition", "apple-recognition-zh-CN"]), using: model, forLanguage: true)
                began = true
            } catch is CancellationError {
            } catch { reportLanguageFailure?(error) }
            languageWorker = nil
            if began {
                finishModelChange(using: model)
            } else if pendingLanguageChange {
                startLanguageChange(using: model)
            } else if changing == nil {
                homePreparation?.endConfigurationChange()
            }
        }
    }
}
