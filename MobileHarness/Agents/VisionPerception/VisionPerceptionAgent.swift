import AgentCore
import Foundation
import Gateway
import StorageCore
import UI

/// Camera requests and visual observation publication.
public actor VisionPerceptionAgent: Agent {

    // MARK: - Interface

    public nonisolated let descriptor: AgentDescriptor
    public nonisolated let outputs: AsyncStream<OutputEnvelope>

    // MARK: - State and dependencies

    let island = AgentIslandPublication()
    public func finishPresentation() async { await island.stop() }
    public var presentationFailure: String? { get async { await island.lastFailure } }
    var cameraFacts: Task<Void, Never>?
    var cameraFactSequence: UInt64 = 0
    let cameraObservationFailure: @Sendable (any Error) -> Void
    let uiAlbum: UIAlbumContainer?
    let uiCamera: UICameraContainer?
    var uiInputs = AgentUIInputs()
    var uiExecution = AgentUIExecution()
    let contextRepository: AgentContextRepository<CameraRequestContext>
    let preprocessor = CameraTransactionSignalPreprocessor()
    let contextBuilder = CameraTransactionContextBuilder()

    let continuation: AsyncStream<OutputEnvelope>.Continuation
    let sessionID: String
    var camera = CameraCaptureWorkflow()
    var lifecycle: AgentLifecycle = .registered
    var processed = 0
    var outputSequence: UInt64 = 0

    let taskCoordinator: AgentFixedTaskCoordinator<CameraRequestContext>
    var fixedTaskInputs: [String: AgentInput] = [:]
    let admission = AgentAdmissionGate(capacity: 32)

    // MARK: - Registration

    public static func runtimeCapabilities() throws -> CapabilityRegistry {
        try CameraCaptureWorkflow.runtimeCapabilities(PoseInferenceWorkflow.runtimeCapabilities()).adding(
            internalTools: [
                InternalTool(path: "Camera.performAlbum")
            ] + AgentIslandPublication.permissions)
    }

    public init(
        sessionID: String, configuration: AgentConfiguration? = nil, uiCamera: UICameraContainer? = nil,
        uiAlbum: UIAlbumContainer? = nil,
        cameraObservationFailure: @escaping @Sendable (any Error) -> Void = { _ in },
        outputCapacity: Int = CameraTransactionSignalPreprocessor.outputCapacity,
        context: AgentContextRepository<CameraRequestContext>
    ) throws {
        guard (1...8192).contains(outputCapacity) else { throw CommunicationError.invalidPayload }
        self.cameraObservationFailure = cameraObservationFailure
        self.uiAlbum = uiAlbum
        self.uiCamera = uiCamera
        self.contextRepository = context
        guard contextRepository.agentID == .visionPerception else { throw AgentConfigurationError.identityMismatch }
        let configuration = try configuration ?? AgentConfigurations.load(named: "VisionPerception")
        guard configuration.agentID == .visionPerception else { throw AgentConfigurationError.identityMismatch }
        descriptor = AgentDescriptor(
            category: configuration.category, publicationChannels: configuration.communication.publicationChannels,
            id: configuration.agentID, name: "VisionPerception",
            inputs: configuration.inputKinds, executionContracts: configuration.executionFeedback,
            outputs: [.communication, .toolCall, .control],
            capabilities: try Self.runtimeCapabilities())
        taskCoordinator = AgentFixedTaskCoordinator(context: self.contextRepository)
        self.sessionID = sessionID
        let stream = AsyncStream<OutputEnvelope>.makeStream(
            bufferingPolicy: .bufferingOldest(outputCapacity))
        outputs = stream.stream
        continuation = stream.continuation
    }

    // MARK: - Lifecycle

    public func receiveRequest(_ request: AgentProtocolRequest) async throws -> AgentRequestReply {
        let input = request.input
        guard case .observation(let message) = input.payload, message.operation == request.operation else {
            throw CommunicationError.invalidPayload
        }
        if request.operation == .status {
            guard let query = message.content(as: AgentTaskQuery.self) else { throw CommunicationError.invalidPayload }
            return try await taskCoordinator.requestStatus(query, input: input)
        }
        if request.operation == .cancel, let query = message.content(as: AgentTaskQuery.self) {
            _ = try await taskCoordinator.requestStatus(query, input: input)
            try await receive(AgentFixedTaskInput.cancellation(query, input: input))
            return AgentRequestReply(requestID: input.id, reference: query.scope.id)
        }
        guard let signal = message.content(as: AgentTaskSignal.self),
            (request.operation == .submit && signal.kind == .request)
                || ([.update, .answer].contains(request.operation) && signal.kind == .input)
                || (request.operation == .cancel && signal.kind == .cancel)
        else { throw CommunicationError.invalidPayload }
        try await receive(input)
        return AgentRequestReply(requestID: input.id, reference: signal.scope.id)
    }
    public func bindMessaging(_ messaging: AgentMessaging) async {
        await taskCoordinator.bindMessaging(messaging)
    }
    public func start() async throws {
        guard lifecycle == .registered else { throw HarnessError.invalidTransition }
        _ = try await contextRepository.snapshot()
        try await taskCoordinator.start()
        lifecycle = .running

        try await startUIInputs()
    }

    public func pause() async throws {
        await stopUIInputs()
        guard lifecycle == .running else { throw HarnessError.invalidTransition }
        await taskCoordinator.pause()
        lifecycle = .paused
    }

    public func resume() async throws {
        guard lifecycle == .paused else { throw HarnessError.invalidTransition }
        await stopUIInputs()
        await taskCoordinator.resume()
        lifecycle = .running
        try await startUIInputs()
    }

    public func stop() async {
        await stopUIInputs()
        await island.stop()
        uiExecution.consumer = nil
        admission.close()
        lifecycle = .stopped
        camera.reset()
        fixedTaskInputs.removeAll()
        await taskCoordinator.stop()
        continuation.finish()
    }

    /// Trusted host attachment: exactly one vision scope, independent of root camera requests.
    // MARK: - Input processing

    public func receive(_ input: AgentInput) async throws {
        if case .toolResult = input.payload { throw CommunicationError.invalidPayload }
        try await advanceTransaction(input)
    }

    // MARK: - Context

    public func completeFixedTask(inputID: String, value: String?, failure: String? = nil) async throws {
        guard let original = fixedTaskInputs.removeValue(forKey: inputID), let scope = original.taskScope else {
            return
        }
        try await taskCoordinator.reportFixedTask(
            scope, input: original,
            result: ToolResult(callID: inputID, value: failure ?? value ?? "Completed", isError: failure != nil))
    }

    // MARK: - Observability

    public func cameraResult() -> ToolResult? { camera.lastResult }

    public func status() -> AgentStatus {
        AgentStatus(lifecycle: lifecycle, queuedInputs: 0, processedInputs: processed)
    }

    /// Passive State reflection, independent of persistence initialization.
    public func residentContext() async -> AgentContext<CameraRequestContext>? {
        await contextRepository.residentSnapshot()
    }

    public func contextSnapshot() async throws -> AgentContext<CameraRequestContext> {
        try await contextRepository.snapshot()
    }
}
