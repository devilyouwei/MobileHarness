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
        private var skillObservation: Task<Void, Never>?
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
            skillObservation?.cancel()
            await skillObservation?.value
            business.bindTracking { false }
            assistantControl.bind(nil)
        }
        private let assistantControl: AssistantControlLink
        private let assistantContext: AgentContextRepository<AssistantContextState>
        let conversations: AssistantHistoryStore
        let observations: AgentObservationAccess
        let manager: AgentManager
        let input: InputGateway
        let output: OutputGateway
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
            stateContext: AgentStateContext, cache: CacheContainer,
            repositories: AgentRepositories,
            cameraUI: UICameraContainer, albumUI: UIAlbumContainer? = nil, windowsUI: WindowState? = nil,
            settingsUI: UISettingsContainer,
            resourcesUI: UIModelResourcesContainer, devicesUI: UIDeviceSettingsContainer, historyUI: UIHistoryContainer,
            diagnosticsUI: UIDiagnosticsContainer, cameraControl: any AgentCameraAccess,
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
            let request = AgentBusinessRequest(
                sessionID: applicationControlSessionID,
                conversations: conversations, failures: activity,
                maintenance: maintenance, summarizeTitle: summarizeTitle,
                titlePositions: { ConversationTitleGenerator.samplePositions(count: $0) },
                resourcePolicies: (1...6).map { motor in
                    ResourcePolicy(
                        id: ResourceID(rawValue: "nexarm.motor.\(motor)"),
                        allowedOwners: Set([
                            AgentID.assistant.rawValue, AgentID.applicationControl.rawValue,
                            AgentID.visionPerception.rawValue,
                        ]),
                        executionGroup: ResourceID(rawValue: "nexarm.writer"),
                        preempts: [
                            AgentID.assistant.rawValue: [AgentID.visionPerception.rawValue],
                            AgentID.applicationControl.rawValue: [AgentID.visionPerception.rawValue],
                        ])
                })
            return AgentExecutionPreparation(request: request) { business in
                let applicationContext = try Self.context(
                    .applicationControl, ApplicationControlContextState(), scope: contextScope)
                let cameraContext = try Self.context(
                    .visionPerception, CameraTransactionContextState(), scope: contextScope)
                let memoryContext = try Self.context(.memory, MemoryContextState(), scope: contextScope)
                let applicationControlAgent = try ApplicationControlAgent(
                    sessionID: applicationControlSessionID,
                    wakeNameSettings: { try await wakeNames.handle($0) },
                    keywordSettings: { try await interruptionWords.handle($0) }, uiSettings: settingsUI,
                    uiResources: resourcesUI, uiDevices: devicesUI,
                    uiDiagnostics: diagnosticsUI, uiWindows: windowsUI,
                    connectionFacts: business.connectionFacts,
                    resourceChanges: resourceChanges,
                    observationFailure: { error in
                        containerFailures.report(
                            module: "agents", component: "resources", operation: "observe", error: error)
                    },
                    uiProviderSettings: business.settings, uiProviderDiscovery: business.discovery,
                    uiProviderPresentation: business.providerPresentation, decodeResources: business.decodeResources,
                    language: { AppLanguage(preferredLanguage: language()) },
                    publishIssue: { [weak home] issue, showsToast in
                        log?.record(.issue(issue))
                        if showsToast { home?.notices.offerToast(issue) }
                    },
                    context: applicationContext)
                let visionSessionID = applicationControlSessionID
                let visionAgent = try VisionPerceptionAgent(
                    sessionID: visionSessionID, uiCamera: cameraUI, controlsArm: true, uiAlbum: albumUI,
                    cameraObservationFailure: { error in
                        containerFailures.report(
                            module: "agents", component: "camera", operation: "observe", error: error)
                    },
                    controlAvailable: business.trackingAvailable,
                    context: cameraContext)
                business.bindTracking { [weak visionAgent] in
                    await visionAgent?.hasFreshPose() ?? false
                }
                let historySessionID = applicationControlSessionID
                let assistantControl = AssistantControlLink()
                let policy = try CommunicationPolicy(
                    contracts: AgentContracts.communication,
                    configurations: [
                        "Assistant", "SpeechPerception", "VisionPerception",
                        "Memory", "ApplicationControl", "Writer",
                    ]
                    .map {
                        try AgentConfigurations.load(named: $0)
                    })
                let historyAgent = try MemoryAgent(
                    sessionID: historySessionID, uiHistory: historyUI,
                    beforeNewConversation: {
                        if try await assistantContext.snapshot().state.skillState?.activeTaskID != nil {
                            try await assistantControl.clearForegroundTask(
                                summary: "The user started a new conversation and ended the current goal.",
                                sessionID: applicationControlSessionID)
                        }
                    }, context: memoryContext)
                let catalog = business.catalog
                try CapabilityCoverage.validate(
                    catalog: catalog,
                    capabilities: [
                        AssistantAgent.runtimeCapabilities(AgentConfigurations.load(named: "Assistant").capabilities),
                        SpeechPerceptionAgent.runtimeCapabilities(),
                        VisionPerceptionAgent.runtimeCapabilities(),
                        historyAgent.descriptor.capabilities, applicationControlAgent.descriptor.capabilities,
                        WriterAgent.capabilities(),
                    ] + AgentConfigurations.skillRegistries(), locallyExecutedTools: AgentContracts.localToolPaths)
                let configuration = AgentGatewayConfiguration(
                    catalog: catalog, policy: policy,
                    signalSummary: { input in
                        switch input.payload {
                        case .text(let text): return String(text.prefix(256))
                        case .observation(let message):
                            if case .transcript(let text, _) = message.perception { return String(text.prefix(256)) }
                            let report = message.content(as: AgentTaskResponse.self)
                            if let rejection = report?.rejection { return String(rejection.text.prefix(256)) }
                            if let task = report?.signal ?? message.content(as: AgentTaskSignal.self),
                                let content = try? AgentTaskContent.decode(task)
                            {
                                return String(content.text.prefix(256))
                            }
                            if let task = message.content(as: AgentTaskSignal.self),
                                task.businessContract == "runtime.taskTermination"
                            {
                                return String(String(decoding: task.data, as: UTF8.self).prefix(256))
                            }
                            return ""
                        case .toolResult(let result): return String(result.value.prefix(256))
                        default: return ""
                        }
                    },
                    observedContracts: [PerceptionMessage.speechProtocol],
                    observeEvent: { input in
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
                        await assistantControl.speechPublicationFailed(
                            input, reason: rejected[.assistant] ?? "Assistant did not receive the transcript")
                    }, sink: { await business.output($0.actionObservation) })
                return AgentExecutionBinding(configuration: configuration) { facilities in
                    let decision = makeInputDecision(business)
                    return try AgentRuntime(
                        facilities: facilities, wakeNames: wakeNames, interruptionWords: interruptionWords,
                        business: business, contextScope: contextScope,
                        home: home,
                        containerFailures: containerFailures, cache: cache, assistantContext: assistantContext,
                        assistantControl: assistantControl,
                        conversations: conversations, communications: repositories.agentMessages,
                        applicationControlSessionID: applicationControlSessionID,
                        activity: activity, log: log, visionAgent: visionAgent,
                        applicationControlAgent: applicationControlAgent, historyAgent: historyAgent,
                        stateContext: stateContext, cameraControl: cameraControl, chatProvider: chatProvider,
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
            assistantContext: AgentContextRepository<AssistantContextState>, assistantControl: AssistantControlLink,
            conversations: AssistantHistoryStore,
            communications: any AgentMessageRepository,
            applicationControlSessionID: String, activity: AgentRuntimeLogWorkflow, log: (any RuntimeLogWriting)?,
            visionAgent: VisionPerceptionAgent,
            applicationControlAgent: ApplicationControlAgent, historyAgent: MemoryAgent,
            stateContext: AgentStateContext, cameraControl: any AgentCameraAccess,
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
            self.assistantControl = assistantControl
            self.conversations = conversations
            self.interactionSessionID = applicationControlSessionID
            let manager = facilities.manager
            let input = facilities.input
            let gateway = facilities.output
            self.observations = facilities.observations
            self.manager = manager
            self.input = input
            self.execution = facilities.execution
            self.output = gateway
            self.wakeNames = wakeNames
            self.interruptionWords = interruptionWords
            self.business = business
            guard let streaming = business.artifactStreaming, let writerModel = business.writerModel else {
                throw WriterFailure.unavailable
            }
            try writerContainer.install(
                manager: manager, output: gateway, model: writerModel, streaming: streaming, language: language)
            runtimeLogWorkflow = activity
            business.bindDeferredFailure { result in
                let feedback = ActionResult(
                    executionID: result.executionID, owner: result.owner,
                    path: .init(domain: result.path.domain, module: result.path.module, function: result.path.function),
                    causality: .init(inputID: result.context.inputID, rootID: result.context.inputID, hops: 0),
                    status: result.report?.status == .partialFailure ? .partialFailure : .failed,
                    effect: .unknown, completion: result.report.map { .report($0.agentValue) }, failure: .handlerFailed)
                return await input.deliverActionResult(feedback) == .accepted
            }
            let visionExecution = VisionPerceptionExecutionSession(
                manager: manager,
                output: gateway, agent: visionAgent,
                report: { message in
                    Logger(subsystem: "dev.mobileharness", category: "VisionPerception").error(
                        "\(message, privacy: .private)")
                })
            visionSession = visionExecution
            let intents = ApplicationControlExecutionSession(
                manager: manager, output: gateway,
                agent: applicationControlAgent)
            applicationControlSession = intents
            let history = MemoryExecutionSession(
                manager: manager, output: gateway, agent: historyAgent)
            memorySession = history
            try stateContext.registerMedia(
                "actions.camera.preview",
                read: { scope in
                    try await cameraControl.previewSnapshot(scope: scope)
                }, reset: { scope in await cameraControl.resetPreviewSelection(scope: scope) })
            try stateContext.registerMedia(
                "actions.web.screenshot", read: business.readWebScreenshot, reset: { _ in })
            try stateContext.registerMedia(
                "actions.ui.screenshot", read: business.readPresentationSnapshots, reset: { _ in })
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
                stateContext: stateContext, speechOutput: speechOutput, inputDecision: inputDecision, fullDuplex: true,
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
                context: assistantContext, language: language)
            assistantControl.bind(main)
            log?.provideStateVariables { await main.stateVariables() }
            let interaction = AssistantExecutionSession(
                agent: main, manager: manager, output: gateway, speech: speechOutput,
                report: { message in
                    Logger(subsystem: "dev.mobileharness", category: "Agents").error("\(message, privacy: .private)")
                })
            self.interaction = interaction
            listening.bind(
                cancelReply: { [interactionSessionID] in
                    try await interaction.interruptConversation(sessionID: interactionSessionID)
                },
                enableListening: { [assistantControl] in
                    try await assistantControl.setHostState("speaking", to: "true")
                },
                release: { [weak main] in try await main?.receiveAwakeningSpeech($0) })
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
            let gateway = output
            activity.startAgents {
                var values: [(String, AgentLifecycle)] = []
                for descriptor in await manager.descriptors() {
                    if let agent = try? await manager.agent(descriptor.id) {
                        values.append((descriptor.id.rawValue, await agent.status().lifecycle))
                    }
                }
                return values
            }
            skillObservation = Task {
                for await skills in main.skillUpdates {
                    guard !Task.isCancelled else { return }
                    await interaction.presentTaskState(skills)
                }
            }

            activity.startFailures { try await gateway.observeFailures() }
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
                        interaction, interactionSessionID, uiHome, contextScope,
                        detection = business.speechDetection, enhancementEnabled = business.speechEnhancementEnabled,
                        wakeNames, interruptionWords, keywordDetection = business.keywordDetection
                    ] in
                    let perception = try SpeechPerceptionAgent(
                        recognition: $0, vad: $1, enhancement: $5, speechEnhancementEnabled: enhancementEnabled,
                        keywordSpotting: $6, endpointConfirmation: $7,
                        keywordDetection: keywordDetection,
                        sessionID: $2, interactionSessionID: interactionSessionID,
                        residentListening: true, uiHome: uiHome, microphoneInput: $3, microphoneSpectrum: $4,
                        speechDetection: detection,
                        context: try Self.context(
                            .speechPerception, SpeechPerceptionContextState(), scope: contextScope))
                    await perception.bindListeningConsent { [weak assistant = interaction.agent] consent in
                        await assistant?.updateListeningConsent(
                            enabled: consent.enabled, cancelsReply: consent.cancelsReply, sessionID: consent.sessionID,
                            changedAt: consent.changedAt)
                    }
                    await perception.bindKeywordSettings(interruptionWords)
                    await perception.bindWakeProfile { try await wakeNames.profile() }
                    return perception
                })
        }
        func visionContext() throws -> AgentContextRepository<VisionPerceptionContextState> {
            try Self.context(.visionPerception, VisionPerceptionContextState(), scope: contextScope)
        }

    }

#endif
