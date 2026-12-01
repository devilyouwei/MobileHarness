import Foundation
import StorageCache
import StorageFiles

#if os(iOS)

    import StorageDevices
    import FunctionContracts
    import AgentCore
    import Gateway

    import ModelKit
    import ModelKitDefaults
    import ModelKitRuntime
    import Observation
    import PlatformKit
    import StorageCore
    import StorageChat
    import StorageMedia
    import StorageTasks
    import UI

    /// Instance-local module root. Only explicit lifecycle operations create runtime work.
    @MainActor @Observable
    @available(iOS 27, *)
    public final class AgentContainer {
        @ObservationIgnored private let containerFailures: ContainerFailureChannel
        @ObservationIgnored private let repositories: @Sendable () throws -> AgentRepositories
        @ObservationIgnored private let audio: AudioContainer
        @ObservationIgnored private let cameraDevice: any CameraCapturing
        private let albumUI: UIAlbumContainer
        public let island: IslandState
        public let windows: WindowState
        private let cameraUI: UICameraContainer
        @ObservationIgnored private let languageModels: any ModelLanguageProviding
        @ObservationIgnored private let speechModels: any ModelSpeechProviding
        @ObservationIgnored private let visionModels: any ModelVisionProviding
        @ObservationIgnored private let modelArtifacts: any ModelArtifactsManaging
        private func makeStateContext() throws -> AgentStateContext {
            let context = AgentStateContext()
            try AgentStateBindings.register(in: context) { [weak self] path in
                guard let self else { throw ContainerContextError.closed }
                return try await self.readState(path)
            }
            return context
        }
        /// Complete, unfiltered inspection read. Each consumer owns its selection policy.
        @ObservationIgnored public var readState: @Sendable (String) async throws -> any Encodable & Sendable = { _ in
            throw ContainerContextError.missing
        }
        public func stateSnapshot() async throws -> AgentStateSnapshot {
            try Task.checkCancellation()
            return AgentStateSnapshot(
                path: "agents",
                runtime: [
                    "available": .flag(lifecycle.isAvailable), "stopped": .flag(lifecycle.isStopped),
                    "foregroundRequested": .flag(lifecycle.isForegroundRequested),
                ], health: lifecycle.healthFailure == nil ? .unknown : .fault,
                issues: lifecycle.healthFailure.map {
                    [.init(code: $0.code.rawValue, impact: "agentExecutionUnavailable")]
                } ?? [],
                children: [
                    .init(path: "agents.assistant"), .init(path: "agents.applicationcontrol"),
                    .init(path: "agents.writer"), .init(path: "agents.memory"),
                    .init(path: "agents.speechperception"),
                    .init(path: "agents.visionperception"),
                ])
        }
        public func stateReaders() async throws -> [String: AgentStateSnapshot.Reader] {
            [
                "agents": AgentStateSnapshot.reader(of: self) { try await $0.stateSnapshot() },
                "agents.assistant": AgentStateSnapshot.reader(of: assistant) { try await $0.stateSnapshot() },
                "agents.applicationcontrol": AgentStateSnapshot.reader(of: applicationControl) {
                    try await $0.stateSnapshot()
                },
                "agents.writer": AgentStateSnapshot.reader(of: writer) { try await $0.stateSnapshot() },
                "agents.memory": AgentStateSnapshot.reader(of: memory) { try await $0.stateSnapshot() },
                "agents.speechperception": AgentStateSnapshot.reader(of: speechPerception) {
                    try await $0.stateSnapshot()
                },
                "agents.visionperception": AgentStateSnapshot.reader(of: visionPerception) {
                    try await $0.stateSnapshot()
                },
            ]
        }
        public var onModelConfigurationChanged: (@MainActor () -> Void)?
        public var beginModelConfigurationChange: @MainActor @Sendable (ModelSettingsChange) async throws -> Void = {
            _ in
        }
        public var endModelConfigurationChange: @MainActor @Sendable () -> Void = {}
        private let runtimeLog: (any RuntimeLogWriting)?
        private let homeUI: UIHomeContainer
        private let settingsUI: UISettingsContainer
        private let resourcesUI: UIModelResourcesContainer
        private let navigationUI: UINavigationContainer
        private let historyUI: UIHistoryContainer
        private let devicesUI: UIDeviceSettingsContainer
        private let diagnosticsUI: UIDiagnosticsContainer
        private let cacheStorage: CacheContainer
        private let filesStorage: FilesContainer
        let bluetooth: any AgentDeviceAccess
        let camera: any AgentCameraAccess
        private let language: @Sendable () -> String
        public init(
            containerFailures: ContainerFailureChannel,
            home: UIHomeContainer, settings: UISettingsContainer, modelResources: UIModelResourcesContainer,
            navigation: UINavigationContainer, history: UIHistoryContainer, devices: UIDeviceSettingsContainer,
            diagnostics: UIDiagnosticsContainer, runtimeLog: (any RuntimeLogWriting)? = nil,
            repositories: @escaping @Sendable () throws -> AgentRepositories,
            cache: CacheContainer, files: FilesContainer,
            camera: any CameraCapturing, cameraPresentation: any CameraPresenting,
            cameraUI: UICameraContainer, albumUI: UIAlbumContainer, windows: WindowState, island: IslandState,
            cameraAccess: any AgentCameraAccess, deviceAccess: any AgentDeviceAccess, facades: AgentUIFacades,
            audio: AudioContainer,
            languageModels: any ModelLanguageProviding, speechModels: any ModelSpeechProviding,
            visionModels: any ModelVisionProviding, modelArtifacts: any ModelArtifactsManaging,
            language: @escaping @Sendable () -> String = { "en" }
        ) {
            self.containerFailures = containerFailures
            assistant = AssistantContainer(home: home)
            speechPerception = SpeechPerceptionContainer(home: home, diagnostics: diagnostics)
            applicationControl = ApplicationControlContainer(
                settings: settings, resources: modelResources, diagnostics: diagnostics,
                devices: devices, navigation: navigation, facades: facades, failures: containerFailures)
            memory = MemoryContainer(history: history, facades: facades)
            visionPerception = VisionPerceptionContainer(camera: cameraUI, facades: facades)
            homeUI = home
            self.runtimeLog = runtimeLog
            settingsUI = settings
            resourcesUI = modelResources
            navigationUI = navigation
            historyUI = history
            devicesUI = devices
            diagnosticsUI = diagnostics
            self.audio = audio
            self.cacheStorage = cache
            self.filesStorage = files
            self.repositories = repositories
            cameraDevice = camera
            self.albumUI = albumUI
            self.cameraUI = cameraUI
            self.windows = windows
            self.island = island
            self.camera = cameraAccess
            self.bluetooth = deviceAccess
            self.languageModels = languageModels
            self.speechModels = speechModels
            self.visionModels = visionModels
            self.modelArtifacts = modelArtifacts
            self.language = language
        }
        public let assistant: AssistantContainer
        public let applicationControl: ApplicationControlContainer
        public let writer = WriterContainer()
        public let memory: MemoryContainer
        public let visionPerception: VisionPerceptionContainer
        public let speechPerception: SpeechPerceptionContainer
        @ObservationIgnored private lazy var lifecycle = AgentContainerLifecycle(
            start: { [unowned self] in try await self.startServices() },
            invalidate: { [unowned self] in self.invalidateServices() },
            foreground: { [unowned self] in try await self.applyForeground($0) },
            stop: { [unowned self] in try await self.stopServices() },
            report: { [containerFailures] failure in
                containerFailures.report(
                    module: "agents", component: failure.component, operation: failure.operation,
                    error: failure, details: .init(code: failure.code.rawValue, isCancellation: failure.isCancellation))
            })
        public var isAvailable: Bool { lifecycle.isAvailable }
        public func start() async throws(AgentFailure) { try await lifecycle.start() }
        public func invalidate() { lifecycle.invalidate() }
        public func setForeground(_ value: Bool) async throws(AgentFailure) { try await lifecycle.setForeground(value) }
        public func setSceneActive(_ value: Bool) async throws {
            if value { try await lifecycle.setForeground(true) }
            foreground = value
            await writer.setSceneActive(value)
            guard !isolatedPresentation else { return }
            reportEnvironment(.scene, value: value ? "active" : "background")
            if !value {
                visionPerception.capture.invalidate()
                try await visionPerception.capture.suspend()
            }
        }

        public func stop() async throws(AgentFailure) { try await lifecycle.stop() }
        @ObservationIgnored private var runtimeValue: AgentRuntime?
        public func reportModelPreparation(modelName: String?) {
            guard isAvailable else { return }
            applicationControl.reportEnvironment(
                .modelPreparation, value: modelName == nil ? "idle" : "loading", modelName: modelName)
        }
        public func reportEnvironment(_ category: AppEnvironmentFact.Category, value: String) {
            guard isAvailable else { return }
            applicationControl.reportEnvironment(category, value: value)
        }
        private func artifactManager() async throws -> any ModelArtifactsManaging {
            try await modelArtifacts.prepare()
            return modelArtifacts
        }

        public var album: UIAlbumContainer { albumUI }
        public var navigation: NavigationState { navigationUI.state }

        public func navigate(_ destination: AppDestination?) {
            navigationUI.presentation.show(destination)
        }
        /// App binds the native presentation endpoint before starting this cognitive receive loop.
        public func connectVision(
            sessionID: String, mirrored: Bool,
            status: @escaping @MainActor @Sendable (String?, String) -> Void
        ) async throws {
            do {
                try lifecycle.requireAvailable()
                try await visionPerception.capture.run(
                    runtime: runtime(), pose: visionModels, camera: cameraDevice,
                    sessionID: sessionID, mirrored: mirrored, status: status)
            } catch is CancellationError { throw CancellationError() } catch {
                containerFailures.report(
                    module: "agents", component: "visionPerception", operation: "session", error: error)
                throw error
            }
        }

        private func makeHistoryChat() async throws -> any ChatCapability {
            try await applicationControl.settingsControls.restore()
            await speechPerception.beginSettingsChange()
            defer { speechPerception.endSettingsChange() }
            try Task.checkCancellation()
            return languageModels
        }
        private func quiesceForModelRemoval(_ id: String) async {
            await inputDecisionService?.quiesceLocal(id)
            if (try? await languageModels.localDecisionModel(id)) != nil { return }
            if id == "yolo26n-pose" {
                await camera.pauseVisionForModelMaintenance()
            } else {
                await speechPerception.beginSettingsChange()
                speechPerception.endSettingsChange()
            }
        }
        @ObservationIgnored private var inputDecisionService: AssistantInputDecision?
        private var executionPreparationStarted = false
        /// Called by App's executionBindings node after foundational repositories are ready.
        public func prepareExecutionBindings(
            declarations: [ActionDeclaration], translations: [String: [String: ActionTranslation]] = [:]
        ) throws -> AgentExecutionPreparation {
            guard !lifecycle.isStopped else { throw AgentContainerError.stopped }
            guard !executionPreparationStarted else { throw GatewayContainerError.alreadyConfigured }
            executionPreparationStarted = true
            try Task.checkCancellation()
            _ = try repositories()
            try AgentConfigurations.installDeclarations(
                declarations, localTools: AgentContracts.localTools, translations: translations)
            let maintenance = AgentMaintenancePorts(
                artifacts: { [weak self] in
                    guard let self else { throw CancellationError() }
                    return try await self.artifactManager()
                },
                quiesce: { [weak self] id in await self?.quiesceForModelRemoval(id) },
                bindSpeech: { [weak self] recognition, synthesis in
                    guard let self else { throw CancellationError() }
                    await self.speechPerception.beginSettingsChange()
                    defer {
                        self.speechPerception.endSettingsChange()
                        self.onModelConfigurationChanged?()
                    }
                    try await self.speechModels.configure(recognition: recognition, synthesis: synthesis)
                },
                bindSpeechModels: { [weak self] models, voice in
                    guard let self else { throw CancellationError() }
                    await self.speechPerception.beginSettingsChange()
                    defer {
                        self.speechPerception.endSettingsChange()
                        self.onModelConfigurationChanged?()
                    }
                    try await self.speechModels.configureSpeechModels(models, synthesisVoice: voice)
                },
                beginSettings: { [weak self] in await self?.speechPerception.beginSettingsChange() },
                endSettings: { [weak self] in
                    self?.speechPerception.endSettingsChange()
                    self?.onModelConfigurationChanged?()
                },
                resourcesPresented: { [weak self] in
                    self?.applicationControl.acceptResourceSnapshot()
                    if let service = self?.inputDecisionService { Task { await service.resetLocalFailure() } }
                },
                beginModelChange: { [weak self] change in
                    guard let self else { throw CancellationError() }
                    try await self.beginModelConfigurationChange(change)
                },
                endModelChange: { [weak self] in self?.endModelConfigurationChange() })
            let makeDecision: @MainActor (AgentBusinessBindings) -> AssistantInputDecision = { business in
                let configuration = business.decisionConfiguration
                let reportDecision = business.decisionStatus
                let models = self.languageModels
                let service = AssistantInputDecision(
                    localModel: { try await models.localDecisionModel($0) },
                    localChatModel: { try await models.localChatDecisionModel($0) },
                    selectedConfiguration: {
                        guard let configuration else { return (nil, nil) }
                        let (localID, cloud) = try await configuration()
                        return (localID, cloud)
                    },
                    report: { value in await reportDecision(value) }, language: self.language)
                self.inputDecisionService = service
                return service
            }
            return try AgentRuntime.prepare(
                makeInputDecision: makeDecision,
                wakeNames: WakeNameEnrollment(
                    store: try filesStorage.document(
                        WakeNameProfile?.self, in: filesStorage.settings, name: "wake-name.json",
                        maximumBytes: 2 * 1024 * 1024), recognition: speechModels.recognition,
                    provider: speechModels.keywordSpotting, synthesis: speechModels.synthesis,
                    files: try filesStorage.file(filesStorage.audioResources),
                    timeoutStore: try filesStorage.document(
                        Int.self, in: filesStorage.settings, name: "quiet-timeout.json"),
                    loadSynthesis: { [speechModels] in try await speechModels.load(.synthesis) }),
                interruptionWords: InterruptionKeywordSettings(
                    store: try filesStorage.document(
                        SpeechKeywordLexicon.self, in: filesStorage.settings, name: "interruption-keywords.json",
                        maximumBytes: 131072)),
                maintenance: maintenance,
                containerFailures: containerFailures, home: homeUI, log: runtimeLog,
                assistantContainer: assistant, applicationControlContainer: applicationControl,
                memoryContainer: memory, visionContainer: visionPerception, writerContainer: writer,
                stateContext: try makeStateContext(), cache: cacheStorage,
                repositories: try repositories(),
                cameraUI: cameraUI, albumUI: albumUI, windowsUI: windows, settingsUI: settingsUI,
                resourcesUI: resourcesUI, devicesUI: devicesUI, historyUI: historyUI, diagnosticsUI: diagnosticsUI,
                cameraControl: camera,
                resourceChanges: { [modelArtifacts] in try await modelArtifacts.observeArtifactChanges() },
                summarizeTitle: { [weak self] conversation in
                    guard let self else { throw CancellationError() }
                    let language = self.language()
                    let chat = try await self.makeHistoryChat()
                    try Task.checkCancellation()
                    let records = try self.repositories().assistantConversations
                    let logs = try self.repositories().logs
                    return try await ConversationTitleGenerator.summarize(
                        conversation, using: chat, language: language,
                        journal: { request in
                            try await records.saveAuxiliaryRequest(dialog: conversation.id, request: request)
                        },
                        transport: { id, update in
                            try await logs.writeRequestPayload(
                                id, agent: "assistant", json: "", response: "", initial: false, update: update)
                        })
                },
                chatProvider: { [languageModels] in languageModels },
                language: language)
        }
        @ObservationIgnored private var connectExecution: (@MainActor () async throws -> AgentRuntime)?

        public func configureExecution(
            _ binding: AgentExecutionBinding, ports: GatewayCapabilities,
            observations: GatewayObservationAccess, engine: any ActionExecutionHost
        ) throws {
            guard !lifecycle.isStopped else { throw AgentContainerError.stopped }
            guard connectExecution == nil, runtimeValue == nil else { throw GatewayContainerError.alreadyConfigured }
            connectExecution = {
                let assembly = AgentGatewayAssembly(
                    signals: ports.signals, admission: ports.admission, configuration: binding.configuration)
                let facilities = try await assembly.bind(ports: ports, observations: observations, engine: engine)
                return try binding.finish(facilities)
            }
        }
        /// App calls this after Gateway stops, retaining execution endpoints through cleanup.
        public func releaseExecutionBindings() async {
            connectExecution = nil
            await runtimeValue?.shutdown()
            runtimeValue = nil
        }
        private func runtime() throws -> AgentRuntime {
            guard !lifecycle.isStopped else { throw AgentContainerError.stopped }
            guard let runtimeValue else { throw AgentContainerError.unavailable }
            return runtimeValue
        }
        /// Host export port for Writer records; Writer itself never holds UI export capability.
        public var writerArtifacts: (any WriterArtifactsControlling)? { runtimeValue?.business.writerArtifacts }
        @ObservationIgnored private var preparation: Task<Void, Error>?
        private var foreground = true
        public func foregroundDecisionModelID() async throws -> String? {
            guard let configuration = try runtime().business.decisionConfiguration else { return nil }
            return try await configuration().0
        }
        private var voiceModelChangeHeld = false
        private var assistantModelChangeHeld = false
        public func cancelWorkForModelChange(_ roles: Set<ModelSettingsChange.Role>) async throws {
            if roles.contains(.assistant) {
                assistantModelChangeHeld = true
                assistant.setInputAvailable(false)
            }
            if roles.contains(.decision) { await inputDecisionService?.beginModelChange() }
            if roles.contains(.writer) { await writer.beginModelChange() }
            let voiceRoles: Set<ModelSettingsChange.Role> = [
                .assistant, .recognition, .synthesis, .voiceActivity, .enhancement, .keywordSpotting,
                .endpointConfirmation,
            ]
            if !voiceModelChangeHeld, !roles.isDisjoint(with: voiceRoles) {
                voiceModelChangeHeld = true
                await speechPerception.beginSettingsChange()
                await speechPerception.suspend()
            }
            if roles.contains(.assistant), let runtime = runtimeValue {
                try await runtime.interaction.interruptConversation(sessionID: runtime.interactionSessionID)
            }
            if roles.contains(.vision) { await camera.pauseVisionForModelMaintenance() }
        }

        public func endModelChange(_ roles: Set<ModelSettingsChange.Role>) async {
            if voiceModelChangeHeld {
                voiceModelChangeHeld = false
                speechPerception.endSettingsChange()
            }
            if roles.contains(.assistant) {
                assistantModelChangeHeld = false
                assistant.setInputAvailable(foreground && isAvailable)
            }
            if roles.contains(.decision) { await inputDecisionService?.endModelChange() }
            if roles.contains(.writer) { await writer.endModelChange() }
        }
        public var foregroundModelRequirements: [ModelPreparationRequirement] {
            var requirements: [ModelPreparationRequirement] = [.language, .recognition, .synthesis, .voiceActivity]
            if cameraUI.state.perceptionEnabled { requirements.append(.vision) }
            return requirements
        }
        public var isolatedPresentation: Bool {
            let arguments = ProcessInfo.processInfo.arguments
            return [
                "-gemma4-validation",
                "-moss-benchmark",
            ].contains { arguments.contains($0) }
        }
        private func prepare(progress: @MainActor (String) -> Void) async throws {
            if let preparation { return try await preparation.value }
            if speechPerception.isReady { return }
            // Progress is a value update; no page lifetime owns the preparation task.
            let task = Task { try await self.prepareServices(progress: { _ in }) }
            preparation = task
            do {
                try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel()
                }
                progress("Download local models in Settings")
            } catch {
                preparation = nil
                throw error
            }
        }
        private func startAgents() async throws {
            guard !isolatedPresentation else { return }
            let runtime = try runtime()
            try await runtime.output.bindCommunications(try repositories().agentMessages)
            try await applicationControl.start()
            try await visionPerception.start()
            try await memory.start()
            try await writer.start()
            try await assistant.start()
            runtime.connectFailures()
        }
        private func startNativeServices() async throws {
            guard !isolatedPresentation else { return }
            try await prepare(progress: { _ in })
            try await speechPerception.startInteraction()
            applyNativeForeground(foreground)
        }
        private func invalidateNative() {
            foreground = false
            speechPerception.invalidate()
        }
        private func applyNativeForeground(_ value: Bool) {
            foreground = value
            guard !isolatedPresentation else { return }
            reportEnvironment(.scene, value: value ? "active" : "background")
            if !value { invalidateNative() }
        }
        private func stopNativeServices() async throws {
            invalidateNative()
            preparation?.cancel()
            _ = await preparation?.result
            var cleanupErrors: [any Error] = []
            do { try await speechPerception.stop() } catch { cleanupErrors.append(error) }
            do { try await visionPerception.capture.stop() } catch { cleanupErrors.append(error) }
            if !cleanupErrors.isEmpty { throw NativeCleanupFailure(errors: cleanupErrors) }
        }
        private func stopAgents() async throws {
            var errors: [any Error] = []
            do { try await assistant.stop() } catch { errors.append(error) }
            do { try await visionPerception.stop() } catch { errors.append(error) }
            do { try await writer.stop() } catch { errors.append(error) }
            do { try await memory.stop() } catch { errors.append(error) }
            do { try await applicationControl.stop() } catch { errors.append(error) }
            if let primary = errors.first {
                throw AgentFailure(
                    component: "roles", operation: "stop", underlying: primary,
                    cleanupErrors: Array(errors.dropFirst()), code: .cleanupFailed)
            }
        }
        private func startServices() async throws {
            if let connectExecution {
                self.connectExecution = nil
                runtimeValue = try await connectExecution()
                try await runtimeValue?.wakeNames.recoverReplyFiles()
            }
            try await startAgents()
            try Task.checkCancellation()
            try await startNativeServices()
        }
        private func setInputAvailable(_ value: Bool) {
            assistant.setInputAvailable(value && !assistantModelChangeHeld)
            applicationControl.setInputAvailable(value)
            memory.setInputAvailable(value)
            visionPerception.setInputAvailable(value)
            speechPerception.setInputAvailable(value)
        }
        private func invalidateServices() {
            preparation?.cancel()
            setInputAvailable(false)
            invalidateNative()
            visionPerception.capture.invalidate()
        }
        private func applyForeground(_ value: Bool) async throws {
            if !value {
                var errors: [any Error] = []
                await speechPerception.suspend()
                do { try await visionPerception.capture.suspend() } catch { errors.append(error) }
                do { try await applicationControl.setForeground(false) } catch { errors.append(error) }
                do { try await visionPerception.setForeground(false) } catch { errors.append(error) }
                do { try await writer.setForeground(false) } catch { errors.append(error) }
                do { try await memory.setForeground(false) } catch { errors.append(error) }
                do { try await assistant.setForeground(false) } catch { errors.append(error) }
                if let primary = errors.first {
                    throw AgentFailure(
                        component: "root", operation: "suspend", underlying: primary,
                        cleanupErrors: Array(errors.dropFirst()), code: .cleanupFailed)
                }
                return
            }
            try await applicationControl.setForeground(true)
            try await visionPerception.setForeground(true)
            try await memory.setForeground(true)
            try await writer.setForeground(true)
            try await assistant.setForeground(true)
            guard lifecycle.isForegroundRequested else { return }
            applyNativeForeground(true)
            setInputAvailable(true)
        }
        private func stopServices() async throws {
            var errors: [any Error] = []
            do { try await stopNativeServices() } catch { errors.append(error) }
            do { try await stopAgents() } catch { errors.append(error) }
            if let primary = errors.first {
                throw AgentFailure(
                    component: "root", operation: "stop", underlying: primary, cleanupErrors: Array(errors.dropFirst()),
                    code: .cleanupFailed)
            }
        }
        private func prepareServices(progress: @MainActor (String) -> Void) async throws {
            _ = try repositories()
            guard !speechPerception.isReady else { return }
            _ = try await artifactManager()
            _ = try await applicationControl.modelResourcesWorkflow.restoreSource()
            try await applicationControl.settingsControls.restore()
            let prepared = try await VoiceInteractionSession(
                home: homeUI, diagnostics: diagnosticsUI, language: languageModels, speech: speechModels,
                audio: audio, runtime: runtime(),
                perceptionContainer: speechPerception,
                progress: progress)
            try Task.checkCancellation()
            try speechPerception.installInteraction(prepared)
        }
    }

#endif
