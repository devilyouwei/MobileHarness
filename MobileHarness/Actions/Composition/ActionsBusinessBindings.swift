#if os(iOS)
    import Foundation
    import FunctionContracts
    import ModelKit
    import ModelKitDefaults
    import PlatformKit
    import StorageChat
    import StorageDevices
    import StorageDatabase
    import StorageFiles
    import StorageMedia
    import StorageCache
    import StorageCore
    import UI

    @MainActor public struct ActionsHostCapabilities {
        public let camera: any ActionsCameraAccess
        public let device: any ActionsDeviceAccess
        public let facades: ActionsUIFacades
    }
    @MainActor public struct ActionsDependencies {
        let diagnostics: DiagnosticsSources?
        let cache: CacheContainer
        let files: FilesContainer
        let model: ModelContainer
        let platform: PlatformContainer
        let ui: UIContainer
        let presentationLanguage: @Sendable () -> AppLanguage
        let workspaces: @Sendable () throws -> any WorkspaceRepository
        let media: @Sendable () throws -> any MediaRepository
        let devices: @Sendable () throws -> any DeviceRepository
        let connectVision: @MainActor (String, Bool, any CameraOutputHandling) async throws -> Void
        public init(
            diagnostics: DiagnosticsSources? = nil,
            files: FilesContainer, cache: CacheContainer = CacheContainer(), model: ModelContainer,
            platform: PlatformContainer, ui: UIContainer,
            presentationLanguage: @escaping @Sendable () -> AppLanguage = { .english },
            workspaces: @escaping @Sendable () throws -> any WorkspaceRepository,
            media: @escaping @Sendable () throws -> any MediaRepository,
            devices: @escaping @Sendable () throws -> any DeviceRepository,
            connectVision: @escaping @MainActor (String, Bool, any CameraOutputHandling) async throws -> Void
        ) {
            self.diagnostics = diagnostics
            self.cache = cache
            self.files = files
            self.model = model
            self.platform = platform
            self.ui = ui
            self.presentationLanguage = presentationLanguage
            self.workspaces = workspaces
            self.media = media
            self.devices = devices
            self.connectVision = connectVision
        }
    }
    public typealias ActionsUIFacades = ActionUIFacades<
        any CameraControlling, any ConversationHistoryControlling, any ModelResourcesControlling,
        any BluetoothControlling, any SettingsControlling, any ModelResourcesOperating, any SettingsOperating
    >

    public typealias ActionsBusinessRequest = ActionAssemblyRequest<
        AssistantHistoryStore,
        any ExecutionFailureReporting, any ModelArtifactsManaging, AssistantConversation
    >
    @MainActor public struct ActionsBusinessBindings {
        public let presentForegroundTask: @MainActor @Sendable (ForegroundTaskJournal) -> Void
        public let editorRequests: UIRequests<EditorWindowRequest, String>?
        public let artifactStreaming: (any ArtifactStreaming)?
        /// Vim's insertion stream, used when Writer runs with the Vim backend.
        public let vimStreaming: (any ArtifactStreaming)?
        public let writerArtifacts: (any WriterArtifactsControlling)?
        public let writerModel: (@Sendable () async throws -> ChatModel)?
        public let homeModelSelections:
            @MainActor () async throws -> (writer: ManagedModelResource?, decision: ManagedModelResource?)
        public let inputQueueStatus: @MainActor @Sendable (Int, Int) -> Void
        public let decisionStatus: @MainActor @Sendable (String) -> Void
        public let decisionConfiguration:
            (@Sendable () async throws -> (String?, (@Sendable () async throws -> ChatModel)?))?
        public let capabilityDirectory: ActionCapabilityDirectory
        public let catalog: ActionCatalogSnapshot
        public let settings: any ProviderSettingsStaging
        public let discovery: any ProviderDiscoveryStaging
        public let resources: [ResourceDefinition]
        public let connectionFacts:
            @MainActor @Sendable () throws -> PlatformKit.StateSignalListener<NexArmConnectionFacts>
        public let personPose: @MainActor @Sendable (PersonPoseInput) async throws -> Void
        public let bindDeferredFailure: @MainActor (@escaping @Sendable (DeferredActionFailure) async -> Bool) -> Void
        public let observeTranscript: @MainActor @Sendable (String, String) throws -> Void
        public let output: @Sendable (ActionOutputObservation) async -> Void
        public let speechEnhancementEnabled: @Sendable () async throws -> Bool
        public let keywordDetection: @Sendable () async throws -> (enabled: Bool, threshold: Double)
        public let speechDetection: @Sendable () async throws -> (windows: Int, threshold: Double)
        public let decodeResources: @Sendable (String) throws -> ModelResourceViewSnapshot
        public let makeVoice: @MainActor (ActionsVoiceHost) throws -> ActionsVoiceExecution
        public init(
            catalog: ActionCatalogSnapshot, capabilityDirectory: ActionCapabilityDirectory,
            presentForegroundTask: @escaping @MainActor @Sendable (ForegroundTaskJournal) -> Void = { _ in },
            editorRequests: UIRequests<EditorWindowRequest, String>? = nil,
            artifactStreaming: (any ArtifactStreaming)? = nil,
            vimStreaming: (any ArtifactStreaming)? = nil,
            writerArtifacts: (any WriterArtifactsControlling)? = nil,
            writerModel: (@Sendable () async throws -> ChatModel)? = nil,
            homeModelSelections:
                @escaping @MainActor () async throws -> (ManagedModelResource?, ManagedModelResource?) = { (nil, nil) },
            decisionConfiguration: (
                @Sendable () async throws -> (String?, (@Sendable () async throws -> ChatModel)?)
            )? =
                nil,
            decisionStatus: @escaping @MainActor @Sendable (String) -> Void = { _ in },
            inputQueueStatus: @escaping @MainActor @Sendable (Int, Int) -> Void = { _, _ in },
            settings: any ProviderSettingsStaging, discovery: any ProviderDiscoveryStaging,
            resources: [ResourceDefinition],
            connectionFacts:
                @escaping @MainActor @Sendable () throws -> PlatformKit.StateSignalListener<NexArmConnectionFacts>,
            personPose: @escaping @MainActor @Sendable (PersonPoseInput) async throws -> Void,
            bindDeferredFailure:
                @escaping @MainActor (@escaping @Sendable (DeferredActionFailure) async -> Bool) -> Void,
            observeTranscript: @escaping @MainActor @Sendable (String, String) throws -> Void,
            output: @escaping @Sendable (ActionOutputObservation) async -> Void,
            speechEnhancementEnabled: @escaping @Sendable () async throws -> Bool = {
                ModelResourcePreferences().useSpeechEnhancement
            },
            keywordDetection: @escaping @Sendable () async throws -> (enabled: Bool, threshold: Double) = {
                ModelResourcePreferences().keywordDetection
            },
            speechDetection: @escaping @Sendable () async throws -> (windows: Int, threshold: Double) = {
                ModelResourcePreferences().speechDetection
            },
            decodeResources: @escaping @Sendable (String) throws -> ModelResourceViewSnapshot,
            makeVoice: @escaping @MainActor (ActionsVoiceHost) throws -> ActionsVoiceExecution
        ) {
            self.presentForegroundTask = presentForegroundTask
            self.editorRequests = editorRequests
            self.artifactStreaming = artifactStreaming
            self.vimStreaming = vimStreaming
            self.writerArtifacts = writerArtifacts
            self.writerModel = writerModel
            self.homeModelSelections = homeModelSelections
            self.decisionConfiguration = decisionConfiguration
            self.decisionStatus = decisionStatus
            self.inputQueueStatus = inputQueueStatus
            self.capabilityDirectory = capabilityDirectory
            self.catalog = catalog
            self.settings = settings
            self.discovery = discovery
            self.resources = resources
            self.connectionFacts = connectionFacts
            self.personPose = personPose
            self.bindDeferredFailure = bindDeferredFailure
            self.observeTranscript = observeTranscript
            self.output = output
            self.speechEnhancementEnabled = speechEnhancementEnabled
            self.keywordDetection = keywordDetection
            self.speechDetection = speechDetection
            self.decodeResources = decodeResources
            self.makeVoice = makeVoice
        }
    }

#endif
