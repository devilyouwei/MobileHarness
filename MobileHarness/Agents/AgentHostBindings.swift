import AgentCore
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import ModelKitDefaults
import ModelKitRuntime
import PlatformKit
import StorageCache
import StorageChat
import StorageCore
import UI

/// App binds native services to these narrow role-facing ports. No business implementation is imported.
@MainActor public protocol AgentCameraAccess: AnyObject, Sendable {
    func pauseVisionForModelMaintenance() async
    func previewSnapshot(scope: String) async throws -> MultimodalContextSnapshot
    func resetPreviewSelection(scope: String) async
}
@MainActor public protocol AgentDeviceAccess: AnyObject, Sendable {
    func openPage()
    func closePage()
    func openSystemSettings()
    var initialFence: String { get }
    func stopFence() -> String
}
@MainActor public protocol AgentVoiceLifecycle: AnyObject, Sendable {
    func start(perception: any VoicePerceptionHandling, audioStore: AudioCache) async throws
    func shutdown() async
    func beginSettingsChange() async
    func endSettingsChange()
    func stopVoiceAndWait() async
    func stopVoice(message: String)
}
@MainActor public protocol AgentDetectionControl: AnyObject, Sendable { func stopAndWait() async }

@MainActor public struct AgentVoiceHost {
    public let sessionID: String
    public let cancelReply: @MainActor () async throws -> Void
    public let detection: AudioDetectionConnections
    public let preparePlayback: @Sendable (String, String?, String, String) async throws -> Void
    public let playbackChanged: @Sendable (String, Bool, ContinuousClock.Instant) async -> Void
    public init(
        sessionID: String, cancelReply: @escaping @MainActor () async throws -> Void,
        detection: AudioDetectionConnections,
        preparePlayback: @escaping @Sendable (String, String?, String, String) async throws -> Void = { _, _, _, _ in },
        playbackChanged: @escaping @Sendable (String, Bool, ContinuousClock.Instant) async -> Void = { _, _, _ in }
    ) {
        self.sessionID = sessionID
        self.cancelReply = cancelReply
        self.detection = detection
        self.preparePlayback = preparePlayback
        self.playbackChanged = playbackChanged
    }
}
@MainActor public struct AgentVoiceExecution {
    public let lifecycle: any AgentVoiceLifecycle
    public let spectrum: any SpectrumPresenting
    public let diagnostic: any SpeechDiagnosticControlling
    public let stopDiagnostic: @MainActor () async throws -> Void
    public let detection: any AgentDetectionControl
    public let validate: @Sendable () async throws -> String
    public init(
        lifecycle: any AgentVoiceLifecycle, spectrum: any SpectrumPresenting,
        diagnostic: any SpeechDiagnosticControlling, stopDiagnostic: @escaping @MainActor () async throws -> Void,
        detection: any AgentDetectionControl, validate: @escaping @Sendable () async throws -> String
    ) {
        self.lifecycle = lifecycle
        self.spectrum = spectrum
        self.diagnostic = diagnostic
        self.stopDiagnostic = stopDiagnostic
        self.detection = detection
        self.validate = validate
    }
}
public typealias AgentMaintenancePorts = ActionMaintenancePorts<any ModelArtifactsManaging>
public typealias AgentBusinessRequest = ActionAssemblyRequest<
    AssistantHistoryStore,
    any ExecutionFailureReporting, any ModelArtifactsManaging, AssistantConversation
>
@MainActor public struct AgentBusinessBindings {
    public let readWebScreenshot: @Sendable (String) async throws -> MultimodalContextSnapshot
    public let readPresentationSnapshots: @Sendable (String) async throws -> MultimodalContextSnapshot
    public let artifactStreaming: (any ArtifactStreaming)?
    public let writerArtifacts: (any WriterArtifactsControlling)?
    public let writerModel: (@Sendable () async throws -> ChatModel)?
    public let inputQueueStatus: @MainActor @Sendable (Int, Int) -> Void
    public let decisionStatus: @MainActor @Sendable (String) -> Void
    public let decisionConfiguration:
        (@Sendable () async throws -> (String?, (@Sendable () async throws -> ChatModel)?))?
    public let catalog: ActionCatalogSnapshot
    public let settings: any ProviderSettingsStaging
    public let discovery: any ProviderDiscoveryStaging
    public let providerPresentation: any ProviderPresentationRegistering
    public let resources: [ResourceDefinition]
    public let connectionFacts: @MainActor @Sendable () throws -> PlatformKit.StateSignalListener<NexArmConnectionFacts>
    public let trackingAvailable: @Sendable () async -> Bool
    public let bindTracking: @MainActor (@escaping @Sendable () async -> Bool) -> Void
    public let bindDeferredFailure: @MainActor (@escaping @Sendable (DeferredActionFailure) async -> Bool) -> Void
    public let observeTranscript: @MainActor @Sendable (String, String) throws -> Void
    public let output: @Sendable (ActionOutputObservation) async -> Void
    public let speechEnhancementEnabled: @Sendable () async throws -> Bool
    public let keywordDetection: @Sendable () async throws -> (enabled: Bool, threshold: Double)
    public let speechDetection: @Sendable () async throws -> (windows: Int, threshold: Double)
    public let decodeResources: @Sendable (String) throws -> ModelResourceViewSnapshot
    public let makeVoice: @MainActor (AgentVoiceHost) throws -> AgentVoiceExecution
    public init(
        catalog: ActionCatalogSnapshot,
        readWebScreenshot: @escaping @Sendable (String) async throws -> MultimodalContextSnapshot,
        readPresentationSnapshots: @escaping @Sendable (String) async throws -> MultimodalContextSnapshot = { _ in
            .init(facts: Data("{}".utf8))
        },
        artifactStreaming: (any ArtifactStreaming)? = nil,
        writerArtifacts: (any WriterArtifactsControlling)? = nil,
        writerModel: (@Sendable () async throws -> ChatModel)? = nil,
        decisionConfiguration: (@Sendable () async throws -> (String?, (@Sendable () async throws -> ChatModel)?))? =
            nil,
        decisionStatus: @escaping @MainActor @Sendable (String) -> Void = { _ in },
        inputQueueStatus: @escaping @MainActor @Sendable (Int, Int) -> Void = { _, _ in },
        settings: any ProviderSettingsStaging, discovery: any ProviderDiscoveryStaging,
        providerPresentation: any ProviderPresentationRegistering,
        resources: [ResourceDefinition],
        connectionFacts:
            @escaping @MainActor @Sendable () throws -> PlatformKit.StateSignalListener<NexArmConnectionFacts>,
        trackingAvailable: @escaping @Sendable () async -> Bool,
        bindTracking: @escaping @MainActor (@escaping @Sendable () async -> Bool) -> Void,
        bindDeferredFailure: @escaping @MainActor (@escaping @Sendable (DeferredActionFailure) async -> Bool) -> Void,
        observeTranscript: @escaping @MainActor @Sendable (String, String) throws -> Void,
        output: @escaping @Sendable (ActionOutputObservation) async -> Void,
        speechEnhancementEnabled: @escaping @Sendable () async throws -> Bool = { false },
        keywordDetection: @escaping @Sendable () async throws -> (enabled: Bool, threshold: Double) = { (false, 0.25) },
        speechDetection: @escaping @Sendable () async throws -> (windows: Int, threshold: Double) = { (8, 0.65) },
        decodeResources: @escaping @Sendable (String) throws -> ModelResourceViewSnapshot,
        makeVoice: @escaping @MainActor (AgentVoiceHost) throws -> AgentVoiceExecution
    ) {
        self.readWebScreenshot = readWebScreenshot
        self.readPresentationSnapshots = readPresentationSnapshots
        self.artifactStreaming = artifactStreaming
        self.writerArtifacts = writerArtifacts
        self.writerModel = writerModel
        self.decisionConfiguration = decisionConfiguration
        self.decisionStatus = decisionStatus
        self.inputQueueStatus = inputQueueStatus
        self.catalog = catalog
        self.settings = settings
        self.discovery = discovery
        self.providerPresentation = providerPresentation
        self.resources = resources
        self.connectionFacts = connectionFacts
        self.trackingAvailable = trackingAvailable
        self.bindTracking = bindTracking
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

public typealias AgentUIFacades = ActionUIFacades<
    any CameraControlling, any ConversationHistoryControlling, any ModelResourcesControlling, any BluetoothControlling,
    any SettingsControlling, any ModelResourcesOperating, any SettingsOperating
>
