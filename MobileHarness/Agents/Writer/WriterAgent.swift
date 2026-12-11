import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

public actor WriterAgent: AgentReportingOnStop {
    public nonisolated let descriptor: AgentDescriptor
    public nonisolated let outputs: AsyncStream<OutputEnvelope>
    private let continuation: AsyncStream<OutputEnvelope>.Continuation
    let model: @Sendable () async throws -> ChatModel
    let streaming: any ArtifactStreaming
    let history: WriterHistoryStore?
    let communications: any AgentMessageRepository
    let executions: any WriterExecutionRepository
    let startBackground: WriterBackgroundExecution.Start?
    let language: @Sendable () -> String
    let island: WriterIslandPresentation
    var messaging: AgentMessaging?
    var executionPort: AgentExecutionPort?
    var peerOutput: AgentPeerOutputPort?
    var lifecycle = AgentLifecycle.registered
    var workers: [String: Task<Void, Never>] = [:]
    var backgroundRuns: [String: UUID] = [:]
    var expiredBackgroundRuns: Set<String> = []
    var backgroundFailure: String?
    var previews: [String: WriterPreview] = [:]
    var sceneActive = true
    var pendingRevisions: [String: [String]] = [:]
    var inputs: [String: AgentInput] = [:]
    var requests: [String: Request] = [:]
    var failures: [String: String] = [:]
    var heldModels: [String: ChatModel] = [:]
    var waiting: [String: String] = [:]
    var suspending: Set<String> = []
    var cancelling: Set<String> = []
    var cancellationAdmissions: [String: Task<Void, Error>] = [:]
    struct PendingReport: Sendable {
        let content: AgentTaskContent
        let scope: AgentTaskScope
        let input: AgentInput
    }
    // One pending fact per kind plus one immutable in-flight fact. The first draft and retry are emitted once.
    var pendingReports: [String: [PendingReport]] = [:]
    var reportWorker: Task<Void, Never>?
    var deliveryFailures: [String: String] = [:]
    var eventSequences: [String: UInt64] = [:]
    var reportedMilestones: [String: Set<AgentTaskEvent.Kind>] = [:]
    var lastSteps: [String: String] = [:]
    var taskPhases: [String: String] = [:]
    var questionDelivery: (interactionID: String, task: Task<Void, Never>)?
    var admission: Task<AgentRequestReply, any Error>?
    var finalizing: Set<String> = []
    /// Writer-owned facts of each delegation. Workspace and window state stays in Actions.
    var delegations: [String: WriterDelegationState] = [:]
    var workspaceOutcomes: [String: WriterWorkspaceActivity.Outcome] = [:]
    var processedInputs = 0
    var sequence: UInt64 = 0
    let actionDirectory: ActionCapabilityDirectory
    public nonisolated let editingBackend: WriterEditingBackend

    /// Every installed Action Writer may call: both layers' model tools and the lifecycle Actions it calls itself.
    public static func capabilities(directory: ActionCapabilityDirectory, backend: WriterEditingBackend = .editor)
        throws
        -> CapabilityRegistry
    {
        let projected =
            try WriterToolProjection.workspaceEntry(directory).registry.tools
            + WriterToolProjection.editing(directory, backend: backend).registry.tools
        var tools: [ToolRegistration] = []
        for tool in projected
        where !WriterLocalTools.contains(tool.path) && !tools.contains(where: { $0.path == tool.path }) {
            tools.append(tool)
        }
        let installed = Set(
            [backend.root, "Editor", "Web"].flatMap { root in
                (try? directory.project(ActionCapabilitySelection([root])))?.toolContexts().keys.map { $0 } ?? []
            })
        var internalPaths: [String] = []
        for path in backend.lifecyclePaths + WriterWorkspaceActions.internalPaths
        where installed.contains(path) && !internalPaths.contains(path) && !tools.contains(where: { $0.path == path }) {
            internalPaths.append(path)
        }
        let lifecycle = try AgentConfigurations.registry(
            internalPaths.map { .init(path: $0, alias: $0) }, root: .tool)
        return try CapabilityRegistry(
            tools: tools,
            internalTools: lifecycle.tools.map {
                .init(path: $0.path, required: $0.requiredParameters, optional: $0.optionalParameters)
            } + [
                .init(path: "UI.Island.present", required: ["activityID", "revision", "content"]),
                .init(path: "UI.Island.end", required: ["activityID", "revision"]),
            ])
    }
    public init(
        directory: ActionCapabilityDirectory, model: @escaping @Sendable () async throws -> ChatModel,
        streaming: any ArtifactStreaming,
        history: WriterHistoryStore? = nil, executions: any WriterExecutionRepository,
        communications: any AgentMessageRepository, startBackground: WriterBackgroundExecution.Start? = nil,
        language: @escaping @Sendable () -> String = { "en" },
        editingBackend: WriterEditingBackend = .editor
    ) throws {
        guard executions.storageScope == communications.storageScope,
            history.map({ $0.storageScope == executions.storageScope }) ?? true
        else { throw RecordStorageError.invalidRecord }
        self.executions = executions
        self.communications = communications
        self.startBackground = startBackground
        self.language = language
        island = WriterIslandPresentation(language: language)
        self.history = history
        actionDirectory = directory
        self.editingBackend = editingBackend
        self.model = model
        self.streaming = streaming
        let config = try AgentConfigurations.load(named: "Writer")
        descriptor = AgentDescriptor(
            category: config.category, publicationChannels: config.communication.publicationChannels,
            id: .writer, name: "Writer", inputs: config.inputKinds, executionContracts: config.executionFeedback,
            outputs: [.toolCall, .communication, .control],
            capabilities: try Self.capabilities(directory: directory, backend: editingBackend))
        let pair = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(16))
        outputs = pair.stream
        continuation = pair.continuation
    }
    public func bind(execution: AgentExecutionPort, peer: AgentPeerOutputPort, messaging: AgentMessaging) async {
        executionPort = execution
        peerOutput = peer
        self.messaging = messaging
        await island.bind { [weak self] operation, parameters, session in
            guard let self else { throw WriterFailure.unavailable }
            try await self.presentIsland(operation, parameters: parameters, sessionID: session)
        }
    }
    public func start() async throws {
        guard lifecycle == .registered, executionPort != nil else { throw WriterFailure.unavailable }
        lifecycle = .running
        await island.start()
    }
    public func setSceneActive(_ active: Bool) async {
        sceneActive = active
        for preview in Array(previews.values) { await preview.setSceneActive(active) }
    }
    public func pause() async throws {
        guard lifecycle == .running else { return }
        lifecycle = .paused
        await stopQuestionDelivery()
        admission?.cancel()
        _ = await admission?.result
        for admission in Array(cancellationAdmissions.values) { _ = await admission.result }
        let selected = workers
        suspending.formUnion(selected.keys)
        for worker in selected.values { worker.cancel() }
        if !selected.isEmpty { await streaming.revoke(editorID: AgentTaskScope.writerEditorID) }
        for worker in selected.values { await worker.value }
        reportWorker?.cancel()
        await reportWorker?.value
        for (id, _) in requests {
            await island.update(delegateID: id, phase: .paused)
        }
    }
    public func resume() async throws {
        guard lifecycle == .paused else { return }
        lifecycle = .running
        for (id, _) in requests {
            await island.update(delegateID: id, phase: waiting[id] == nil ? .running : .waitingUser)
        }
        for (id, input) in inputs where workers[id] == nil {
            guard let scope = input.taskScope else { continue }
            if waiting[id] == nil, let request = requests[id] {
                launchWorker(request, input: input, scope: scope)
            }
        }
        startReports()
    }
    public func stop() async {
        lifecycle = .stopped
        await stopQuestionDelivery()
        admission?.cancel()
        _ = await admission?.result
        for admission in Array(cancellationAdmissions.values) { _ = await admission.result }
        let selected = workers
        for worker in selected.values { worker.cancel() }
        if !selected.isEmpty { await streaming.revoke(editorID: AgentTaskScope.writerEditorID) }
        for worker in selected.values { await worker.value }
        for (id, input) in inputs {
            if let scope = input.taskScope {
                do {
                    try await report(
                        "Writing was interrupted. The draft was kept.", scope: scope, input: input, status: .failed,
                        persistedStatus: "interrupted")
                } catch {
                    failures[id] = String(String(describing: error).prefix(256))
                }
            }
        }
        await reportWorker?.value
        for id in Array(inputs.keys) { forget(id) }
        reportWorker?.cancel()
        await reportWorker?.value
        pendingReports.removeAll()
        reportedMilestones.removeAll()
        await island.stop()
        messaging = nil
        continuation.finish()
        executionPort = nil
        peerOutput = nil
    }
    public func status() -> AgentStatus {
        .init(
            lifecycle: lifecycle,
            queuedInputs: (admission == nil ? 0 : 1) + pendingRevisions.values.reduce(0) { $0 + $1.count },
            processedInputs: processedInputs)
    }
    var modelChanging = false

    func beginModelChange() async {
        modelChanging = true
        _ = await admission?.result
        let active = workers
        for id in active.keys {
            guard let input = inputs[id], let scope = input.taskScope else { continue }
            await cancelExecution(scope, original: input)
        }
        for worker in active.values { await worker.value }
    }

    func endModelChange() {
        modelChanging = false
    }

    var presentationCopy: AppLanguage { AppLanguage(preferredLanguage: language()) }

    struct Request {
        /// The accepted delegation text as received.
        var goal: String
        /// Accepted revisions and answers, formatted as requirement messages, in arrival order.
        var followUps: [String] = []
        var language = "en"
        var text: String { ([goal] + followUps).joined(separator: "\n") }
    }
}
