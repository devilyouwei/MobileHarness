#if os(iOS)
    import CallRuntime
    import Foundation
    import StorageDatabase
    import FunctionContracts
    import ModelKit
    import ModelKitOpenAI
    import ModelKitDefaults
    import ModelKitRuntime
    import PlatformKit
    import StorageChat
    import StorageCache
    import StorageCore
    import StorageFiles
    import StorageMedia
    import UI

    /// Module-owned business assembly. Its lifetime is retained and closed by ActionsContainer.
    @MainActor @available(iOS 27, *)
    final class ActionsBusinessAssembly {
        unowned let actions: ActionsContainer
        let workspaces: @Sendable () throws -> any WorkspaceRepository
        let cache: CacheContainer
        let files: FilesContainer
        let model: ModelContainer
        let diagnostics: DiagnosticsSources?
        let platform: PlatformContainer
        let ui: UIContainer
        let photos: MediaStore
        let bluetooth: BluetoothWorkflow
        let device: NexArmDeviceAdapter
        private let presentationLanguage: @Sendable () -> AppLanguage
        let historyChanges = HistoryArchiveChanges()
        lazy var facades = makeUIFacades()
        var stopInteractions: @MainActor () async -> Void = {}
        private let connectVision: @MainActor (String, Bool, any CameraOutputHandling) async throws -> Void
        private var endpoints: ActionEndpoints?
        init(
            diagnostics: DiagnosticsSources? = nil,
            actions: ActionsContainer, files: FilesContainer, cache: CacheContainer,
            workspaces: @escaping @Sendable () throws -> any WorkspaceRepository, model: ModelContainer,
            platform: PlatformContainer, ui: UIContainer, photos: MediaStore, bluetooth: BluetoothWorkflow,
            presentationLanguage: @escaping @Sendable () -> AppLanguage,
            connectVision: @escaping @MainActor (String, Bool, any CameraOutputHandling) async throws -> Void
        ) {
            self.diagnostics = diagnostics
            self.actions = actions
            self.workspaces = workspaces
            self.cache = cache
            self.files = files
            self.model = model
            self.platform = platform
            self.ui = ui
            self.photos = photos
            self.bluetooth = bluetooth
            self.device = NexArmDeviceAdapter(bluetooth: bluetooth)
            self.presentationLanguage = presentationLanguage
            self.connectVision = connectVision
        }
        lazy var camera: CameraCoordinator = {
            let owner = CameraCoordinator(
                camera: platform.vision.camera, presentation: ui.camera, photos: photos,
                photoCues: platform.audio.cue(.camera), windows: ui.windows, island: ui.island,
                makeRuntime: { [weak self] in
                    guard let self, let engine = self.actions.executionEngine else {
                        throw ActionsContainerError.unavailable
                    }
                    return CameraRuntimeDependencies(resources: CameraResourceBinding(engine: engine))
                },
                connectPerception: { [weak self] session, mirrored, endpoint in
                    guard let self, let endpoints = self.endpoints else { throw ActionsContainerError.unavailable }
                    try endpoints.presentation.bindCamera(endpoint)
                    defer { endpoints.presentation.unbindCamera(endpoint) }
                    try await self.connectVision(session, mirrored, endpoint)
                })
            return owner
        }()

        func prepare(_ request: ActionsBusinessRequest) throws -> ActionsBusinessBindings {
            let files = self.files
            let preferences = ModelResourcePreferencesService(
                store: {
                    try files.document(
                        ModelResourcePreferences.self, in: files.settings, name: "download-source.json",
                        maximumBytes: 4096)
                }, validate: { try await SettingsModelResourcesAdapter.validatePreferences($0) },
                installed: {
                    let manager = try await request.maintenance.artifacts()
                    return Set(
                        try await manager.artifactSnapshots().filter { $0.phase == .installed }.map { $0.artifact.id })
                }, beginModelChange: request.maintenance.beginModelChange,
                endModelChange: request.maintenance.endModelChange)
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
                    beginChange: request.maintenance.beginSettings, endChange: request.maintenance.endSettings),
                legacyDecision: { try await preferences.legacyDecisionSelection() },
                localModels: languageModels, beginModelChange: request.maintenance.beginModelChange,
                endModelChange: request.maintenance.endModelChange)
            let providerSettings = ProviderSettingsRequests(service: providerService)
            let discovery = ProviderDiscoveryRequests(discover: SettingsProviderAdapter.discoverModels)
            let endpoints = ActionEndpoints(
                cameraControl: camera, rootSessionID: request.sessionID,
                effects: ui.home.effects, expressions: ui.home.expressions, homeBluetooth: ui.home.conversation)
            self.endpoints = endpoints
            let presentation = endpoints.presentation
            let resources =
                [
                    SpeechPlayer.resourceDefinition,
                    ResourceDefinition(
                        id: CameraCoordinator.captureResource, allowedOwners: [CameraCoordinator.resourceOwnerID],
                        requiresLease: true,
                        stop: { [platform] in await platform.vision.camera.stop() }),
                ]
                + NexArmRegistration.motorPolicies.map { policy in
                    ResourceDefinition(policy: policy, stop: { [bluetooth] in await bluetooth.stopAgentActions() })
                }
            bluetooth.service.personTrackingFailure = { [activity = request.failures] failure in
                await activity.recordFailure(
                    title: "Person tracking failed", source: NexArmRegistration.trackingOwner,
                    message: failure.message, failureCode: failure.code,
                    context: .init(
                        workerID: failure.workerID, sessionID: failure.origin?.sessionID,
                        inputID: failure.origin?.inputID, callID: failure.origin?.callID))
            }
            let robot = NexArmBehaviorAdapter(bluetooth: bluetooth, activity: request.failures)
            let mutations = HistoryMutationService(
                store: request.conversations, summarizeTitle: request.summarizeTitle,
                archiveChanged: { [historyChanges] in await historyChanges.publish($0) },
                titlePositions: request.titlePositions)
            ui.modelResources.state.didApplySnapshot = request.maintenance.resourcesPresented
            let resourceAdapter = ModelResourceCapabilityAdapter(
                artifacts: request.maintenance.artifacts,
                quiesce: request.maintenance.quiesce, bindSpeech: request.maintenance.bindSpeech,
                bindSpeechModels: request.maintenance.bindSpeechModels,
                languageModels: languageModels)
            let album = PhotoAlbumService(
                photos: photos, export: { [platform] data in try await platform.vision.savePhoto(data) },
                exportVideo: { [platform] file in try await platform.vision.saveVideo(file) })
            let island = IslandPresentationService(state: ui.island)
            let taskPresentation = ForegroundTaskPresentation(island: ui.island, failures: request.failures)
            let workspace = ArtifactWorkspace(
                disk: try files.file(files.workspaces), catalog: try workspaces())
            let exports = ArtifactExportService(
                workspace: workspace, disk: try files.file(files.workspaces), language: presentationLanguage)
            let editorPresentation = EditorPresentation(
                windows: ui.windows, disk: try files.file(files.workspaces),
                indexedPaths: { id in try await workspace.indexedFiles(id).map(\.path) })
            try editorPresentation.registerEditor()
            let workspaceRenderer = WebWorkspaceRenderer(
                pages: ui.web, windows: ui.windows, disk: try files.file(files.workspaces),
                source: { id in
                    try await workspace.currentSource(id).map {
                        WorkspaceRenderSource(title: $0.title, entry: $0.entry, files: $0.files)
                    }
                }, language: presentationLanguage)
            let vimWindows = VimWindowDirectory()
            // Editor and Web stay independent Apps; composition fans workspace lifecycle out to both windows.
            let artifacts = ArtifactService(
                workspace: workspace, recoveryDisk: try files.file(files.workspaces), language: presentationLanguage,
                prepare: { id, deleting in
                    try await editorPresentation.prepare(id: id, deleting: deleting)
                    if deleting { try await workspaceRenderer.close(id) }
                },
                closeWindow: { id in try await editorPresentation.close(id) },
                sourceWindow: { editorID, id in
                    if let vim = vimWindows.reference(editorID: editorID, workspaceID: id.rawValue) { return vim }
                    return await editorPresentation.windowReference(id)
                },
                describe: { id, title, subtitle in
                    await editorPresentation.describe(id: id, title: title, subtitle: subtitle)
                    await workspaceRenderer.describe(id: id, title: title, subtitle: subtitle)
                },
                sourceSaved: { id, title, entry, files in
                    await editorPresentation.sourceSaved(id: id, title: title, entry: entry, files: files)
                },
                present: { id, title, entry, files in
                    try await editorPresentation.present(id: id, title: title, entry: entry, files: files)
                })
            let vim = VimService(workspace: artifacts)
            let vimPresentation = VimPresentation(windows: ui.windows, service: vim, directory: vimWindows)
            #if os(iOS)
                try vimPresentation.register()
            #endif
            Task { @MainActor in await vimPresentation.start() }
            let web = WebExecutionService(
                windows: ui.windows,
                pageForWindow: { [pages = ui.web] id in pages.sessions[id] },
                createPage: { [pages = ui.web] id, reference in
                    try pages.createSession(windowID: id, reference: reference)
                },
                removePage: { [pages = ui.web] id in pages.removeSession(windowID: id) },
                prepareImage: WebScreenshotImage.prepare)
            let albumWindow = AlbumWindowService(windows: ui.windows, browser: ui.album.browser, store: photos)
            let windowExecution = WindowExecutionService(
                state: ui.windows,
                lifecycles: [
                    WindowContent.album.rawValue: albumWindow,
                    WindowContent.camera.rawValue: camera, WindowContent.web.rawValue: web,
                    EditorPresentation.windowContent.rawValue: editorPresentation,
                    WebWorkspaceRenderer.windowContent.rawValue: workspaceRenderer,
                ])
            let presentationInteraction = PresentationInteraction(
                windows: ui.windows, navigation: ui.navigation.state, windowExecution: windowExecution,
                notices: ui.home.notices)
            let assembly = try BehaviorAssembly(
                foregroundTasks: request.foregroundTasks, speaking: request.speaking, messenger: request.messenger,
                ui: ui, diagnostics: diagnostics, vision: platform.vision, arm: bluetooth.service,
                cameraActivity: camera.activityState, cameraExecution: { [camera] in camera.executionObservation() },
                nativeDevice: platform,
                applicationLanguage: { [presentationLanguage] in presentationLanguage().rawValue },
                presentation: presentation, playback: endpoints.speech, pose: presentation,
                camera: endpoints.camera,
                history: HistoryQueryService(store: request.conversations),
                historyMutations: mutations,
                fullHistory: HistoryFullReadService(store: request.conversations),
                album: album, albumWindow: albumWindow, windows: windowExecution,
                presentationInteraction: presentationInteraction,
                web: web, workspaceRenderer: workspaceRenderer, artifacts: artifacts, vim: vim, island: island,
                modelResources: resourceAdapter,
                resourcePreferences: preferences,
                resourceInventory: resourceAdapter,
                providerDiscovery: discovery, providerSettings: providerSettings, device: device,
                feedback: presentation, listening: endpoints.speech,
                listeningGesture: endpoints.speech,
                detection: endpoints.speech, loading: presentation,
                bluetoothStatus: presentation,
                gesture: { value, input in try await robot.gesture(value, input) },
                shakeBase: { value, input in try await robot.shakeBase(value, input) },
                aim: { base, pitch, input in try await robot.aim(base, pitch, input) })
            device.activity = request.failures
            try actions.configure(
                assembly,
                cleanup: [
                    { await mutations.shutdown() }, { await windowExecution.stop() }, { await web.stop() },
                    { presentationInteraction.stop() }, { [browser = ui.album.browser] in browser.close() },
                    { await vimPresentation.stop() },
                    { await vim.shutdown() },
                    { try await artifacts.shutdown() },
                    { await workspaceRenderer.setSceneActive(false) },
                    { try await taskPresentation.stop() },
                    {
                        island.stop()
                    },
                ],
                workers: [
                    { [camera] in await camera.observe() },
                    { [bluetooth] in await bluetooth.run() },
                ],
                invalidateNative: { [camera, bluetooth, browser = ui.album.browser] in
                    browser.suspend()
                    camera.setForeground(false)
                    bluetooth.setForeground(false)
                },
                nativeForeground: { [camera, bluetooth, workspaceRenderer] active in
                    if active {
                        camera.setForeground(true)
                        bluetooth.setForeground(true)
                        await workspaceRenderer.setSceneActive(true)
                    } else {
                        await workspaceRenderer.setSceneActive(false)
                        var failure: (any Error)?
                        do { try await camera.shutdown() } catch { failure = error }
                        await bluetooth.waitUntilIdle()
                        if let failure { throw failure }
                    }
                })
            try actions.addExecutionBinding { [bluetooth] engine in
                bluetooth.withMotorResources = { motors, operation in
                    let requested = Set(motors.map { ResourceID(rawValue: "nexarm.motor.\($0)") })
                    try await engine.resources.runInCurrentContext(resources: requested, operation: operation)
                }
            }
            return ActionsBusinessBindings(
                catalog: try actions.catalog(),
                capabilityDirectory: try actions.capabilityDirectory(),
                presentForegroundTask: { taskPresentation.submit($0) },
                editorRequests: editorPresentation.requests, artifactStreaming: artifacts, vimStreaming: vim,
                writerArtifacts: exports,
                writerModel: { [model] in
                    let selected = try await providerService.writerConfiguration()
                    if !selected.enabled {
                        return try await model.language.localChatModel(selected.resolvedWriterLocalModelID)
                    }
                    let configuration = try OpenAIChatConfiguration(
                        baseURL: OpenAIChatConfiguration.endpoint(selected.url), apiKey: selected.key,
                        model: selected.model, thinking: selected.writerThinking ? .enabled : .minimum)
                    return try await model.language.chatModel(configuration: configuration)
                },
                homeModelSelections: { [model] in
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
                },
                decisionConfiguration: { [model] in
                    let saved = try await providerService.decisionSnapshot()
                    let localID = saved.decisionUsesLocal == true ? saved.resolvedDecisionLocalModelID : nil
                    guard localID == nil, saved.decisionProviderID != nil else { return (localID, nil) }
                    return (
                        localID,
                        {
                            let selected = try await ProviderSettingsService.decisionConfiguration(saved)
                            let configuration = try OpenAIChatConfiguration(
                                baseURL: OpenAIChatConfiguration.endpoint(selected.url), apiKey: selected.key,
                                model: selected.model, thinking: .minimum)
                            return try await model.language.chatModel(configuration: configuration)
                        }
                    )
                },
                decisionStatus: { [ui] value in ui.modelResources.presentation.present(.decisionStatus(value)) },
                inputQueueStatus: { [ui] ready, classifying in
                    ui.home.conversationPresentation.present(.inputQueue(ready: ready, classifying: classifying))
                },
                settings: providerSettings, discovery: discovery,
                resources: resources,
                connectionFacts: { [bluetooth] in try bluetooth.service.observeConnectionFacts() },
                personPose: { [bluetooth] input in try await bluetooth.service.receivePersonPose(input) },
                bindDeferredFailure: { [device] in device.deliverActionResult = $0 },
                observeTranscript: { text, session in try presentation.observeTranscript(text, sessionID: session) },
                output: { await presentation.output($0) },
                speechEnhancementEnabled: { try await preferences.restoreSource().useSpeechEnhancement },
                keywordDetection: {
                    let value = try await preferences.restoreSource()
                    return (value.useKeywordInterrupt, value.keywordThreshold)
                },
                speechDetection: {
                    let value = try await preferences.restoreSource()
                    return (value.vadOnsetWindows, value.vadThreshold)
                },
                decodeResources: { try SettingsModelResourcesAdapter.items($0) },
                makeVoice: { [self] in try makeVoice($0) })
        }
        private func makeVoice(_ host: ActionsVoiceHost) throws -> ActionsVoiceExecution {
            guard let endpoints else { throw ActionsContainerError.unavailable }
            let speech = model.speech
            let lifecycle = VoiceSessionCoordinator(
                runtime: VoiceSessionConnections(
                    endpoints: endpoints,
                    interactionSessionID: host.sessionID, cancelReply: host.cancelReply,
                    adaptFailure: host.adaptFailure,
                    preparePlayback: host.preparePlayback,
                    playbackChanged: host.playbackChanged,
                    playbackSpectrum: { [island = ui.island] values, active in
                        do { try island.spectrum(values, active: active, generation: island.generation) } catch {
                            island.report(error)
                        }
                    }
                ),
                state: ui.home.conversation, audio: platform.audio.io(.voice), cue: platform.audio.cue(.voice),
                haptic: platform.audio.haptic(.voice), recognition: speech.recognition,
                voiceActivity: speech.voiceActivity, audioFiles: try files.file(files.audioResources))
            if camera.recordingAudioHeld { lifecycle.holdVideoAudioOnBinding() }
            camera.acquireRecordingAudio = { [weak lifecycle] in
                guard let lifecycle else { throw ActionsContainerError.unavailable }
                try await lifecycle.beginVideoAudio()
            }
            camera.releaseRecordingAudio = { [weak lifecycle] resume in
                try await lifecycle?.endVideoAudio(resume: resume)
            }
            let detectionExecution = AudioDetectionExecution(
                audio: platform.audio.io(.detection),
                beforeStart: { [weak lifecycle] in await lifecycle?.stopVoiceAndWait() })
            let detection = AudioDetectionPresentation(
                state: ui.diagnostics.audioDetection,
                endpoint: Actions.AudioDetectionSession(connections: host.detection, execution: detectionExecution),
                keywordEndpoint: Actions.AudioDetectionSession(
                    connections: host.detection, execution: detectionExecution, keywordTest: true),
                wakeEndpoint: Actions.AudioDetectionSession(
                    connections: host.detection, execution: detectionExecution, wakeName: true))
            let diagnostic = SpeechDiagnosticWorkflow(
                state: ui.diagnostics.speech, player: platform.audio.io(.diagnostic),
                provider: speech.synthesis, load: { try await speech.warmup(.synthesis) },
                unload: { try await speech.unload(.synthesis) })
            endpoints.speech.audioDetection = detection
            lifecycle.beforeVoiceStart = { [weak detection] in await detection?.stopAndWait() }
            try actions.addCleanup {
                await lifecycle.shutdown()
                await detection.stopAndWait()
                try await diagnostic.stopAndWait()
            }
            return ActionsVoiceExecution(
                lifecycle: lifecycle,
                spectrum: MicrophoneSpectrumPresentation(state: ui.home.conversation), diagnostic: diagnostic,
                stopDiagnostic: { try await diagnostic.stopAndWait() }, detection: detection,
                validate: { [model] in
                    try await ChatDiagnosticWorkflow.validate(chat: model.language) {
                        try await model.speech.warmup(.recognition)
                        try await model.language.warmup()
                    }
                })
        }
    }

    @MainActor @available(iOS 27, *)
    final class ActionsCameraHost: ActionsCameraAccess {
        let camera: CameraCoordinator
        init(_ camera: CameraCoordinator) { self.camera = camera }
        func pauseVisionForModelMaintenance() async { await camera.pauseVisionForModelMaintenance() }
    }
    @MainActor final class ActionsDeviceHost: ActionsDeviceAccess {
        let bluetooth: BluetoothWorkflow
        init(bluetooth: BluetoothWorkflow) { self.bluetooth = bluetooth }
        var snapshot: BluetoothViewSnapshot { bluetooth.snapshot }
    }

#endif

#if os(iOS)
    @available(iOS 27, *)
    extension ActionsContainer {
        public func configureBusiness(request: ActionsBusinessRequest) throws -> ActionsBusinessBindings {
            guard state == .cold else { throw ActionsContainerError.alreadyConfigured }
            guard let assembly = businessOwner as? ActionsBusinessAssembly else {
                throw ActionsContainerError.missingBinding
            }
            return try assembly.prepare(request)
        }
    }
#endif

#if os(iOS)
    @available(iOS 27, *)
    extension ActionsContainer {
        public static func makeBusiness(
            dependencies: ActionsDependencies,
            onFailure: @escaping @Sendable (ActionsFailure) -> Void = { _ in }
        ) -> (container: ActionsContainer, capabilities: ActionsHostCapabilities) {
            let root = ActionsContainer(onFailure: onFailure)
            let bluetooth = BluetoothWorkflow(
                link: dependencies.platform.connectivity.bluetooth, makeDeviceRepository: dependencies.devices)
            let photos = CameraStorageFactory.make(
                repository: dependencies.media,
                files: { try dependencies.files.file(dependencies.files.photos) })
            let assembly = ActionsBusinessAssembly(
                diagnostics: dependencies.diagnostics,
                actions: root, files: dependencies.files, cache: dependencies.cache,
                workspaces: dependencies.workspaces,
                model: dependencies.model, platform: dependencies.platform, ui: dependencies.ui,
                photos: photos, bluetooth: bluetooth, presentationLanguage: dependencies.presentationLanguage,
                connectVision: dependencies.connectVision)
            root.businessOwner = assembly
            root.cleanup = [
                { try await assembly.camera.previews.close() },
                { try await assembly.camera.shutdown() },
                { try await assembly.bluetooth.shutdown() }, { await assembly.stopInteractions() },
            ]
            return (
                root,
                ActionsHostCapabilities(
                    camera: ActionsCameraHost(assembly.camera),
                    device: ActionsDeviceHost(bluetooth: bluetooth), facades: assembly.facades)
            )
        }
    }
#endif
