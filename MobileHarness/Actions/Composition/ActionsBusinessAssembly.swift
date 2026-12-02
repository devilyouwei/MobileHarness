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
        let platform: PlatformContainer
        let ui: UIContainer
        let photos: MediaStore
        let bluetooth: BluetoothWorkflow
        let device: NexArmDeviceAdapter
        private let presentationLanguage: @Sendable () -> AppLanguage
        lazy var facades = makeUIFacades()
        var stopInteractions: @MainActor () async -> Void = {}
        private let connectVision: @MainActor (String, Bool, any CameraOutputHandling) async throws -> Void
        private var endpoints: ActionEndpoints?
        init(
            actions: ActionsContainer, files: FilesContainer, cache: CacheContainer,
            workspaces: @escaping @Sendable () throws -> any WorkspaceRepository, model: ModelContainer,
            platform: PlatformContainer, ui: UIContainer, photos: MediaStore, bluetooth: BluetoothWorkflow,
            presentationLanguage: @escaping @Sendable () -> AppLanguage,
            connectVision: @escaping @MainActor (String, Bool, any CameraOutputHandling) async throws -> Void
        ) {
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
        private var observedWeb: WebExecutionService?
        private var observedCamera: CameraCoordinator?
        lazy var camera: CameraCoordinator = {
            let owner = CameraCoordinator(
                camera: platform.vision.camera, presentation: ui.camera, photos: photos, cache: cache,
                photoCues: platform.audio.cue(.camera), windows: ui.windows,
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
            observedCamera = owner
            return owner
        }()

        func stateReaders() async throws -> [String: ActionsStateSnapshot.Reader] {
            var readers = try await bluetooth.service.stateReaders()
            if let camera = observedCamera {
                readers["actions.camera"] = ActionsStateSnapshot.reader(of: camera) { try await $0.stateSnapshot() }
            } else {
                readers["actions.camera"] = ActionsStateSnapshot.reader(of: self) { _ in
                    .init(path: "actions.camera", runtime: ["created": .flag(false)])
                }
            }
            readers["actions.camera.preview"] = ActionsStateSnapshot.reader(of: self) {
                try await $0.previewStateSnapshot()
            }
            readers["actions.web"] = ActionsStateSnapshot.reader(of: self) { owner in
                let created = await owner.observedWeb != nil
                return .init(
                    path: "actions.web", runtime: ["created": .flag(created)],
                    children: [.init(path: "actions.web.screenshot")])
            }
            readers["actions.web.screenshot"] = ActionsStateSnapshot.reader(of: self) { owner in
                try await owner.observedWeb?.stateSnapshot() ?? .init(path: "actions.web.screenshot")
            }
            return readers
        }
        private func previewStateSnapshot() throws -> ActionsStateSnapshot {
            guard let camera = observedCamera else { return .init(path: "actions.camera.preview") }
            let snapshot = try camera.previewSnapshot(scope: "inspection")
            let value = try JSONDecoder().decode([String: ActionsStateSnapshot.Value].self, from: snapshot.facts)
            return .init(path: "actions.camera.preview", business: value)
        }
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
            let providerPresentation = ProviderPresentationAdapter(
                state: ui.settings.presentation, sessionID: request.sessionID,
                settings: providerSettings)
            let history = HistoryPresentationAdapter(
                state: ui.history.presentation, store: request.conversations, sessionID: request.sessionID)
            let endpoints = ActionEndpoints(
                cameraControl: camera, rootSessionID: request.sessionID,
                effects: ui.home.effects, expressions: ui.home.expressions, homeBluetooth: ui.home.conversation,
                deviceBluetooth: bluetooth.state)
            self.endpoints = endpoints
            let presentation = endpoints.presentation
            let resources =
                [
                    SpeechActions.playbackResourceDefinition,
                    ResourceDefinition(
                        id: CameraCoordinator.captureResource, allowedOwners: [CameraCoordinator.resourceOwnerID],
                        requiresLease: true,
                        stop: { [platform] in await platform.vision.camera.stop() }),
                ]
                + request.resourcePolicies.map { policy in
                    ResourceDefinition(policy: policy, stop: { [bluetooth] in await bluetooth.stopAgentActions() })
                }
            let robot = NexArmBehaviorAdapter(bluetooth: bluetooth, activity: request.failures)
            let mutations = HistoryMutationService(
                store: request.conversations, summarizeTitle: request.summarizeTitle,
                archiveChanged: { message in
                    do { try await history.refreshAfterMutation(message: message) } catch {
                        await history.recordRefreshFailure(error)
                    }
                }, titlePositions: request.titlePositions)
            let resourceAdapter = ModelResourceCapabilityAdapter(
                artifacts: request.maintenance.artifacts,
                quiesce: request.maintenance.quiesce, bindSpeech: request.maintenance.bindSpeech,
                bindSpeechModels: request.maintenance.bindSpeechModels,
                languageModels: languageModels)
            let album = PhotoAlbumService(
                photos: photos, export: { [platform] data in try await platform.vision.savePhoto(data) },
                exportVideo: { [platform] file in try await platform.vision.saveVideo(file) })
            let island = IslandPresentationService(state: ui.island)
            let workspace = ArtifactWorkspace(
                disk: try files.file(files.workspaces), catalog: try workspaces())
            let exports = ArtifactExportService(
                workspace: workspace, disk: try files.file(files.workspaces), language: presentationLanguage)
            let artifactPresentation = ArtifactPresentation(
                pages: ui.web, windows: ui.windows, disk: try files.file(files.workspaces),
                language: presentationLanguage)
            let artifacts = ArtifactService(
                workspace: workspace, language: presentationLanguage,
                prepare: { id, deleting in try await artifactPresentation.prepare(id: id, deleting: deleting) },
                capture: { id in try await artifactPresentation.snapshot(id: id) },
                describe: { id, title, subtitle in
                    await artifactPresentation.describe(id: id, title: title, subtitle: subtitle)
                },
                present: { id, title, entry, files, preview in
                    try await artifactPresentation.present(
                        id: id, title: title, entry: entry, files: files, preview: preview)
                })
            let web = WebExecutionService(
                windows: ui.windows,
                pageForWindow: { [pages = ui.web] id in pages.sessions[id] },
                createPage: { [pages = ui.web] id, reference in
                    try pages.createSession(windowID: id, reference: reference)
                },
                removePage: { [pages = ui.web] id in pages.removeSession(windowID: id) },
                prepareImage: WebScreenshotImage.prepare)
            observedWeb = web
            let albumWindow = AlbumWindowService(windows: ui.windows, browser: ui.album.browser, store: photos)
            let windowExecution = WindowExecutionService(
                state: ui.windows,
                lifecycles: [
                    WindowContent.album.rawValue: albumWindow,
                    WindowContent.camera.rawValue: camera, WindowContent.web.rawValue: web,
                    WindowContent.artifact.rawValue: artifactPresentation,
                ])
            let presentationInteraction = PresentationInteraction(
                windows: ui.windows, navigation: ui.navigation.state, windowExecution: windowExecution)
            let assembly = try BehaviorAssembly(
                presentation: presentation, playback: endpoints.speech, pose: presentation,
                historyPresentation: history, camera: endpoints.camera,
                history: HistoryQueryService(store: request.conversations),
                historyMutations: mutations,
                fullHistory: HistoryFullReadService(store: request.conversations),
                album: album, albumWindow: albumWindow, windows: windowExecution,
                presentationInteraction: presentationInteraction,
                web: web, artifacts: artifacts, island: island,
                modelResources: resourceAdapter,
                resourcePreferences: preferences,
                resourceInventory: resourceAdapter,
                resourcePresentation: ResourcePresentationAdapter(
                    state: ui.modelResources.presentation, sessionID: request.sessionID,
                    provider: providerPresentation, navigation: ui.navigation.presentation,
                    acknowledge: request.maintenance.resourcesPresented),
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
                    { try await artifacts.shutdown() },
                    { await artifactPresentation.setSceneActive(false) },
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
                nativeForeground: { [camera, bluetooth, artifactPresentation] active in
                    if active {
                        camera.setForeground(true)
                        bluetooth.setForeground(true)
                        await artifactPresentation.setSceneActive(true)
                    } else {
                        await artifactPresentation.setSceneActive(false)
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
                readWebScreenshot: { scope in try await web.screenshotSnapshot(scope: scope) },
                readPresentationSnapshots: { scope in try await presentationInteraction.snapshots(scope: scope) },
                artifactStreaming: artifacts, writerArtifacts: exports,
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
                settings: providerSettings, discovery: discovery, providerPresentation: providerPresentation,
                resources: resources,
                connectionFacts: { [bluetooth] in try bluetooth.service.observeConnectionFacts() },
                trackingAvailable: { [bluetooth] in await bluetooth.trackingAvailable },
                bindTracking: { [bluetooth] in bluetooth.trackingInputAvailable = $0 },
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
        func previewSnapshot(scope: String) async throws -> MultimodalContextSnapshot {
            try camera.previewSnapshot(scope: scope)
        }
        func resetPreviewSelection(scope: String) async { camera.previews.reset(scope: scope) }
    }
    @MainActor final class ActionsDeviceHost: ActionsDeviceAccess {
        let bluetooth: BluetoothWorkflow
        let device: NexArmDeviceAdapter
        init(bluetooth: BluetoothWorkflow, device: NexArmDeviceAdapter) {
            self.bluetooth = bluetooth
            self.device = device
        }
        func openPage() { bluetooth.openPage() }
        func closePage() { bluetooth.closePage() }
        func openSystemSettings() { bluetooth.openSystemSettings() }
        var initialFence: String { device.fence }
        func stopFence() -> String { device.stopFence() }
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
