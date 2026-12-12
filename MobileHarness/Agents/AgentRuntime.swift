import StorageCache
import StorageFiles

#if os(iOS)
    import FunctionContracts
    import AgentCore

    import Foundation
    import FunctionContracts
    import Gateway
    import ModelKit
    import OSLog
    import PlatformKit
    import StorageCore
    import StorageChat
    import StorageTasks
    import UI

    @MainActor @available(iOS 27, *)
    public final class AgentExecutionPreparation {
        public let request: AgentBusinessRequest
        private var operation: ((AgentBusinessBindings) throws -> AgentExecutionBinding)?
        init(
            request: AgentBusinessRequest, operation: @escaping (AgentBusinessBindings) throws -> AgentExecutionBinding
        ) {
            self.request = request
            self.operation = operation
        }
        public func validate(_ business: AgentBusinessBindings) throws -> AgentExecutionBinding {
            guard let operation else { throw AgentContainerError.unavailable }
            self.operation = nil
            return try operation(business)
        }
    }
    @MainActor @available(iOS 27, *)
    public final class AgentExecutionBinding {
        public let configuration: AgentGatewayConfiguration
        private var operation: ((AgentGatewayCapabilities) throws -> AgentRuntime)?
        init(
            configuration: AgentGatewayConfiguration,
            operation: @escaping (AgentGatewayCapabilities) throws -> AgentRuntime
        ) {
            self.configuration = configuration
            self.operation = operation
        }
        func finish(_ facilities: AgentGatewayCapabilities) throws -> AgentRuntime {
            guard let operation else { throw AgentContainerError.unavailable }
            self.operation = nil
            return try operation(facilities)
        }
    }

    /// Root-owned communication assembly, available before voice models are ready.
    @MainActor
    @available(iOS 27, *)
    final class AgentRuntime {
        private let uiHome: UIHomeContainer
        private let cacheStorage: CacheContainer
        let applicationControlSession: ApplicationControlExecutionSession
        let visionSession: VisionPerceptionExecutionSession
        let memorySession: MemoryExecutionSession
        let interaction: AssistantExecutionSession
        let interactionSessionID: String
        private var taskObservation: Task<Void, Never>?
        private let containerFailures: ContainerFailureChannel
        private var containerFailuresConnected = false
        func connectFailures() {
            startObservers()
            runtimeLogWorkflow.connectFailures { [applicationControlSession] event in
                try await applicationControlSession.agent.observeFailure(event)
            }
            guard !containerFailuresConnected else { return }
            containerFailuresConnected = true
            containerFailures.connect { [applicationControlSession, interaction] event in
                try await applicationControlSession.agent.observeFailure(event)
                try await interaction.agent.observeFailure(event)
            }
        }

        func shutdown() async {
            containerFailures.disconnect()
            containerFailuresConnected = false
            await output.shutdown(closeResources: false)
            await runtimeLogWorkflow.shutdown()
            taskObservation?.cancel()
            await taskObservation?.value
            assistantActions.bind(nil)
        }
        private let assistantActions: AssistantActionBindings
        private let assistantContext: AgentContextRepository<AssistantContextState>
        let conversations: AssistantHistoryStore
        let observations: AgentObservationAccess
        let manager: AgentManager
        let input: AgentPeerTransport
        let output: AgentOutputRouter
        let wakeNames: WakeNameEnrollment
        let interruptionWords: InterruptionKeywordSettings
        let business: AgentBusinessBindings
        let runtimeLogWorkflow: AgentRuntimeLogWorkflow
        let execution: any ActionExecutionEngine

        static func prepare(
            makeInputDecision: @escaping @MainActor (AgentBusinessBindings) -> AssistantInputDecision,
            wakeNames: WakeNameEnrollment, interruptionWords: InterruptionKeywordSettings,
            maintenance: AgentMaintenancePorts,
            containerFailures: ContainerFailureChannel, home: UIHomeContainer, log: (any RuntimeLogWriting)?,
            assistantContainer: AssistantContainer, applicationControlContainer: ApplicationControlContainer,
            memoryContainer: MemoryContainer, visionContainer: VisionPerceptionContainer,
            writerContainer: WriterContainer,
            actionSessions: AgentActionSessions, cache: CacheContainer,
            repositories: AgentRepositories,
            cameraUI: UICameraContainer, albumUI: UIAlbumContainer? = nil, windowsUI: WindowState? = nil,
            settingsUI: UISettingsContainer,
            resourcesUI: UIModelResourcesContainer, devicesUI: UIDeviceSettingsContainer, historyUI: UIHistoryContainer,
            diagnosticsUI: UIDiagnosticsContainer,
            resourceChanges: @escaping @MainActor @Sendable () async throws -> ModelKit.StateSignalListener<UInt64>,
            summarizeTitle: @escaping @Sendable (AssistantConversation) async throws -> String,
            modelName: @escaping @Sendable () async throws -> String = { "Unspecified model" },
            chatProvider: @escaping @Sendable () async throws -> any ChatCapability,
            language: @escaping @Sendable () -> String
        ) throws -> AgentExecutionPreparation {
            try writerContainer.configureHistory(
                messages: repositories.writerMessages, executions: repositories.writerExecutions,
                communications: repositories.agentMessages, logs: repositories.logs)
            let contextScope = UUID().uuidString
            let assistantContext = try AgentContextRepository(
                agent: .assistant, scope: contextScope, state: AssistantContextState())
            let historyStore = try AssistantConversationStorage.store(
                repository: assistantContext, messages: repositories.assistantMessages,
                tasks: repositories.assistantTasks, conversations: repositories.assistantConversations,
                logs: repositories.logs)
            let applicationControlSessionID = UUID().uuidString
            let activity = AgentRuntimeLogWorkflow(log: log, language: { AppLanguage(preferredLanguage: language()) })
            let conversations = historyStore
            let assistantActions = AssistantActionBindings()
            let request = AgentBusinessRequest(
                sessionID: applicationControlSessionID,
                manualMotorControllers: [AgentID.assistant.rawValue, AgentID.applicationControl.rawValue],
                conversations: conversations, failures: activity,
                maintenance: maintenance, summarizeTitle: summarizeTitle,
                titlePositions: { ConversationTitleGenerator.samplePositions(count: $0) },
                foregroundTasks: assistantActions, speaking: assistantActions, messenger: assistantActions)
            return AgentExecutionPreparation(request: request) { business in
                let applicationContext = try Self.context(
                    .applicationControl, ApplicationControlContextState(), scope: contextScope)
                let cameraContext = try Self.context(
                    .visionPerception, CameraRequestContext(), scope: contextScope)
                let memoryContext = try Self.context(.memory, MemoryContextState(), scope: contextScope)
                let applicationControlAgent = try ApplicationControlAgent(
                    sessionID: applicationControlSessionID,
                    wakeNameSettings: { try await wakeNames.handle($0) },
                    keywordSettings: { try await interruptionWords.handle($0) }, uiSettings: settingsUI,
                    uiResources: resourcesUI, uiDevices: devicesUI,
                    uiDiagnostics: diagnosticsUI, editorRequests: business.editorRequests, uiWindows: windowsUI,
                    uiHome: home, uiHistory: historyUI,
                    connectionFacts: business.connectionFacts,
                    resourceChanges: resourceChanges,
                    observationFailure: { error in
                        containerFailures.report(
                            module: "agents", component: "resources", operation: "observe", error: error)
                    },
                    uiProviderSettings: business.settings, uiProviderDiscovery: business.discovery,
                    decodeResources: business.decodeResources,
                    language: { AppLanguage(preferredLanguage: language()) },
                    publishIssue: { [weak home] issue, showsToast in
                        log?.record(.issue(issue))
                        if showsToast { home?.notices.offerToast(issue) }
                    },
                    context: applicationContext)
                let visionSessionID = applicationControlSessionID
                let visionAgent = try VisionPerceptionAgent(
                    sessionID: visionSessionID, uiCamera: cameraUI, uiAlbum: albumUI,
                    context: cameraContext)
                let historySessionID = applicationControlSessionID
                let policy = try CommunicationPolicy(
                    contracts: AgentContracts.communication,
                    configurations: AgentConfigurations.all())
                let historyAgent = try MemoryAgent(
                    sessionID: historySessionID, context: memoryContext)
                let catalog = business.catalog
                try CapabilityCoverage.validate(
                    catalog: catalog,
                    capabilities: [
                        AssistantAgent.runtimeCapabilities(AgentConfigurations.load(named: "Assistant").capabilities),
                        SpeechPerceptionAgent.runtimeCapabilities(),
                        VisionPerceptionAgent.runtimeCapabilities(),
                        historyAgent.descriptor.capabilities, applicationControlAgent.descriptor.capabilities,
                        WriterAgent.capabilities(directory: business.capabilityDirectory),
                    ], locallyExecutedTools: AgentContracts.localToolPaths)
                let configuration = AgentGatewayConfiguration(
                    catalog: catalog, policy: policy,
                    signalSummary: { input in
                        switch input.payload {
                        case .text(let text): return String(text.prefix(256))
                        case .observation(let message):
                            if case .transcript(let text, _) = message.perception { return String(text.prefix(256)) }
                            let report = message.content(as: AgentTaskResponse.self)
                            if let task = report?.signal ?? message.content(as: AgentTaskSignal.self),
                                let content = try? AgentTaskContent.decode(task)
                            {
                                return String(content.text.prefix(256))
                            }
                            return ""
                        default: return ""
                        }
                    },
                    observedContracts: [PerceptionMessage.speechProtocol, "perception.vision.pose.v1"],
                    observeEvent: { input in
                        if input.metadata.source == AgentID.visionPerception.rawValue, !input.metadata.expired,
                            case .observation(let message) = input.payload, case .pose(let pose) = message.perception
                        {
                            try await business.personPose(
                                .observation(pose, session: input.sessionID, capturedAt: input.metadata.capturedAt))
                        }
                        if let recognition = input.payload.speechRecognition, recognition.kind == .final,
                            !recognition.text.isEmpty
                        {
                            try await business.observeTranscript(recognition.text, input.sessionID)
                        }
                    },
                    publicationSettled: { input, delivered, rejected in
                        guard input.metadata.source == AgentID.speechPerception.rawValue,
                            input.payload.speechRecognition?.kind == .final,
                            !delivered.contains(.assistant)
                        else { return }
                        await assistantActions.speechPublicationFailed(
                            input, reason: rejected[.assistant] ?? "Assistant did not receive the transcript")
                    }, sink: { await business.output($0.actionObservation) })
                return AgentExecutionBinding(configuration: configuration) { facilities in
                    let decision = makeInputDecision(business)
                    return try AgentRuntime(
                        facilities: facilities, wakeNames: wakeNames, interruptionWords: interruptionWords,
                        business: business, contextScope: contextScope,
                        home: home,
                        containerFailures: containerFailures, cache: cache, assistantContext: assistantContext,
                        assistantActions: assistantActions,
                        conversations: conversations, communications: repositories.agentMessages,
                        applicationControlSessionID: applicationControlSessionID,
                        activity: activity, log: log, visionAgent: visionAgent,
                        applicationControlAgent: applicationControlAgent, historyAgent: historyAgent,
                        actionSessions: actionSessions, chatProvider: chatProvider,
                        inputDecision: decision, inputQueueStatus: business.inputQueueStatus,
                        listening: ListeningCoordinator(
                            judge: QuietExitJudge(decision: decision),
                            dialogs: repositories.listeningDialogs, sessionID: applicationControlSessionID,
                            report: { [weak home] message in
                                Logger(subsystem: "dev.mobileharness", category: "SpeechListening").error(
                                    "\(message, privacy: .public)")
                                let issue = ExecutionIssue(
                                    title: "Listening", source: "speech-perception", message: message)
                                Task { @MainActor in
                                    log?.record(.issue(issue))
                                    home?.notices.offerToast(issue)
                                }
                            }),
                        modelName: modelName, assistantContainer: assistantContainer,
                        applicationControlContainer: applicationControlContainer, memoryContainer: memoryContainer,
                        visionContainer: visionContainer, writerContainer: writerContainer,
                        language: language)
                }
            }
        }
        private init(
            facilities: AgentGatewayCapabilities, wakeNames: WakeNameEnrollment,
            interruptionWords: InterruptionKeywordSettings, business: AgentBusinessBindings,
            contextScope: String,
            home: UIHomeContainer, containerFailures: ContainerFailureChannel, cache: CacheContainer,
            assistantContext: AgentContextRepository<AssistantContextState>, assistantActions: AssistantActionBindings,
            conversations: AssistantHistoryStore,
            communications: any AgentMessageRepository,
            applicationControlSessionID: String, activity: AgentRuntimeLogWorkflow, log: (any RuntimeLogWriting)?,
            visionAgent: VisionPerceptionAgent,
            applicationControlAgent: ApplicationControlAgent, historyAgent: MemoryAgent,
            actionSessions: AgentActionSessions,
            chatProvider: @escaping @Sendable () async throws -> any ChatCapability,
            inputDecision: AssistantInputDecision? = nil,
            inputQueueStatus: @escaping @MainActor @Sendable (Int, Int) -> Void = { _, _ in },
            listening: ListeningCoordinator,
            modelName: @escaping @Sendable () async throws -> String, assistantContainer: AssistantContainer,
            applicationControlContainer: ApplicationControlContainer, memoryContainer: MemoryContainer,
            visionContainer: VisionPerceptionContainer, writerContainer: WriterContainer,
            language: @escaping @Sendable () -> String
        ) throws {
            self.contextScope = contextScope
            self.uiHome = home
            self.containerFailures = containerFailures
            self.cacheStorage = cache
            self.assistantContext = assistantContext
            self.assistantActions = assistantActions
            self.conversations = conversations
            self.interactionSessionID = applicationControlSessionID
            let manager = facilities.manager
            let input = facilities.input
            let outputRouter = facilities.output
            self.observations = facilities.observations
            self.manager = manager
            self.input = input
            self.execution = facilities.execution
            self.output = outputRouter
            self.wakeNames = wakeNames
            self.interruptionWords = interruptionWords
            self.business = business
            let editingBackend = WriterEditingBackend.configured()
            guard
                let streaming = editingBackend == .vim ? business.vimStreaming : business.artifactStreaming,
                let writerModel = business.writerModel
            else {
                throw WriterFailure.unavailable
            }
            try writerContainer.install(
                manager: manager, output: outputRouter, model: writerModel, streaming: streaming,
                directory: business.capabilityDirectory, language: language, editingBackend: editingBackend)
            runtimeLogWorkflow = activity
            let feedbackDelivery = outputRouter.feedback
            business.bindDeferredFailure { result in
                let feedback = ActionResult(
                    executionID: result.executionID, owner: result.owner,
                    path: .init(domain: result.path.domain, module: result.path.module, function: result.path.function),
                    causality: .root(id: result.context.inputID),
                    status: result.report?.status == .partialFailure ? .partialFailure : .failed,
                    effect: .unknown, completion: result.report.map { .report($0.agentValue) }, failure: .handlerFailed)
                return await feedbackDelivery.deliverActionResult(feedback) == .accepted
            }
            let visionExecution = VisionPerceptionExecutionSession(
                manager: manager,
                output: outputRouter, agent: visionAgent,
                report: { message in
                    Logger(subsystem: "dev.mobileharness", category: "VisionPerception").error(
                        "\(message, privacy: .private)")
                })
            visionSession = visionExecution
            let intents = ApplicationControlExecutionSession(
                manager: manager, output: outputRouter,
                agent: applicationControlAgent)
            applicationControlSession = intents
            let history = MemoryExecutionSession(
                manager: manager, output: outputRouter, agent: historyAgent)
            memorySession = history
            guard let actions = facilities.actions else { throw AgentContainerError.unavailable }
            try actionSessions.bind(actions)
            let speechOutput = AssistantSpeechOutput()
            let decisionLog: @MainActor @Sendable (InputDecisionSnapshot, InputDecisionOutcome, Duration) -> Void = {
                [weak home] snapshot, decision, duration in
                guard !Task.isCancelled else { return }
                log?.record(.decision(decision.logItem(for: snapshot, duration: duration)))
                if let issue = decision.failureIssue(for: snapshot, language: language()) {
                    log?.record(.issue(issue))
                    home?.notices.offerToast(issue)
                }
            }
            let main = try AssistantAgent(
                actionSessions: actionSessions, speechOutput: speechOutput, inputDecision: inputDecision,
                fullDuplex: true,
                decisionLog: decisionLog, keywordLog: { log?.record(.decision($0)) }, controlLog: log,
                inputQueueStatus: { ready, deciding in await inputQueueStatus(ready, deciding) },
                uiHome: home, uiSessionID: applicationControlSessionID, speechSessionID: interactionSessionID,
                listeningInitiallyEnabled: false,
                presentsReply: true, chatProvider: chatProvider, conversations: conversations,
                communications: communications, listening: listening,
                allowsInterruptionKeyword: { label, phrase in
                    try await interruptionWords.lexicon().phrase(for: label) == phrase
                },
                wakeIdentity: {
                    let profile = try await wakeNames.profile()
                    return (
                        profile?.name, profile?.matchesName == true ? profile?.revision : nil,
                        profile?.wakeWhenCalled == true, profile?.interruptWhenCalled == true
                    )
                },
                quietTimeout: { wakeNames.quietTimeoutSeconds.withLock { $0 } },
                savedWakeReply: { revision in
                    guard let profile = try await wakeNames.profile(), profile.revision == revision,
                        let reply = profile.reply
                    else { return nil }
                    return (reply.text, reply.fileID)
                },
                modelName: modelName,
                context: assistantContext, speakingPolicyChanges: assistantActions.speakingPolicyChanges,
                foregroundTaskChanges: assistantActions.foregroundTaskChanges, language: language)
            assistantActions.bind(main)
            activity.bindActionsStateLog(context: actionSessions, role: .assistant) {
                await main.actionsLogSession()
            }
            let interaction = AssistantExecutionSession(
                agent: main, manager: manager, output: outputRouter, speech: speechOutput,
                releaseEditor: { [interactionSessionID] in
                    try await streaming.release(editorID: "assistant/" + interactionSessionID)
                },
                report: { message in
                    Logger(subsystem: "dev.mobileharness", category: "Agents").error("\(message, privacy: .private)")
                })
            self.interaction = interaction
            listening.bind(
                cancelReply: { [interactionSessionID] in
                    try await interaction.interruptConversation(sessionID: interactionSessionID)
                },
                enableListening: { [assistantActions] in
                    try await assistantActions.updateSpeakingFromHost(true)
                },
                release: { [weak main] in try await main?.receiveAwakeningInput($0) })
            try assistantContainer.install(interaction)
            try applicationControlContainer.install(intents)
            try memoryContainer.install(history)
            try visionContainer.install(visionExecution)
        }
        private var observersStarted = false
        private func startObservers() {
            guard !observersStarted else { return }
            observersStarted = true
            let activity = runtimeLogWorkflow
            let input = input
            let manager = manager
            let interaction = interaction
            let main = interaction.agent
            let presentForegroundTask = business.presentForegroundTask
            let outputRouter = output
            activity.startAgents {
                var values: [(String, AgentLifecycle)] = []
                for descriptor in await manager.descriptors() {
                    if let agent = try? await manager.agent(descriptor.id) {
                        values.append((descriptor.id.rawValue, await agent.status().lifecycle))
                    }
                }
                return values
            }
            taskObservation = Task {
                for await taskState in main.taskUpdates {
                    guard !Task.isCancelled else { return }
                    presentForegroundTask(taskState)
                }
            }

            activity.startFailures { try await outputRouter.observeFailures() }
        }
        private let contextScope: String
        private static func context<State: AgentContextState>(_ agent: AgentID, _ state: State, scope: String)
            throws -> AgentContextRepository<State>
        {
            try AgentContextRepository(agent: agent, scope: scope, state: state)
        }
        var voiceDependencies: VoiceRuntimeDependencies {
            VoiceRuntimeDependencies(
                cache: cacheStorage, manager: manager, output: output,
                reportFailure: containerFailures.sink(module: "agents"),
                interactionSessionID: interactionSessionID,
                startInteraction: { [interaction] in try await interaction.start() },
                cancelReply: { [interaction, interactionSessionID] in
                    try await interaction.interruptReplyAtListeningRevocation(sessionID: interactionSessionID)
                },
                startSpeech: { [interaction] synthesis, store in
                    guard let speech = interaction.speech else { throw AgentContainerError.unavailable }
                    try await speech.configure(synthesis: synthesis, store: store)
                },
                stopSpeech: { [interaction] in await interaction.speech?.endSession() },
                preparePlayback: { [interaction] execution, cachedID, session, input in
                    guard let speech = interaction.speech else { throw AgentContainerError.unavailable }
                    try await speech.preparePlayback(
                        execution: execution, cachedID: cachedID, session: session, input: input)
                },
                playbackChanged: { [interaction] id, active, _ in
                    await interaction.speech?.playbackChanged(audioID: id, active: active)
                },
                makePerception: {
                    [
                        interactionSessionID, uiHome, contextScope, containerFailures,
                        detection = business.speechDetection, enhancementEnabled = business.speechEnhancementEnabled,
                        wakeNames, interruptionWords, keywordDetection = business.keywordDetection
                    ] in
                    let perception = try SpeechPerceptionAgent(
                        recognition: $0, vad: $1, enhancement: $5, speechEnhancementEnabled: enhancementEnabled,
                        keywordSpotting: $6, endpointConfirmation: $7,
                        keywordDetection: keywordDetection,
                        sessionID: $2, interactionSessionID: interactionSessionID,
                        residentListening: true, uiHome: uiHome, microphoneInput: $3, microphoneSpectrum: $4,
                        policyPublicationFailure: { error in
                            containerFailures.report(
                                module: "agents", component: "speechPerception", operation: "publishListeningPolicy",
                                error: error)
                        }, speechDetection: detection,
                        context: try Self.context(
                            .speechPerception, SpeechPerceptionContextState(), scope: contextScope))
                    await perception.bindKeywordSettings(interruptionWords)
                    await perception.bindWakeProfile { try await wakeNames.profile() }
                    return perception
                })
        }
        func visionContext() throws -> AgentContextRepository<PoseInferenceContext> {
            try Self.context(.visionPerception, PoseInferenceContext(), scope: contextScope)
        }

    }

#endif
