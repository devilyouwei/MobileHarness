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
        private(set) var appSurfaces: [String: AppSurfaceInstallation] = [:]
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
            CameraAssembly.make(
                vision: platform.vision, audio: platform.audio, ui: ui, photos: photos,
                engine: { [weak actions] in
                    guard let engine = actions?.executionEngine else { throw ActionsContainerError.unavailable }
                    return engine
                },
                connectPerception: { [weak self] session, mirrored, endpoint in
                    guard let self, let endpoints = self.endpoints else { throw ActionsContainerError.unavailable }
                    try endpoints.presentation.bindCamera(endpoint)
                    defer { endpoints.presentation.unbindCamera(endpoint) }
                    try await self.connectVision(session, mirrored, endpoint)
                })
        }()

        func prepare(_ request: ActionsBusinessRequest) throws -> ActionsBusinessBindings {
            let settings = SettingsAssembly(files: files, model: model, maintenance: request.maintenance)
            let preferences = settings.preferences
            let providerService = settings.providerService
            let providerSettings = settings.providerSettings
            let discovery = settings.discovery
            let resourceAdapter = settings.resources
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
            let history = HistoryAssembly(
                store: request.conversations, changes: historyChanges, ui: ui,
                summarizeTitle: request.summarizeTitle, titlePositions: request.titlePositions)
            ui.modelResources.state.didApplySnapshot = request.maintenance.resourcesPresented
            let album = PhotoAlbumService(
                photos: photos, export: { [platform] data in try await platform.vision.savePhoto(data) },
                exportVideo: { [platform] file in try await platform.vision.saveVideo(file) })
            let island = IslandPresentationService(state: ui.island)
            let taskPresentation = ForegroundTaskPresentation(island: ui.island, failures: request.failures)
            let workspaceDisk = try files.file(files.workspaces)
            let editor = EditorAssembly(
                disk: workspaceDisk, catalog: try workspaces(), windows: ui.windows,
                language: presentationLanguage)
            let workspaceRenderer = WebWorkspaceRenderer(
                pages: ui.web, windows: ui.windows, disk: workspaceDisk,
                source: { [workspace = editor.workspace] id in
                    try await workspace.currentSource(id).map {
                        WorkspaceRenderSource(title: $0.title, entry: $0.entry, files: $0.files)
                    }
                }, language: presentationLanguage)
            let vimWindows = VimWindowDirectory()
            let artifacts = editor.connect(
                alternateWindow: { vimWindows.reference(editorID: $0, workspaceID: $1) },
                closeRenderWindow: { try await workspaceRenderer.close($0) },
                describeRenderWindow: { await workspaceRenderer.describe(id: $0, title: $1, subtitle: $2) })
            let vim = VimAssembly(draft: artifacts, windows: ui.windows, directory: vimWindows)
            let web = WebExecutionService.make(windows: ui.windows, pages: ui.web)
            let albumWindow = AlbumWindowService(windows: ui.windows, store: photos)
            let windowExecution = WindowExecutionService(
                state: ui.windows,
                lifecycles: [:])
            let presentationInteraction = PresentationInteraction(
                windows: ui.windows, navigation: ui.navigation.state, windowExecution: windowExecution,
                notices: ui.home.notices)
            let modules = try CapabilityModules.install([
                AlbumActionApp.bind(ui: ui, albumWindow: albumWindow),
                AvatarActionApp.bind(presentation: presentation, ui: ui, feedback: presentation),
                CameraActionApp.bind(
                    vision: platform.vision, ui: ui, cameraActivity: camera.activityState,
                    cameraExecution: { [camera] in camera.executionObservation() }, camera: endpoints.camera,
                    pose: presentation, album: album),
                DeviceActionApp.bind(
                    nativeDevice: platform,
                    applicationLanguage: { [presentationLanguage] in presentationLanguage().rawValue }),
                DiagnosticsActionApp.bind(diagnostics: diagnostics),
                EditorActionApp.bind(artifacts: artifacts),
                ExpressionActionApp.bind(presentation: presentation, loading: presentation, ui: ui),
                history.binding,
                NexArmActionApp.bind(bluetooth: bluetooth, device: device, activity: request.failures),
                SettingsActionApp.bind(
                    ui: ui, device: device, bluetoothStatus: presentation, modelResources: resourceAdapter,
                    resourcePreferences: preferences, resourceInventory: resourceAdapter,
                    providerDiscovery: discovery, providerSettings: providerSettings),
                SpeechActionApp.bind(
                    speaking: request.speaking, ui: ui, listening: endpoints.speech, playback: endpoints.speech,
                    listeningGesture: endpoints.speech, detection: endpoints.speech),
                TaskActionApp.bind(foregroundTasks: request.foregroundTasks),
                UIActionApp.bind(
                    windows: windowExecution, presentationInteraction: presentationInteraction, island: island,
                    ui: ui),
                vim.binding,
                WebActionApp.bind(web: web, ui: ui, workspaceRenderer: workspaceRenderer),
            ])
            let assembly = try BehaviorAssembly(
                capabilityModules: modules, rootFunctions: SystemActionApp.functions(messenger: request.messenger))
            device.activity = request.failures
            try actions.configure(
                assembly,
                cleanup: [
                    { await history.mutations.shutdown() }, { await windowExecution.stop() }, { await web.stop() },
                    { presentationInteraction.stop() }, { [browser = albumWindow.browser] in browser.close() },
                    { await workspaceRenderer.setSceneActive(false) },
                    { try await artifacts.shutdown() },
                    { try await taskPresentation.stop() },
                    {
                        island.stop()
                    },
                ],
                workers: [
                    { [camera] in await camera.observe() },
                    { [bluetooth] in await bluetooth.run() },
                ],
                invalidateNative: { [camera, bluetooth, browser = albumWindow.browser] in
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
            let catalog = try actions.catalog()
            let directory = try actions.capabilityDirectory()
            var contributions: [(String, (AppSurfaceInstallation) throws -> Void)] = [
                (
                    CameraActionApp.id,
                    { [ui, camera, facades] in
                        try camera.installWindow(
                            in: $0, camera: ui.camera.state, controls: facades.camera, windows: ui.windows)
                    }
                ),
                (
                    WebActionApp.id,
                    { [pages = ui.web] in
                        try WebAssembly.install(in: $0, pages: pages, browser: web, workspace: workspaceRenderer)
                    }
                ),
                (EditorActionApp.id, editor.editorPresentation.registerEditor),
                (VimActionApp.id, vim.presentation.register),
            ]
            for case let owner as any AppSurfaceProviding in modules {
                contributions.append((type(of: owner).id, owner.installSurfaces))
            }
            var installed: [(String, AppSurfaceInstallation)] = []
            do {
                for (id, contribute) in contributions {
                    guard !installed.contains(where: { $0.0 == id }) else {
                        throw ActionCapabilityError.invalidNode(id)
                    }
                    let scope = AppSurfaceInstallation(
                        navigation: ui.navigation.state, windows: ui.windows, execution: windowExecution)
                    try scope.install(contribute)
                    installed.append((id, scope))
                }
            } catch {
                var failures: [any Error] = []
                for (_, scope) in installed.reversed() {
                    do { try scope.retire() } catch { failures.append(error) }
                }
                if !failures.isEmpty {
                    throw ActionsFailure(
                        operation: "installSurfaces", underlying: error, cleanupErrors: failures, code: .cleanupFailed)
                }
                throw error
            }
            appSurfaces = Dictionary(uniqueKeysWithValues: installed)
            editor.editorPresentation.requests.setAvailable(true)
            return ActionsBusinessBindings(
                catalog: catalog,
                capabilityDirectory: directory,
                presentForegroundTask: { taskPresentation.submit($0) },
                editorRequests: editor.editorPresentation.requests, artifactStreaming: artifacts,
                vimStreaming: vim.service,
                writerArtifacts: editor.exports,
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
            return try SpeechAssembly.makeVoice(
                host, endpoints: endpoints, model: model, audio: platform.audio,
                audioFiles: files.file(files.audioResources),
                conversation: ui.home.conversation, island: ui.island, diagnostics: ui.diagnostics,
                camera: camera, registerCleanup: actions.addCleanup)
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
            do { return try assembly.prepare(request) } catch { throw failBusinessConfiguration(error) }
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
