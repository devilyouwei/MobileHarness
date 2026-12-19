#if os(iOS)
    import CallRuntime
    import Foundation
    import StorageDatabase
    import FunctionContracts
    import ModelKit
    import ModelKitDefaults
    import ModelKitRuntime
    import PlatformKit
    import StorageChat
    import StorageCore
    import StorageFiles
    import StorageMedia
    import UI

    /// Module-owned business assembly. Its lifetime is retained and closed by ActionsContainer.
    @MainActor @available(iOS 27, *)
    private final class ActionsBusinessAssembly {
        private weak var actions: ActionsContainer?
        private let dependencies: ActionsDependencies
        private let photos: MediaStore
        let bluetooth: BluetoothWorkflow
        private let device: NexArmDeviceAdapter
        private let historyChanges = HistoryArchiveChanges()
        private var endpoints: ActionEndpoints?

        init(actions: ActionsContainer, dependencies: ActionsDependencies) {
            self.actions = actions
            self.dependencies = dependencies
            bluetooth = BluetoothWorkflow(
                link: dependencies.platform.connectivity.bluetooth, makeDeviceRepository: dependencies.devices)
            device = NexArmDeviceAdapter(bluetooth: bluetooth)
            photos = CameraStorageFactory.make(
                repository: dependencies.media,
                files: { [files = dependencies.files] in try files.file(files.photos) })
        }

        lazy var camera: CameraCoordinator = {
            CameraAssembly.make(
                vision: dependencies.platform.vision, audio: dependencies.platform.audio, ui: dependencies.ui,
                photos: photos,
                engine: { [weak actions] in
                    guard let engine = actions?.executionEngine else { throw ActionsContainerError.unavailable }
                    return engine
                },
                connectPerception: { [weak self] session, mirrored, endpoint in
                    guard let self, let actions = self.actions, let endpoints = self.endpoints else {
                        throw ActionsContainerError.unavailable
                    }
                    try endpoints.presentation.bindCamera(endpoint)
                    defer { endpoints.presentation.unbindCamera(endpoint) }
                    try await actions.vision.capture(
                        id: session, mirrored: mirrored,
                        camera: self.dependencies.platform.vision.camera, model: self.dependencies.model.vision,
                        status: { message, id in endpoint.visionStatus(message, sessionID: id) })
                })
        }()

        func makeUIFacades() -> (facades: ActionsUIFacades, shutdown: @MainActor @Sendable () async -> Void) {
            let ui = dependencies.ui
            let camera = self.camera.controls(for: ui.camera)
            let history = historyChanges.controls(for: ui.history)
            let controls = SettingsControls(
                resourcesUI: ui.modelResources, settingsUI: ui.settings, devicesUI: ui.devices,
                initialFence: device.fence, stopFence: device.stopFence)
            let shutdown: @MainActor @Sendable () async -> Void = { [historyChanges] in
                historyChanges.finish()
                await camera.shutdown()
                await history.shutdown()
                await controls.shutdown()
            }
            let facades = ActionsUIFacades(
                camera: camera, history: history, resources: controls.resources, bluetooth: controls.bluetooth,
                settings: controls.settings, resourceOperations: controls.resourceOperations,
                resourcesPresented: { controls.resources.acceptPresentedSnapshot() })
            return (facades, shutdown)
        }

        func prepare(_ request: ActionsBusinessRequest, cameraControls: any CameraControlling) throws
            -> ActionsBusinessBindings
        {
            guard let actions else { throw ActionsContainerError.unavailable }
            let ui = dependencies.ui
            let platform = dependencies.platform
            let files = dependencies.files
            let presentationLanguage = dependencies.presentationLanguage
            let settings = SettingsAssembly(files: files, model: dependencies.model, maintenance: request.maintenance)
            let preferences = settings.preferences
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
                    CameraAssembly.captureResource(vision: platform.vision),
                ]
                + bluetooth.motorResources(controllers: request.manualMotorControllers)
            let records = try dependencies.tasks()
            guard request.conversations.storageScope == records.storageScope else {
                throw RecordStorageError.invalidRecord
            }
            let taskPresentation = AgentTaskPresentation(island: ui.island, failures: request.failures)
            let tasks = try AgentTaskActionApp(
                repository: records, assistant: dependencies.assistantType,
                writer: dependencies.writerType, present: { taskPresentation.submit($0) })
            let history = HistoryAssembly(
                store: request.conversations, tasks: records, changes: historyChanges, ui: ui,
                summarizeTitle: request.summarizeTitle, titlePositions: request.titlePositions)
            ui.modelResources.state.didApplySnapshot = request.maintenance.resourcesPresented
            let island = IslandPresentationService(state: ui.island)
            let workspaceDisk = try files.file(files.workspaces)
            let editor = EditorAssembly(
                disk: workspaceDisk, catalog: try dependencies.workspaces(), windows: ui.windows,
                language: presentationLanguage)
            let web = WebAssembly(ui: ui, disk: workspaceDisk, language: presentationLanguage) {
                [workspace = editor.workspace] id in
                try await workspace.currentSource(id).map {
                    WorkspaceRenderSource(title: $0.title, entry: $0.entry, files: $0.files)
                }
            }
            let workspaceRenderer = web.workspace
            let vimWindows = VimWindowDirectory()
            let artifacts = editor.connect(
                alternateWindow: { vimWindows.reference(editorID: $0, workspaceID: $1) },
                closeRenderWindow: { try await workspaceRenderer.close($0) },
                describeRenderWindow: { workspaceRenderer.describe(id: $0, title: $1, subtitle: $2) })
            let vim = VimAssembly(draft: artifacts, windows: ui.windows, directory: vimWindows)
            let albumWindow = AlbumWindowService(windows: ui.windows, store: photos)
            let windowExecution = WindowExecutionService(
                state: ui.windows,
                lifecycles: [:])
            let presentationInteraction = PresentationInteraction(
                windows: ui.windows, navigation: ui.navigation.state, windowExecution: windowExecution,
                notices: ui.home.notices)
            let bindings: [ActionAppBinding] = [
                AlbumActionApp.bind(ui: ui, albumWindow: albumWindow),
                AvatarActionApp.bind(presentation: presentation, ui: ui, feedback: presentation),
                CameraAssembly.binding(
                    coordinator: camera, vision: platform.vision, ui: ui, controls: cameraControls,
                    camera: endpoints.camera, pose: presentation, photos: photos),
                DeviceActionApp.bind(
                    nativeDevice: platform,
                    applicationLanguage: { [presentationLanguage] in presentationLanguage().rawValue }),
                DiagnosticsActionApp.bind(diagnostics: dependencies.diagnostics),
                editor.binding(artifacts: artifacts),
                ExpressionActionApp.bind(presentation: presentation, ui: ui),
                history.binding,
                NexArmActionApp.bind(bluetooth: bluetooth, device: device, activity: request.failures),
                SettingsActionApp.bind(
                    ui: ui, device: device, bluetoothStatus: presentation, modelResources: resourceAdapter,
                    resourcePreferences: preferences, resourceInventory: resourceAdapter,
                    providerDiscovery: discovery, providerSettings: providerSettings),
                SpeechActionApp.bind(
                    ui: ui, listening: endpoints.speech, playback: endpoints.speech,
                    listeningGesture: endpoints.speech, detection: endpoints.speech, events: endpoints.speech.events),
                AgentTaskActionApp.bind(tasks),
                UIActionApp.bind(
                    windows: windowExecution, presentationInteraction: presentationInteraction, island: island,
                    ui: ui),
                .init(VisionActionApp.self, [actions.vision.app]),
                vim.binding,
                web.binding,
                WorkspaceActionApp.bind(editor: artifacts, vim: vim.service, renderer: workspaceRenderer),
            ]
            let modules = try CapabilityModules.install(bindings)
            let assembly = try BehaviorAssembly(
                capabilityModules: modules, rootFunctions: SystemActionApp.functions)
            device.activity = request.failures
            try actions.configure(
                assembly,
                cleanup: [
                    { await history.mutations.shutdown() }, { await windowExecution.stop() },
                    { await web.browser.stop() },
                    { presentationInteraction.stop() }, { [browser = albumWindow.browser] in browser.close() },
                    { await workspaceRenderer.setSceneActive(false) },
                    { try await artifacts.shutdown() },
                    { try await taskPresentation.stop() },
                    { island.stop() },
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
            try actions.addExecutionBinding(bluetooth.bindMotorResources)
            let catalog = try actions.catalog()
            let directory = try actions.installedTree().directory
            try AppSurfaceInstallation.installAll(
                bindings: bindings, modules: modules, navigation: ui.navigation.state,
                windows: ui.windows, execution: windowExecution)
            editor.editorPresentation.requests.setAvailable(true)
            return ActionsBusinessBindings(
                catalog: catalog,
                capabilityDirectory: directory,
                editorRequests: editor.editorPresentation.requests, artifactStreaming: artifacts,
                vimStreaming: vim.service,
                writerArtifacts: editor.exports,
                writerModel: { try await settings.writerModel() },
                homeModelSelections: { try await settings.homeModelSelections() },
                decisionConfiguration: { try await settings.decisionConfiguration() },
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
                keywordDetection: { try await preferences.restoreSource().keywordDetection },
                speechDetection: { try await preferences.restoreSource().speechDetection },
                decodeResources: { try SettingsModelResourcesAdapter.items($0) },
                makeVoice: { [weak self] host in
                    guard let self else { throw ActionsContainerError.unavailable }
                    return try self.makeVoice(host)
                })
        }

        private func makeVoice(_ host: ActionsVoiceHost) throws -> ActionsVoiceExecution {
            guard let actions, let endpoints else { throw ActionsContainerError.unavailable }
            let files = dependencies.files
            let ui = dependencies.ui
            return try SpeechAssembly.makeVoice(
                host, endpoints: endpoints, model: dependencies.model, audio: dependencies.platform.audio,
                audioFiles: files.file(files.audioResources),
                conversation: ui.home.conversation, island: ui.island, diagnostics: ui.diagnostics,
                camera: camera, registerCleanup: actions.addCleanup)
        }
    }
    @available(iOS 27, *)
    extension ActionsContainer {
        public static func makeBusiness(
            dependencies: ActionsDependencies,
            onFailure: @escaping @Sendable (ActionsFailure) -> Void = { _ in }
        ) -> (container: ActionsContainer, capabilities: ActionsHostCapabilities) {
            let root = ActionsContainer(onFailure: onFailure)
            let assembly = ActionsBusinessAssembly(actions: root, dependencies: dependencies)
            let (facades, shutdown) = assembly.makeUIFacades()
            root.bindBusiness(
                prepare: { try assembly.prepare($0, cameraControls: facades.camera) },
                cleanup: [
                    { try await assembly.camera.previews.close() },
                    { try await assembly.camera.shutdown() },
                    { try await assembly.bluetooth.shutdown() },
                    shutdown,
                ])
            return (
                root,
                ActionsHostCapabilities(
                    camera: assembly.camera,
                    device: assembly.bluetooth, facades: facades)
            )
        }
    }
#endif
