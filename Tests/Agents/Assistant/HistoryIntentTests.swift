import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import PlatformKit
import StorageChat
import StorageCore
import StorageSQLite
import StorageTasks
import Testing

@testable import Actions
@testable import Agents
@testable import UI

private struct HistoryTestModule: FixtureRoutes {
    let definitions: [ActionBinding]
}

struct UnusedHistoryMutation: HistoryMutationCapability {
    func startNew() async throws -> String? { throw CommunicationError.unsupportedContract }
    func summarizeArchived(_ id: String) async throws { throw CommunicationError.unsupportedContract }
    func deleteArchived(_ id: String) async throws { throw CommunicationError.unsupportedContract }
}
struct HistoryReadFixture: HistoryFullReadCapability {
    let operation: @Sendable (HistoryReadQuery) async throws -> HistoryReadResult
    init(_ operation: @escaping @Sendable (HistoryReadQuery) async throws -> HistoryReadResult) {
        self.operation = operation
    }
    func read(_ query: HistoryReadQuery) async throws -> HistoryReadResult { try await operation(query) }
}
@MainActor func intentRuntime(
    sessionID: String, store: AssistantHistoryStore = AssistantHistoryStore(),
    mutations: any HistoryMutationCapability = UnusedHistoryMutation(),
    taskRecords: any AgentTaskRepository = MemoryAgentTaskRepository(),
    reads: (any HistoryFullReadCapability)? = nil, uiHistory: UIHistoryContainer? = nil
) async throws
    -> HistoryTestRuntime
{
    let ui = UIContainer()
    try ui.start()
    let historyUI = uiHistory ?? ui.history
    let manager = AgentManager()
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication,
        configurations: AgentConfigurations.all())
    let input = AgentPeerTransport(manager: manager, policy: policy)
    let app = HistoryActionApp(
        conversation: HistoryConversationCommands(history: HistoryQueryService(store: store), mutations: mutations))
    let commands = Set(["list", "delete", "startNew", "summarize", "clearLogs"])
    let definitions = try app.definitions.filter { commands.contains($0.path.function) }.map {
        try BehaviorProtocolBindings.bind($0)
    }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: input,
        tools: try DirectFixture(modules: [
            HistoryTestModule(
                definitions: definitions
                    + [
                        ActionBinding(
                            function: #require(
                                HistoryActionApp(nativeFullReads: reads ?? HistoryFullReadService(store: store))
                                    .definitions.first { $0.path.function == "readFull" }),
                            protocols: [.tool], executionPolicy: .direct)
                    ])
        ]),
        actions: ChannelScheduler(registry: ScheduledFixture()), policy: policy, sink: { _ in })
    let host = try MemoryExecutionSession(
        manager: manager, output: gateway,
        agent: MemoryAgent(
            sessionID: sessionID,
            context: try AgentContextRepository(
                agent: AgentID(rawValue: "memory"), scope: UUID().uuidString, state: MemoryContextState())
        ))
    let controls = try ApplicationControlExecutionSession(
        manager: manager, output: gateway,
        agent: ApplicationControlAgent(
            sessionID: sessionID, uiHistory: historyUI,
            context: AgentContextRepository(
                agent: .applicationControl, scope: sessionID, state: ApplicationControlContextState())))
    let tasks = try AgentTaskActionApp(
        repository: taskRecords, assistant: AssistantAgent.self, writer: WriterAgent.self)
    let actions = ActionsContainer()
    try actions.configure(BehaviorAssembly(capabilityModules: [SpeechActionApp(), tasks]))
    try actions.configureExecution(resources: [])
    try actions.start()
    let assistant = try AssistantAgent(
        promptRegistry: AgentPromptRegistry(actions.installedTree()),
        context: AgentContextRepository(agent: .assistant, scope: sessionID, state: AssistantContextState()))
    try await manager.register(assistant, sessionID: sessionID)
    try await assistant.bindStateCredential(actions.registerOwner(assistant))
    try await assistant.start()
    return HistoryTestRuntime(
        actions: actions, assistant: assistant, host: host, controls: controls, ui: ui, history: historyUI)
}

@Test(.actionCatalog) @MainActor func historyRefreshReturnsTypedDataAndThePageOwnsPresentation()
    async throws
{
    let session = UUID().uuidString
    let store = AssistantHistoryStore()
    let runtime = try await intentRuntime(
        sessionID: session, store: store)
    let state = runtime.history.state
    #expect(state.archive == nil)
    try await runtime.refresh()
    #expect(state.archive?.current.id == (try await store.snapshot()).current.id)
    #expect(await runtime.controls.agent.status().processedInputs == 1)
    try await runtime.refresh()
    #expect(await runtime.controls.agent.status().processedInputs == 2)
}

private actor HeldHistoryRead: HistoryFullReadCapability {
    nonisolated let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    nonisolated let cancelled = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private var release: CheckedContinuation<Void, Never>?
    private var held = true
    var completed = 0
    func read(_ query: HistoryReadQuery) async throws -> HistoryReadResult {
        if held {
            held = false
            await withTaskCancellationHandler {
                await withCheckedContinuation {
                    release = $0
                    started.continuation.yield(())
                }
            } onCancel: {
                self.cancelled.continuation.yield(())
            }
        }
        try Task.checkCancellation()
        completed += 1
        return try await HistoryFullReadService(store: AssistantHistoryStore()).read(query)
    }
    func finish() {
        release?.resume()
        release = nil
    }
}
@Test(.actionCatalog) func historyRefreshQueuesRetryAndJoinsCancelledWork() async throws {
    let endpoint = HeldHistoryRead()
    let runtime = try await intentRuntime(sessionID: UUID().uuidString, reads: endpoint)
    var started = endpoint.started.stream.makeAsyncIterator()
    let first = Task { try await runtime.refresh() }
    await started.next()
    let queuedRefresh = Task { try await runtime.refresh() }
    var cancelled = endpoint.cancelled.stream.makeAsyncIterator()
    first.cancel()
    await cancelled.next()
    await endpoint.finish()
    await #expect(throws: CancellationError.self) { try await first.value }
    try await queuedRefresh.value
    #expect(await endpoint.completed == 1)
    try await runtime.refresh()
    #expect(await endpoint.completed == 2)
    #expect(await runtime.agent.status().lifecycle == .running)
}

@Test(.actionCatalog) func memoryAgentRejectsUnknownIntentsAndOverlappingQueries() async throws {
    let session = UUID().uuidString
    let agent = try MemoryAgent(
        sessionID: session,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "memory"), scope: UUID().uuidString, state: MemoryContextState())
    )
    try await agent.start()
    await #expect(throws: CommunicationError.invalidPayload) {
        try await agent.receive(
            AgentInput(
                id: UUID().uuidString,
                sessionID: session, payload: .event("history.delete"),
                metadata: InputMetadata(
                    payload: .event("history.delete"), source: "user", rootID: UUID().uuidString)))
    }
    await #expect(throws: CommunicationError.unauthorized) {
        try await agent.receive(MemoryHistoryIntent.refresh.input(sessionID: UUID().uuidString))
    }
    try await agent.receive(MemoryHistoryIntent.refresh.input(sessionID: session))
    await #expect(throws: CommunicationError.capacityExceeded) {
        try await agent.receive(MemoryHistoryIntent.refresh.input(sessionID: session))
    }
    #expect(await agent.status().lifecycle == .running)
    await agent.stop()
}

private func archivedHistory(_ store: AssistantHistoryStore) async throws -> String {
    let read = try await store.readCurrent()
    let turn = UUID().uuidString
    _ = try await store.begin(id: turn, user: "archive", request: [], expecting: read.token, model: "fixture")
    try await store.finish(turn, state: .completed)
    return try #require(await store.startNew()).id
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func historyDeleteUsesCorrelatedRuntimeResultBeforePresentation() async throws {
    let store = AssistantHistoryStore()
    let id = try await archivedHistory(store)
    let session = UUID().uuidString
    let runtime = try await intentRuntime(
        sessionID: session,
        store: store,
        mutations: HistoryMutationService(store: store, summarizeTitle: { _ in "Unused fixture title" }))
    let state = runtime.history.state
    try await runtime.refresh()
    #expect(state.archive?.past.count == 1)
    try await runtime.deleteArchived(id)
    #expect(try await store.snapshot().past.isEmpty)
    #expect(state.archive?.past.count == 1)
    try await runtime.refresh()
    #expect(state.archive?.past.isEmpty == true)
    #expect(await runtime.agent.status().processedInputs == 2)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func memorySessionAdvancesHistoryFromTheDirectToolReply() async throws {
    let session = UUID().uuidString
    let store = AssistantHistoryStore()
    let archived = try await archivedHistory(store)
    let runtime = try await intentRuntime(
        sessionID: session, store: store,
        mutations: HistoryMutationService(store: store, summarizeTitle: { _ in "Unused fixture title" }))
    try await runtime.prepareForInteraction()
    try await runtime.agent.receive(MemoryHistoryIntent.delete(archived).input(sessionID: session))
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while try await !runtime.agent.contextSnapshot().state.pendingRequestIDs.isEmpty, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(try await store.snapshot().past.isEmpty)
    #expect(try await runtime.agent.contextSnapshot().state.pendingRequestIDs.isEmpty)
    #expect(runtime.history.state.archive == nil)
    await runtime.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func historyDeleteRejectsCurrentAndMissingIDsAndAllowsRefreshAfterFailure()
    async throws
{
    let store = AssistantHistoryStore()
    let session = UUID().uuidString
    let runtime = try await intentRuntime(
        sessionID: session,
        store: store,
        mutations: HistoryMutationService(store: store, summarizeTitle: { _ in "Unused fixture title" }))
    let state = runtime.history.state
    let currentID = try await store.snapshot().current.id
    await #expect(throws: HistoryIntentFailure.self) { try await runtime.deleteArchived(currentID) }
    #expect(state.archive == nil)
    await #expect(throws: HistoryIntentFailure.self) { try await runtime.deleteArchived(UUID().uuidString) }
    try await runtime.refresh()
    #expect(state.archive?.current.id == currentID)
}

private actor HeldHistoryMutation: HistoryMutationCapability {
    nonisolated let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    nonisolated let cancelled = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private let mutations: HistoryMutationService
    private var release: CheckedContinuation<Void, Never>?
    init(store: AssistantHistoryStore) {
        mutations = HistoryMutationService(store: store, summarizeTitle: { _ in "Unused fixture title" })
    }
    func startNew() async throws -> String? { try await mutations.startNew() }
    func summarizeArchived(_ id: String) async throws { try await mutations.summarizeArchived(id) }
    func deleteArchived(_ id: String) async throws {
        try await mutations.deleteArchived(id)
        await withTaskCancellationHandler {
            await withCheckedContinuation {
                release = $0
                started.continuation.yield(())
            }
        } onCancel: {
            self.cancelled.continuation.yield(())
        }
        try Task.checkCancellation()
    }
    func finish() {
        release?.resume()
        release = nil
    }
}
@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func historyDeleteCancellationJoinsCleanupWithoutRollingBackCommittedData()
    async throws
{
    let store = AssistantHistoryStore()
    let id = try await archivedHistory(store)
    let session = UUID().uuidString
    let mutation = HeldHistoryMutation(store: store)
    let runtime = try await intentRuntime(
        sessionID: session,
        store: store, mutations: mutation)
    let state = runtime.history.state
    try await runtime.refresh()
    var started = mutation.started.stream.makeAsyncIterator()
    var cancelled = mutation.cancelled.stream.makeAsyncIterator()
    let deletion = Task { try await runtime.deleteArchived(id) }
    await started.next()
    deletion.cancel()
    await cancelled.next()
    let queuedRefresh = Task { try await runtime.refresh() }
    #expect(state.archive?.past.count == 1)
    #expect(try await store.snapshot().past.isEmpty)
    await mutation.finish()
    await #expect(throws: CancellationError.self) { try await deletion.value }
    try await queuedRefresh.value
    try await runtime.refresh()
    #expect(state.archive?.past.isEmpty == true)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func memoryDeleteRejectsUncorrelatedOrForeignFeedbackAndOverlappingIntent() async throws {
    let session = UUID().uuidString
    let agent = try MemoryAgent(
        sessionID: session,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "memory"), scope: UUID().uuidString, state: MemoryContextState())
    )
    try await agent.start()
    try await agent.receive(MemoryHistoryIntent.delete(UUID().uuidString).input(sessionID: session))
    var reader = agent.outputs.makeAsyncIterator()
    let envelope = try #require(await reader.next())
    guard case .nodeRequest(let call) = envelope.output else {
        Issue.record("Expected delete NodeInvocation")
        return
    }
    let cancelPayload = InputPayload.event("history.cancel:" + envelope.inputID)
    await #expect(throws: CommunicationError.invalidPayload) {
        try await agent.receive(
            AgentInput(
                id: envelope.inputID, sessionID: session, payload: cancelPayload,
                metadata: InputMetadata(payload: cancelPayload, source: "user", rootID: UUID().uuidString)))
    }
    await #expect(throws: CommunicationError.capacityExceeded) {
        try await agent.receive(MemoryHistoryIntent.refresh.input(sessionID: session))
    }
    await #expect(throws: CommunicationError.invalidPayload) {
        try await agent.settleToolReceipt(
            .init(sessionID: session, causality: .root(), payload: .toolResult(.init(callID: call.id, value: "ok"))))
    }
    #expect(try await agent.contextSnapshot().state.pendingRequestIDs == [call.id])
    await agent.stop()
}

@Test(.actionCatalog) func typedHistorySchemaRejectsForeignContentAndLegacyStringIntent() async throws {
    let contracts = try AgentContracts.communication
    let invalid = AgentMessage(
        contract: MemoryHistoryIntent.contract, content: "history.refresh", validate: { _ in })
    #expect(throws: CommunicationError.unsupportedContract) { try contracts.validatedSize(invalid) }
    let session = UUID().uuidString
    let agent = try MemoryAgent(
        sessionID: session,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "memory"), scope: UUID().uuidString, state: MemoryContextState())
    )
    try await agent.start()
    await #expect(throws: CommunicationError.invalidPayload) {
        try await agent.receive(ProcessingContext(sessionID: session).input(.observation(invalid)))
    }
    let payload = InputPayload.event("history.refresh")
    await #expect(throws: CommunicationError.invalidPayload) {
        try await agent.receive(
            AgentInput(
                id: UUID().uuidString,
                sessionID: session, payload: payload,
                metadata: .init(payload: payload, source: "user", rootID: UUID().uuidString)))
    }
    await agent.stop()
}

private actor ControlledTitle: ChatCapability {
    nonisolated var availability: CapabilityAvailability { .available }
    nonisolated let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private var emitter: InferenceEmitter<ChatEvent>?
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        emitter = pair.emitter
        started.continuation.yield(())
        return pair.session
    }
    func finish(_ title: String) throws {
        try emitter?.yield(.text(title))
        try emitter?.yield(.finished(.stop))
        emitter?.finish()
    }
}

private func completedConversation() async throws -> AssistantHistoryStore {
    let store = AssistantHistoryStore()
    let id = UUID().uuidString
    let read = try await store.readCurrent()
    _ = try await store.begin(
        id: id, user: "原始用户输入", request: [.init(role: .user, content: "原始用户输入")],
        expecting: read.token, model: "test-model")
    try await store.append("<wait>原始模型输出</wait>", to: id)
    try await store.finish(id, state: .completed, reason: "stop")
    return store
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func archiveCommitsAndReturnsBeforeRootTitleCompletes() async throws {
    let store = try await completedConversation()
    let chat = ControlledTitle()
    let session = UUID().uuidString
    let mutations = HistoryMutationService(
        store: store, summarizeTitle: { try await ConversationTitleGenerator.summarize($0, using: chat) })
    let runtime = try await intentRuntime(
        sessionID: session, store: store,
        mutations: mutations)
    var started = chat.started.stream.makeAsyncIterator()
    try await runtime.startNew()
    await started.next()
    let during = try await store.snapshot()
    let archived = try #require(during.past.first)
    #expect(during.current.turns.isEmpty && archived.summaryTitle == nil)
    // A new user input and another history refresh proceed while the title model is held.
    let fresh = try await store.readCurrent()
    _ = try await store.begin(
        id: UUID().uuidString, user: "new user", request: [], expecting: fresh.token, model: "fixture")
    try await runtime.refresh()
    try await chat.finish("对话标题")
    await mutations.waitForTitles()
    #expect(try await store.conversation(archived.id).summaryTitle == "对话标题")
    await mutations.shutdown()
    await runtime.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func rootShutdownCancelsTitleAndPreservesArchiveRetryState() async throws {
    let store = try await completedConversation()
    let chat = ControlledTitle()
    let mutations = HistoryMutationService(
        store: store, summarizeTitle: { try await ConversationTitleGenerator.summarize($0, using: chat) })
    var started = chat.started.stream.makeAsyncIterator()
    let id = try #require(try await mutations.startNew())
    await started.next()
    await mutations.shutdown()
    let archived = try await store.conversation(id)
    #expect(archived.summaryTitle == nil && archived.titleError != nil)
    #expect(archived.turns.first?.user == "原始用户输入")
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func emptyHistoryArchiveDoesNotInferOrReplaceCurrentConversation()
    async throws
{
    let store = AssistantHistoryStore()
    let current = try await store.snapshot().current.id
    let session = UUID().uuidString
    let runtime = try await intentRuntime(
        sessionID: session, store: store,
        mutations: HistoryMutationService(
            store: store,
            summarizeTitle: { _ in
                Issue.record("Empty history must not infer a title")
                return "Unexpected"
            }))
    let state = runtime.history.state
    try await runtime.startNew()
    try await runtime.refresh()
    #expect(state.archive?.current.id == current)
    #expect(state.archive?.past.isEmpty == true)
    try await runtime.refresh()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor func titleFailureRefreshesRetryStateAndAllowsNewAttempt()
    async throws
{
    let store = AssistantHistoryStore()
    let id = try await archivedHistory(store)
    let chat = ControlledTitle()
    let session = UUID().uuidString
    let runtime = try await intentRuntime(
        sessionID: session, store: store,
        mutations: HistoryMutationService(
            store: store, summarizeTitle: { try await ConversationTitleGenerator.summarize($0, using: chat) }))
    let state = runtime.history.state
    var started = chat.started.stream.makeAsyncIterator()
    let first = Task { try await runtime.summarize(id) }
    await started.next()
    try await chat.finish("<express emotion=\"happy\"/>")
    await #expect(throws: HistoryIntentFailure.self) { try await first.value }
    try await runtime.refresh()
    #expect(state.archive?.past.first?.summaryTitle == nil)
    #expect(state.archive?.past.first?.titleError != nil)
    let retry = Task { try await runtime.summarize(id) }
    await started.next()
    try await chat.finish("Conversation title")
    try await retry.value
    try await runtime.refresh()
    #expect(state.archive?.past.first?.summaryTitle == "Conversation title")
    #expect(state.archive?.past.first?.titleError == nil)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func summarizeRejectsCurrentAndMissingArchivesWithoutInference() async throws {
    let store = AssistantHistoryStore()
    let session = UUID().uuidString
    let runtime = try await intentRuntime(
        sessionID: session, store: store,
        mutations: HistoryMutationService(
            store: store,
            summarizeTitle: { _ in
                Issue.record("Invalid archive must not infer a title")
                return "Unexpected"
            }))
    let state = runtime.history.state
    let current = try await store.snapshot().current.id
    await #expect(throws: HistoryIntentFailure.self) { try await runtime.summarize(current) }
    await #expect(throws: HistoryIntentFailure.self) { try await runtime.summarize(UUID().uuidString) }
    try await runtime.refresh()
    #expect(state.archive?.current.id == current && state.archive?.past.isEmpty == true)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func archivePresentationFailureDoesNotCancelRootTitle() async throws {
    let store = try await completedConversation()
    let old = try await store.snapshot().current.id
    let mutations = HistoryMutationService(store: store, summarizeTitle: { _ in "Completed title" })
    let runtime = try await intentRuntime(
        sessionID: UUID().uuidString, mutations: mutations,
        reads: HistoryReadFixture { _ in throw HistoryReadFixtureFailure.unavailable })
    try await runtime.startNew()
    await #expect(throws: HistoryReadFixtureFailure.unavailable) { try await runtime.refresh() }
    await mutations.waitForTitles()
    let snapshot = try await store.snapshot()
    #expect(snapshot.current.id != old && snapshot.past.first?.id == old)
    #expect(snapshot.past.first?.summaryTitle == "Completed title")
    await mutations.shutdown()
    await runtime.shutdown()
}

@Test(.actionCatalog) func memoryAndVisionHaveCanonicalIndependentRoleIdentities() throws {
    let memory = try AgentConfigurations.load(named: "Memory")
    let visionPerception = try AgentConfigurations.load(named: "VisionPerception")
    #expect(memory.agentID == .memory)
    let runtime = try MemoryAgent.runtimeCapabilities()
    #expect(memory.category == .cognition && memory.executionFeedback.isEmpty)
    #expect(runtime.actions.isEmpty && runtime.internalActions.isEmpty)
    #expect(runtime.tools.isEmpty)
    #expect(!runtime.internalTools.contains { $0.path == "History.readFull" })
    #expect(visionPerception.agentID == .visionPerception)
    #expect(
        try MemoryAgent(
            sessionID: UUID().uuidString,
            context: try AgentContextRepository(
                agent: AgentID(rawValue: "memory"), scope: UUID().uuidString, state: MemoryContextState())
        ).descriptor.name == "Memory")
    #expect(
        try VisionPerceptionAgent(
            sessionID: UUID().uuidString,
            context: try AgentContextRepository(
                agent: AgentID(rawValue: "visionPerception"), scope: UUID().uuidString,
                state: CameraRequestContext())
        ).descriptor.name == "VisionPerception")
    #expect(throws: AgentConfigurationError.identityMismatch) {
        try MemoryAgent(
            sessionID: UUID().uuidString, configuration: visionPerception,
            context: try AgentContextRepository(
                agent: AgentID(rawValue: "memory"), scope: UUID().uuidString, state: MemoryContextState())
        )
    }
    #expect(throws: AgentConfigurationError.identityMismatch) {
        try VisionPerceptionAgent(
            sessionID: UUID().uuidString, configuration: memory,
            context: try AgentContextRepository(
                agent: AgentID(rawValue: "visionPerception"), scope: UUID().uuidString,
                state: CameraRequestContext())
        )
    }
}

@Test(.actionCatalog) func memoryOverflowRetainsAcceptedOutputsAndFailsOnlyItsActor() async throws {
    let session = UUID().uuidString
    let memory = try MemoryAgent(
        sessionID: session,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "memory"), scope: UUID().uuidString, state: MemoryContextState())
    )
    let visionPerception = try VisionPerceptionAgent(
        sessionID: session,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "visionPerception"), scope: UUID().uuidString,
            state: CameraRequestContext())
    )
    try await memory.start()
    try await visionPerception.start()
    var accepted: [String] = []
    for _ in 0..<128 {
        let input = try MemoryHistoryIntent.refresh.input(sessionID: session)
        try await memory.receive(input)
        try await memory.receive(MemoryHistoryIntent.cancel(input.id).input(sessionID: session))
        accepted.append(contentsOf: [input.id, input.id])
    }
    await #expect(throws: CommunicationError.capacityExceeded) {
        try await memory.receive(MemoryHistoryIntent.refresh.input(sessionID: session))
    }
    #expect(await memory.status().lifecycle == .failed)
    #expect(await memory.status().processedInputs == 256)
    #expect(await visionPerception.status().lifecycle == .running)
    var retained: [String] = []
    for await envelope in memory.outputs {
        #expect(envelope.source == .memory)
        retained.append(envelope.inputID)
    }
    #expect(retained == accepted)
    await visionPerception.stop()
}

@Test(.actionCatalog) @MainActor func taskDialogueRemainsVisibleAndNewConversationPreservesItsEvidence() async throws {
    let session = UUID().uuidString
    let store = AssistantHistoryStore()
    let taskRecords = MemoryAgentTaskRepository()
    let mutations = HistoryMutationService(store: store, summarizeTitle: { _ in "Photos" })
    let runtime = try await intentRuntime(
        sessionID: session, store: store, mutations: mutations, taskRecords: taskRecords)
    let channel = try await runtime.actions.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "fixture", sessionID: session),
        credential: runtime.actions.registerOwner(runtime.assistant))
    let input = UUID().uuidString
    let round = try await channel.start(roundID: input)
    try await round.push(AgentTask.update(text: "拍照并等待保存")).wait()
    _ = try await round.end().results()
    #expect(taskRecords.active(agent: "assistant") != nil)
    let read = try await store.readCurrent()
    _ = try await store.begin(id: input, user: "帮我拍照", request: [], expecting: read.token, model: "fixture")
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "帮我拍照", requestJSON: "[]"),
        for: input)
    try await store.append("照片已拍摄，要保存吗？", to: input)
    try await store.finish(input, state: .completed)
    let state = ConversationHistoryState()
    state.present(try await HistoryPresentationAdapter.listPresentation(store), status: nil)
    #expect(state.archive?.current.turns.isEmpty == true && state.archive?.current.turnCount == 1)
    #expect(state.archive?.current.latestUser == "帮我拍照")
    let currentRecords = try HistoryPresentationAdapter.conversation((try await store.snapshot()).current)
    #expect(
        ConversationHistoryPresentation.turns(currentRecords)
            .count == 1)
    try await runtime.startNew()
    await mutations.waitForTitles()
    let archived = try #require(try await store.snapshot().past.first)
    #expect(archived.turns.first?.id == input)
    let cancelled = try #require(try taskRecords.history(agent: "assistant", before: nil, limit: 1).first)
    #expect(cancelled.status == .cancelled && cancelled.reason == "Conversation replaced")
    #expect(try await channel.read(AgentTask.States.list).isEmpty)
    let archivedRecords = try HistoryPresentationAdapter.conversation(try await store.conversation(archived.id))
    let archivedItems = ConversationHistoryPresentation.timeline(archivedRecords)
    #expect(archivedItems.count == 1)
    state.present(try await HistoryPresentationAdapter.listPresentation(store), status: nil)
    #expect(state.archive?.current.turns.isEmpty == true)
    #expect(state.archive?.past.first?.turns.isEmpty == true)
    #expect(try await store.conversation(archived.id).turns.first?.raw == "照片已拍摄，要保存吗？")
    try await channel.close()
    await mutations.shutdown()
    await runtime.shutdown()
}

@Test(.actionCatalog) @MainActor func historyReadQueryIsAdmittedByMemoryWithoutPresentationOrModel() async throws {
    let store = AssistantHistoryStore()
    let current = try await store.readCurrent()
    let reads = HistoryReadFixture { query in
        guard case .conversation(let id) = query else { throw CommunicationError.invalidPayload }
        return try await HistoryFullReadService(store: store).read(.conversation(id))
    }
    let session = UUID().uuidString
    let runtime = try await intentRuntime(
        sessionID: session,
        store: store, reads: reads)
    let state = runtime.history.state
    let result = try await runtime.query(.conversation(current.current.id))
    guard case .conversation(let value) = result else {
        Issue.record("Expected conversation")
        return
    }
    #expect(value.id == current.current.id)
    #expect(state.archive == nil)
    #expect(await runtime.controls.agent.status().processedInputs == 1)
    await runtime.shutdown()
}

@Test(.actionCatalog) func historyReadPrivatePortRejectsWrongScopeAndDuplicateCompletion() async throws {
    let port = try HistoryReadInvocation(input: .archives(10), requestID: "read", sessionID: "session")
    let call = NodeInvocation(id: "call", fixturePath: "History.readFull")
    let wrong = FunctionInvocation(
        tool: call, context: .init(source: "memory", sessionID: "stale-session", inputID: "read"), attachment: port)
    await #expect(throws: (any Error).self) { try await port.accept(wrong) }
    let actual = FunctionInvocation(
        tool: call, context: .init(source: "memory", sessionID: "session", inputID: "read"), attachment: port)
    try await port.accept(actual)
    await #expect(throws: (any Error).self) { try await port.accept(actual) }
    try await port.complete(.archives([]))
    await #expect(throws: (any Error).self) { try await port.complete(.archives([])) }
    guard case .archives(let value) = try await port.take() else {
        Issue.record("Expected typed archives")
        return
    }
    #expect(value.isEmpty)
    await #expect(throws: (any Error).self) { try await port.take() }
    await port.close()
    await #expect(throws: (any Error).self) { try await port.complete(.archives([])) }
}

@Test(.actionCatalog) @MainActor func historyReadCancellationJoinsActualReaderAndReleasesAdmission() async throws {
    let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let cancelled = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let release = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let reads = HistoryReadFixture { _ in
        try await withTaskCancellationHandler {
            entered.continuation.yield(())
            for await _ in release.stream { break }
            try Task.checkCancellation()
            return .archives([])
        } onCancel: {
            cancelled.continuation.yield(())
        }
    }
    let store = AssistantHistoryStore()
    let session = UUID().uuidString
    let runtime = try await intentRuntime(
        sessionID: session,
        store: store,
        reads: reads)
    let operation = Task { try await runtime.query(.archives(before: 20)) }
    for await _ in entered.stream { break }
    operation.cancel()
    for await _ in cancelled.stream { break }
    release.continuation.yield(())
    await #expect(throws: CancellationError.self) { try await operation.value }
    await runtime.shutdown()
}

private enum HistoryReadFixtureFailure: Error, Equatable { case unavailable }

@Test(.actionCatalog) @MainActor func historyReadFailurePreservesProducerAndDoesNotPresent() async throws {
    let reads = HistoryReadFixture { _ in throw HistoryReadFixtureFailure.unavailable }
    let session = UUID().uuidString
    let runtime = try await intentRuntime(
        sessionID: session,
        store: AssistantHistoryStore(),
        reads: reads)
    let state = runtime.history.state
    await #expect(throws: HistoryReadFixtureFailure.unavailable) { try await runtime.query(.archives(before: 10)) }
    #expect(state.archive == nil)
    await runtime.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func protectedHistoryReadsKeepFourWorkersAndJoinRootStop() async throws {
    let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(4))
    let hold = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let reads = HistoryReadFixture { _ in
        entered.continuation.yield(())
        for await _ in hold.stream { break }
        try Task.checkCancellation()
        return .archives([])
    }
    let store = AssistantHistoryStore()
    let runtime = try await intentRuntime(
        sessionID: "bounded-reads",
        store: store, reads: reads)
    try await runtime.prepareForInteraction()
    let agent = runtime.controls.agent
    let requests = (0..<4).map { _ in
        Task {
            try await agent.readHistory(.archives(10), context: ProcessingContext(sessionID: "bounded-reads"))
        }
    }
    var starts = entered.stream.makeAsyncIterator()
    for _ in 0..<4 { _ = try #require(await starts.next()) }
    await #expect(throws: CommunicationError.capacityExceeded) {
        try await agent.readHistory(.archives(10), context: ProcessingContext(sessionID: "bounded-reads"))
    }
    await #expect(throws: CommunicationError.scopeClosed) {
        try await agent.readHistory(.archives(10), context: ProcessingContext(sessionID: "wrong"))
    }
    await runtime.shutdown()
    for request in requests { await #expect(throws: CancellationError.self) { try await request.value } }
}

private actor UIHistoryCancellationGate {
    nonisolated let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    nonisolated let cancelled = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private var release: CheckedContinuation<Void, Never>?
    private(set) var readCount = 0
    func read(_ query: HistoryReadQuery) async throws -> HistoryReadResult {
        readCount += 1
        if readCount == 1 {
            await withTaskCancellationHandler {
                await withCheckedContinuation {
                    release = $0
                    entered.continuation.yield(())
                }
            } onCancel: {
                cancelled.continuation.yield(())
            }
            try Task.checkCancellation()
        }
        return .archives([])
    }
    func finishCleanup() {
        release?.resume()
        release = nil
    }
}
@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func cancellingAUIReadJoinsWorkAndKeepsTheAgentConsumerAvailable() async throws {
    let ui = UIContainer()
    try ui.start()
    let gate = UIHistoryCancellationGate()
    let runtime = try await intentRuntime(
        sessionID: "ui-read-cancel",
        store: AssistantHistoryStore(),
        reads: HistoryReadFixture { try await gate.read($0) }, uiHistory: ui.history)
    try await runtime.prepareForInteraction()
    let first = Task { try await ui.history.requests.submit(.archives(0)) }
    for await _ in gate.entered.stream { break }
    first.cancel()
    await #expect(throws: CancellationError.self) { try await first.value }
    for await _ in gate.cancelled.stream { break }
    let next = Task { try await ui.history.requests.submit(.archives(0)) }
    #expect(await gate.readCount == 1)
    await gate.finishCleanup()
    guard case .archives(let values) = try await next.value else {
        Issue.record("Expected typed result")
        return
    }
    #expect(values.isEmpty)
    #expect(await gate.readCount == 2)
    #expect(ui.history.requests.outstanding == 0)
    await runtime.shutdown()
    await ui.stop()
}

@Test(.actionCatalog) @MainActor func logClearingTravelsFromUIThroughMemoryAndActionsToSQLite() async throws {
    let database = try SQLiteRepositories.temporary()
    let records = try AssistantRecordStore(
        repository: database.assistantMessages,
        conversations: database.assistantConversations, logs: database.logs)
    let store = AssistantHistoryStore(records: records)
    var requestIDs: [String] = []
    for number in 1...2 {
        let input = "clear-input-\(number)"
        _ = try await store.begin(
            id: input, user: input, request: [], expecting: store.readCurrent().token, model: "fixture")
        try await store.beginModelRequest(.init(id: UUID().uuidString, input: input, requestJSON: "[]"), for: input)
        try await store.recordModelExchange(requestJSON: "{\"messages\":[]}", response: "[]", for: input, initial: true)
        try await store.append("reply-\(number)", to: input)
        try await store.finishModelRequest(input, reason: "stop")
        try await store.finish(input, state: .completed)
        requestIDs.append(
            try #require(try await store.readCurrent().current.turns.last?.modelRequests?.last?.messageID))
    }
    let ui = UIContainer()
    try ui.start()
    let session = UUID().uuidString
    let mutations = HistoryMutationService(store: store, summarizeTitle: { _ in "unused" })
    let runtime = try await intentRuntime(
        sessionID: session,
        store: store,
        mutations: mutations,
        reads: HistoryReadFixture { query in
            guard case .message(let id) = query else { throw CommunicationError.invalidPayload }
            return try await HistoryFullReadService(store: store).read(.message(id))
        }, uiHistory: ui.history)
    try await runtime.prepareForInteraction()
    _ = try await ui.history.requests.submit(.clearLogs(requestIDs[0]))
    guard case .conversation(let detail) = try await ui.history.requests.submit(.message(requestIDs[0])) else {
        Issue.record("Expected reloaded detail after clear")
        return
    }
    let display = try #require(ConversationHistoryPresentation.turns(detail).first)
    #expect(display.logsCleared == true && display.raw == "reply-1")
    #expect(try await database.logs.requestPayload(requestIDs[1], agent: "assistant") != nil)
    // Omitted optional parameter is the explicit whole-library command.
    _ = try await ui.history.requests.submit(.clearLogs(nil))
    #expect(try await database.logs.requestPayload(requestIDs[1], agent: "assistant") == nil)
    #expect(try database.storageStatistics().messages == 2)
    #expect(try database.storageStatistics().requests == 2)
    #expect(ui.history.requests.outstanding == 0)
    await runtime.shutdown()
    await ui.stop()
    await mutations.shutdown()
    try await database.shutdown()
}

@Test func assistantHistoryShowsTaskBoundariesWithoutReplacingRequests() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
    func history(_ db: SQLiteRepositories) throws -> AssistantHistoryStore {
        AssistantHistoryStore(
            records: try AssistantRecordStore(
                repository: db.assistantMessages,
                conversations: db.assistantConversations, logs: db.logs))
    }
    let db = try SQLiteRepositories(url: url)
    let store = try history(db)
    let session = "main"
    let tasks = db.agentTasks
    var first = ""
    let count = HistoryPaging.pageSize + 5
    for i in 0..<count {
        let input = "input-\(i)"
        let id = "round-\(i)"
        _ = try await store.admitUserInput(id: input, user: input, model: "fixture")
        var request = AssistantModelRequest(id: id, input: input, requestJSON: "[]")
        request.producerMetadata = ["sessionID": i == 3 ? "other" : session]
        try await store.beginModelRequest(request, for: input)
        if i == 1 {
            first = try tasks.update(agent: "assistant", text: "Plan", requestID: id)
            try tasks.update(agent: "writer", text: "Private", requestID: id)
        } else if i == 2 {
            try tasks.update(agent: "assistant", text: "Add details", requestID: id)
        } else if i == count - 5 {
            try tasks.end(agent: "assistant", id: first, outcome: .completed("Done"), requestID: id)
        } else if i == count - 4 {
            let task = try tasks.update(agent: "assistant", text: "Draft", requestID: id)
            try tasks.end(
                agent: "assistant", id: task, outcome: .cancelled("Withdrawn"), requestID: id)
        } else if i == count - 3 {
            let task = try tasks.update(agent: "assistant", text: "Retry", requestID: id)
            try tasks.end(agent: "assistant", id: task, outcome: .failed("Limit"), requestID: nil)
        }
        try await store.append("reply", to: input)
        try await store.finish(input, state: .completed)
    }
    let dialog = try await store.readCurrent().current.id
    try await db.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    let reads = HistoryFullReadService(store: try history(reopened), tasks: reopened.agentTasks)
    guard case .conversation(var page) = try await reads.read(.conversation(dialog)) else {
        Issue.record("Missing first page")
        return
    }
    let initial = ConversationHistoryPresentation.timeline(page)
    #expect(initial.count == HistoryPaging.pageSize)
    #expect(initial.flatMap(\.opening).map(\.requirements) == [["Plan", "Add details"]])
    #expect(initial.flatMap(\.closing).isEmpty)
    #expect(!initial[0].inTask && initial[1].inTask && initial[3].inTask && initial[4].inTask)
    let cursor = try #require(page.nextPosition)
    guard case .conversation(let next) = try await reads.read(.page(id: dialog, after: cursor)) else {
        Issue.record("Missing next page")
        return
    }
    try page.appendPage(next)
    let rows = try await ConversationHistoryPresentation.timelineOffMain(page)
    #expect(rows.map(\.id) == (0..<count).map { "round-\($0)" })
    #expect(rows.flatMap(\.opening).map(\.requirements) == [["Plan", "Add details"], ["Draft"], ["Retry"]])
    #expect(rows.flatMap(\.closing).map(\.status) == [.completed, .cancelled, .failed])
    #expect(rows.flatMap(\.closing).compactMap(\.result) == ["Done", "Withdrawn", "Limit"])
    #expect(rows[count - 4].opening.first?.id == rows[count - 4].closing.first?.id)
    #expect(rows[count - 3].inTask && !rows[count - 2].inTask && !rows[count - 1].inTask)
    try await reopened.shutdown()
}

@Test func assistantHistoryHighlightsOnlyAnchoredRunningTasks() async throws {
    let store = AssistantHistoryStore()
    let tasks: any AgentTaskRepository = MemoryAgentTaskRepository()
    let unanchored = try await tasks.update(agent: "assistant", text: "No dispatch", requestID: nil)
    try await tasks.end(agent: "assistant", id: unanchored, outcome: .cancelled("Stopped"), requestID: nil)
    for id in ["first", "next"] {
        _ = try await store.admitUserInput(id: id, user: "same text", model: "fixture")
        var request = AssistantModelRequest(id: id, input: "same text", requestJSON: "[]")
        if id == "first" { request.producerMetadata = ["sessionID": "old"] }
        try await store.beginModelRequest(request, for: id)
        try await store.append("reply", to: id)
        try await store.finish(id, state: .completed)
    }
    try await tasks.update(agent: "assistant", text: "In progress", requestID: "first")
    let reads = HistoryFullReadService(store: store, tasks: tasks)
    let dialog = try await store.readCurrent().current.id
    guard case .conversation(let page) = try await reads.read(.conversation(dialog)) else {
        Issue.record("Missing task history")
        return
    }
    let rows = ConversationHistoryPresentation.timeline(page)
    #expect(rows.flatMap(\.opening).map(\.status) == [.running])
    #expect(rows.map(\.inTask) == [true, true])
    #expect(rows.flatMap(\.closing).isEmpty)
}

@Test func sharedTaskChangesAnchorBothRolesAndKeepTerminalResults() async throws {
    let tasks: any AgentTaskRepository = MemoryAgentTaskRepository()
    let a = try await tasks.update(agent: "assistant", text: "Plan", requestID: "a1")
    let w = try await tasks.update(agent: "writer", text: "Draft", requestID: "w1")
    let revision = try await tasks.updateRecord(agent: "writer", text: "Revise", requestID: "w2")
    #expect(revision.id == w && revision.requirements == ["Draft", "Revise"])
    #expect(try tasks.active(agent: "assistant")?.id == a)
    await #expect(throws: RecordStorageError.conflict) {
        try await tasks.end(
            agent: "writer", id: a, outcome: .completed("Wrong owner"), requestID: "w3")
    }
    try await tasks.end(agent: "assistant", id: a, outcome: .cancelled("Withdrawn"), requestID: "a2")
    #expect(try tasks.active(agent: "writer")?.id == w)
    try await tasks.end(agent: "writer", id: w, outcome: .completed("Published"), requestID: "w4")
    await #expect(throws: RecordStorageError.conflict) {
        try await tasks.end(agent: "writer", id: w, outcome: .failed("Late cleanup"), requestID: nil)
    }
    #expect(try tasks.active(agent: "writer") == nil)
    let writer = try #require(try await tasks.boundaries(agent: "writer", requestIDs: ["w4"]).first)
    #expect(writer.startRequestID == "w1" && writer.endRequestID == "w4")
    #expect(writer.status == .completed && writer.summary == "Published" && writer.reason == nil)
    let assistant = try #require(try await tasks.boundaries(agent: "assistant", requestIDs: ["a1"]).first)
    #expect(assistant.status == .cancelled && assistant.reason == "Withdrawn" && assistant.endRequestID == "a2")
}
