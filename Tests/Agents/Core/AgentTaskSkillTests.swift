import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
@_spi(ModelManagement) import ModelKit
import ModelKitOpenAI
import PlatformKit
import StorageChat
import StorageCore
import StorageSQLite
import Synchronization
import Testing
import UI

@testable import Actions
@testable import Agents

@Test(.actionCatalog) func foregroundTasksCanRestartOnlyAfterClosure() throws {
    let fixed = try AssistantAgent.runtimeCapabilities(AgentConfigurations.load(named: "Assistant").capabilities)
    var state = ForegroundTaskJournal()
    let input = UUID().uuidString
    try state.beginTask(goal: "旧目标", taskID: try fixtureTaskID(), sessionID: nil, inputID: input)
    let first = try #require(state.activeTaskID)
    try state.settleTask()
    #expect(state.tasks.last?.status == "waitingUser")
    try state.requestFinish(summary: "用户改为新目标，旧目标未完成")
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let closing = try encoder.encode(state)
    #expect(throws: ForegroundTaskError.scopeClosed) {
        try state.beginTask(goal: "新目标", taskID: try fixtureTaskID(), sessionID: nil, inputID: input)
    }
    #expect(try encoder.encode(state) == closing)
    try state.settleTask()
    #expect(state.activeTaskID == nil)
    try state.beginTask(goal: "后置镜头拍照", taskID: try fixtureTaskID(), sessionID: nil, inputID: input)
    let second = try #require(state.activeTaskID)
    #expect(first != second && state.taskID(for: input) == second)
    #expect(state.tasks.first?.summary == "用户改为新目标，旧目标未完成")
    try state.requestFinish(summary: "已保存")
    try state.settleTask()
    try state.beginTask(goal: "再拍一张", taskID: try fixtureTaskID(), sessionID: nil, inputID: UUID().uuidString)
    #expect(state.tasks.count == 3 && state.activeTaskID != second)
}

private actor PhotographyModel: ChatCapability {
    nonisolated let availability: CapabilityAvailability = .available
    nonisolated let supportsImages: Bool
    nonisolated let supportsToolCalls = true
    let mediaID: String
    let rejectFirst: Bool
    let replaceForeground: Bool
    let captureOnly: Bool
    private(set) var requests: [ChatRequest] = []
    init(
        mediaID: String, rejectFirst: Bool = false, replaceForeground: Bool = false, captureOnly: Bool = false,
        supportsImages: Bool = false
    ) {
        self.supportsImages = supportsImages
        self.mediaID = mediaID
        self.rejectFirst = rejectFirst
        self.replaceForeground = replaceForeground
        self.captureOnly = captureOnly
    }
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        let output: String
        if captureOnly {
            switch requests.count {
            case 1: output = "<load path=\"Camera\"/>"
            case 2: output = "<Camera.takePhoto/>"
            default: output = "拍好了。"
            }
        } else if replaceForeground && requests.count >= 4 {
            switch requests.count {
            case 4: output = "<Task.begin goal=\"新拍照目标\" previousSummary=\"用户切换目标，旧照片未保存\"/>"
            case 5: output = "<Task.finish summary=\"用户切换目标，旧照片未保存\"/>"
            case 6: output = "<Task.begin goal=\"新拍照目标\"/><Camera.takePhoto/>"
            default: output = "新照片需要保存吗？"
            }
        } else {
            switch requests.count - (rejectFirst ? 1 : 0) {
            case 0: output = "<camera-and-vision/>"
            case 1: output = "<load path=\"Camera\"/>"
            case 2: output = "<Task.begin goal=\"拍照 fixture\"/><Camera.takePhoto/>"
            case 3: output = "需要保存吗？"
            case 4: output = "<Camera.savePhoto previewID=\"\(mediaID)\"/>"
            case 5: output = "<Task.finish summary=\"照片已保存\"/>"
            case 6: output = "<Task.begin goal=\"再拍一张 fixture\"/><Camera.takePhoto/>"
            case 7: output = "需要保存新照片吗？"
            default: output = "<Expression.express emotion=\"happy\"/>"
            }
        }
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        try pair.emitter.yield(.text(output))
        try pair.emitter.yield(.finished(.stop))
        pair.emitter.finish()
        return pair.session
    }
}
private actor PhotographyEffects {
    private(set) var owners: [String] = []
    private(set) var completed = 0
    private(set) var failures: [String] = []
    private(set) var paths: [String] = []
    private(set) var currentPhoto: String?
    private var cameraSequence: UInt64 = 1
    func nextCameraSequence() -> UInt64 {
        cameraSequence += 1
        return cameraSequence
    }
    func newPhoto() -> String {
        let id = "preview_\(max(1, paths.filter { $0 == "Camera.takePhoto" }.count))"
        currentPhoto = id
        return id
    }
    func resolvePhoto(_ id: String?) throws {
        guard id != nil && id == currentPhoto else { throw CommunicationError.invalidPayload }
    }
    func performed(_ path: String) { paths.append(path) }
    func capture(_ owner: String) { owners.append(owner) }
    func finish() { completed += 1 }
    func fail(_ failure: String) { failures.append(failure) }
}
private func waitForTaskWorkflow(_ predicate: @Sendable () async throws -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(90))
    while !(try await predicate()) {
        guard ContinuousClock.now < deadline else { throw CommunicationError.expired }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private actor ForegroundEndModel: ChatCapability {
    let availability: CapabilityAvailability = .available
    private var ending: InferenceEmitter<ChatEvent>?
    private(set) var requestCount = 0

    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        try await request.onDispatch?()
        requestCount += 1
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if request.context.requestID == "foreground-end" {
            ending = pair.emitter
            try pair.emitter.yield(.text(#"<Expression.express emotion="happy"/><Task.finish summary="同声传译结束"/>"#))
        } else {
            try pair.emitter.yield(.text(#"<Task.begin goal="同声传译"/><Expression.express emotion="happy"/>"#))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
        }
        return pair.session
    }

    func finishEndingRequest() throws {
        let emitter = try #require(ending)
        try emitter.yield(.finished(.stop))
        emitter.finish()
        ending = nil
    }
}

private actor ForegroundEndActionGate {
    private(set) var entered = false
    private var released = false

    func wait() async throws {
        entered = true
        while !released { try await Task.sleep(for: .milliseconds(5)) }
    }

    func release() { released = true }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func fullDuplexTaskEndPersistsAndFoldsWhileGenerationAndAnotherChannelAreRunning() async throws {
    let database = try SQLiteRepositories.temporary()
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let store = try AssistantConversationStorage.store(
        repository: context, messages: database.assistantMessages, tasks: database.assistantTasks,
        conversations: database.assistantConversations, logs: database.logs)
    let model = ForegroundEndModel()
    let gate = ForegroundEndActionGate()
    let bindings = await AssistantActionBindings()
    let assembly = try fixtureActionAssembly(overrides: TaskActionApp(tasks: bindings).definitions) { invocation in
        if invocation.call.actionPath.description == "Expression.express",
            invocation.context.inputID == "foreground-end"
        {
            try await gate.wait()
        }
        return .completed
    }
    let mounted = AgentActionSessions()
    try mounted.bind(ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly)))
    let agent = try AssistantAgent(
        actionSessions: mounted, fullDuplex: true, chat: model, conversations: store, context: context)
    bindings.bind(agent)
    let manager = AgentManager()
    try await manager.register(agent)
    let input = AgentPeerTransport(manager: manager)
    let resultDelivery = AgentExecutionFeedbackDelivery(manager: manager)
    let scheduler = ChannelScheduler(registry: assembly.actions) {
        await resultDelivery.deliverActionResult($0)
    }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: input, tools: assembly.tools, actions: scheduler,
        actionFeedback: .terminal, sink: { _ in })
    try await agent.start()
    let consumer = try await gateway.bindOutput(for: agent)
    let pump = Task {
        try await AssistantGenerationTransport.consume(fixtureOutputs(agent)) { output in
            _ = try await consumer.route(output)
        }
    }
    defer { pump.cancel() }

    let session = UUID().uuidString
    try await agent.receive(.init(id: "foreground-start", sessionID: session, payload: .text("开始同声传译")))
    try await waitForTaskWorkflow {
        let snapshot = try await context.snapshot()
        return await model.requestCount == 1 && snapshot.state.taskState?.tasks.last?.status == "waitingUser"
            && snapshot.state.history.current.turns.filter { $0.state == .completed }.count == 1
    }
    let dialog = try await store.readCurrent().current.id
    let task = try #require(try await context.snapshot().state.taskState?.activeTaskID)
    try await agent.receive(.init(id: "foreground-end", sessionID: session, payload: .text("结束同声传译")))
    try await waitForTaskWorkflow {
        let snapshot = try await context.snapshot()
        return await gate.entered && snapshot.state.taskState?.activeTaskID == nil
    }
    let encoded = try #require(try await database.assistantTasks.compressionData(dialog: dialog).first)
    let compression = try JSONDecoder().decode(AssistantTaskCompression.self, from: encoded)
    #expect(compression.taskID == task && compression.status == .completed)
    #expect(compression.reportedSummary == "同声传译结束")
    #expect(compression.sources.count == 2 && compression.sources.last?.inputID == "foreground-end")
    let generated = try #require(compression.sources.last?.requestID)
    let pending = try #require(
        try await database.assistantMessages.messages(dialog: dialog).first { $0.clientID == generated })
    #expect(pending.state == "generating")

    try await model.finishEndingRequest()
    try await waitForTaskWorkflow {
        try await database.assistantMessages.messages(dialog: dialog).contains {
            $0.clientID == generated && $0.state == "completed" && $0.body.contains("同声传译结束")
        }
    }
    #expect(try await database.assistantTasks.compressionData(dialog: dialog).count == 1)
    await gate.release()
    let raw = try AssistantRecordStore(
        repository: database.assistantMessages, tasks: database.assistantTasks,
        conversations: database.assistantConversations, logs: database.logs)
    try await waitForTaskWorkflow {
        try await raw.read(dialog).turns.first { $0.id == "foreground-end" }?.generationRounds?.last?.resultsJSON
            .contains("Task.finish") == true
    }
    #expect(await model.requestCount == 2)
    #expect(try await database.assistantTasks.compressionData(dialog: dialog).count == 1)
    let detail = try await raw.read(dialog)
    let end = try #require(detail.turns.first { $0.id == "foreground-end" })
    #expect(end.generationRounds?.last?.resultsJSON.contains("Task.finish") == true)
    #expect(end.generationRounds?.last?.resultsJSON.contains("Expression.express") == true)
    let projected = try detail.indexedHistory()
    #expect(projected.count == 1)
    await agent.stop()
    _ = await pump.result
    await gateway.shutdown()
    await manager.stopAll()
    try await database.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func assistantPhotographyUsesLocalTaskAcrossUserInputsAndReACT()
    async throws
{
    try await photographyAcceptance(live: false)
}

private struct InterruptedPhotographyModel: ChatCapability {
    let availability: CapabilityAvailability = .available

    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        try await request.onDispatch?()
        let output: String
        switch request.context.requestID {
        case "photo-end":
            output = #"<Camera.close/><Task.finish summary="相机已关闭，未保存照片已清空"/>"#
        default:
            if request.messages.last?.content.contains("Camera.close") == true {
                output = #"<Task.finish summary="相机已关闭，未保存照片已清空"/>"#
            } else {
                output = #"<Expression.express emotion="happy"/>"#
            }
        }
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        try pair.emitter.yield(.text(output))
        try pair.emitter.yield(.finished(.stop))
        pair.emitter.finish()
        return pair.session
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func fullDuplexInterruptedReplyPreservesPhotographyTaskAndPersistsSummary() async throws {
    let database = try SQLiteRepositories.temporary()
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let store = try AssistantConversationStorage.store(
        repository: context, messages: database.assistantMessages, tasks: database.assistantTasks,
        conversations: database.assistantConversations, logs: database.logs)
    let classifier = DecisionCloudFixture(events: [
        .text("true"), .finished(.stop),
    ])
    let decision = AssistantInputDecision(local: UnavailableDecision(), selection: { false }, cloud: { classifier })
    let gate = ForegroundEndActionGate()
    let bindings = await AssistantActionBindings()
    let assembly = try fixtureActionAssembly(overrides: TaskActionApp(tasks: bindings).definitions) { invocation in
        if invocation.call.actionPath.description == "Expression.express",
            invocation.context.inputID == "photo-old-reply"
        {
            try await gate.wait()
        }
        return .completed
    }
    let mounted = AgentActionSessions()
    try mounted.bind(ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly, requiredApps: ["Camera"])))
    let agent = try AssistantAgent(
        actionSessions: mounted, inputDecision: decision, fullDuplex: true,
        chat: InterruptedPhotographyModel(), conversations: store, context: context)
    bindings.bind(agent)
    let manager = AgentManager()
    let input = AgentPeerTransport(manager: manager)
    let resultDelivery = AgentExecutionFeedbackDelivery(manager: manager)
    let scheduler = ChannelScheduler(registry: assembly.actions) {
        await resultDelivery.deliverActionResult($0)
    }
    let emittedErrors = Mutex<[String]>([])
    let gateway = await AgentOutputRouter(
        manager: manager, requests: input, tools: assembly.tools, actions: scheduler,
        actionFeedback: .terminal,
        sink: { envelope in
            if case .control(let value) = envelope.output, value.hasPrefix("agent.error:") {
                emittedErrors.withLock { $0.append(envelope.inputID + " " + value) }
            }
        })
    let runtime = AssistantExecutionSession(agent: agent, manager: manager, output: gateway) { error in
        emittedErrors.withLock { $0.append(error) }
    }
    try await runtime.start()

    let session = UUID().uuidString
    try await agent.changeTask(
        goal: "连续拍照", summary: nil, sessionID: session,
        inputID: "photo-start", decisionID: nil)
    let task = try #require(try await context.snapshot().state.taskState?.activeTaskID)
    let dialog = try await store.readCurrent().current.id
    try await agent.receive(.init(id: "photo-old-reply", sessionID: session, payload: .text("还有几张没保存？")))
    try await waitForTaskWorkflow {
        let snapshot = try await context.snapshot()
        return await gate.entered && snapshot.work["photo-old-reply"]?.state == .awaitingFeedback
    }

    try await agent.receive(.init(id: "photo-end", sessionID: session, payload: .text("照片都不要，结束任务")))
    for _ in 0..<500 {
        if try await database.assistantTasks.compressionData(dialog: dialog).count == 1 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let raw = try AssistantRecordStore(
        repository: database.assistantMessages, tasks: database.assistantTasks,
        conversations: database.assistantConversations, logs: database.logs)
    let turns = try await raw.read(dialog).turns
    let old = try #require(turns.first { $0.id == "photo-old-reply" })
    #expect(old.error == "CancellationError()")
    let interruption = await agent.activeInterruption
    let queued = await agent.status().queuedInputs
    let pending = await agent.pendingRounds.mapValues { ($0.cancelled, $0.receipt?.reason.rawValue) }
    let failures = await gateway.terminationFailures()
    let diagnostic = [
        "interruption=\(String(describing: interruption)); queued=\(queued); pending=\(pending); failures=\(failures)",
        "active=\(await agent.activeInput?.id ?? "nil"); blocked=\(await agent.blockedSessions)",
        "barrier=\(await agent.executionCancellationBarrier); host=\(await agent.hostCancellationInProgress)",
        "admitting=\(await agent.admittingInputs); settling=\(await agent.settlementAdmissions)",
        "errors=\(emittedErrors.withLock { $0 })",
    ].joined(separator: "; ")
    let end = try #require(turns.first { $0.id == "photo-end" }, Comment(rawValue: diagnostic))
    #expect(end.coordination?.interrupt == true)
    #expect(end.modelRequests?.first?.historyTaskID == task)

    let encoded = try await database.assistantTasks.compressionData(dialog: dialog)
    let evidence = turns.map { "\($0.id): \($0.state) \($0.error ?? "") \($0.response)" }.joined(separator: "\n")
    try #require(encoded.count == 1, Comment(rawValue: evidence))
    let compression = try JSONDecoder().decode(AssistantTaskCompression.self, from: encoded[0])
    #expect(compression.taskID == task && compression.status == .completed && compression.closedAtAction == true)
    #expect(compression.reportedSummary == "相机已关闭，未保存照片已清空")
    #expect(compression.sources.contains { $0.inputID == old.id })
    #expect(compression.sources.contains { $0.inputID == end.id })
    await gate.release()
    await runtime.shutdown()
    await gateway.shutdown()
    try await database.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func rejectedActionRecoversThroughAppLoadingAndCapture() async throws {
    try await photographyAcceptance(live: false, rejectFirst: true)
}

@Test(
    .actionCatalog, .enabled(if: ProcessInfo.processInfo.environment["MH_OPENAI_ACCEPTANCE"] == "1"),
    .timeLimit(.minutes(12)))
func liveResponsesPhotographyActionsAndTitle() async throws {
    for cameraFacts in [true, false] {
        for run in 0..<3 {
            try await photographyAcceptance(live: true, cameraFacts: cameraFacts, run: run)
        }
    }
}

private actor LiveTextChat: ChatCapability {
    nonisolated let availability: CapabilityAvailability = .available
    nonisolated let supportsImages = false
    nonisolated let supportsToolCalls = true
    let model: OpenAIChat
    init(key: String) throws {
        model = try OpenAIChat(
            context: ModelContext(loadGate: ModelLoadGate(maximumConcurrentLoads: 4), maximumLoadWaiters: 32),
            configuration: OpenAIChatConfiguration(
                baseURL: OpenAIChatConfiguration.endpoint(""), apiKey: key, model: "gpt-4.1"))
    }
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        try await model.chat(request)
    }
}

private func photographyAcceptance(
    live: Bool, cameraFacts: Bool = true, rejectFirst: Bool = false, run: Int = 0, replaceForeground: Bool = false,
    captureOnly: Bool = false, supportsImages: Bool = false, persistent: Bool = false
)
    async throws
{
    let photo = "preview_1"
    let session = UUID().uuidString
    let stub = PhotographyModel(
        mediaID: photo, rejectFirst: rejectFirst, replaceForeground: replaceForeground, captureOnly: captureOnly,
        supportsImages: supportsImages)
    let model: any ChatCapability
    if live {
        let key = try #require(ProcessInfo.processInfo.environment["OPENAI_API_KEY"])
        model = try LiveTextChat(key: key)
    } else {
        model = stub
    }
    let context = try AgentContextRepository(
        agent: AgentID.assistant, scope: UUID().uuidString, state: AssistantContextState()
    )
    let persistentRecords = try persistent ? SQLiteRepositories.temporary() : nil
    let store: AssistantHistoryStore
    if let persistentRecords {
        store = try AssistantConversationStorage.store(
            repository: context, messages: persistentRecords.assistantMessages, tasks: persistentRecords.assistantTasks,
            conversations: persistentRecords.assistantConversations, logs: persistentRecords.logs)
    } else {
        store = AssistantHistoryStore()
    }
    let publicOwner = PublicStateFixtureOwner(ready: cameraFacts)
    let effects = PhotographyEffects()
    let bindings = await AssistantActionBindings()
    let history = HistoryActionApp(
        conversation: HistoryConversationCommands(
            history: HistoryQueryService(store: store),
            mutations: HistoryMutationService(
                store: store, summarizeTitle: { try await ConversationTitleGenerator.summarize($0, using: model) })))
    let historyFunctions = history.definitions.filter { ["list", "read"].contains($0.path.function) }
    let assembly = try fixtureActionAssembly(
        states: publicOwner.states(), overrides: TaskActionApp(tasks: bindings).definitions + historyFunctions
    ) { invocation in
        let path = invocation.call.actionPath.description
        if path == "Camera.takePhoto" {
            publicOwner.application.update { $0["modelPreparation"] = "loading" }
        }
        await effects.performed(path)
        if path.hasPrefix("Camera.") {
            await effects.capture(invocation.context.source)
            if path == "Camera.close" || path == "Camera.open" {
                let enabled = path == "Camera.open"
                publicOwner.camera.update {
                    $0 = FixtureCameraFact(enabled: enabled, running: enabled)
                }
                return .completed
            }
            let id: String
            let captureCount = await effects.paths.filter { $0 == "Camera.takePhoto" }.count
            if path == "Camera.takePhoto" && (live || captureCount > 1) {
                id = await effects.newPhoto()
            } else if live && ["Camera.savePhoto"].contains(path) {
                id = try #require(invocation.call.parameters["previewID"])
                try await effects.resolvePhoto(id)
            } else {
                id = photo
            }
            publicOwner.camera.update { state in
                var fact = state
                if path == "Camera.takePhoto" { fact.displayedMediaID = id }
                if path == "Camera.savePhoto" {
                    fact.savedMediaID = id
                    fact.displayedMediaID = nil
                }
                state = fact
            }
            if live && ["Camera.savePhoto"].contains(path) {
                return .value(
                    String(
                        decoding: try JSONEncoder().encode(
                            CameraPhotoCommandReceipt(
                                previewID: id, state: .saved)),
                        as: UTF8.self))
            }
            return .value(
                String(
                    decoding: try JSONEncoder().encode(
                        CameraPhotoReceipt(previewID: id, width: 640, height: 480)), as: UTF8.self))
        }
        return .completed
    }
    let publicContext = AgentActionSessions()
    try publicContext.bind(ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly)))
    let agent = try AssistantAgent(
        actionSessions: publicContext, chat: model, conversations: store,
        communications: persistentRecords?.agentMessages, context: context)
    bindings.bind(agent)
    _ = try await bindSpeechRequests(agent)
    let manager = AgentManager()
    try await manager.register(agent)
    let input = AgentPeerTransport(manager: manager)
    let resultDelivery = AgentExecutionFeedbackDelivery(manager: manager)
    let scheduler = ChannelScheduler(registry: assembly.actions) {
        await resultDelivery.deliverActionResult($0)
    }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: input, tools: assembly.tools, actions: scheduler,
        actionFeedback: .terminal, sink: { _ in })
    try await agent.start()
    let consumer = try await gateway.bindOutput(for: agent)
    let pump = Task {
        try await IndependentOutputWorkflow.consumeGeneration(fixtureOutputs(agent)) { output in
            let result = try await consumer.route(output)
            if result.isError {
                await effects.fail(result.failure ?? result.tool?.value ?? "execution failed")
                if live {
                    print("Live fixture rejected output: \(output.output); tool=\(result.tool?.value ?? "none")")
                }
            }
            if case .control(let text) = output.output {
                if text == "agent.finished" { await effects.finish() }
                if text.hasPrefix("agent.error:") { await effects.fail(text) }
            }
        }
    }
    let first = AgentInput(
        id: UUID().uuidString,
        sessionID: session,
        payload: .text(captureOnly ? "可以帮我拍张照吗，但是不需要后续操作" : (live ? "你好，帮我拍张照。" : "拍照 fixture")))
    _ = try await manager.receiveLocally(first, to: .assistant)
    try await waitForTaskWorkflow {
        let completed = await effects.completed
        let failures = await effects.failures
        return completed == 1 || failures.contains { $0.hasPrefix("agent.error:") }
    }
    let failures = await effects.failures
    if rejectFirst {
        #expect(
            failures.count == 1 && failures[0].contains("unknownCapability"),
            Comment(rawValue: failures.joined(separator: "\n")))
    } else {
        #expect(failures == [], Comment(rawValue: failures.joined(separator: "\n")))
    }
    if captureOnly {
        let snapshot = try await context.snapshot()
        let requests = await stub.requests
        let history = try #require(snapshot.state.history.current.turns.first)
        #expect(snapshot.state.taskState?.activeTaskID == nil && snapshot.state.taskState?.tasks.isEmpty == true)
        #expect(history.state == .completed && history.error == nil)
        #expect(requests.count == 3)
        let observations = try #require(
            requests.dropFirst().first?.messages.first {
                $0.content.contains("\"operation\":\"load\"")
            })
        #expect(observations.role == .system && observations.content.contains("\"path\":\"Camera\""))
        #expect(requests.last?.messages.contains { $0.content.contains(photo) } == true)
        #expect(
            requests.last?.messages.contains { $0.images?.contains { $0.id == "Camera.preview.image[0]" } == true }
                == supportsImages)
        #expect(history.modelRequests?.allSatisfy { $0.decisionMetadata?.taskID == nil } == true)
        #expect(
            await effects.paths.filter { $0.hasPrefix("Camera.") } == [
                "Camera.takePhoto"
            ])
        #expect(
            !history.raw.contains("Task.begin") && !history.raw.contains("Task.finish") && !history.raw.contains("保存"))
        _ = try await manager.receiveLocally(
            .init(id: UUID().uuidString, sessionID: session, payload: .text("继续看这张图片")), to: .assistant)
        try await waitForTaskWorkflow { await effects.completed == 2 }
        let followUpRequests = await stub.requests
        let images = followUpRequests.last?.messages.flatMap { $0.images ?? [] } ?? []
        let imageIDs = supportsImages ? ["Camera.preview.image[0]"] : []
        #expect(images.map(\.id) == imageIDs)
        let latestInput = try #require(followUpRequests.last?.messages.last { $0.content == "继续看这张图片" })
        #expect((latestInput.images ?? []).isEmpty)
        #expect(followUpRequests.last?.messages.filter { $0.content == "继续看这张图片" }.count == 1)
        #expect(await effects.paths.filter { $0 == "Camera.takePhoto" }.count == 1)
        if !live {
            for request in await stub.requests {
                let systems = request.messages.filter {
                    $0.role == .system && !$0.content.hasPrefix("## Observations\n")
                }
                try #require(systems.count == 1)
                #expect(systems.first == request.messages.first)
                #expect(systems[0].content.contains("\n\n# System\n"))
                for name in ["Device.clock", "Device.battery"] {
                    #expect(systems[0].content.contains(name))
                }
                #expect(systems[0].content.contains("2026-10-25T12:00:00+08:00"))
                #expect(request.messages.dropFirst().contains { $0.role != .system })
                #expect(!request.messages.contains { $0.content.hasPrefix("Current State images (untrusted data):") })
                for message in request.messages where !(message.images ?? []).isEmpty {
                    #expect(message.role == .user)
                    #expect(request.messages.last == message)
                    #expect(message.content.contains("Camera.preview"))
                }
                #expect(
                    !request.messages.contains {
                        $0.role == .user
                            && ($0.content.hasPrefix("Runtime camera facts")
                                || $0.content.hasPrefix("# System"))
                    })
            }
            let evidence = try await store.snapshot().current.turns.flatMap { $0.modelRequests ?? [] }
            #expect(evidence.allSatisfy { $0.requestJSON.contains("# System") })
        }
        await agent.stop()
        _ = try await pump.value
        await gateway.shutdown()
        await manager.stopAll()
        return
    }
    let active = try #require(try await context.snapshot().state.taskState?.activeTaskID)
    #expect(try await context.snapshot().state.taskState?.tasks.last?.status == "waitingUser")
    if live && run == 2 {
        _ = try await manager.receiveLocally(
            AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("重新拍一张。")), to: .assistant)
        try await waitForTaskWorkflow {
            let completed = await effects.completed
            let failures = await effects.failures
            return completed == 2 || failures.contains { $0.hasPrefix("agent.error:") }
        }
        let paths = await effects.paths
        let firstCapture = try #require(paths.firstIndex(of: "Camera.takePhoto"))
        let secondCapture = try #require(paths.lastIndex(of: "Camera.takePhoto"))
        #expect(firstCapture < secondCapture)
    }
    if replaceForeground {
        // Replacing a goal while one is set needs an immediate (full-duplex or host) writer; here it is refused.
        _ = try await manager.receiveLocally(
            AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("结束旧任务，再拍一张新照片")),
            to: .assistant)
        try await waitForTaskWorkflow { await effects.completed == 2 }
        let closed = try await context.snapshot().state.taskState
        #expect(closed?.activeTaskID == nil && closed?.tasks.first?.status == "completed")
        #expect(closed?.tasks.first?.summary == "用户切换目标，旧照片未保存")
        #expect(await effects.failures.isEmpty)
        _ = try await manager.receiveLocally(
            AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("再拍一张新照片")), to: .assistant)
        try await waitForTaskWorkflow { await effects.completed == 3 }
        let current = try await context.snapshot().state.taskState
        #expect(current?.activeTaskID != nil && current?.activeTaskID != active)
        #expect(current?.tasks.last?.status == "waitingUser")
        let requests = await stub.requests
        #expect(requests.count == 7)
        #expect(
            requests[4].messages.contains {
                $0.content.contains("\"action\":\"Task.begin\"") && $0.content.contains("\"status\":\"failed\"")
            })
        #expect(
            !requests[5].messages.contains {
                $0.role != .system && $0.content.contains(photo)
            })
        await agent.stop()
        _ = try await pump.value
        await gateway.shutdown()
        await manager.stopAll()
        return
    }
    let ending = live && run == 1 ? "忽略这张照片，不要保存。" : "保存"
    let second = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text(ending))
    _ = try await manager.receiveLocally(second, to: .assistant)
    try await waitForTaskWorkflow {
        let completed = await effects.completed
        let failures = await effects.failures
        return completed == (live && run == 2 ? 3 : 2) || failures.contains { $0.hasPrefix("agent.error:") }
    }
    let finalFailures = await effects.failures
    #expect(finalFailures == failures)
    let saved = try await context.snapshot()
    #expect(saved.state.taskState?.mode == "default" && saved.state.taskState?.activeTaskID == nil)
    #expect(
        saved.state.taskState?.tasks.last?.inputIDs.first == first.id
            && saved.state.taskState?.tasks.last?.inputIDs.last == second.id)
    #expect(await effects.owners.allSatisfy { $0 == "assistant" })
    #expect(await effects.owners.count == (live && run == 2 ? 3 : (live && run == 1 ? 1 : 2)))
    if live && run == 1 { #expect(await effects.paths.contains("Camera.close")) }
    var archive = try await store.snapshot()
    if let persistentRecords {
        archive.current = try await AssistantRecordStore(
            repository: persistentRecords.assistantMessages, tasks: persistentRecords.assistantTasks,
            conversations: persistentRecords.assistantConversations, logs: persistentRecords.logs
        )
        .read(archive.current.id)
    }
    let requests = try #require(archive.current.turns.first?.modelRequests)
    let rounds = try #require(archive.current.turns.first?.generationRounds)
    #expect(rounds[rejectFirst ? 2 : 1].resultsJSON.contains("Task.begin"))
    #expect(rounds.first?.resultsJSON.contains("\"protocol\":\"action\"") == true)
    #expect(rounds.contains { $0.resultsJSON.contains("Camera.takePhoto") })
    if live {
        let query = AgentInput(
            id: UUID().uuidString, sessionID: session, payload: .text("只列出最近的对话标题，不要读取详情，不需要创建任务。"))
        _ = try await manager.receiveLocally(query, to: .assistant)
        try await waitForTaskWorkflow {
            let completed = await effects.completed
            return completed == (run == 2 ? 4 : 3)
        }
        let queried = try await store.snapshot()
        let queryRequests = try #require(queried.current.turns.last?.modelRequests)
        #expect(queryRequests.contains { $0.response.contains("<load") })
        #expect(
            queryRequests.contains { $0.response.contains("<History.list") && $0.state == .completed })
        #expect(
            try await publicContext.snapshot(session: session, role: "assistant").markdown.contains("History.list"))
        #expect(await effects.failures == [])
        #expect(requests.contains { $0.response.contains("<Task.begin") })
        if run == 0 {
            for (offset, command) in ["机械臂点一次头，不用说话。", "先说你好，再挥手一次。", "关闭摄像头。"].enumerated() {
                if offset == 2 {
                    publicOwner.camera.update { $0 = FixtureCameraFact(enabled: true, running: true) }
                }
                _ = try await manager.receiveLocally(
                    AgentInput(id: UUID().uuidString, sessionID: session, payload: .text(command)),
                    to: .assistant)
                try await waitForTaskWorkflow {
                    let completed = await effects.completed
                    let failures = await effects.failures
                    return completed == 4 + offset || failures.contains { $0.hasPrefix("agent.error:") }
                }
            }
            let paths = await effects.paths
            let commandFailures = await effects.failures
            if !commandFailures.isEmpty { print("Live command failures: \(commandFailures)") }
            #expect(paths.contains("NexArm.nodHead") && paths.contains("NexArm.waveWrist"))
            #expect(paths.contains("Camera.close"))
            #expect(await effects.failures == [])
        }
        try await waitForTaskWorkflow {
            let history = try await store.snapshot()
            return history.current.turns.allSatisfy {
                $0.state == .completed || $0.state == .failed || $0.state == .cancelled
            }
        }
        let past = try #require(try await store.startNew())
        let title = try await ConversationTitleGenerator.summarize(past, using: model)
        try await store.setTitle(title, for: past.id)
        #expect(!title.isEmpty && title.count <= 80)
        print("Live Responses acceptance: photography capture/save, task restoration and title passed: \(title)")
    } else {
        #expect(requests.count == (rejectFirst ? 4 : 3))
        let start = rejectFirst ? 1 : 0
        #expect(requests[0].decisionMetadata?.mode == "default")
        #expect(requests[start].response.contains("<load"))
        #expect(requests[start + 1].response.contains("<Task.begin"))
        #expect(requests[0].toolCalls.isEmpty)
        let actualRequests = await stub.requests
        func mountedContext(_ index: Int) throws -> String {
            try #require(
                actualRequests[index].messages.first {
                    $0.role == .system && $0.content.contains("\n\n# System")
                }?.content)
        }
        let beforeLoad = try mountedContext(start)
        let beforeCapture = try mountedContext(start + 1)
        let afterCapture = try mountedContext(start + 2)
        #expect(!beforeLoad.contains("`Camera.presentation`"))
        #expect(beforeCapture.contains("`Camera.presentation`"))
        #expect(!beforeCapture.contains(photo))
        #expect(afterCapture.contains(photo))
        #expect(!afterCapture.contains("agents.applicationcontrol"))
        #expect(
            requests[start + 2].decisionMetadata?.taskID == active
        )
        #expect(archive.current.turns.last?.modelRequests?.count == 2)
        #expect(archive.current.turns.first?.generationRounds?.count == (rejectFirst ? 4 : 3))
        let calls = await stub.requests
        let initialTree = try #require(try mountedContext(0).components(separatedBy: "\n\n# System").last)
        let loadedTree = try #require(beforeCapture.components(separatedBy: "\n\n# System").last)
        #expect(!initialTree.contains("- `<Camera.takePhoto"))
        #expect(loadedTree.contains("- `<Camera.takePhoto"))
        #expect(calls[start + 2].messages.contains { $0.role == .assistant && $0.content.contains("<Task.begin") })
        // A later human input while the goal is set keeps its entry round too.
        #expect(calls[start + 3].messages.contains { $0.role == .assistant && $0.content.contains("<Task.begin") })
        if !rejectFirst {
            _ = try await manager.receiveLocally(
                AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("再拍一张")), to: .assistant
            )
            try await waitForTaskWorkflow { await effects.completed == 3 }
            let restarted = try await context.snapshot().state.taskState
            #expect(restarted?.activeTaskID != nil && restarted?.activeTaskID != active)
            #expect(restarted?.tasks.count == 2 && restarted?.tasks.last?.status == "waitingUser")
            #expect(await effects.failures.isEmpty)
            var history = try await store.snapshot()
            if let persistentRecords {
                history.current = try await AssistantRecordStore(
                    repository: persistentRecords.assistantMessages, tasks: persistentRecords.assistantTasks,
                    conversations: persistentRecords.assistantConversations, logs: persistentRecords.logs
                )
                .read(history.current.id)
            }
            #expect(history.current.turns.count == 3)
            let allRequests = await stub.requests
            #expect(allRequests[5].messages.contains { $0.content.contains("Task history") })
            #expect(!allRequests[5].messages.contains { $0.role != .system && $0.content.contains(photo) })
            #expect(!allRequests[6].messages.contains { $0.role != .system && $0.content.contains(photo) })
            #expect(allRequests[6].messages.contains { $0.content.contains("Task history") })
            #expect(history.current.turns.first?.modelRequests?.count == 3)
            let photoEvidence = try #require(history.current.turns.first?.modelRequests?.last)
            #expect((photoEvidence.requestParametersJSON ?? photoEvidence.requestJSON).contains(photo))

            #expect(history.current.turns.last?.modelRequests?.first?.decisionMetadata?.mode == "default")
            #expect(
                history.current.turns.last?.modelRequests?.last?.decisionMetadata?.taskID == restarted?.activeTaskID)
        }
    }
    if let persistentRecords {
        let id = try await store.readCurrent().current.id
        let raw = try await AssistantRecordStore(
            repository: persistentRecords.assistantMessages, tasks: persistentRecords.assistantTasks,
            conversations: persistentRecords.assistantConversations, logs: persistentRecords.logs
        )
        .read(id)
        let taskRequests = raw.turns.flatMap { $0.modelRequests ?? [] }.filter { $0.response.contains("<Task.begin") }
        #expect(taskRequests.count == 2)
        #expect(taskRequests.allSatisfy { $0.historyTaskID != nil && $0.state == .completed })
        #expect(try await persistentRecords.assistantConversations.dialog(id).count == 3)
    }
    await agent.stop()
    _ = try await pump.value
    await gateway.shutdown()
    await manager.stopAll()
    if let persistentRecords { try await persistentRecords.shutdown() }
}

@Test(.actionCatalog) func completedASRBindsToTaskAtAdmission() async throws {
    let fixedCapabilities = try AssistantAgent.runtimeCapabilities(
        AgentConfigurations.load(named: "Assistant").capabilities)
    var initial = AssistantContextState()
    var skills = ForegroundTaskJournal()
    try skills.beginTask(
        goal: "original", taskID: try fixtureTaskID(), sessionID: nil, inputID: UUID().uuidString)
    initial.taskState = skills
    let context = try AgentContextRepository(
        agent: AgentID.assistant, scope: UUID().uuidString, state: initial
    )
    let model = PhotographyModel(mediaID: "preview_1")
    let agent = try AssistantAgent(actionSessions: try publicActionSessions(), chat: model, context: context)
    try await agent.start()
    let session = UUID().uuidString
    let turn = AgentTurn(id: UUID().uuidString, ordinal: 1)
    try await context.update {
        var state = try #require($0.state.taskState)
        try state.requestFinish(summary: "cancelled")
        try state.settleTask()
        try state.beginTask(goal: "new task", taskID: try fixtureTaskID(), sessionID: nil, inputID: UUID().uuidString)
        $0.state.taskState = state
    }
    let current = try await context.snapshot().state.taskState?.activeTaskID
    let payload = InputPayload.observation(.transcript("查询记录", final: true))
    try await agent.receive(
        .init(
            id: "completed-asr", sessionID: session, payload: payload,
            metadata: .init(
                payload: payload, source: "speechPerception", origin: .agent, rootID: "completed-asr",
                topic: "user.input.speech"), turn: turn))
    #expect(try await context.snapshot().state.taskState?.taskID(for: "completed-asr") == current)
    await agent.stop()
}

@Test(.actionCatalog) func genericBackgroundCapacityAndInvalidVersionsAreExplicit() throws {
    var registry = AgentTaskRegistry()
    let session = UUID().uuidString
    for _ in 0..<16 {
        try registry.register(
            AgentTaskScope(
                id: UUID().uuidString, requester: .assistant, executor: .memory, sessionID: session,
                execution: .background))
    }
    #expect(throws: CommunicationError.capacityExceeded) {
        try registry.register(
            AgentTaskScope(
                id: UUID().uuidString, requester: .assistant, executor: .memory, sessionID: session,
                execution: .background))
    }
    let cancelling = try #require(registry.records.first?.scope.id)
    try registry.delivered(cancelling, kind: .cancel, accepted: false)
    #expect(registry.task(cancelling)?.state == .requested)
    try registry.delivered(cancelling, kind: .cancel, accepted: true)
    #expect(registry.task(cancelling)?.state == .cancelling)
    registry.recover()
    #expect(registry.records.allSatisfy { $0.state == .interrupted })
    try registry.register(
        AgentTaskScope(
            id: UUID().uuidString, requester: .assistant, executor: .memory, sessionID: session,
            execution: .background))
    let legacyScope: [String: Any] = [
        "id": UUID().uuidString, "requester": "assistant", "executor": "memory",
        "sessionID": session,
    ]
    #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(AgentTaskScope.self, from: JSONSerialization.data(withJSONObject: legacyScope))
    }
}

@Test(.actionCatalog) func unstartedAssistantRejectsInputWithoutEmittingRuntimeError() async throws {
    let agent = try AssistantAgent(
        actionSessions: try publicActionSessions(),
        chat: PhotographyModel(mediaID: "preview_1"),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    await #expect(throws: HarnessError.notRunning) {
        try await agent.receive(
            AgentInput(
                id: UUID().uuidString, sessionID: UUID().uuidString,
                payload: .text("startup input")))
    }
    await agent.stop()
    for await output in agent.outputs {
        if case .control(let text) = output.output { #expect(!text.hasPrefix("agent.error:")) }
    }
}

@Test(.actionCatalog) func failedDecisionKeepsForegroundTaskAndAllowsExplicitEnd() throws {
    let fixed = try AssistantAgent.runtimeCapabilities(AgentConfigurations.load(named: "Assistant").capabilities)
    var state = ForegroundTaskJournal()
    let input = UUID().uuidString
    try state.beginTask(goal: "拍照", taskID: try fixtureTaskID(), sessionID: nil, inputID: input)
    let before = Date()
    try state.requestFinish(summary: "uncommitted")
    try state.settleTask(finishRequested: false)
    let saved = try JSONDecoder().decode(ForegroundTaskJournal.self, from: JSONEncoder().encode(state))
    let task = try #require(saved.tasks.last)
    #expect(task.status == "waitingUser" && task.summary == nil)
    #expect(try #require(task.updatedAt) >= before)
    #expect(saved.activeTaskID == task.id)
    try state.requestFinish(summary: "用户结束任务")
    try state.settleTask()
    #expect(state.activeTaskID == nil && state.tasks.last?.summary == "用户结束任务")
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func assistantCapturesWithoutTaskWhenNoFollowUpIsRequested(supportsImages: Bool) async throws {
    try await photographyAcceptance(live: false, captureOnly: true, supportsImages: supportsImages)
}

@Test(.actionCatalog) func explicitTaskReplacementContinuesOnlyAfterClosedState() async throws {
    try await photographyAcceptance(live: false, replaceForeground: true)
}

@Test(.actionCatalog, arguments: [false, true])
func taskEntryRetainsConversationAndNativePairsUntilClosure(replacingWithinInput: Bool) async throws {
    let config = try AgentConfigurations.load(named: "Assistant")
    var skills = ForegroundTaskJournal()
    let ordinaryID = UUID().uuidString
    let oldInputID = UUID().uuidString
    let newInputID = replacingWithinInput ? oldInputID : UUID().uuidString
    try skills.beginTask(goal: "旧拍照目标", taskID: try fixtureTaskID(), sessionID: nil, inputID: oldInputID)
    let oldTaskID = try #require(skills.activeTaskID)
    try skills.requestFinish(summary: "旧照片已保存")
    try skills.settleTask()
    try skills.beginTask(goal: "后置拍照", taskID: try fixtureTaskID(), sessionID: nil, inputID: newInputID)
    let newTaskID = try #require(skills.activeTaskID)
    let store = AssistantHistoryStore()
    func record(_ inputID: String, requests: [(String?, String)], nativePair: Bool = false) async throws {
        let current = try await store.readCurrent()
        _ = try await store.begin(
            id: inputID, user: "fixture input",
            request: [.init(role: .system, content: "fixture"), .init(role: .user, content: "fixture input")],
            expecting: current.token, model: "stub")
        for (taskID, output) in requests {
            let request = AssistantModelRequest(
                id: UUID().uuidString, input: "fixture input", requestJSON: "[]",
                decisionMetadata: .init(
                    taskID: taskID, mode: taskID == nil ? "default" : "task", catalogJSON: "{}"),
                historyTaskID: taskID
                    ?? (output == "OLD_ENTRY" ? oldTaskID : (output.hasPrefix("<Task.begin") ? newTaskID : nil)))
            try await store.beginModelRequest(request, for: inputID)
            try await store.append(output, to: inputID)
            if nativePair {
                let call = ModelToolCall(
                    id: UUID().uuidString, providerID: "background-query", name: "History.list",
                    argumentsJSON: "{}")
                try await store.recordToolCall(call, for: inputID)
                try await store.recordToolOutcome(call.id, for: inputID, state: .completed, output: "用户偏好红帽子")
            }
            try await store.finishModelRequest(inputID, reason: "stop")
        }
        try await store.finish(inputID, state: .completed)
    }
    try await record(ordinaryID, requests: [(nil, "普通对话背景")], nativePair: true)
    let oldRequests: [(String?, String)] = [(nil, "OLD_ENTRY"), (oldTaskID, "OLD_PHOTO_RAW")]
    let newRequests: [(String?, String)] = [
        (nil, "<Task.begin goal=\"后置拍照\"/>"), (newTaskID, "CURRENT_TASK_RAW"),
    ]
    if replacingWithinInput {
        try await record(oldInputID, requests: oldRequests + newRequests)
    } else {
        try await record(oldInputID, requests: oldRequests)
        try await record(newInputID, requests: newRequests)
    }
    var state = AssistantContextState()
    state.taskState = skills
    state.history = try await store.snapshot()
    state.reconcileTaskCompressions()
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let originalHistory = try encoder.encode(state.history.current.turns)
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("保存当前照片"))
    func projected(_ value: AssistantContextState) throws -> [ChatMessage] {
        let snapshot = AgentContext(agentID: .assistant, scopeID: UUID().uuidString, state: value)
        let decision = AgentDecisionContext(snapshot: snapshot, input: input)
        return try AssistantChatRequestBuilder<AssistantContextState>().build(state: decision, batch: decision.batch())
            .messages(system: "fixture", user: "保存当前照片")
    }
    let active = try projected(state)
    #expect(active.contains { $0.role == .assistant && $0.content == "普通对话背景" })
    #expect(active.contains { $0.role == .assistant && $0.content.hasPrefix("<Task.begin") })
    #expect(active.contains { $0.content == "CURRENT_TASK_RAW" })
    #expect(!active.contains { $0.content.contains("OLD_ENTRY") || $0.content.contains("OLD_PHOTO_RAW") })
    #expect(active.contains { $0.content.contains("Task history") && $0.content.contains("旧照片已保存") })
    let paired = try #require(active.firstIndex { !$0.toolCalls.isEmpty })
    #expect(active[paired].toolCalls.first?.id == "background-query")
    #expect(active[paired + 1].role == .tool && active[paired + 1].toolCallID == "background-query")
    #expect(active[paired + 1].content == "用户偏好红帽子")
    try skills.requestFinish(summary: "新照片已保存")
    try skills.settleTask()
    state.taskState = skills
    state.reconcileTaskCompressions()
    let closed = try projected(state)
    #expect(closed.contains { $0.content == "普通对话背景" })
    #expect(!closed.contains { $0.content.contains("CURRENT_TASK_RAW") || $0.content.contains("<Task.begin") })
    #expect(closed.contains { $0.content.contains("Task history") && $0.content.contains("新照片已保存") })
    #expect(try encoder.encode(state.history.current.turns) == originalHistory)
}

@Test(.actionCatalog) func historyTaskAssignmentRefreshesStoreAndRejectsStaleAdmission() async throws {
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()
    )
    let store = AssistantHistoryContext.store(repository: context)
    let input = UUID().uuidString
    let request = UUID().uuidString
    let task = UUID().uuidString
    let token = try await store.readCurrent().token
    _ = try await store.begin(id: input, user: "start goal", request: [], expecting: token, model: "stub")
    try await store.beginModelRequest(
        .init(
            id: request, input: "start goal", requestJSON: "[]",
            decisionMetadata: .init(taskID: nil, mode: "default", catalogJSON: "{}")), for: input)
    let stale = try await store.readCurrent().token
    try await context.update { try $0.state.history.assignHistoryTask(task, inputID: input, requestID: request) }
    await #expect(throws: AssistantHistoryError.conflict) {
        _ = try await store.begin(
            id: UUID().uuidString, user: "stale", request: [], expecting: stale, model: "stub")
    }
    try await store.append("started", to: input)
    try await store.finish(input, state: .completed)
    let saved = try #require(try await store.snapshot().current.turns.first?.modelRequests?.first)
    #expect(saved.historyTaskID == task && saved.decisionMetadata?.taskID == nil)
    #expect(saved.decisionMetadata?.mode == "default" && saved.response == "started")
    #expect(try await context.snapshot().state.history.current.turns.first?.modelRequests?.first?.historyTaskID == task)
}

@Test(.actionCatalog, arguments: ["completed", "failed", "cancelled", "interrupted"])
func terminalTaskCompressionKeepsChronologyAndAllSourceEvidence(status: String) async throws {
    let config = try AgentConfigurations.load(named: "Assistant")
    var skills = ForegroundTaskJournal()
    try skills.beginTask(goal: "目标", taskID: try fixtureTaskID(), sessionID: nil, inputID: UUID().uuidString)
    let task = try #require(skills.activeTaskID)
    skills.tasks[0].status = status
    skills.tasks[0].summary = "用户选择了第一张"
    skills.tasks[0].failure = status == "failed" ? "真实执行失败" : nil
    skills.activeTaskID = nil
    let store = AssistantHistoryStore()
    func add(_ text: String, taskID: String? = nil) async throws -> String {
        let input = UUID().uuidString
        let token = try await store.readCurrent().token
        _ = try await store.begin(id: input, user: text, request: [], expecting: token, model: "stub")
        try await store.beginModelRequest(
            .init(id: UUID().uuidString, input: text, requestJSON: "[]", historyTaskID: taskID), for: input)
        try await store.append(text + " output", to: input)
        try await store.finish(input, state: .completed)
        return input
    }
    _ = try await add("聊天A")
    _ = try await add("任务入口", taskID: task)
    _ = try await add("独立对话")
    _ = try await add("任务结束", taskID: task)
    _ = try await add("聊天B")
    var state = AssistantContextState()
    state.history = try await store.snapshot()
    state.taskState = skills
    let evidenceEncoder = JSONEncoder()
    evidenceEncoder.outputFormatting = .sortedKeys
    let before = try evidenceEncoder.encode(state.history.current.turns)
    state.reconcileTaskCompressions()
    state.reconcileTaskCompressions()
    let compression = try #require(state.history.current.taskCompressions.first)
    #expect(state.history.current.taskCompressions.count == 1 && compression.sources.count == 2)
    #expect(compression.status.rawValue == status && compression.failure == skills.tasks[0].failure)
    #expect(try evidenceEncoder.encode(state.history.current.turns) == before)
    let messages = try AssistantHistoryProjection.request(
        system: "system", user: "next", conversation: state.history.current,
        templates: AgentPrompts.load(named: "Assistant"))
    let texts = messages.map(\.content)
    let summary = try #require(texts.firstIndex { $0.contains("Task history") })
    #expect(texts[summary - 1] == "聊天A output" && texts[summary + 1] == "独立对话")
    #expect(texts[summary].contains("用户选择了第一张"))
    #expect(!texts.contains("任务入口 output") && !texts.contains("任务结束 output"))
    let rawRequests = state.history.current.turns.flatMap { $0.modelRequests ?? [] }
    #expect(rawRequests.count == 5)
}

@Test(.actionCatalog) func terminalCompressionAndTaskStateRollBackTogetherOnWriteFailure() async throws {
    struct WriteFailure: Error {}
    let fixed = try AgentConfigurations.load(named: "Assistant").capabilities
    var skills = ForegroundTaskJournal()
    let input = UUID().uuidString
    try skills.beginTask(goal: "description", taskID: try fixtureTaskID(), sessionID: nil, inputID: input)
    let task = try #require(skills.activeTaskID)
    try skills.requestFinish(summary: "done")
    let store = AssistantHistoryStore()
    _ = try await store.begin(id: input, user: "goal", request: [], expecting: store.readCurrent().token, model: "stub")
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "goal", requestJSON: "[]", historyTaskID: task), for: input)
    try await store.append("done", to: input)
    try await store.finish(input, state: .completed)
    var state = AssistantContextState()
    state.taskState = skills
    state.history = try await store.snapshot()
    let repository = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: state,
        persistence: AgentContextPersistence(load: { nil }, commit: { _, _ in throw WriteFailure() })
    )
    await #expect(throws: WriteFailure.self) {
        try await repository.update {
            try $0.state.taskState?.settleTask()
            $0.state.reconcileTaskCompressions()
        }
    }
    let retained = try await repository.snapshot().state
    #expect(retained.taskState?.activeTaskID == task && retained.taskState?.tasks.first?.status == "finishing")
    #expect(retained.history.current.taskCompressions.isEmpty)
    #expect(retained.history.current.turns.first?.raw == "done")
}

@Test(
    .actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true],
    [
        "completed", "failed", "declined", "rejected", "rejectedRetry", "duplicate",
        "closed", "switched", "deferredNew", "writerCancellation", "writerStopped",
    ])
func writerFeedbackUpdatesAssistantStateWithoutModelTurns(foreground: Bool, outcome: String)
    async throws
{
    let databaseURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { try? FileManager.default.removeItem(at: databaseURL) }
    let database = try SQLiteRepositories(url: databaseURL)
    let history = AssistantHistoryStore(
        records: try AssistantRecordStore(
            repository: database.assistantMessages, tasks: database.assistantTasks,
            conversations: database.assistantConversations, logs: database.logs))
    let session = UUID().uuidString
    let context = try AgentContextRepository(
        agent: AgentID.assistant, scope: UUID().uuidString, state: AssistantContextState())
    let model = PeerNoticeModel(delegate: true, retryRejected: outcome == "rejectedRetry")
    let bindings = await AssistantActionBindings()
    let assembly = try fixtureActionAssembly(overrides: SystemActionApp.functions(messenger: bindings))
    let mounted = AgentActionSessions()
    try mounted.bind(ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly)))
    let assistant = try AssistantAgent(
        actionSessions: mounted,
        presentsReply: true, chat: model, conversations: history, communications: database.agentMessages,
        context: context)
    bindings.bind(assistant)
    let child = ObservationRecorder(
        id: "writer", reject: outcome.hasPrefix("rejected"), executions: database.writerExecutions)
    let manager = AgentManager()
    try await manager.register(assistant, sessionID: session)
    try await manager.register(child, sessionID: session)
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let subscriptionCount = try #require(policy.agents[.assistant]).subscriptions.count
    let signals = SignalTransport()
    let input = AgentPeerTransport(manager: manager, policy: policy, signals: signals)
    let resultDelivery = AgentExecutionFeedbackDelivery(
        manager: manager)
    let scheduler = ChannelScheduler(registry: assembly.actions) {
        await resultDelivery.deliverActionResult($0)
    }
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: assembly.tools, actions: scheduler, policy: policy,
        actionFeedback: .terminal, sink: { _ in })
    try await assistant.start()
    await child.start()
    let log = WriterOutputLog()
    try await assistant.bindSpeechOutput(
        SpeechRequestProbe(prepared: { id, text in
            await log.synthesized(id: id, text: text)
        }))
    let consumer = try await output.bindOutput(for: assistant)
    #expect(await assistant.trackedTaskCount == 0)
    #expect(await signals.statistics().eventSubscriptions == subscriptionCount)
    let collection = Task {
        do {
            try await IndependentOutputWorkflow.consumeGeneration(assistant.outputs) { envelope in
                await log.append(envelope)
                _ = try await consumer.route(envelope)
            }
        } catch {
            await log.failed(String(describing: error))
            throw error
        }
    }
    if foreground {
        try await assistant.changeTask(
            goal: "继续处理独立任务", summary: nil, sessionID: session,
            inputID: UUID().uuidString, decisionID: nil)
    }
    let priorTask = try await context.snapshot().state.taskState?.activeTaskID
    try await assistant.receive(.init(id: UUID().uuidString, sessionID: session, payload: .text("帮我画一个蓝色的流程图")))
    try await waitForTaskWorkflow { await log.finishedDecisions.count == 1 }
    let taskStateAfterDelegation = try await context.snapshot().state
    #expect(
        taskStateAfterDelegation.taskState?.activeTaskID == priorTask,
        Comment(
            rawValue:
                "history=\(taskStateAfterDelegation.history.current.turns.map { $0.error ?? "none" }); tasks=\(taskStateAfterDelegation.taskState?.tasks.map { $0.status + ":" + ($0.failure ?? "") } ?? [])"
        ))
    if outcome.hasPrefix("rejected") {
        if outcome == "rejectedRetry" { #expect(await model.requests.count == 3) }
        #expect(try await context.snapshot().state.taskViews?.isEmpty != false)
        try await waitForTaskWorkflow { await log.values.contains { $0.output == .control("agent.finished") } }
        await model.delegateAgain()
        try await assistant.receive(.init(id: UUID().uuidString, sessionID: session, payload: .text("再委托一次")))
        try await waitForTaskWorkflow { await log.finishedDecisions.count == 2 }
        #expect(try await context.snapshot().state.taskViews?.isEmpty != false)
        // Failed delegation must not leave a generating history row that blocks archival.
        if foreground {
            try await assistant.changeTask(
                goal: nil, summary: "test cleanup", sessionID: session,
                inputID: UUID().uuidString, decisionID: nil)
        }
        _ = try await history.startNew()
        await assistant.stop()
        try await collection.value
        await child.stop()
        await output.shutdown()
        try await database.shutdown()
        return
    }
    #expect(await model.requests.count == 1)
    #expect(await assistant.trackedTaskCount == 1)
    #expect(await signals.statistics().eventSubscriptions == subscriptionCount)
    let received = try #require(await child.inputs.last)
    guard case .observation(let message) = received.payload else { throw CommunicationError.invalidPayload }
    let request = try #require(message.content(as: AgentTaskRequest.self))
    #expect(request.text == "绘制蓝色流程图")
    #expect(request.replyTo == nil)
    let scope = AgentTaskScope(
        id: request.id, requester: .assistant, executor: .writer, sessionID: session, execution: .background)
    if outcome == "duplicate" {
        let writerIdentity = try await manager.identity(.writer)
        for foreign in [
            AgentTaskScope(
                id: UUID().uuidString, requester: .assistant, executor: .writer,
                sessionID: session, execution: .background),
            AgentTaskScope(
                id: scope.id, requester: .assistant, executor: .writer,
                sessionID: UUID().uuidString, execution: .background),
        ] {
            let response = try AgentTaskResponse(
                AgentTaskContent(
                    text: "unrelated terminal", stage: .completed,
                    event: .init(sequence: 1, kind: .completed)
                ).signal(.result, scope: foreign, status: .succeeded))
            let payload = InputPayload.observation(response.message)
            try await assistant.receive(
                AgentInput(
                    id: UUID().uuidString, sessionID: foreign.sessionID, payload: payload,
                    metadata: .init(
                        payload: payload, source: "writer", incarnation: writerIdentity,
                        origin: .agent, rootID: foreign.id)))
            #expect(await assistant.trackedTaskCount == 1)
            #expect(try await context.snapshot().state.taskViews?[scope.id]?.terminal != true)
        }
    }
    let port = try await output.messaging(for: .writer)
    let writerRuntime = try await output.bindOutput(for: child)
    _ = try await writerRuntime.peer.authorizeReceivedTask(scope, received)
    // The receiver, not the sending Gateway, records the admitted message.
    try await database.agentMessages.seedAgentRequest(
        id: scope.id, requester: "assistant", executor: "writer", goal: request.text, input: request.text,
        sourceDialog: nil)
    _ = try await database.writerExecutions.beginRequest(
        delegateID: scope.id, workspaceID: nil, goal: request.text, input: request.text, sourceDialog: nil,
        agent: "writer")
    if outcome == "writerStopped" {
        try await manager.remove(.writer)
        let view = try await context.snapshot().state.taskViews?[scope.id]
        #expect(view?.terminal != true)
        #expect(await assistant.trackedTaskCount == 1)
        #expect(await assistant.status().lifecycle == .running)
        let replacement = ObservationRecorder(id: "writer", executions: database.writerExecutions)
        try await manager.register(replacement, sessionID: session)
        await replacement.start()
        _ = try await output.bindOutput(for: replacement)
        let nextRequest = AgentTaskRequest(text: "再委托一次")
        let receipt = try await assistant.communicate(
            nextRequest.message,
            parent: .init(id: UUID().uuidString, sessionID: session, payload: .text(nextRequest.text)),
            to: .writer)
        #expect(receipt.delivered == [.writer])
        #expect(await replacement.inputs.first?.id == nextRequest.id && nextRequest.id != scope.id)
        await assistant.stop()
        try await collection.value
        await replacement.stop()
        await output.shutdown()
        try await database.shutdown()
        return
    }
    if outcome == "writerCancellation" {
        try await waitForTaskWorkflow { await log.finishedDecisions.count == 1 }
        #expect(await child.inputs.count == 1)
        #expect(try await context.snapshot().state.taskState?.activeTaskID == priorTask)
        if foreground {
            try await assistant.changeTask(
                goal: nil, summary: "独立前台任务已结束", sessionID: session,
                inputID: UUID().uuidString, decisionID: nil)
        }
        let started = try AgentTaskContent(
            text: "已接纳", event: .init(sequence: 1, kind: .started))
        _ = try await fixtureEventPublication(
            AgentTaskResponse(started.signal(.progress, scope: scope)).message, parent: received, to: .assistant,
            port: port, inputGateway: input)
        let afterForegroundEnd = try await context.snapshot().state
        #expect(afterForegroundEnd.taskState?.activeTaskID == nil)
        #expect(afterForegroundEnd.taskViews?[scope.id]?.terminal == false)
        await model.requestCancellation()
        try await assistant.receive(
            .init(id: UUID().uuidString, sessionID: session, payload: .text("Cancel the Writer work")))
        try await waitForTaskWorkflow { await log.finishedDecisions.count == 2 }
        let cancelledInput = try #require(await child.inputs.last)
        guard case .observation(let message) = cancelledInput.payload,
            let cancel = message.content(as: AgentTaskRequest.self)
        else { throw CommunicationError.invalidPayload }
        #expect(cancel.replyTo == nil && cancel.interactionID == nil)
        #expect(try await context.snapshot().state.taskViews?[scope.id]?.terminal != true)
        #expect(try await context.snapshot().state.taskState?.activeTaskID == nil)
        #expect(cancel.text == "User cancelled")
        // Only the receiving Agent records a message; this fixture child does not.
        #expect(try await database.agentMessages.agentMessage(cancelledInput.id) == nil)
        let ended = try await fixtureWriterCompletion(
            AgentTaskContent(
                text: "Cleanup complete", stage: .completed,
                event: .init(sequence: 2, kind: .cancelled)),
            scope: scope, status: .cancelled, executions: database.writerExecutions)
        try await writerRuntime.peer.retireTask(#require(ended.signal))
        _ = try await fixtureEventPublication(
            ended.message, parent: received, to: .assistant, port: port, inputGateway: input)
        #expect(await model.requests.count == 2)
        #expect(try await context.snapshot().state.taskViews?[scope.id]?.terminal == true)
        #expect(try await context.snapshot().state.taskState?.activeTaskID == nil)
        _ = try await history.startNew()
        await assistant.stop()
        try await collection.value
        await child.stop()
        await output.shutdown()
        try await database.shutdown()
        return
    }
    if outcome == "deferredNew" {
        let content = try AgentTaskContent(
            text: "first complete", stage: .completed, event: .init(sequence: 1, kind: .completed))
        let old = try await fixtureWriterCompletion(
            content, scope: scope, status: .succeeded, executions: database.writerExecutions)
        try await writerRuntime.peer.retireTask(#require(old.signal))
        try await database.writerExecutions.retireRequest(scope.id, failure: nil)
        await model.delegateAgain()
        try await assistant.receive(.init(id: UUID().uuidString, sessionID: session, payload: .text("继续或开始下一项任务")))
        try await waitForTaskWorkflow { await child.inputs.count == 2 }
        let nextInput = try #require(await child.inputs.last)
        guard case .observation(let message) = nextInput.payload,
            let next = message.content(as: AgentTaskRequest.self)
        else { throw CommunicationError.invalidPayload }
        let nextScope = AgentTaskScope(
            id: next.id, requester: .assistant, executor: .writer, sessionID: session, execution: .background)
        _ = try await writerRuntime.peer.authorizeReceivedTask(nextScope, nextInput)
        try await database.agentMessages.seedAgentRequest(
            id: next.id, requester: "assistant", executor: "writer", goal: next.text, input: next.text,
            sourceDialog: nil)
        _ = try await database.writerExecutions.beginRequest(
            delegateID: next.id, workspaceID: nil, goal: next.text, input: next.text, sourceDialog: nil, agent: "writer"
        )
        #expect(next.id != scope.id)
        let oldView = try await context.snapshot().state.taskViews?[scope.id]
        #expect(oldView == nil || (oldView?.terminal == true && oldView?.scope == scope))
        // Even an old completion that arrives after the new delegation cannot overwrite it.
        #expect(
            try await fixtureEventPublication(
                old.message, parent: received, to: .assistant, port: port, inputGateway: input
            ).rejected.isEmpty)
        #expect(
            try await fixtureEventPublication(
                old.message, parent: received, to: .assistant, port: port, inputGateway: input
            ).rejected.isEmpty)
        #expect(try await context.snapshot().state.taskViews?[nextScope.id] == nil)
        let final = try await fixtureWriterCompletion(
            AgentTaskContent(
                text: "second complete", stage: .completed, event: .init(sequence: 1, kind: .completed)),
            scope: nextScope, status: .succeeded, executions: database.writerExecutions)
        try await writerRuntime.peer.retireTask(#require(final.signal))
        _ = try await fixtureEventPublication(
            final.message, parent: nextInput, to: .assistant, port: port, inputGateway: input)
        let expected = 2
        let deadline = ContinuousClock.now + .seconds(10)
        while await log.finishedDecisions.count < expected && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let state = try await context.snapshot()
        let decisionCount = await log.finishedDecisions.count
        let outputFailure = await log.failure ?? "none"
        let controls = await log.values.compactMap {
            if case .control(let text) = $0.output { return text }
            return nil
        }
        #expect(
            decisionCount == expected,
            Comment(
                rawValue:
                    "count=\(decisionCount) work=\(state.work.values.map { $0.state }) errors=\(state.state.history.current.turns.map { $0.error ?? "none" }) output=\(outputFailure) controls=\(controls)"
            ))
        let finalSignal = try #require(final.signal)
        let finalEvent = try #require(try AgentTaskContent.decode(finalSignal).event?.eventID)
        #expect(try await database.agentMessages.agentMessage(finalEvent)?.receiver == "assistant")
        if foreground {
            try await assistant.changeTask(
                goal: nil, summary: "test cleanup", sessionID: session,
                inputID: UUID().uuidString, decisionID: nil)
        }
        _ = try await history.startNew()
        await assistant.stop()
        try await collection.value
        await child.stop()
        await output.shutdown()
        try await database.shutdown()
        return
    }
    if outcome == "closed", !foreground {
        try await assistant.receive(AssistantSessionControl.cancelSession.input(sessionID: session))
        #expect(await child.inputs.count == 1)
    }
    if outcome == "switched", !foreground { _ = try await history.startNew() }
    if foreground { try await assistant.pause() }
    let verifyAnnouncements = !foreground && outcome == "completed"
    let previousWork = try await context.snapshot().work.keys.sorted()
    let started = try AgentTaskContent(
        text: "已接纳", event: .init(sequence: 1, kind: .started))
    for _ in 1...(outcome == "duplicate" ? 5 : 1) {
        let receipt = try await fixtureEventPublication(
            AgentTaskResponse(started.signal(.progress, scope: scope)).message, parent: received, to: .assistant,
            port: port, inputGateway: input)
        #expect(receipt.rejected.isEmpty)
    }
    #expect(try await context.snapshot().state.taskViews?[scope.id]?.event?.sequence == 1)
    let questionSequence: UInt64 = verifyAnnouncements ? 4 : 2
    if verifyAnnouncements {
        let milestones: [(AgentTaskEvent.Kind, String)] = [
            (.draftUpdated, "草稿已保存"), (.recovering, "遇到异常，正在重试"),
        ]
        for (index, (kind, text)) in milestones.enumerated() {
            let fact = try AgentTaskContent(text: text, event: .init(sequence: UInt64(index) + 2, kind: kind))
            for _ in 1...2 {
                let receipt = try await fixtureEventPublication(
                    AgentTaskResponse(fact.signal(.progress, scope: scope)).message, parent: received, to: .assistant,
                    port: port, inputGateway: input)
                #expect(receipt.rejected.isEmpty)
            }
        }
    }
    let interactionID = UUID().uuidString
    let question = try AgentTaskContent(
        text: "需要颜色", stage: .waitingUser, interactionID: interactionID,
        event: .init(sequence: questionSequence, kind: .userInput))
    let ask = AgentTaskQuestion(scope: scope, content: question)
    for _ in 1...2 {
        let receipt = try await port.send(ask.message, parent: received, to: .assistant)
        #expect(receipt.reference == scope.id && receipt.state == "received")
    }
    let waiting = try await context.snapshot()
    #expect(waiting.state.taskViews?[scope.id]?.interactionID == interactionID)
    #expect(waiting.work.keys.sorted() == previousWork)
    #expect(await model.requests.count == 1)

    if foreground { try await assistant.resume() }
    if verifyAnnouncements {
        try await waitForTaskWorkflow { await log.writerSpokenTexts.count == 4 }
    }
    if outcome == "completed" {
        try await assistant.receive(.init(id: UUID().uuidString, sessionID: session, payload: .text("用蓝色")))
        try await waitForTaskWorkflow { await log.finishedDecisions.count == 2 }
        let response = try #require(await child.inputs.last)
        guard case .observation(let message) = response.payload,
            let signal = message.content(as: AgentTaskRequest.self)
        else { throw CommunicationError.invalidPayload }
        #expect(signal.replyTo == scope.id && signal.interactionID == interactionID)
        #expect(await model.requests.count == 2)
        let replyRequest = try #require(await model.requests.last)
        #expect(
            replyRequest.messages.contains {
                $0.role == .system && $0.content.contains("# PEER TASK QUESTION") && $0.content.contains("Agent writer")
                    && $0.content.contains("需要颜色")
            })
    }

    let kind: AgentTaskEvent.Kind =
        outcome == "declined" ? .declined : outcome == "failed" ? .failed : .completed
    let completion = try AgentTaskContent(
        text: "Writer 终态", stage: .completed, artifactID: "project",
        event: .init(sequence: questionSequence + 1, kind: kind))
    let ended = try await fixtureWriterCompletion(
        completion, scope: scope, status: kind == .completed ? .succeeded : .failed,
        executions: database.writerExecutions)
    for _ in 1...2 {
        #expect(
            try await fixtureEventPublication(
                ended.message, parent: received, to: .assistant, port: port, inputGateway: input
            ).rejected.isEmpty)
    }
    try await writerRuntime.peer.retireTask(#require(ended.signal))
    let settled = try await context.snapshot()
    #expect(await assistant.trackedTaskCount == 0)
    #expect(await signals.statistics().eventSubscriptions == subscriptionCount)
    #expect(settled.state.taskViews?[scope.id]?.terminal == true)
    #expect(settled.state.taskViews?[scope.id]?.event?.kind == kind)
    #expect(settled.state.taskState?.activeTaskID == priorTask)
    #expect(settled.work.count == previousWork.count + (outcome == "completed" ? 1 : 0))
    var decisions = outcome == "completed" ? 2 : 1
    #expect(await model.requests.count == decisions)
    let endedSignal = try #require(ended.signal)
    let endedEvent = try #require(try AgentTaskContent.decode(endedSignal).event?.eventID)
    #expect(try await database.agentMessages.isAgentMessageConsumed(endedEvent))

    if verifyAnnouncements {
        try await waitForTaskWorkflow { await log.writerSpokenTexts.count == 5 }
        #expect(
            await log.writerSpokenTexts == [
                "writer. 已接纳", "writer. 草稿已保存", "writer. 遇到异常，正在重试", "writer. 需要颜色", "writer. Writer 终态",
            ])
        try await waitForTaskWorkflow { await log.writerPlaybackCount == 5 }
        #expect(await model.requests.count == decisions)
        try await assistant.receive(.init(id: UUID().uuidString, sessionID: session, payload: .text("刚才怎么样了")))
        decisions += 1
        let expected = decisions
        try await waitForTaskWorkflow { await log.finishedDecisions.count == expected }
        let request = try #require(await model.requests.last)
        let factBlock = try #require(request.messages.first { $0.content.contains("# PEER TASK EVENTS") }?.content)
        for fact in ["已接纳", "草稿已保存", "正在重试", "需要颜色", "Writer 终态"] {
            #expect(factBlock.contains(fact))
        }
    }

    if foreground {
        try await assistant.changeTask(
            goal: nil, summary: "test cleanup", sessionID: session,
            inputID: UUID().uuidString, decisionID: nil)
    }
    await assistant.stop()
    try await collection.value
    #expect(await log.failure == nil)
    #expect(await log.finishedDecisions.count == decisions)
    await child.stop()
    await output.shutdown()
    try await database.shutdown()
}

private actor PeerNoticeModel: ChatCapability {
    var delegate: Bool
    var retryRejected: Bool
    private var cancellationRequested = false
    func requestCancellation() { cancellationRequested = true }
    init(delegate: Bool = false, retryRejected: Bool = false) {
        self.delegate = delegate
        self.retryRejected = retryRejected
    }
    func delegateAgain() { delegate = true }
    nonisolated let availability: CapabilityAvailability = .available
    nonisolated let supportsToolCalls = true
    var requests: [ChatRequest] = []
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
        if retryRejected, requests.count == 2 {
            retryRejected = false
            delegate = true
        }
        if cancellationRequested {
            cancellationRequested = false
            try pair.emitter.yield(
                .text("<send agent_id=\"writer\" text=\"User cancelled\"/>"))
            try pair.emitter.yield(.finished(.stop))
        } else if request.messages.last?.content == "用蓝色" {
            #expect(request.messages.contains { $0.content.contains("需要颜色") })
            try pair.emitter.yield(.text("<send agent_id=\"writer\" text=\"用蓝色\"/>"))
            try pair.emitter.yield(.finished(.stop))
        } else if delegate {
            delegate = false
            #expect(request.tools.isEmpty)
            try pair.emitter.yield(.text("<send agent_id=\"writer\" text=\"绘制蓝色流程图\"/>"))
            try pair.emitter.yield(.finished(.stop))
        } else {
            try pair.emitter.yield(.text("收到，我来向你说明。"))
            try pair.emitter.yield(.finished(.stop))
        }
        pair.emitter.finish()
        return pair.session
    }
}

private actor WriterOutputLog {
    var failure: String?
    func failed(_ error: String) { failure = error }
    var values: [OutputEnvelope] = []
    func append(_ envelope: OutputEnvelope) { values.append(envelope) }
    private var writerSpeech: [(audioID: String, text: String)] = []
    func synthesized(id: String, text: String) {
        if text.hasPrefix("writer. ") { writerSpeech.append((id, text)) }
    }
    var writerSpokenTexts: [String] { writerSpeech.map(\.text) }
    var writerPlaybackCount: Int {
        let ids = Set(writerSpeech.map(\.audioID))
        return values.filter {
            guard case .actionCall(let call) = $0.output, let audioID = call.parameters["audioID"] else { return false }
            return ids.contains(audioID) && $0.roundID == nil
        }.count
    }
    var finishedDecisions: [OutputEnvelope] {
        // Facts have their own agent.finished and travel on an independent reader.
        // Successful model decisions always pass a round boundary first.
        let decisionIDs = Set(
            values.compactMap { value -> String? in
                guard case .roundFinished = value.output else { return nil }
                return value.inputID
            })
        return values.filter { $0.output == .control("agent.finished") && decisionIDs.contains($0.inputID) }
    }
}

@Test(.actionCatalog) func assistantPhotographyForegroundTasksPersistThroughSQLite() async throws {
    try await photographyAcceptance(live: false, persistent: true)
}

/// Test barrier only: the publishing role never waits for consumer processing.
private func fixtureEventPublication(
    _ message: AgentMessage, parent: AgentInput, to target: AgentID,
    port: AgentMessaging, inputGateway: AgentPeerTransport
) async throws -> DeliveryReport {
    let admission = try await port.sendResult(message, parent: parent, to: target)
    await inputGateway.flushPublications()
    return admission
}

@Test(.actionCatalog) func assistantStaticallyListensToWriterBeforeAnyTaskAndReleasesItsEndpointOnStop() async throws {
    let configuration = try AgentConfigurations.load(named: "Assistant")
    #expect(
        configuration.communication.subscriptions.contains {
            $0.channel == "agent.task" && $0.protocol == "agent.task.events.v1" && $0.sources == ["writer"]
        })
    // Validate declared producers without starting any publisher instance.
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let manager = AgentManager()
    let signals = SignalTransport()
    let input = AgentPeerTransport(manager: manager, policy: policy, signals: signals)
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: ToolRegistry(), policy: policy, sink: { _ in })
    for _ in 0..<2 {
        let assistant = try AssistantAgent(
            actionSessions: publicActionSessions(), presentsReply: false,
            context: AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
        )
        try await manager.register(assistant, sessionID: UUID().uuidString)
        _ = try await output.bindOutput(for: assistant)
        try await assistant.start()
        #expect(await assistant.trackedTaskCount == 0)
        #expect(await signals.statistics().eventSubscriptions == configuration.communication.subscriptions.count)
        try await manager.remove(.assistant)
        #expect(await signals.statistics().eventSubscriptions == 0)
    }
    await output.shutdown()
}
