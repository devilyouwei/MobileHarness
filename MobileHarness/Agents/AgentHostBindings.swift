import AgentCore
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import ModelKitDefaults
import ModelKitRuntime
import PlatformKit
import StorageChat
import StorageCore
import UI

import struct Actions.SpeechReplySession
import struct Actions.TaskActivity

/// App binds native services to these narrow role-facing ports. No business implementation is imported.
@MainActor public protocol AgentCameraAccess: AnyObject, Sendable {
    func pauseVisionForModelMaintenance() async
}
@MainActor public protocol AgentDeviceAccess: AnyObject, Sendable {
    var snapshot: BluetoothViewSnapshot { get }
}
@MainActor public protocol AgentVoiceLifecycle: AnyObject, Sendable {
    func makeReplies(report: @escaping @Sendable (String, String, any Error) -> Void) -> SpeechReplySession
    func start(perception: any VoicePerceptionHandling, replies: SpeechReplySession) async throws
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
    public init(
        sessionID: String, cancelReply: @escaping @MainActor () async throws -> Void,
        detection: AudioDetectionConnections
    ) {
        self.sessionID = sessionID
        self.cancelReply = cancelReply
        self.detection = detection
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
/// One application history store shared by History and the later Assistant binding.
/// Its private context is initialized without starting a role or allocating an interaction session.
public struct AssistantHistoryBinding: Sendable {
    let context: AgentContextRepository<AssistantContextState>
    public let store: AssistantHistoryStore

    public init(
        messages: any AssistantMessageRepository, conversations: any AssistantConversationRepository,
        logs: any ModelRequestLogRepository
    ) throws {
        let context = try AgentContextRepository(
            agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
        self.context = context
        store = try AssistantConversationStorage.store(
            repository: context, messages: messages, conversations: conversations, logs: logs)
    }
}
@MainActor public struct AgentBusinessBindings {
    public let capabilityDirectory: ActionCapabilityDirectory
    public let editorRequests: UIRequests<EditorWindowRequest, String>?
    public let artifactStreaming: (any ArtifactStreaming)?
    public let vimStreaming: (any ArtifactStreaming)?
    public let writerModel: (@Sendable () async throws -> ChatModel)?
    public let inputQueueStatus: @MainActor @Sendable (Int, Int) -> Void
    public let decisionStatus: @MainActor @Sendable (String) -> Void
    public let decisionConfiguration:
        (@Sendable () async throws -> (String?, (@Sendable () async throws -> ChatModel)?))?
    public let catalog: ActionCatalogSnapshot
    public let settings: any ProviderSettingsStaging
    public let discovery: any ProviderDiscoveryStaging
    public let connectionFacts: @MainActor @Sendable () throws -> PlatformKit.StateSignalListener<NexArmConnectionFacts>
    public let personPose: @MainActor @Sendable (PersonPoseInput) async throws -> Void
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
        capabilityDirectory: ActionCapabilityDirectory,
        editorRequests: UIRequests<EditorWindowRequest, String>? = nil,
        artifactStreaming: (any ArtifactStreaming)? = nil,
        vimStreaming: (any ArtifactStreaming)? = nil,
        writerModel: (@Sendable () async throws -> ChatModel)? = nil,
        decisionConfiguration: (@Sendable () async throws -> (String?, (@Sendable () async throws -> ChatModel)?))? =
            nil,
        decisionStatus: @escaping @MainActor @Sendable (String) -> Void = { _ in },
        inputQueueStatus: @escaping @MainActor @Sendable (Int, Int) -> Void = { _, _ in },
        settings: any ProviderSettingsStaging, discovery: any ProviderDiscoveryStaging,
        connectionFacts:
            @escaping @MainActor @Sendable () throws -> PlatformKit.StateSignalListener<NexArmConnectionFacts>,
        personPose: @escaping @MainActor @Sendable (PersonPoseInput) async throws -> Void,
        bindDeferredFailure: @escaping @MainActor (@escaping @Sendable (DeferredActionFailure) async -> Bool) -> Void,
        observeTranscript: @escaping @MainActor @Sendable (String, String) throws -> Void,
        output: @escaping @Sendable (ActionOutputObservation) async -> Void,
        speechEnhancementEnabled: @escaping @Sendable () async throws -> Bool = { false },
        keywordDetection: @escaping @Sendable () async throws -> (enabled: Bool, threshold: Double) = { (false, 0.25) },
        speechDetection: @escaping @Sendable () async throws -> (windows: Int, threshold: Double) = { (8, 0.65) },
        decodeResources: @escaping @Sendable (String) throws -> ModelResourceViewSnapshot,
        makeVoice: @escaping @MainActor (AgentVoiceHost) throws -> AgentVoiceExecution
    ) {
        self.capabilityDirectory = capabilityDirectory
        self.editorRequests = editorRequests
        self.artifactStreaming = artifactStreaming
        self.vimStreaming = vimStreaming
        self.writerModel = writerModel
        self.decisionConfiguration = decisionConfiguration
        self.decisionStatus = decisionStatus
        self.inputQueueStatus = inputQueueStatus
        self.catalog = catalog
        self.settings = settings
        self.discovery = discovery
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

public typealias AgentUIFacades = ActionUIFacades<
    any CameraControlling, any ConversationHistoryControlling, any ModelResourcesControlling, any BluetoothControlling,
    any SettingsControlling, any ModelResourcesOperating
>
