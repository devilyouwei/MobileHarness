import AgentCore
import CallRuntime
import Foundation
import FunctionContracts
import GRDB
import Gateway
import ModelKit
import StorageChat
import StorageCore
import StorageDatabase
import StorageFiles
import StorageMedia
import StorageSQLite
import StorageTasks
import Testing
import UI

@testable import Actions
@testable import Agents

@Test func writerRuntimeDefaultsToVimAndHonorsBackendOverride() {
    #expect(WriterEditingBackend.configured([:]) == .vim)
    #expect(WriterEditingBackend.configured(["MH_WRITER_EDITING_BACKEND": "editor"]) == .editor)
    #expect(WriterEditingBackend.configured(["MH_WRITER_EDITING_BACKEND": "vim"]) == .vim)
    #expect(WriterEditingBackend.configured(["MH_WRITER_EDITING_BACKEND": "unknown"]) == .vim)
}

@Test func writerReservesRegistrationOncePerAcceptedInputBatch() throws {
    var state = WriterDelegationState()
    let workspace = "workspace_9"
    state.enteredWorkspaceID = workspace
    try state.beginRegistration(workspace: workspace, revision: 1)
    #expect(throws: WriterToolFailure.self) { try state.beginRegistration(workspace: workspace, revision: 1) }
    state.endRegistration(workspace: workspace, revision: 1, committed: false)
    #expect(state.taskWorkspaceID == nil && state.recordedRevisionCount == 0)
    try state.beginRegistration(workspace: workspace, revision: 1)
    state.endRegistration(workspace: workspace, revision: 1, committed: true)
    #expect(state.taskWorkspaceID == workspace && state.recordedRevisionCount == 1)
    for _ in 0..<20 {
        #expect(throws: WriterToolFailure.self) { try state.beginRegistration(workspace: workspace, revision: 1) }
    }
    try state.beginRegistration(workspace: workspace, revision: 3)
    state.endRegistration(workspace: workspace, revision: 3, committed: true)
    #expect(state.recordedRevisionCount == 3)
    #expect(throws: WriterToolFailure.self) { try state.beginRegistration(workspace: workspace, revision: 2) }
}

@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func writerProjectsSharedTaskAndSendActions(language: String) throws {
    try AgentPrompts.$language.withValue(language) {
        let directory = try writerFixtureDirectory()
        let entry = try WriterToolProjection.workspaceEntry(directory)
        let editor = try WriterToolProjection.editing(directory, backend: .editor)
        let vim = try WriterToolProjection.editing(directory, backend: .vim)
        let ready = try WriterToolProjection.ready(directory)
        #expect(Set(ready.registry.tools.map(\.alias)) == ["send", "update", "workspace.close"])
        #expect(!entry.registry.tools.contains { $0.path.hasPrefix("AgentTask.") })
        #expect(Set(entry.registry.tools.map(\.alias)) == WriterCohesionModel.entryTools)
        for layer in [editor, vim] {
            let paths = Dictionary(uniqueKeysWithValues: layer.registry.tools.map { ($0.alias, $0.path) })
            #expect(paths["send"] == "send" && paths["update"] == nil)
            #expect(!layer.instructions.contains("AgentTask.update"))
            #expect(!layer.instructions.contains("用 update 登记") && !layer.instructions.contains("Use update"))
            let policy = try AgentPrompts.text("Writer/Prompts", "control.editing")
            #expect(!policy.contains("update") && policy.contains("AgentTask.list"))
            let amendment = try AgentPrompts.text("Writer/Prompts", "control.amendment", ["workspaceID": "workspace_9"])
            #expect(amendment.contains("update") && amendment.contains("workspace_9"))
            #expect(paths["finish"] == "AgentTask.finish" && paths["cancel"] == "AgentTask.cancel")
            let cancel = try #require(try layer.definitions().first { $0.name == "cancel" })
            let cancelSchema = try JSONDecoder().decode(NativeToolDefinition.self, from: cancel.declaration).function
            #expect(Set(cancelSchema.parameters.properties.keys) == ["reason"])
            for command in ["create", "open", "close"] {
                #expect(paths["workspace." + command] == nil)
            }
            let definitions = try layer.definitions()
            let finish = try #require(definitions.first { $0.name == "finish" })
            let schema = try JSONDecoder().decode(NativeToolDefinition.self, from: finish.declaration).function
            #expect(Set(schema.parameters.properties.keys) == ["summary"])
        }
        #expect(!entry.registry.tools.contains { $0.alias == "render" })
        #expect(editor.registry.tools.first { $0.alias == "render" }?.path == "Workspace.render")
        #expect(!editor.registry.tools.contains { $0.alias == "generateInsert" })
        #expect(vim.registry.tools.first { $0.alias == "generateInsert" }?.path == "Vim.prepareInsert")
    }
}

private actor WriterNativeFixture: ChatCapability {
    nonisolated var availability: CapabilityAvailability { .available }
    nonisolated let supportsToolCalls = true
    let asks: Bool
    let failsNetwork: Bool
    let invalidArguments: Bool
    let exactPatch: Bool
    let slowContent: Bool
    let plainTextBeforeFinish: Bool
    let libraryOnly: Bool
    let editInstruction: String
    let observe: @Sendable (Int) async throws -> Void
    init(
        asks: Bool, failsNetwork: Bool = false, invalidArguments: Bool = false, exactPatch: Bool = false,
        slowContent: Bool = false, plainTextBeforeFinish: Bool = false, libraryOnly: Bool = false,
        editInstruction: String = "Write greeting",
        observe: @escaping @Sendable (Int) async throws -> Void = { _ in }
    ) {
        self.asks = asks
        self.failsNetwork = failsNetwork
        self.invalidArguments = invalidArguments
        self.exactPatch = exactPatch
        self.slowContent = slowContent
        self.plainTextBeforeFinish = plainTextBeforeFinish
        self.libraryOnly = libraryOnly
        self.editInstruction = editInstruction
        self.observe = observe
    }
    var script = WriterTaskScript()
    var requests = 0
    private var existing = false
    private(set) var inboxRequests = 0
    func restart() {
        requests = 0
        existing = true
    }
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        if request.messages.first?.content.contains("Classify an incoming user message") == true {
            inboxRequests += 1
            let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
            let input = request.messages.last?.content ?? ""
            let response =
                input.contains("另写")
                ? "newWork" : input.contains("改天再写") || input.contains("取消当前创作") ? "stop" : "followUp"
            try pair.emitter.yield(.text(response))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
            return pair.session
        }
        if let step = script.next(request) {
            try await request.onDispatch?()
            request.timing?.start()
            return try script.respond(step, request)
        }
        requests += 1
        try await observe(requests)
        #expect(request.timing != nil)
        try await request.onDispatch?()
        request.timing?.start()
        if failsNetwork, requests >= 2 { throw WriterNetworkFixtureFailure() }
        let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
        if request.tools.isEmpty {
            #expect(request.messages.last?.content.contains(editInstruction) == true)
            request.timing?.recordText("# Hello")
            if slowContent {
                try pair.emitter.yield(.text("# Hello\n"))
                Task {
                    do {
                        try await Task.sleep(for: .seconds(2))
                        try await pair.emitter.yieldSuspending(.text("流式创作"))
                        try await pair.emitter.yieldSuspending(.finished(.stop))
                        pair.emitter.finish()
                    } catch { pair.emitter.fail(error) }
                }
                return pair.session
            }
            try pair.emitter.yield(.text("# Hello\n流式创作"))
            try pair.emitter.yield(.finished(.stop))
        } else {
            if plainTextBeforeFinish, requests == 6 {
                request.timing?.recordText("done")
                try pair.emitter.yield(.text("作品已经完成。"))
                try pair.emitter.yield(.finished(.stop))
                pair.emitter.finish()
                return pair.session
            }
            let policy = request.messages.first(where: { $0.role == .system })?.content ?? ""
            #expect(!policy.contains("Use update"))
            #expect(
                !policy.contains("Edit only this workspace") && !policy.contains("Manage the workspace catalog")
            )
            let names = Set(request.tools.map(\.name))
            let library = !names.contains("edit")
            #expect(!names.contains("workspace") && !names.contains("publish") && names.contains("finish") == !library)
            // Every control request ends with the sampled workspace State.
            let state = request.messages.last
            #expect(state?.role == .system)
            #expect(state?.content.contains("Editor.workspaceCatalog") == true)
            if library {
                #expect(state?.content.contains("Manage the workspace catalog") == true)
                #expect(
                    names == [
                        "workspace.search", "workspace.page", "workspace.open", "workspace.create", "workspace.close",
                        "workspace.delete",
                        "send",
                    ])
            } else {
                #expect(policy.contains("You are Writer"))
                #expect(policy.contains("Use native tools only"))
                #expect(policy.contains("Use send"))
                #expect(
                    state?.content.contains("Edit only this workspace") == true
                        && state?.content.contains("Active workspace: ") == true)
                #expect(names.contains("move") && !names.contains("workspace.open") && names.contains("render"))
                let edit = try #require(request.tools.first { $0.name == "edit" })
                let schema = String(decoding: edit.declaration, as: UTF8.self)
                #expect(schema.contains("decimal") && !schema.contains("workspaceID"))
            }
            let step = requests - (asks || invalidArguments ? 1 : 0)
            let command: [String: String]
            if request.messages.last(where: { $0.role == .user })?.content.contains("我们改天再写这份稿子") == true {
                command = ["command": "cancel", "reason": "用户改天再写，当前创作已停止。"]
            } else if libraryOnly, requests == 2 {
                command = ["command": "finish", "summary": "作品库为空"]
            } else if exactPatch, requests == 5 {
                command = ["command": "read", "path": "document.md"]
            } else if exactPatch, requests == 6 {
                let text = try #require(request.messages.last(where: { $0.role == .tool })?.content)
                let read = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
                let reference = try #require(read["reference"] as? String)
                command = [
                    "command": "replace", "path": "document.md", "reference": reference,
                    "oldText": "Hello", "newText": "Hello 修订",
                ]
            } else if exactPatch, requests == 7 {
                command = ["command": "render"]
            } else {
                switch step {
                case 0:
                    command =
                        invalidArguments
                        ? ["command": "workspace.search", "verification": "ok"]
                        : ["command": "send", "summary": "希望用什么语言？"]
                case 1: command = ["command": "workspace.search", "query": existing ? "workspace_1" : "测试问候"]
                case 2:
                    command =
                        existing
                        ? ["command": "workspace.open", "workspaceID": "workspace_1"]
                        : ["command": "workspace.create", "title": "测试问候", "entry": "document.md"]
                case 3:
                    if !library {
                        // The new workspace has no Entry tool transcript.
                        #expect(
                            request.messages.count >= 3
                                && request.messages.dropFirst().dropLast().allSatisfy { $0.role == .user })
                    }
                    command = ["command": "edit", "path": "document.md", "instruction": editInstruction]
                case 5: command = ["command": "render"]
                default: command = ["command": "finish", "summary": "已完成"]
                }
            }
            if command["command"] == "send" { return try script.question("希望用什么语言？", request: request) }
            if command["command"] == "finish" {
                return try script.complete(try #require(command["summary"]), publish: !library, request: request)
            }
            return try script.respond(command, request)
        }
        pair.emitter.finish()
        return pair.session
    }
}
/// Each queued step is a separate native model turn. No completion side effects are supplied by the host.
struct WriterTaskScript {
    private var queued: [[String: String]] = []
    var managementOnly = false
    mutating func next(_ request: ChatRequest) -> [String: String]? {
        guard !request.tools.isEmpty else { return nil }
        if !queued.isEmpty { return queued.removeFirst() }
        let names = Set(request.tools.map(\.name))
        let latest = request.messages.last { $0.role == .user }?.content ?? ""
        if !managementOnly, names == ["send", "update", "workspace.close"] {
            return ["command": "update", "text": latest]
        }
        if names == ["update"] {
            let inputs = request.messages.filter { $0.role == .user }
            #expect(!inputs.isEmpty && inputs.allSatisfy { $0.content.hasPrefix("Additional user input:") })
            return ["command": "update", "text": inputs.map(\.content).joined(separator: "\n")]
        }
        if names.contains("finish") { #expect(!names.contains("update")) }
        return nil
    }
    mutating func complete(_ summary: String, publish: Bool, request: ChatRequest) throws -> InferenceSession<ChatEvent>
    {
        if publish {
            queued.append([
                "command": "publishWorkspace", "summary": summary, "description": "Draft document with a final heading",
            ])
        }
        queued.append(["command": "send", "agent_id": "assistant", "text": summary])
        queued.append(request.tools.contains { $0.name == "finish" } ? ["command": "finish", "summary": summary] : [:])
        return try respond(queued.removeFirst(), request)
    }
    mutating func question(_ text: String, request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        queued.append(["wait": "true"])
        return try respond(["command": "send", "agent_id": "assistant", "text": text], request)
    }
    func respond(_ input: [String: String], _ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
        var args = input
        if let name = args.removeValue(forKey: "command") {
            #expect(request.tools.contains { $0.name == name })
            let json = String(decoding: try JSONEncoder().encode(args), as: UTF8.self)
            request.timing?.recordToolArguments(json)
            try pair.emitter.yield(.toolCall(.init(id: UUID().uuidString, name: name, argumentsJSON: json)))
            try pair.emitter.yield(.finished(.toolCalls))
        } else {
            request.timing?.recordText("Waiting")
            if input["wait"] != nil { try pair.emitter.yield(.text("WAIT")) }
            try pair.emitter.yield(.finished(.stop))
        }
        pair.emitter.finish()
        return pair.session
    }
}

/// Editor Actions by the short operation names these fixtures use.
private func artifactFixturePath(_ operation: String) -> ActionIdentifier {
    let lifecycle = [
        "start": "createWorkspace", "resume": "resumeWorkspace", "describe": "describeWorkspace",
        "publish": "publishWorkspace", "open": "openWorkspace",
        "delete": "deleteWorkspace", "deselect": "deselectWorkspace", "close": "closeWorkspace",
    ]
    return .init(
        domain: "Editor", module: "Workspace",
        function: lifecycle[operation] ?? WriterEditingBackend.editingAliases[operation] ?? operation)
}

private struct WriterNetworkFixtureFailure: Error, ChatFailureProviding {
    var chatFailure: ChatFailureDiagnostic {
        .init(.transport, stage: .stream, networkReason: .timeout, networkCode: -1001)
    }
}
private actor WriterFailureOutputProbe {
    var values: [AgentFailureDiagnostic] = []
    func append(_ envelope: OutputEnvelope) { if let failure = envelope.failure { values.append(failure) } }
}
private actor WriterResultSink: Agent {
    nonisolated let descriptor = AgentDescriptor(
        category: .cognition,
        id: .assistant, name: "Assistant fixture", inputs: [.observation],
        outputs: [.communication])
    nonisolated let outputs = AsyncStream<OutputEnvelope> { $0.finish() }
    var signals: [AgentTaskSignal] = []
    private var acceptedEvents: Set<String> = []
    var blocksReports: Bool
    var rejectedReports: [String] = []
    var reportScopes: Set<String> = []
    var retirements: [AgentTaskSignal] = []
    init(blocksReports: Bool = false) {
        self.blocksReports = blocksReports
    }
    func allowReports() { blocksReports = false }
    func start() {}
    func pause() {}
    func resume() {}
    func stop() {}
    func receive(_ input: AgentInput) throws {
        if case .observation(let message) = input.payload {
            if let scope = message.eventScope { reportScopes.insert(scope) }
            if let signal = message.content(as: AgentTaskSignal.self), signal.kind == .result {
                retirements.append(signal)
                return
            }
            guard
                let signal = message.content(as: AgentTaskResponse.self)?.signal
                    ?? message.content(as: AgentTaskSignal.self)
            else { return }
            if blocksReports, signal.kind != .result {
                if let event = try AgentTaskContent.decode(signal).event { rejectedReports.append(event.eventID) }
                throw CommunicationError.unavailableTarget
            }
            let eventID = try AgentTaskContent.decode(signal).event?.eventID ?? signal.id ?? signal.scope.id
            guard acceptedEvents.insert(eventID).inserted else { return }
            signals.append(signal)
        }
    }
    func status() -> AgentStatus { .init(lifecycle: .running, queuedInputs: 0, processedInputs: signals.count) }
}
@MainActor private final class WriterBackgroundProbe {
    private(set) var expirations: [@Sendable () async -> Void] = []
    private(set) var completions: [Bool] = []
    private(set) var steps = 0

    func start(
        expire: @escaping @Sendable () async -> Void, failed: @escaping @Sendable (String) async -> Void
    ) -> WriterBackgroundExecution? {
        expirations.append(expire)
        return .init(advance: { self.steps += 1 }, finish: { self.completions.append($0) })
    }

    func expireFirstSegment() async {
        await expirations.first?()
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: Array(0...18))
func writerBackgroundRoleUsesDirectGatewayAndPublishesActualArtifact(mode: Int)
    async throws
{
    let asks = [1, 2, 4, 16].contains(mode)
    let cancels = [2, 15, 16].contains(mode)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try SQLiteRepositories.temporary()
    let workspace = ArtifactWorkspace(
        disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let startup = WriterStartupProbe()
    let expectedSource = mode == 9 ? "# Hello 修订\n流式创作" : "# Hello\n流式创作"
    let artifacts = ArtifactService(workspace: workspace, present: { _, _, _, _ in #"{"status":"source"}"# })
    let renderer = await WriterRenderFake(
        workspace: workspace,
        hook: { _, _, _, files, preview in
            let previous = await startup.shown
            await startup.mark()
            if mode == 5 && !previous { throw WriterFailure.unavailable }
            if mode == 10, preview, files["document.md"] == "# Hello\n" { await startup.sawPartial() }
            if !preview {
                if mode == 5, files["document.md"] == nil { throw WriterFailure.unavailable }
                #expect(files["document.md"] == expectedSource)
                if mode == 10 { #expect(await startup.partial) }
            }
            return mode == 12 && !preview ? #"{"status":"deferred"}"# : "Rendered fixture"
        })
    let islandState = await IslandState()
    await islandState.setAvailable(true)
    let islandService = await IslandPresentationService(state: islandState)
    let background = await WriterBackgroundProbe()
    let startBackground: WriterBackgroundExecution.Start? =
        [1, 12, 14].contains(mode) ? background.start : nil
    let requesterStopped = AsyncStream<Void>.makeStream()
    defer { requesterStopped.continuation.finish() }
    let sink = WriterResultSink(blocksReports: mode == 7)
    let model = WriterNativeFixture(
        asks: asks, failsNetwork: mode == 6, invalidArguments: mode == 8, exactPatch: mode == 9,
        slowContent: mode == 10 || mode == 12, plainTextBeforeFinish: mode == 11, libraryOnly: mode == 13,
        editInstruction: mode == 0 ? "Write greeting. " + String(repeating: "保留标签。", count: 256) : "Write greeting"
    ) { request in
        if mode == 17, request == 1 {
            for await _ in requesterStopped.stream { break }
            try Task.checkCancellation()
        }
        if mode == 0, request == 3 { #expect(await startup.shown) }
        if mode == 1, request == 2 { await background.expireFirstSegment() }
        if mode == 14, request == 5 { try await Task.sleep(for: .seconds(20)) }
        if [15, 18].contains(mode), request == 1 { try await Task.sleep(for: .seconds(20)) }
        guard mode == 7, request == 1 || request == 3 else { return }
        let expected = request == 1 ? "Round 1" : "Round 4"
        let deadline = ContinuousClock.now + .seconds(3)
        while await islandState.detailActivity?.content.detail?.text?.contains(expected) != true {
            guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await islandState.detailActivity?.content.subtitle == "Writing")
    }
    let journal = WriterHistoryStore(
        records: try WriterRecordStore(repository: records.writerMessages, logs: records.logs))
    let assembly = try BehaviorAssembly(
        capabilityModules: [
            AgentTaskActionApp(), WorkspaceActionApp(editor: artifacts, vim: nil, renderer: renderer),
            EditorActionApp(workspace: artifacts), WebActionApp(workspaces: renderer),
            UIIsland(activities: IslandActivities(island: islandService)),
        ], rootFunctions: SystemActionApp.functions)
    let actions = await ActionsContainer()
    try await actions.configure(assembly)
    try await actions.configureExecution(resources: [])
    try await actions.start()
    let writer = try await WriterAgent(
        capabilityTree: actions.installedTree(),
        model: {
            // Model acquisition and questions must not create an empty artifact.
            if !(await startup.shown) { #expect(try await workspace.inventory().isEmpty) }
            if mode == 3 { throw CancellationError() }
            return ChatModel(capability: model, modelName: "writer-fixture")
        }, streaming: artifacts, history: journal, executions: records.writerExecutions,
        communications: records.agentMessages, startBackground: startBackground, tasks: records.agentTasks)
    let session = UUID().uuidString
    let manager = AgentManager()
    try await manager.register(sink, sessionID: session)
    try await manager.register(writer)
    #expect(await writer.status().lifecycle == .registered)
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let gateway = await GatewayContainer()
    let transport = try await gateway.configure()
    let input = AgentPeerTransport(
        manager: manager, policy: policy, signals: transport.signals, admission: transport.admission)
    try await gateway.start()
    let failureOutput = WriterFailureOutputProbe()
    let output = AgentOutputRouter(
        manager: manager, requests: input, actions: try await AgentActionPorts(actions, scheduling: false),
        policy: policy,
        admission: transport.admission,
        sink: { await failureOutput.append($0) })
    try await output.bindCommunications(records.agentMessages)
    let writerOutput = try await output.bindOutput(for: writer)
    await writer.bind(
        execution: writerOutput.execution, peer: writerOutput.peer, messaging: try await output.messaging(for: .writer))
    try await manager.start(.writer)
    #expect(await writer.status().lifecycle == .running)
    let message = AgentTaskRequest(text: "写一段问候")
    let scope = AgentTaskScope(
        id: message.id, requester: .assistant, executor: .writer, sessionID: session, execution: .background)
    _ = try await output.bindOutput(for: sink)
    let messaging = WriterTestRequester(
        port: try await output.messaging(for: .assistant), receiver: sink, records: records)
    func stopFixture() async throws {
        await writer.stop()
        #expect(await writer.status().lifecycle == .stopped)
        await messaging.close()
        await output.shutdown()
        try await gateway.stop()
        try await actions.stop()
        try await records.shutdown()
        await islandState.stop()
    }
    if mode == 17 {
        try await writer.pause()
        let refused = try await sendWriterMessage(message, through: messaging, records: records, session: session)
        #expect(refused.reply == nil && refused.rejected[.writer] != nil)
        try await writer.resume()
    }
    let report = try await sendWriterMessage(message, through: messaging, records: records, session: session)
    #expect(report.rejected.isEmpty && report.reply?.state == "accepted" && report.reply?.reference == message.id)
    let deadline = ContinuousClock.now.advanced(by: .seconds(20))
    if mode == 17 {
        try await manager.stop(.assistant)
        requesterStopped.continuation.yield(())
        while try await records.writerExecutions.requestStatus(scope.id, agent: "writer") != "completed" {
            guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await writer.status().lifecycle == .running)
        #expect(try await !workspace.inventory().isEmpty)
        try await stopFixture()
        return
    }
    if mode == 18 {
        while await model.requests == 0 {
            guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await manager.stop(.writer)
        let finished = await sink.signals.filter { $0.scope.id == scope.id && $0.kind == .result }
        #expect(finished.count <= 1)
        let unavailable = try await sendWriterMessage(
            AgentTaskRequest(text: "next"), through: messaging, records: records, session: session)
        #expect(unavailable.reply == nil && unavailable.rejected[.writer] != nil)
        try await stopFixture()
        return
    }
    var answered = false
    var pausedDelivery = false
    var verifiedIndependent = false
    var sceneHidden = false
    // Mode 7 keeps polling after the result so the independent-delivery checks cannot be skipped by a fast finish.
    while !(await sink.signals.contains { $0.kind == .result }) || (mode == 7 && !verifiedIndependent) {
        if mode == 15, !answered, await model.requests == 1 {
            let live = try await writer.workspaceActivity()
            #expect(live.phase == .selecting && live.current == nil)
            let followUp = AgentTaskRequest(text: "把语气改得轻松一些")
            let independent = AgentTaskRequest(text: "另写一封邮件")
            let updated = try await sendWriterMessage(followUp, through: messaging, records: records, session: session)
            #expect(updated.reply?.reference == scope.id && updated.reply?.state == "updated")
            let refused = try await sendWriterMessage(
                independent, through: messaging, records: records, session: session)
            #expect(refused.reply == nil && refused.rejected[.writer] != nil)
            #expect(await !sink.reportScopes.contains(independent.id))
            #expect(try await records.agentMessages.isAgentMessageConsumed(independent.id))
            #expect(try await records.writerExecutions.request(scope.id, agent: "writer").status == "running")
            #expect(try await records.agentMessages.agentMessage(followUp.id)?.replyTo == scope.id)
            #expect(try await records.agentMessages.isAgentMessageConsumed(followUp.id))
            #expect(try await records.writerExecutions.requestStatus(independent.id, agent: "writer") == nil)
            #expect(await model.inboxRequests == 2)
            let receipt = try await sendWriterMessage(
                AgentTaskRequest(text: "取消当前创作"), through: messaging, records: records, session: session)
            #expect(receipt.rejected.isEmpty)
            answered = true
        }
        if mode == 12, !sceneHidden, await model.requests == 4 {
            await writer.setSceneActive(false)
            sceneHidden = true
        }
        if mode == 14, !sceneHidden, await model.requests == 5 {
            let live = try await writer.workspaceActivity()
            #expect(live.phase == .working && live.current?.id == "workspace_1")
            await writer.setSceneActive(false)
            sceneHidden = true
            await background.expireFirstSegment()
        }
        if mode == 7, !verifiedIndependent, await model.requests == 6, !(try await workspace.list()).isEmpty {
            let saved = try await records.writerExecutions.request(scope.id, agent: "writer")
            let presented = await islandState.detailActivity?.content.expansionID == scope.id + ":completed"
            if saved.status == "completed", presented {
                #expect(await sink.signals.allSatisfy { $0.kind == .result })
                #expect(await !sink.rejectedReports.isEmpty)
                let firstEvent = await sink.rejectedReports.first
                #expect(await writer.workers.isEmpty)
                await sink.allowReports()
                verifiedIndependent = true
                // Dropped progress is never resent; no extra model/file execution.
                #expect(await model.requests == 6)
                #expect(firstEvent != nil)
            }
        }
        let askReady = await writer.waiting[scope.id] != nil && [1, 2].contains(mode)
        if askReady, !answered {
            #expect(await writer.waiting[scope.id] != nil)
            let refused = try await sendWriterMessage(
                AgentTaskRequest(text: "另写一封邮件"), through: messaging, records: records, session: session)
            #expect(refused.reply == nil && refused.rejected[.writer] != nil)
            let message = AgentTaskRequest(text: mode == 2 ? "取消当前创作" : "中文")
            let receipt = try await sendWriterMessage(message, through: messaging, records: records, session: session)
            #expect(
                receipt.reply?.reference == scope.id && receipt.reply?.state == (mode == 2 ? "cancelling" : "answered"))
            answered = true
        }
        if asks, !answered, await writer.waiting[scope.id] != nil {
            if mode == 4 {
                await writer.stop()
                #expect(
                    try await records.writerExecutions.request(scope.id, agent: "writer").status == "interrupted"
                )
                await messaging.close()
                await output.shutdown()
                try await gateway.stop()
                try await actions.stop()
                try await records.shutdown()
                await islandState.stop()
                return
            }
            let wrong = AgentTaskRequest(text: "wrong", replyTo: scope.id, interactionID: UUID().uuidString)
            let refused = try await sendWriterMessage(wrong, through: messaging, records: records, session: session)
            #expect(refused.reply == nil && refused.rejected[.writer] != nil)
            #expect(await !sink.reportScopes.contains(wrong.id))
            #expect(try await records.agentMessages.isAgentMessageConsumed(wrong.id))
            #expect(await writer.waiting[scope.id] != nil)
            let answerText = mode == 16 ? "我们改天再写这份稿子" : (cancels ? "取消当前创作" : "中文")
            let answer = AgentTaskRequest(text: answerText)
            #expect(
                try await sendWriterMessage(answer, through: messaging, records: records, session: session).rejected
                    .isEmpty)
            answered = true
        }
        guard ContinuousClock.now < deadline else {
            let status = try await records.writerExecutions.request(scope.id, agent: "writer").status
            let attempts = await model.requests
            let problem = await writer.deliveryFailures[scope.id]
            Issue.record(
                "Writer timed out in mode \(mode), status \(status), ask attempts \(attempts), answered \(answered), delivery failure \(problem ?? "none")"
            )
            throw WriterFailure.incomplete
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    let retiredDeadline = ContinuousClock.now + .seconds(5)
    while try await records.writerExecutions.request(scope.id, agent: "writer").retirement == "pending" {
        guard ContinuousClock.now < retiredDeadline else { throw WriterFailure.incomplete }
        try await Task.sleep(for: .milliseconds(10))
    }
    let result = try #require(await sink.signals.last { $0.kind == .result })
    let resultText = try AgentTaskContent.decode(result).text
    let outcomes = try records.agentTasks.history(agent: "writer", before: nil, limit: 2)
    if [3, 4, 6, 13].contains(mode) || cancels {
        #expect(outcomes.isEmpty)
    } else {
        let record = try #require(outcomes.first)
        #expect(outcomes.count == 1 && record.session == session)
        if result.status == .succeeded {
            #expect(record.status == .completed && record.summary == "已完成")
            #expect(record.reason == nil)
        } else if result.status == .cancelled {
            #expect(record.status == .cancelled && record.summary == nil)
            #expect(record.reason == (mode == 16 ? "我们改天再写这份稿子" : "取消当前创作"))
            #expect(try AgentTaskContent.decode(result).event?.failure == nil)
        } else {
            #expect(record.status == .failed && record.reason?.isEmpty == false)
            #expect(record.summary == nil)
        }
    }
    // Recovery belongs to the requester and can complete before this loop sees the rejection.
    // Exercise producer pause independently of that consumer scheduling race.
    if !asks, !pausedDelivery {
        try await writer.pause()
        #expect(await writer.status().lifecycle == .paused)
        #expect(await writer.status().lifecycle == .paused)
        try await writer.resume()
        #expect(await writer.status().lifecycle == .running)
        pausedDelivery = true
    }
    if startBackground != nil {
        let expected = mode == 1 ? [true, true] : [mode != 14]
        while await background.completions.count < expected.count {
            guard ContinuousClock.now < retiredDeadline else { throw WriterFailure.incomplete }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await background.completions == expected)
        #expect(await background.expirations.count == expected.count)
        #expect(await background.steps > 0)
    }
    if mode == 14 {
        #expect(sceneHidden && result.status == .failed)
        #expect(resultText.contains("The system ended Writer’s background execution"))
        let saved = try await records.writerExecutions.request(scope.id, agent: "writer")
        #expect(saved.status == "interrupted")
        let activity = try await writer.workspaceActivity()
        #expect(activity.phase == .idle)
        let project = try await records.writerExecutions.workspace(saved.workspaceID, agent: "writer")
        let id = try #require(WorkspaceID(rawValue: project.workspaceID))
        let checkpoint = try #require(try await workspace.checkpoint(for: id))
        #expect(checkpoint.draft.files["document.md"] == expectedSource)
        #expect(try await workspace.list().isEmpty)
        #expect(await model.requests == 5)
        try await stopFixture()
        return
    }
    if mode == 13 {
        #expect(result.status == .succeeded)
        #expect(
            await sink.signals.contains { (try? AgentTaskContent.decode($0).text) == "作品库为空" }
                && !resultText.contains("作品已保存"))
        #expect(try await workspace.inventory().isEmpty)
        #expect(await startup.shown == false)
        #expect(await model.requests == 2)
        try await stopFixture()
        return
    }
    if mode == 5 {
        // A render window that fails to open is reported to the model but never undoes the workspace entry.
        #expect(result.status == .succeeded)
        let artifact = try #require(try AgentTaskContent.decode(result).artifactID)
        #expect(try await records.writerExecutions.workspace(artifact, agent: "writer").workspaceReady)
        #expect(try await workspace.list().first?.files["document.md"] == expectedSource)
        try await stopFixture()
        return
    }
    if [3, 4, 6].contains(mode) {
        if mode == 6 {
            let diagnostic = try #require(try AgentTaskContent.decode(result).event?.failure)
            #expect(diagnostic.category == "modelTransport" && diagnostic.code == "writer.network.timeout")
            #expect(diagnostic.stage == "Control request" && diagnostic.details["networkCode"] == "-1001")
            #expect(diagnostic.details["model"] == "writer-fixture" && diagnostic.details["inputID"] != nil)
            #expect(diagnostic.details["elapsedSeconds"] != nil && diagnostic.details["providerStage"] == "stream")
            #expect(await failureOutput.values.last?.category == .modelTransport)
            let saved = try await journal.readCurrent().current.turns.last?.modelRequests?.last
            #expect(saved?.failureDiagnostic == diagnostic.storageValue)
            #expect(await model.requests == 4)
            #expect(
                try await records.writerExecutions.request(scope.id, agent: "writer").failure?.contains(
                    "code=writer.network.timeout") == true)
        }

        #expect(result.status == .failed)
        #expect(try AgentTaskContent.decode(result).event?.kind == .failed)
        #expect(
            try await records.writerExecutions.request(scope.id, agent: "writer").status
                == (mode == 4 ? "interrupted" : "failed"))
        try await stopFixture()
        return
    }
    if cancels {
        #expect(result.status == .cancelled)
        #expect(try AgentTaskContent.decode(result).event?.kind == .cancelled)
        let saved = try await records.writerExecutions.request(scope.id, agent: "writer")
        let reason = mode == 16 ? "我们改天再写这份稿子" : "取消当前创作"
        #expect(saved.status == "cancelled" && saved.cancellationReason == reason)
        #expect(await model.requests == 1)
        #expect(try await workspace.list().isEmpty)
        try await stopFixture()
        return
    }
    #expect(result.status == .succeeded, "\(resultText)")
    if mode == 12 {
        #expect(sceneHidden)
        #expect(resultText == "Scope closed")
        #expect(await writer.status().lifecycle == .running)
        await writer.setSceneActive(true)
    }
    if mode == 7 { #expect(verifiedIndependent) }

    let artifact = try #require(try AgentTaskContent.decode(result).artifactID)
    let saved = try await records.writerExecutions.workspace(artifact, agent: "writer")
    #expect(saved.workspaceReady && saved.workspaceID == saved.id)
    #expect(try await records.writerExecutions.request(scope.id, agent: "writer").workspaceID == artifact)
    if !asks { #expect(pausedDelivery) }
    let evidence = await sink.signals.filter {
        $0.kind == .result && (try? AgentTaskContent.decode($0).event?.kind) == .completed
    }
    #expect(evidence.count == 1)
    #expect(try await workspace.list().first?.files["document.md"] == expectedSource)
    #expect(await model.requests == (mode == 9 ? 8 : asks || [8, 11].contains(mode) ? 7 : 6))
    #expect(try AgentTaskContent.decode(result).artifactID != nil)
    let current = try await journal.readCurrent().current
    let persistedCount = try await records.writerMessages.timelineCount(ownerID: current.id)
    #expect(
        persistedCount == (mode == 9 || asks ? 11 : [8, 11].contains(mode) ? 10 : 9)
            && current.turns.count == min(10, persistedCount),
        "scope=\(current.id), persisted=\(persistedCount), turns=\(current.turns.map(\.id))")
    #expect(
        current.turns.flatMap { $0.modelRequests ?? [] }.allSatisfy {
            $0.modelRequestStartedAt != nil && $0.firstTokenLatency != nil && $0.modelRequestCompletedAt != nil
        })
    #expect(current.turns.flatMap { $0.modelRequests ?? [] }.contains { $0.response.contains("流式创作") })
    if mode == 11 {
        let last = try #require(current.turns.last?.modelRequests?.last)
        #expect(last.toolCalls.count == 1)
        #expect(last.toolCalls.first?.name == "finish")
        let textRound = try #require(current.turns.dropLast(3).last)
        #expect(textRound.modelRequests?.last?.toolCalls.isEmpty == true)
        #expect(textRound.generationRounds?.contains { $0.resultsJSON.contains("writer.runtime") } != true)
    }
    let updates = await sink.signals.filter { $0.kind == .progress }.compactMap {
        try? AgentTaskContent.decode($0).event?.kind
    }
    #expect(updates.allSatisfy { $0 == .message })
    #expect(updates.count == (mode == 7 ? 0 : asks ? 2 : 1))
    let recordedCalls = current.turns.flatMap { $0.modelRequests ?? [] }.flatMap(\.toolCalls)
    #expect(recordedCalls.allSatisfy { $0.state == .completed || [7, 8, 12].contains(mode) && $0.state == .failed })
    if mode == 8 {
        let failure = try #require(recordedCalls.first { $0.state == .failed }?.failureDiagnostic)
        #expect(failure.category == "tool")
        #expect(failure.details["validationCode"] == "invalidParameters")
        #expect(failure.details["executed"] == "false")
    }
    try await stopFixture()
}

@Test(.actionCatalog) func artifactServiceIsolatesProjectsAndRejectsCrossTaskStreams() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = ArtifactWorkspace(
        disk: try DiskFileStore(root: root), catalog: try await workspaceFixtureRepositories().workspaces)
    let service = ArtifactService(workspace: workspace, present: { _, _, _, _ in "Rendered fixture" })
    func invocation(_ task: String, _ parameters: [String: String]) throws -> FunctionInvocation {
        .init(
            call: .init(
                actionPath: artifactFixturePath(parameters["command"] ?? ""),
                parameters: parameters.merging(["workspaceID": "workspace_1", "createWorkspace": "true"]) {
                    existing, _ in existing
                }),
            context: .init(
                source: "writer", sessionID: "session", inputID: task, workspaceEditorID: task,
                workspaceAccess: .delegatedEdit),
            executionID: UUID().uuidString, results: ActionReportStore())
    }
    let first = try await service.perform(
        invocation: invocation("one", ["command": "start", "workspaceID": "workspace_1", "createWorkspace": "true"]))
    let project = try #require(JSONDecoder().decode([String: String].self, from: Data(first.utf8))["workspaceID"])
    await #expect(throws: ArtifactWorkspaceError.busy) {
        try await service.perform(invocation: invocation("two", ["command": "start"]))
    }
    await #expect(throws: ArtifactWorkspaceError.busy) {
        try await service.perform(invocation: invocation("two", ["command": "start", "entry": "document.txt"]))
    }
    await #expect(throws: ArtifactWorkspaceError.busy) {
        try await service.perform(invocation: invocation("three", ["command": "start"]))
    }
    let edit = try await service.perform(
        invocation: invocation("one", ["command": "edit", "path": "index.html", "instruction": "Create"]))
    let stream = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(edit.utf8)).streamID
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await service.append(streamID: stream, editorID: "two", text: "wrong owner")
    }
    try await service.append(streamID: stream, editorID: "one", text: "<p>draft")
    try await service.release(editorID: "one")
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await service.append(streamID: stream, editorID: "one", text: "late")
    }
    let workspaceID = try #require(WorkspaceID(rawValue: project))
    let checkpoint = try #require(await workspace.checkpoint(for: workspaceID))
    #expect(checkpoint.draft.files["index.html"] == "<p>draft")
    #expect(try await workspace.list().isEmpty)
    _ = try await service.perform(invocation: invocation("three", ["command": "start"]))
    try await service.release(editorID: "two")
    try await service.release(editorID: "three")
}

private actor WriterLifetimeLatch {
    private(set) var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private func writerLifetimeInvocation(_ parameters: [String: String], session: String = "session")
    -> FunctionInvocation
{
    .init(
        call: .init(
            actionPath: artifactFixturePath(parameters["command"] ?? ""),
            parameters: parameters.merging(["workspaceID": "workspace_1", "createWorkspace": "true"]) {
                existing, _ in existing
            }),
        context: .init(
            source: "writer", sessionID: session, inputID: UUID().uuidString, workspaceEditorID: "delegate",
            workspaceAccess: .delegatedEdit),
        executionID: UUID().uuidString, results: ActionReportStore())
}

@Test(.actionCatalog) func writerFileToolsAcceptLargeInputsAndSessionHandles() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let service = ArtifactService(workspace: workspace, present: { _, _, _, _ in "fixture" })
    func call(_ parameters: [String: String]) async throws -> String {
        try await service.perform(invocation: writerLifetimeInvocation(parameters))
    }
    func decode(_ value: String) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: Data(value.utf8))
    }

    let path = String(repeating: "directory", count: 19) + "/document.txt"
    let title = String(repeating: "作品", count: 32)
    _ = try await call(["command": "start", "entry": path, "title": title])
    await #expect(throws: ArtifactWorkspaceError.invalidInstruction) {
        try await call(["command": "edit", "path": path, "instruction": ""])
    }
    let edit = try await call(["command": "edit", "path": path, "instruction": "Create document"])
    let prepared = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(edit.utf8))
    let stream = prepared.streamID
    #expect(prepared.path == path && prepared.instruction == "Create document")
    let query = String(repeating: "文本", count: 200)
    let source = query + "\n" + String(repeating: "A long line of text for the read fixture.\n", count: 640)
    try await service.append(streamID: stream, editorID: "delegate", text: source)
    _ = try await service.complete(streamID: stream, editorID: "delegate")

    struct ReadOutput: Decodable {
        let reference: String
        let content: String
        let nextOffset: Int
    }
    func read(_ parameters: [String: String]) async throws -> ReadOutput {
        let result = try await call(parameters.merging(["command": "read", "path": path]) { current, _ in current })
        return try JSONDecoder().decode(ReadOutput.self, from: Data(result.utf8))
    }
    let byLine = try await read(["line": "1", "limit": "700"])
    let byCharacter = try await read(["offset": "0", "limit": "30000"])
    #expect(byLine.content == source.split(separator: "\n").prefix(200).joined(separator: "\n") + "\n")
    #expect(byCharacter.content == String(source.prefix(12000)))
    var restored = byCharacter.content
    var cursor = byCharacter.nextOffset
    while cursor < source.count {
        let page = try await read(["offset": String(cursor), "limit": "30000"])
        try #require(page.nextOffset > cursor)
        restored += page.content
        cursor = page.nextOffset
    }
    #expect(restored == source)
    var references = [byLine.reference]
    for _ in 0..<129 {
        let read = try await read(["offset": "0", "limit": "1"])
        references.append(read.reference)
    }
    let related = try await call([
        "command": "edit", "path": "notes.txt", "instruction": "Write notes",
        "contextReferences": references.prefix(9).joined(separator: ","),
    ])
    let relatedEdit = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(related.utf8))
    #expect(relatedEdit.relatedFiles.count == 9)
    #expect(relatedEdit.relatedFiles.first?.text == byLine.content)
    #expect(relatedEdit.selection == nil && relatedEdit.projectFiles == [path])
    try await service.abort(streamID: relatedEdit.streamID, editorID: "delegate")

    struct SearchOutput: Decodable {
        let matches: [[String: String]]
    }
    let search = try await call(["command": "search", "query": query])
    let found = try JSONDecoder().decode(SearchOutput.self, from: Data(search.utf8))
    #expect(found.matches.map { $0["path"] } == [path])
    for number in 1...9 {
        let savepoint = try await decode(call(["command": "savepoint"]))
        #expect(savepoint["savepoint"] == "savepoint_\(number)")
    }
    _ = try await call(["command": "publish"])
    let project = try await workspace.project(#require(WorkspaceID(rawValue: "workspace_1")))
    #expect(project.title == title)
    #expect(project.files[path] == source)
    try await service.release(editorID: "delegate")
}

@Test(.actionCatalog) func writerStreamingRevocationRejectsLateWorkAndKeepsSelectionAcrossSessions() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let service = ArtifactService(workspace: workspace, present: { _, _, _, _ in "fixture" })
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "start"]))
    // Writer's one editor keeps its selected workspace when a delegation from another session continues it.
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "list"], session: "other"))
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "list"]))
    let response = try await service.perform(
        invocation: writerLifetimeInvocation(["command": "edit", "path": "index.html", "instruction": "Create"]))
    let stream = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(response.utf8)).streamID
    try await service.append(streamID: stream, editorID: "delegate", text: "<p>preserved</p>")
    let cancelledCompletion = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await service.complete(streamID: stream, editorID: "delegate")
    }
    await #expect(throws: CancellationError.self) { try await cancelledCompletion.value }
    await service.revoke(editorID: "delegate")
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await service.append(streamID: stream, editorID: "delegate", text: "late")
    }
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await service.complete(streamID: stream, editorID: "delegate")
    }
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await service.perform(invocation: writerLifetimeInvocation(["command": "publish"]))
    }
    // Cleanup remains legal after revocation and retains the partial draft.
    try await service.abort(streamID: stream, editorID: "delegate")
    try await service.release(editorID: "delegate")
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))
    #expect(try await workspace.checkpoint(for: id)?.draft.files["index.html"] == "<p>preserved</p>")
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "resume"]))
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await service.append(streamID: stream, editorID: "delegate", text: "old generation")
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await service.perform(invocation: writerLifetimeInvocation(["command": "rename", "title": "late"]))
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    try await service.shutdown()
    await #expect(throws: ArtifactWorkspaceError.closed) {
        try await service.perform(invocation: writerLifetimeInvocation(["command": "start"]))
    }
    try await records.shutdown()
}

@Test(.actionCatalog, arguments: [false, true])
@MainActor func writerStreamingCleanupJoinsEffectsAndDoesNotBlockSource(shutdown: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let entered = WriterLifetimeLatch()
    let cancelled = WriterLifetimeLatch()
    let unblock = WriterLifetimeLatch()
    let finished = WriterLifetimeLatch()
    let service = ArtifactService(
        workspace: workspace,
        describe: { _, _, subtitle in
            if subtitle == "slow" {
                await entered.open()
                // Deliberately noncooperative effect: cancellation must still join actual exit.
                await withTaskCancellationHandler {
                    await unblock.wait()
                } onCancel: {
                    Task { await cancelled.open() }
                }
            }
        },
        present: { _, _, _, _ in "fixture" })
    let actions = ActionsContainer()
    try actions.configure(
        BehaviorAssembly(capabilityModules: [EditorActionApp(workspace: service)]),
        cleanup: [{ try await service.shutdown() }])
    try actions.start()
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "start"]))
    let response = try await service.perform(
        invocation: writerLifetimeInvocation(["command": "edit", "path": "index.html", "instruction": "Create"]))
    let stream = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(response.utf8)).streamID
    try await service.append(streamID: stream, editorID: "delegate", text: "<p>first</p>")
    let preview = Task {
        try await service.perform(invocation: writerLifetimeInvocation(["command": "describe", "subtitle": "slow"]))
    }
    await entered.wait()
    // A slow window label update must not back up model content intake or overwrite its latest session.
    try await service.append(streamID: stream, editorID: "delegate", text: "<p>second</p>")
    let cleanup = Task {
        if shutdown { try await actions.stop() } else { try await service.release(editorID: "delegate") }
        await finished.open()
    }
    await cancelled.wait()
    #expect(await finished.opened == false)
    await #expect(throws: shutdown ? ArtifactWorkspaceError.closed : ArtifactWorkspaceError.conflict) {
        try await service.append(streamID: stream, editorID: "delegate", text: "late")
    }
    let repeated = Task {
        if shutdown { try await actions.stop() } else { try await service.release(editorID: "delegate") }
    }
    await unblock.open()
    await #expect(throws: CancellationError.self) { try await preview.value }
    try await cleanup.value
    try await repeated.value
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))
    #expect(try await workspace.checkpoint(for: id)?.draft.files["index.html"] == "<p>first</p><p>second</p>")
    if !shutdown {
        _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "resume"]))
        try await service.release(editorID: "delegate")
    }
    try await actions.stop()
    try await records.shutdown()
}

@Test(.actionCatalog) func writerShutdownJoinsPendingWorkspaceAdmission() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let entered = WriterLifetimeLatch()
    let cancelled = WriterLifetimeLatch()
    let unblock = WriterLifetimeLatch()
    let finished = WriterLifetimeLatch()
    let service = ArtifactService(
        workspace: workspace,
        present: { _, _, _, _ in
            await entered.open()
            await withTaskCancellationHandler {
                await unblock.wait()
            } onCancel: {
                Task { await cancelled.open() }
            }
            return "fixture"
        })
    let start = Task { try await service.perform(invocation: writerLifetimeInvocation(["command": "start"])) }
    await entered.wait()
    await #expect(throws: ArtifactWorkspaceError.busy) {
        try await service.perform(invocation: writerLifetimeInvocation(["command": "edit", "path": "index.html"]))
    }
    let close = Task {
        try await service.shutdown()
        await finished.open()
    }
    await cancelled.wait()
    #expect(await finished.opened == false)
    await unblock.open()
    await #expect(throws: CancellationError.self) { try await start.value }
    try await close.value
    await #expect(throws: ArtifactWorkspaceError.closed) {
        try await service.perform(invocation: writerLifetimeInvocation(["command": "resume"]))
    }
    try await records.shutdown()
}

@Test(.actionCatalog) func writerCleanupFailureRemainsVisibleAndFencesAdmission() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let service = ArtifactService(workspace: workspace, present: { _, _, _, _ in "fixture" })
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "start"]))
    let response = try await service.perform(
        invocation: writerLifetimeInvocation(["command": "edit", "path": "index.html", "instruction": "Create"]))
    let stream = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(response.utf8)).streamID
    try await service.append(streamID: stream, editorID: "delegate", text: "<p>draft</p>")
    // Explicit filesystem failure fixture: checkpoint cannot create files beneath a regular file.
    let directory = root.appendingPathComponent("writer/workspace_1")
    try FileManager.default.removeItem(at: directory)
    try Data("blocked".utf8).write(to: directory)
    await #expect(throws: NativeCleanupFailure.self) { try await service.release(editorID: "delegate") }
    await #expect(throws: NativeCleanupFailure.self) { try await service.release(editorID: "delegate") }
    await #expect(throws: ArtifactWorkspaceError.closed) {
        try await service.perform(invocation: writerLifetimeInvocation(["command": "resume"]))
    }
    await #expect(throws: NativeCleanupFailure.self) { try await service.shutdown() }
    await #expect(throws: NativeCleanupFailure.self) { try await service.shutdown() }
    try await records.shutdown()
}

@Test(.actionCatalog) func writerCancelledAdmissionCanResumeAfterRelease() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let entered = WriterLifetimeLatch()
    let unblock = WriterLifetimeLatch()
    let service = ArtifactService(
        workspace: workspace,
        present: { _, _, _, _ in
            if await !entered.opened {
                await entered.open()
                await unblock.wait()
                try Task.checkCancellation()
            }
            return "fixture"
        })
    let start = Task { try await service.perform(invocation: writerLifetimeInvocation(["command": "start"])) }
    await entered.wait()
    await service.revoke(editorID: "delegate")
    await unblock.open()
    await #expect(throws: CancellationError.self) { try await start.value }
    // start has already removed its session; release must still retire the revocation fence.
    try await service.release(editorID: "delegate")
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "resume"]))
    try await service.shutdown()
    try await records.shutdown()
}

private actor WriterCheckpointProbe: WorkspaceRepository {
    let base: any WorkspaceRepository
    let entered = WriterLifetimeLatch()
    let unblock = WriterLifetimeLatch()
    private var armed = false
    private(set) var wasCancelled = false
    init(base: any WorkspaceRepository) { self.base = base }
    func arm() { armed = true }
    func allocateWorkspace(title: String) async throws -> WorkspaceID { try await base.allocateWorkspace(title: title) }
    func directory() async throws -> [WorkspaceSummary] { try await base.directory() }
    func catalogPage(_ query: WorkspaceCatalogQuery) async throws -> WorkspaceCatalogPage {
        try await base.catalogPage(query)
    }
    func catalogEntry(_ id: WorkspaceID) async throws -> WorkspaceCatalogEntry? { try await base.catalogEntry(id) }
    func latestOpened() async throws -> WorkspaceCatalogEntry? { try await base.latestOpened() }
    func latestEdited() async throws -> WorkspaceCatalogEntry? { try await base.latestEdited() }
    func updateDescription(_ id: WorkspaceID, description: String) async throws {
        try await base.updateDescription(id, description: description)
    }
    func markOpened(_ id: WorkspaceID, at date: Date) async throws { try await base.markOpened(id, at: date) }
    func workspace(_ id: WorkspaceID) async throws -> WorkspaceSummary? { try await base.workspace(id) }
    func claim(_ id: WorkspaceID, expecting: UUID?, lease: UUID) async throws {
        try await base.claim(id, expecting: expecting, lease: lease)
    }
    func commit(_ value: WorkspaceSummary, lease: UUID) async throws {
        if armed {
            armed = false
            await entered.open()
            await unblock.wait()
            wasCancelled = Task.isCancelled
        }
        try await base.commit(value, lease: lease)
    }
    func release(_ id: WorkspaceID, lease: UUID) async throws { try await base.release(id, lease: lease) }
    func markDeleting(_ id: WorkspaceID) async throws { try await base.markDeleting(id) }
    func finishDeleting(_ id: WorkspaceID) async throws { try await base.finishDeleting(id) }
}

@Test(.actionCatalog, arguments: [false, true])
func writerCheckpointRevocationDistinguishesCommitFromCleanup(aborting: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let probe = WriterCheckpointProbe(base: records.workspaces)
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: probe)
    let service = ArtifactService(workspace: workspace, present: { _, _, _, _ in "fixture" })
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "start"]))
    let response = try await service.perform(
        invocation: writerLifetimeInvocation(["command": "edit", "path": "index.html", "instruction": "Create"]))
    let stream = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(response.utf8)).streamID
    try await service.append(streamID: stream, editorID: "delegate", text: "<p>checkpoint</p>")
    await probe.arm()
    let write = Task {
        if aborting {
            try await service.abort(streamID: stream, editorID: "delegate")
        } else {
            _ = try await service.complete(streamID: stream, editorID: "delegate")
        }
    }
    await probe.entered.wait()
    // A second mutation cannot enter while checkpoint persistence is suspended.
    await #expect(throws: ArtifactWorkspaceError.busy) {
        try await service.perform(invocation: writerLifetimeInvocation(["command": "rename", "title": "late"]))
    }
    await service.revoke(editorID: "delegate")
    let release = Task { try await service.release(editorID: "delegate") }
    await probe.unblock.open()
    if aborting {
        try await write.value
    } else {
        await #expect(throws: CancellationError.self) { try await write.value }
    }
    try await release.value
    #expect(await probe.wasCancelled == !aborting)
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))
    #expect(try await workspace.checkpoint(for: id)?.draft.files["index.html"] == "<p>checkpoint</p>")
    _ = try await service.perform(invocation: writerLifetimeInvocation(["command": "resume"]))
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await service.complete(streamID: stream, editorID: "delegate")
    }
    try await service.shutdown()
    try await records.shutdown()
}

private actor WriterRenderProbe {
    var prepared = 0
    func prepare() { prepared += 1 }
    var frames: [([String: String], Bool)] = []
    var status = "observed"
    func present(_ files: [String: String], _ preview: Bool) -> String {
        frames.append((files, preview))
        return "{\"status\":\"\(status)\"}"
    }
}

@Test(.actionCatalog) func writerControlsSearchPaginationAndDraftRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = ArtifactWorkspace(
        disk: try DiskFileStore(root: root), catalog: try await workspaceFixtureRepositories().workspaces)
    let probe = WriterRenderProbe()
    let service = ArtifactService(
        workspace: workspace, prepare: { _, _ in await probe.prepare() },
        present: { _, _, _, files in await probe.present(files, false) })
    func call(_ parameters: [String: String]) async throws -> String {
        try await service.perform(
            invocation: FunctionInvocation(
                call: .init(
                    actionPath: artifactFixturePath(parameters["command"] ?? ""),
                    parameters: parameters.merging(["workspaceID": "workspace_1", "createWorkspace": "true"]) {
                        existing, _ in existing
                    }),
                context: .init(
                    source: "writer", sessionID: "s", inputID: "t", workspaceEditorID: "t",
                    workspaceAccess: .delegatedEdit),
                executionID: UUID().uuidString, results: ActionReportStore()))
    }
    func strings(_ value: String) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: Data(value.utf8))
    }
    let started = try strings(await call(["command": "start"]))
    let workspaceID = try #require(started["workspaceID"])
    let namingProject = try #require(WorkspaceID(rawValue: workspaceID))
    #expect(started["entryExists"] == "true" && started["entryEmpty"] == "true")
    #expect(try await workspace.checkpoint(for: namingProject)?.draft.files == ["index.html": ""])
    #expect(try await workspace.published(namingProject) == nil)
    #expect(await probe.prepared == 1)
    let first = try await call([
        "command": "edit", "path": "index.html", "instruction": "Create", "title": "Simple flowchart",
    ])
    let initial = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(first.utf8))
    let stream = initial.streamID
    #expect(initial.selection?.start == 0 && initial.selection?.end == 0 && initial.selection?.selected == "")
    try await Task.sleep(for: .milliseconds(210))
    try await service.append(streamID: stream, editorID: "t", text: "<h1 class=diagram>Hello</h1>")
    _ = try await service.complete(streamID: stream, editorID: "t")
    #expect(await probe.frames.count == 1)  // Only the source window at startup; edits present nothing.
    #expect(try await workspace.checkpoint(for: namingProject)?.title == "Simple flowchart")
    _ = try await call(["command": "rename", "title": "Project flowchart"])
    #expect(try await workspace.checkpoint(for: namingProject)?.title == "Project flowchart")

    let read = try #require(
        JSONSerialization.jsonObject(with: Data(try await call(["command": "read", "path": "index.html"]).utf8))
            as? [String: Any])
    let reference = try #require(read["reference"] as? String)
    await #expect(throws: ArtifactWorkspaceError.invalidPath) {
        try await call(["command": "move", "path": "index.html", "destination": "../entry.css"])
    }

    let edit = try await call([
        "command": "edit", "path": "styles/a.css", "instruction": "Use selector", "contextReferences": reference,
    ])
    let prepared = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(edit.utf8))
    #expect(prepared.relatedFiles.first?.text.contains("class=diagram") == true)
    let live = prepared.streamID
    let css = (0..<40).map { ".diagram { --value: \($0); }" }.joined(separator: "\n")
    try await service.append(streamID: live, editorID: "t", text: css)
    _ = try await service.complete(streamID: live, editorID: "t")
    let count = await probe.frames.count
    let next = try await call(["command": "edit", "path": "note.txt", "instruction": "Write"])
    let nextID = try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(next.utf8)).streamID
    try await service.append(streamID: nextID, editorID: "t", text: "note")
    _ = try await service.complete(streamID: nextID, editorID: "t")
    #expect(await probe.frames.count == count)
    let search = try #require(
        JSONSerialization.jsonObject(
            with: Data(try await call(["command": "search", "query": ".diagram", "path": "styles"]).utf8))
            as? [String: Any])
    #expect(search["total"] as? Int == 40)
    #expect(search["nextOffset"] as? Int == 16)
    let page = try #require(
        JSONSerialization.jsonObject(
            with: Data(
                try await call(["command": "search", "query": ".diagram", "path": "styles", "offset": "32"]).utf8))
            as? [String: Any])
    #expect((page["matches"] as? [[String: String]])?.count == 8)
    #expect(page["nextOffset"] == nil)
    let point = try #require(strings(await call(["command": "savepoint"]))["savepoint"])
    _ = try await call(["command": "read", "path": "styles/a.css"])
    _ = try await call(["command": "move", "path": "styles", "destination": "assets"])
    #expect(
        try JSONDecoder().decode([[String: String]].self, from: Data(await call(["command": "list"]).utf8)).contains {
            $0["path"] == "assets/a.css"
        })
    let diff = try await call(["command": "diff", "savepoint": point])
    #expect(diff.contains("firstChangedLine"))
    _ = try await call(["command": "restore", "savepoint": point])
    #expect(
        try JSONDecoder().decode([[String: String]].self, from: Data(await call(["command": "list"]).utf8)).contains {
            $0["path"] == "styles/a.css"
        })
    // Render evidence belongs to Web and is checked by Writer; Editor publishes the draft it holds.
    let result = try strings(await call(["command": "publish", "description": "Diagram with a styled heading"]))
    #expect(Set(result.keys) == ["workspaceID", "summary"])
    #expect(try await workspace.project(namingProject).title == "Project flowchart")
    #expect(try await workspace.catalogEntry(namingProject)?.description == "Diagram with a styled heading")
    try await service.release(editorID: "t")
    let resumed = try strings(await call(["command": "resume", "workspaceID": workspaceID]))
    #expect(resumed["entryExists"] == "true" && resumed["entryEmpty"] == "false")
    #expect(try await workspace.checkpoint(for: namingProject) == nil)
    let published = try await workspace.project(namingProject)
    #expect(published.title == "Project flowchart")
    #expect(published.files["index.html"] == "<h1 class=diagram>Hello</h1>")

    #expect(await probe.prepared == 1)
    try await service.release(editorID: "t")
    _ = try await call(["command": "start", "workspaceID": workspaceID])
    #expect(await probe.prepared == 2)
    try await service.release(editorID: "t")
}

@Test func writerHistoryPersistsExactRequestsAndSeparatesAssistantInSQLite() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let database = try SQLiteRepositories(url: url)
    let assistant = try await database.assistantConversations.current()
    let store = WriterHistoryStore(
        records: try WriterRecordStore(repository: database.writerMessages, logs: database.logs))
    let task = try await database.seedDelegation(
        workspaceID: nil, goal: "绘图", input: "画一张图", sourceDialog: assistant.id, agent: "writer")
    try await database.writerExecutions.prepareWorkspace(
        workspaceID: task.id, delegateID: task.delegateID, agent: "writer")
    let history = WriterHistory(
        store: store, delegateID: task.delegateID, goal: "画一张图 · project abc")
    let definition =
        #"{"type":"function","function":{"name":"read","parameters":{"type":"object","properties":{"path":{"type":"string"},"offset":{"type":"string"}},"required":["path"]}}}"#
    let request = try ChatRequest(
        messages: [.init(role: .system, content: "Writer policy"), .init(role: .user, content: "<h1>中文 🌍</h1>")],
        maximumOutputTokens: 2048, temperature: 0.2,
        tools: [try ChatToolDefinition(declaration: Data(definition.utf8))])
    let id = try await history.begin(request, phase: "内容", path: "index.html")
    try await history.dispatched(id)
    try await history.recording(AgentModelRequestRecording(request).snapshot(initial: true), id: id)
    let timing = ChatTiming()
    timing.start()
    timing.recordText("<h1>完成</h1>")
    try await history.timing(try #require(timing.snapshot), id: id)
    try await history.event(.text("<h1>完成</h1>"), id: id)
    let largeArguments = String(
        decoding: try JSONEncoder().encode([
            "path": "index.html", "offset": String(repeating: "1", count: 600_000),
        ]), as: UTF8.self)
    try await history.event(
        .toolCall(.init(id: "call", name: "read", argumentsJSON: largeArguments)),
        id: id)
    try await history.event(.usage(try .init(input: 5, generated: 7, total: 12)), id: id)
    try await history.event(.finished(.stop), id: id)
    try await history.finish(id)
    try await history.toolOutcome("call", output: "Saved artifact abc")
    // An input-only checkpoint must not overwrite this request's structured tool catalog.
    try await store.recordExecutionFailure("host cleanup fixture", for: id)
    try await store.checkpoint()
    let nextRequest = try ChatRequest(messages: [
        .init(
            role: .assistant, content: "",
            toolCalls: [
                .init(id: "call", name: "read", argumentsJSON: largeArguments)
            ]),
        .init(role: .tool, content: "Saved artifact abc", toolCallID: "call"),
    ])
    let largeSnapshot = try await history.begin(nextRequest, phase: "control")
    try await history.dispatched(largeSnapshot)
    try await history.recording(AgentModelRequestRecording(nextRequest).snapshot(initial: true), id: largeSnapshot)
    try await history.finish(largeSnapshot)
    try await store.recordHostFinalization(
        String(
            decoding: try JSONEncoder().encode([
                "origin": "writer.runtime", "operation": "finalize", "status": "failed",
                "error": String(describing: WriterNetworkFixtureFailure()),
            ]), as: UTF8.self), for: largeSnapshot)
    try await store.checkpoint(inputID: largeSnapshot)

    let cancelled = try await history.begin(request, phase: "控制")

    try await history.dispatched(cancelled)
    try await history.event(.text("partial"), id: cancelled)
    try await history.finish(cancelled, error: CancellationError())
    let failed = try await history.begin(request, phase: "Control request")
    try await history.dispatched(failed)
    let diagnostic = WriterDiagnostics.make(
        WriterNetworkFixtureFailure(), stage: "Control request",
        details: ["model": "fixture", "elapsedSeconds": "60.030"])
    try await history.finish(failed, error: WriterNetworkFixtureFailure(), diagnostic: diagnostic)
    let dialog = try await store.readCurrent().current.id
    #expect(dialog != assistant.id)
    #expect(try database.assistantMessages.messages(dialog: assistant.id, after: nil, limit: 20).isEmpty)
    try await database.endSeedDelegation(task.delegateID, status: "failed", failure: "fixture")
    try await database.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    let restored = WriterHistoryStore(
        records: try WriterRecordStore(repository: reopened.writerMessages, logs: reopened.logs))
    let restoredTask = try await reopened.writerExecutions.workspace(task.id, agent: "writer")
    #expect(restoredTask.workspaceID != dialog)
    let value = try await WriterRecordStore(repository: reopened.writerMessages, logs: reopened.logs)
        .read(dialog)
    let record = try #require(value.turns.first { $0.id == id })
    #expect(record.temperature == 0.2)
    #expect(record.maximumOutputTokens == 2048)
    let modelRequest = try #require(record.modelRequests?.first)
    #expect(modelRequest.requestParametersJSON?.contains("中文 🌍") == true)
    #expect(modelRequest.response == "<h1>完成</h1>")
    #expect(modelRequest.decisionMetadata?.workspaceID == task.id)
    let snapshotJSON = try #require(
        value.turns.first { $0.id == largeSnapshot }?.modelRequests?.first?.requestParametersJSON)
    let snapshotRoot = try #require(JSONSerialization.jsonObject(with: Data(snapshotJSON.utf8)) as? [String: Any])
    let snapshotMessages = try #require(snapshotRoot["messages"] as? [[String: Any]])
    let snapshotCalls = try #require(snapshotMessages.first?["toolCalls"] as? [[String: String]])
    #expect(snapshotCalls.first?["argumentsJSON"] == largeArguments)
    #expect(modelRequest.toolCalls.first?.argumentsJSON == largeArguments)
    #expect(modelRequest.toolCalls.first?.output == "Saved artifact abc")
    #expect(modelRequest.toolCalls.first?.state == .completed)
    #expect(modelRequest.tokenUsage?.total == 12)
    #expect(modelRequest.finishReason == "stop")
    #expect(modelRequest.modelRequestStartedAt == timing.snapshot?.startedAt)
    #expect(modelRequest.firstTokenLatency == timing.snapshot?.firstTokenLatency)
    #expect(modelRequest.modelRequestCompletedAt != nil)
    let restoredRun = try await reopened.writerExecutions.request(task.delegateID, agent: "writer")
    #expect(restoredRun.finishedAt != nil)
    #expect(
        try await reopened.writerExecutions.requests(task.id, agent: "writer").first?.finishedAt
            == restoredRun.finishedAt
    )

    let container = await WriterContainer()
    try await container.configureHistory(
        messages: reopened.writerMessages, executions: reopened.writerExecutions,
        communications: reopened.agentMessages,
        logs: reopened.logs)
    let controller = try #require(await container.records)
    let opening = try #require(modelRequest.messageID)
    let taskKey = try reopened.agentTasks.update(session: "archive", agent: "writer", text: "Read", requestID: opening)
    try reopened.agentTasks.end(session: "archive", agent: "writer", id: taskKey, outcome: .failed("fixture"))
    let edit = try #require(try await controller.edits(workspaceID: task.id, query: "", before: nil).items.first)
    let requestPage = try await controller.editMessages(workspaceID: task.id, scope: edit.id, after: 0)
    #expect(requestPage.items.first?.title == "Read index.html")
    #expect(requestPage.items.first?.statusTitle == "Completed")
    let firstID = try #require(modelRequest.messageID)
    let firstDetail = try await controller.requestDetail(firstID)
    #expect(firstDetail.summary.number == requestPage.items.first?.number)
    #expect(firstDetail.request?.temperature == 0.2 && firstDetail.request?.maximumOutputTokens == 2048)
    #expect(firstDetail.finalization == nil && firstDetail.toolSources.isEmpty)
    let nextID = try #require(value.turns.first { $0.id == largeSnapshot }?.modelRequests?.first?.messageID)
    let nextDetail = try await controller.requestDetail(nextID)
    #expect(nextDetail.toolSources == ["call": firstID])
    #expect(nextDetail.request?.state == .completed)
    #expect(nextDetail.finalization?.state == .failed && nextDetail.finalization?.error != nil)
    #expect(nextDetail.request?.maximumOutputTokens == nil)
    let sameRound = try reopened.writerMessages.detailContext(firstID, toolCallIDs: ["call"])
    #expect(sameRound.toolSources.isEmpty)
    let completedTask = try await controller.workspace(task.id)
    let stored = try await reopened.writerExecutions.workspace(task.id, agent: "writer")
    #expect(completedTask.updatedAt == stored.contentUpdatedAt)
    let listed = try #require(try await controller.workspaces(before: nil).items.first)
    #expect(listed.updatedAt == completedTask.updatedAt && listed.requestCount == completedTask.requestCount)
    #expect(completedTask.startedAt != nil && completedTask.requestCount > 0)
    let continuation = try await reopened.seedDelegation(
        workspaceID: task.id, goal: "revise", input: "revise", sourceDialog: nil, agent: "writer")
    let activeTask = try await controller.workspace(task.id)
    #expect(activeTask.startedAt == completedTask.startedAt && activeTask.updatedAt == completedTask.updatedAt)
    #expect(activeTask.requestCount == completedTask.requestCount)
    try await reopened.endSeedDelegation(continuation.delegateID, status: "completed", failure: nil)

    #expect(value.turns.first { $0.id == cancelled }?.state == .cancelled)
    let failure = try #require(value.turns.first { $0.id == failed }?.modelRequests?.last?.failureDiagnostic)
    #expect(failure == diagnostic.storageValue && failure.details["networkCode"] == "-1001")
    let resumedContext = try await WriterHistory(
        store: restored, delegateID: continuation.delegateID, goal: "Continue"
    ).restoredContext().messages
    #expect(resumedContext.isEmpty)

    let projection = try JSONDecoder().decode(HistoryConversation.self, from: JSONEncoder().encode(value))
    let timed = try #require(projection.turns.first { $0.id == id }?.modelRequests?.first)
    #expect(WriterRecordPresentation.contentPath(timed) == "index.html")
    let inputTools = try #require(try WriterRecordPresentation.tools(timed))
    #expect(inputTools.map(\.alias) == ["read"])
    #expect(inputTools.first?.required == ["path"])
    #expect(inputTools.first?.definitionJSON == definition)
    let contentOnly = try #require(projection.turns.first { $0.id == largeSnapshot }?.modelRequests?.first)
    #expect(try WriterRecordPresentation.tools(contentOnly)?.isEmpty == true)
    let selectedDetail = try await restored.message(try #require(modelRequest.messageID))
    let selectedUI = try JSONDecoder().decode(HistoryConversation.self, from: JSONEncoder().encode(selectedDetail))
    let selectedRequest = try #require(selectedUI.turns.first?.modelRequests?.first)
    #expect(try WriterRecordPresentation.tools(selectedRequest)?.first?.definitionJSON == definition)
    #expect(timed.modelRequestCompletedAt == modelRequest.modelRequestCompletedAt)
    #expect(!WriterRecordPresentation.firstToken(timed).contains("未知"))
    #expect(!WriterRecordPresentation.requestDuration(timed, at: Date()).contains("未知"))

    let projected = try #require(projection.turns.first { $0.id == failed }?.modelRequests?.last?.failureDiagnostic)
    #expect(projected.category == failure.category && projected.details == failure.details)
    try await restored.clearRequestLogs(requestID: nil)
    let clearedDetail = try await controller.requestDetail(nextID)
    #expect(clearedDetail.request?.logsCleared == true && clearedDetail.request?.temperature == nil)
    #expect(clearedDetail.toolSources == nextDetail.toolSources && clearedDetail.finalization?.state == .failed)
    let cleared = try await WriterRecordStore(repository: reopened.writerMessages, logs: reopened.logs).read(dialog)
    let toolInput = try #require(cleared.turns.first { $0.id == largeSnapshot }?.modelRequests?.first)
    #expect(toolInput.logsCleared == true && toolInput.requestParametersJSON == nil)
    #expect(
        toolInput.inputMessages == [
            .init(role: .tool, content: "Saved artifact abc", toolCallID: "call", toolName: "read")
        ])
    let clearedProjection = try JSONDecoder().decode(HistoryConversation.self, from: JSONEncoder().encode(cleared))
    #expect(
        clearedProjection.turns.first { $0.id == largeSnapshot }?.modelRequests?.first?.inputMessages?.first?.toolName
            == "read")
    let clearedRequest = try #require(clearedProjection.turns.first { $0.id == id }?.modelRequests?.first)
    #expect(WriterRecordPresentation.contentPath(clearedRequest) == "index.html")
    #expect(try WriterRecordPresentation.tools(clearedRequest)?.first?.definitionJSON == definition)
    let clearedContent = try #require(clearedProjection.turns.first { $0.id == largeSnapshot }?.modelRequests?.first)
    #expect(try WriterRecordPresentation.tools(clearedContent)?.isEmpty == true)
    try await reopened.shutdown()
}

@Test func writerResumesRevisionsAtTheirRecordedBoundariesWithoutPromptLogs() async throws {
    let database = try SQLiteRepositories.temporary()
    let store = WriterHistoryStore(
        records: try WriterRecordStore(repository: database.writerMessages, logs: database.logs))
    let task = try await database.seedDelegation(
        workspaceID: nil, goal: "Design", input: "Design", sourceDialog: nil, agent: "writer")
    let history = WriterHistory(store: store, delegateID: task.delegateID, goal: "Design")
    let request = try ChatRequest(messages: [.init(role: .user, content: "Design")])
    for (index, count) in [0, 1, 1].enumerated() {
        let id = try await history.begin(request, phase: "Control request", revisionCount: count)
        try await history.dispatched(id)
        try await history.event(.text("Step \(index)"), id: id)
        try await history.finish(id)
    }
    try await store.clearRequestLogs(requestID: nil)
    let revisions = ["Keep it simple", "Keep it simple"]
    let restored = try await history.restoredContext(revisions: revisions)
    let assignment = try WriterAssignment(goal: "Design", revisions: revisions)
    let window = WriterContextWindow(history: [], assignment: assignment, restored: restored)
    #expect(
        window.messages.map(\.content) == [
            "Design", "Step 0", "Keep it simple", "Step 1", "Step 2", "Keep it simple",
        ])
    // If restoration clips the beginning, the original input must not reappear as a new user request.
    let large = try await history.begin(request, phase: "Control request", revisionCount: 2)
    try await history.dispatched(large)
    try await history.event(.text(String(repeating: "x", count: 32001)), id: large)
    try await history.finish(large)
    let clipped = try await history.restoredContext(revisions: revisions)
    let resumed = WriterContextWindow(history: [], assignment: assignment, restored: clipped)
    #expect(resumed.messages.isEmpty)
    #expect(assignment.original.contains("Design"))
    try await database.shutdown()
}

@Test func writerHistoryRecordsActualImagesWithoutPublishingMediaFiles() async throws {
    let records = try SQLiteRepositories.temporary()
    let files = try MemoryFileStore()
    let photos = MediaStore(repository: records.media, files: files)
    let store = WriterHistoryStore(
        records: try WriterRecordStore(repository: records.writerMessages, logs: records.logs))
    let task = try await records.seedDelegation(
        workspaceID: nil, goal: "Inspect", input: "Render", sourceDialog: nil, agent: "writer")
    let history = WriterHistory(store: store, delegateID: task.delegateID, goal: "Inspect")
    let bytes = Data([1, 2, 3])  // Byte preservation fixture; not native image decoding.
    let request = try ChatRequest(messages: [
        .init(role: .user, content: "Render", images: [try .init(id: "screenshot", data: bytes)])
    ])
    let id = try await history.begin(request, phase: "Control request")
    try await history.dispatched(id)
    try await history.recording(AgentModelRequestRecording(request).snapshot(initial: true), id: id)
    try await history.event(.text("Observed screenshot"), id: id)
    try await history.finish(id)
    let turn = try #require(await store.readCurrent().current.turns.first)
    let record = try #require(turn.modelRequests?.first)
    #expect(record.requestParametersJSON == nil)
    #expect(record.inputMessages == [.init(role: .user, content: "Render")])
    let detail = try await store.message(try #require(record.messageID))
    let payload = try #require(detail.turns.first?.modelRequests?.first?.requestParametersJSON)
    #expect(HistoryRecordedImages.data("screenshot", json: payload) == bytes)
    #expect(try await photos.albumPage().items.isEmpty)
    #expect(try await files.listObjects(cursor: nil, limit: 128).keys.isEmpty)
    let before = try await history.restoredContext().messages
    try await store.clearRequestLogs(requestID: nil)
    let after = try await history.restoredContext().messages
    #expect(before.map(\.content) == after.map(\.content))
    #expect(after.contains { $0.role == .assistant && $0.content == "Observed screenshot" })
    #expect(
        try await store.message(try #require(record.messageID)).turns.first?.modelRequests?.first?.logsCleared == true)
    try await records.shutdown()
}

private actor WriterStartupProbe {
    var partial = false
    func sawPartial() { partial = true }
    var shown = false
    func mark() { shown = true }
    var emptyDraftPresentations = 0
    func markEmptyDraft() { emptyDraftPresentations += 1 }
}

@Test func delegatedWriterTasksKeepIdentityDirectoryAndNativeHistoryAcrossRuns() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let database = try SQLiteRepositories(url: url)
    let source = try await database.assistantConversations.current()
    let first = try await database.seedDelegation(
        workspaceID: nil, goal: "画流程图", input: "用户原始请求", sourceDialog: source.id, agent: "writer")
    let project = first.id
    try await database.writerExecutions.prepareWorkspace(
        workspaceID: first.id, delegateID: first.delegateID, agent: "writer")
    let journal = WriterHistoryStore(
        records: try WriterRecordStore(repository: database.writerMessages, logs: database.logs))
    let history = WriterHistory(
        store: journal, delegateID: first.delegateID, goal: "画流程图", modelName: "fixture-model")
    let request = try ChatRequest(
        messages: [.init(role: .system, content: "policy"), .init(role: .user, content: "画流程图")],
        maximumOutputTokens: 2048, temperature: 0.2)
    let input = try await history.begin(request, phase: "Control request")
    try await history.dispatched(input)
    try await history.recording(AgentModelRequestRecording(request).snapshot(initial: true), id: input)
    try await history.event(.text("先读文件"), id: input)
    try await history.event(
        .toolCall(.init(id: "read-1", name: "read", argumentsJSON: "{\"path\":\"document.md\"}")), id: input)
    try await history.finish(input)
    try await history.toolOutcome("read-1", output: "node A")
    let migrated = try await history.restoredContext(availableTools: ["replace"])
    #expect(migrated.messages.allSatisfy { $0.role != .tool && $0.toolCalls.isEmpty })
    let evidence = try #require(migrated.notices[.recoveredEvidence])
    #expect(evidence.contains("Earlier tool evidence") && evidence.contains("node A"))
    try await database.endSeedDelegation(first.delegateID, status: "completed")
    let second = try await database.seedDelegation(
        workspaceID: first.id, goal: "改为蓝色", input: "继续改成蓝色", sourceDialog: source.id, agent: "writer")
    #expect(second.id == first.id && second.delegateID != first.delegateID)
    #expect(second.workspaceID == first.workspaceID && second.workspaceID == project && second.title == "画流程图")
    let restored = try await WriterHistory(
        store: journal, delegateID: second.delegateID, goal: "改为蓝色"
    )
    .restoredContext().messages
    #expect(restored.isEmpty)
    #expect(try await journal.ownerHistory(first.workspaceID).turns.count == 1)
    try await journal.clearRequestLogs(requestID: nil)
    let afterClear = try await WriterHistory(
        store: journal, delegateID: second.delegateID, goal: "改为蓝色"
    ).restoredContext().messages
    #expect(afterClear.map(\.content) == restored.map(\.content))
    #expect(afterClear.isEmpty)
    await #expect(throws: (any Error).self) {
        try await database.writerExecutions.prepareWorkspace(
            workspaceID: first.id, delegateID: first.delegateID, agent: "writer")
    }
    try await database.endSeedDelegation(second.delegateID, status: "cancelled")
    let third = try await database.seedDelegation(
        workspaceID: nil, goal: "新作品", input: "另画一张", sourceDialog: source.id, agent: "writer")
    #expect(
        third.id != first.id && third.workspaceID != first.workspaceID && !third.workspaceReady
            && third.workspaceID == third.id)
    #expect(try await journal.readCurrent().current.id == database.writerMessages.current().id)
    try await database.endSeedDelegation(third.delegateID, status: "failed", failure: "fixture failure")
    let resumedAgain = try await database.seedDelegation(
        workspaceID: first.id, goal: "再次修改", input: "修改旧任务", sourceDialog: source.id, agent: "writer")
    #expect(resumedAgain.workspaceID == project && resumedAgain.workspaceID == first.workspaceID)
    let earlierContext = try await WriterHistory(
        store: journal, delegateID: resumedAgain.delegateID, goal: "再次修改"
    ).restoredContext().messages
    #expect(earlierContext.isEmpty)
    try await database.endSeedDelegation(resumedAgain.delegateID, status: "completed")
    // Writer histories have no cascading ownership by the requesting Assistant dialog.
    _ = try await database.assistantConversations.rotate(source.id)
    try await database.assistantConversations.deleteDialog(source.id)
    #expect(try await database.writerExecutions.workspace(first.id, agent: "writer").workspaceID == project)
    await #expect(throws: RecordStorageError.invalidRecord) {
        try await database.writerExecutions.workspaces(agent: "assistant", before: nil, limit: 20)
    }
    try await database.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    #expect(
        try await reopened.writerExecutions.request(resumedAgain.delegateID, agent: "writer").workspaceID == first.id)
    let runs = try await reopened.writerExecutions.requests(first.id, agent: "writer")
    #expect(runs.count == 3 && runs[1].status == "cancelled" && runs.last?.status == "completed")
    let records = WriterHistoryStore(
        records: try WriterRecordStore(repository: reopened.writerMessages, logs: reopened.logs))
    let full = try await records.ownerHistory(first.workspaceID)
    #expect(full.turns.first?.model == "")
    #expect(full.turns.first?.modelRequests?.first?.decisionMetadata?.delegateID == first.delegateID)
    try await reopened.shutdown()
}

@Test func writerCleanupFailureKeepsPrimaryNetworkCauseAndCleanupCause() throws {
    let network = WriterNetworkFixtureFailure()
    let storage = StorageFailure(component: "writer-files", operation: "release", underlying: FileStorageError.busy)
    let report = WriterDiagnostics.make(
        WriterCleanupFailure(primary: network, cleanup: storage), stage: "Control request")
    #expect(report.category == "cleanup" && report.causes.count == 2)
    #expect(report.causes[0].code == "writer.network.timeout" && report.causes[0].details["networkCode"] == "-1001")
    #expect(report.causes[1].category == "storage" && report.causes[1].stage == "Cleanup")
    #expect(
        try JSONDecoder().decode(ModelFailureDiagnostic.self, from: JSONEncoder().encode(report))
            == report.storageValue)
}

@Test func writerProviderRejectionsKeepServiceCategory() {
    struct Fixture: ChatFailureProviding { let chatFailure: ChatFailureDiagnostic }
    let diagnostic = WriterDiagnostics.make(
        Fixture(chatFailure: .init(.providerFailure, stage: .event, providerCode: "credit_balance_exhausted")),
        stage: "Control request")
    #expect(diagnostic.category == "modelProvider" && diagnostic.code == "writer.provider.failed")
    #expect(diagnostic.details["providerCode"] == "credit_balance_exhausted")
    #expect(!diagnostic.message.contains("协议"))
    #expect(WriterDiagnostics.output(diagnostic).category == .modelResponse)
}

@Test func writerWorkflowFailureKeepsCancelledRequestAsSecondaryEvidence() {
    let cancelled = WriterDiagnostics.make(
        CancellationError(), stage: "File content request", details: ["inputID": "fixture"])
    let diagnostic = WriterDiagnostics.make(WriterFailure.invalidOutput, stage: "创作执行", request: cancelled)
    #expect(diagnostic.code == "writer.invalidOutput" && diagnostic.category == "workflow")
    #expect(diagnostic.causes.first?.code == "writer.cancelled")
}

/// The fake Writer endpoint commits exactly the same trusted completion evidence as production.
func fixtureWriterCompletion(
    _ content: AgentTaskContent, scope: AgentTaskScope, status: AgentTaskSignal.Status,
    executions: any WriterExecutionRepository
) async throws -> AgentTaskResponse {
    let run = try await executions.request(scope.id, agent: "writer")
    let event = try #require(content.event)
    let canonical = try AgentTaskContent(
        text: content.text, stage: .completed,
        interactionID: content.interactionID, artifactID: content.artifactID,
        event: .init(
            sequence: event.sequence, kind: event.kind, windowID: event.windowID, failure: event.failure,
            eventID: event.eventID))
    let report = try AgentTaskResponse(canonical.signal(.result, scope: scope, status: status))
    try await executions.completeRequest(
        run.delegateID, eventID: event.eventID,
        status: status == .succeeded ? "completed" : status.rawValue,
        failure: status == .failed ? content.text : nil, cancellationReason: nil)
    return report
}

private actor WriterModelCount {
    var count = 0
    func acquire() -> ChatModel {
        count += 1
        return ChatModel(capability: WriterNativeFixture(asks: false), modelName: "independent-fixture")
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func writerCompletesTwentyTasksWhileProgressReportsAreDropped() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let recordsURL = root.appendingPathComponent("records.sqlite")
    let records = try SQLiteRepositories(url: recordsURL)
    let workspace = ArtifactWorkspace(
        disk: try DiskFileStore(root: root.appendingPathComponent("files")),
        catalog: records.workspaces)
    let artifacts = ArtifactService(workspace: workspace, present: { _, _, _, _ in "Rendered fixture" })
    let renderer = await WriterRenderFake(workspace: workspace)
    let islandState = await IslandState()
    await islandState.setAvailable(true)
    let islandService = await IslandPresentationService(state: islandState)
    let models = WriterModelCount()
    let assembly = try BehaviorAssembly(
        capabilityModules: [
            AgentTaskActionApp(), WorkspaceActionApp(editor: artifacts, vim: nil, renderer: renderer),
            EditorActionApp(workspace: artifacts), WebActionApp(workspaces: renderer),
            UIIsland(activities: IslandActivities(island: islandService)),
        ], rootFunctions: SystemActionApp.functions)
    let writer = try WriterAgent(
        capabilityTree: fixtureCapabilityTree(ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly))),
        model: { await models.acquire() }, streaming: artifacts,
        history: WriterHistoryStore(
            records: try WriterRecordStore(repository: records.writerMessages, logs: records.logs)),
        executions: records.writerExecutions, communications: records.agentMessages, tasks: records.agentTasks)
    let sink = WriterResultSink(blocksReports: true)
    let session = UUID().uuidString
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let manager = AgentManager()
    try await manager.register(sink, sessionID: session)
    try await manager.register(writer)
    let input = AgentPeerTransport(manager: manager, policy: policy)
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: assembly.tools, policy: policy, sink: { _ in })
    let writerOutput = try await output.bindOutput(for: writer)
    await writer.bind(
        execution: writerOutput.execution, peer: writerOutput.peer, messaging: try await output.messaging(for: .writer))
    try await manager.start(.writer)
    _ = try await output.bindOutput(for: sink)
    let port = WriterTestRequester(port: try await output.messaging(for: .assistant), receiver: sink, records: records)
    var runs: [String] = []
    for index in 0..<20 {
        let message = AgentTaskRequest(text: "Write greeting \(index)")
        let receipt = try await sendWriterMessage(message, through: port, records: records, session: session)
        #expect(receipt.rejected.isEmpty)
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while true {
            let run = try? await records.writerExecutions.request(message.id, agent: "writer")
            if run?.status == "completed", run?.retirement == "done" { break }
            guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await writer.workers.isEmpty)
        let scope = AgentTaskScope(
            id: message.id, requester: .assistant, executor: .writer, sessionID: session, execution: .background)
        await #expect(throws: CommunicationError.scopeClosed) {
            try await manager.taskExecutions(scope)
        }
        runs.append(message.id)
        // `finish` keeps each workspace open; close it so the next delegation stays under the open limit.
        for id in await artifacts.openWorkspaceIDs(editorID: AgentTaskScope.writerEditorID) {
            _ = try await artifacts.perform(
                invocation: FunctionInvocation(
                    call: .init(
                        actionPath: .init(domain: "Editor", module: "", function: "closeWorkspace"),
                        parameters: ["workspaceID": id]),
                    context: .init(
                        source: "writer", sessionID: session, inputID: UUID().uuidString,
                        workspaceEditorID: AgentTaskScope.writerEditorID, workspaceAccess: .delegatedEdit),
                    executionID: UUID().uuidString, results: ActionReportStore()))
        }
    }
    let presentationDeadline = ContinuousClock.now.advanced(by: .seconds(3))
    let latest = try #require(runs.last) + ":completed"
    while await islandState.detailActivity?.content.expansionID != latest {
        guard ContinuousClock.now < presentationDeadline else { throw WriterFailure.incomplete }
        try await Task.sleep(for: .milliseconds(10))
    }
    let finishedTasks = try records.agentTasks.history(agent: "writer", before: nil, limit: 20)
    #expect(finishedTasks.count == 20)
    #expect(finishedTasks.allSatisfy { $0.startRequestID != nil && $0.endRequestID != nil && $0.status == .completed })
    #expect(await models.count == 20)
    #expect(await sink.signals.allSatisfy { $0.kind == .result })
    #expect(await !sink.rejectedReports.isEmpty)
    #expect(await sink.retirements.isEmpty)
    var diagnostics = try await input.observeTasks().makeAsyncIterator()
    let trace = try #require(await diagnostics.next())
    let terminalRuns = trace.records.compactMap { record -> String? in
        guard case .retirement(_, let task, _) = record,
            task.kind == .result, task.status == .succeeded
        else { return nil }
        return task.scope.id
    }
    #expect(terminalRuns.count == runs.count)
    #expect(Set(terminalRuns) == Set(runs))
    #expect(try await workspace.list().count == 20)
    await writer.stop()
    await port.close()
    await output.shutdown()
    try await records.shutdown()
    await islandState.stop()
}

private struct WriterPermanentFixtureFailure: Error, ChatFailureProviding {
    let chatFailure = ChatFailureDiagnostic(.httpStatus, stage: .http, statusCode: 401)
}
private actor WriterBatchFailureModel: ChatCapability {
    nonisolated var availability: CapabilityAvailability { .available }
    nonisolated let supportsToolCalls = true
    var calls = 0
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        calls += 1
        if request.tools.isEmpty { throw WriterPermanentFixtureFailure() }
        let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
        for (id, command) in [("edit", "edit"), ("later", "list")] {
            try pair.emitter.yield(
                .toolCall(.init(id: id, name: command, argumentsJSON: "{}")))
        }
        try pair.emitter.yield(.finished(.toolCalls))
        pair.emitter.finish()
        return pair.session
    }
}
private actor WriterBatchEffectProbe {
    var calls: [String] = []
    var aborted = false
    func execute(_ call: ChatToolCall) -> WriterToolOutcome {
        calls.append(call.id)
        return .write(.init(streamID: "stream", path: "index.html", instruction: "Create demo"))
    }
    func abort() { aborted = true }
}

@Test func writerRecordsOriginalFailureAndUnexecutedSiblingAcrossSQLiteReopen() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let database = try SQLiteRepositories(url: url)
    let task = try await database.seedDelegation(
        workspaceID: nil, goal: "Pair recovery", input: "Demo", sourceDialog: nil, agent: "writer")
    let store = WriterHistoryStore(
        records: try WriterRecordStore(repository: database.writerMessages, logs: database.logs))
    let model = WriterBatchFailureModel()
    let probe = WriterBatchEffectProbe()
    let definitions = try ["edit", "list"].map { name in
        try ChatToolDefinition(
            declaration: JSONSerialization.data(withJSONObject: [
                "type": "function", "function": ["name": name, "parameters": ["type": "object"]],
            ]))
    }
    let tools = WriterTools(
        definitions: definitions, execute: { await probe.execute($0) }, append: { _, _ in },
        complete: { _ in "not committed" }, abort: { _ in await probe.abort() })
    await #expect(throws: WriterPermanentFixtureFailure.self) {
        try await WriterControlLoop(
            model: model,
            history: WriterHistory(store: store, delegateID: task.delegateID, goal: "Demo")
        )
        .run(goal: "Demo", scope: task.delegateID, tools: tools)
    }
    #expect(await model.calls == 2)
    #expect(await probe.calls == ["edit"])
    #expect(await probe.aborted)
    try await database.endSeedDelegation(task.delegateID, status: "failed")
    try await database.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    let restored = WriterHistoryStore(
        records: try WriterRecordStore(repository: reopened.writerMessages, logs: reopened.logs))
    let control = try #require(
        try await restored.readCurrent().current.turns.flatMap { $0.modelRequests ?? [] }.first {
            $0.decisionMetadata?.mode == "Control request"
        })
    #expect(control.toolCalls.count == 2)
    #expect(control.toolCalls.allSatisfy { $0.state == .failed })
    #expect(control.toolCalls.first?.failureDiagnostic?.details["httpStatus"] == "401")
    #expect(control.toolCalls.last?.failureDiagnostic?.details["executed"] == "false")
    try await reopened.shutdown()
}

private actor WriterPreviewProbe {
    var calls = 0
    var cancelled = false
    func slow() async throws -> String {
        calls += 1
        do { try await Task.sleep(for: .seconds(30)) } catch {
            cancelled = true
            throw error
        }
        return "{}"
    }
    func unavailable() -> String {
        calls += 1
        return #"{"status":"unavailable"}"#
    }
}
@Test func writerPreviewCoalescesWithoutBlockingAndJoinsCancellation() async throws {
    let probe = WriterPreviewProbe()
    let preview = WriterPreview(present: { try await probe.slow() }, observed: { _ in })
    await preview.changed()
    let deadline = ContinuousClock.now + .seconds(20)
    while await probe.calls == 0 {
        guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
        try await Task.sleep(for: .milliseconds(10))
    }
    for _ in 0..<1000 { await preview.changed() }
    #expect(await probe.calls == 1)
    await preview.stop()
    #expect(await probe.cancelled)
    await preview.changed()
    #expect(await probe.calls == 1)
}
@Test func writerPreviewDoesNotRetryAMinimizedWindow() async throws {
    let probe = WriterPreviewProbe()
    let preview = WriterPreview(present: { await probe.unavailable() }, observed: { _ in })
    await preview.changed()
    let deadline = ContinuousClock.now + .seconds(20)
    while await probe.calls == 0 {
        guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
        try await Task.sleep(for: .milliseconds(10))
    }
    for _ in 0..<100 { await preview.changed() }
    try await Task.sleep(for: .milliseconds(900))
    #expect(await probe.calls == 1)
    await preview.stop()
}

@Test @MainActor func writerRequestSummariesAreScopedPagedAndSurviveReopen() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let records = try SQLiteRepositories(url: url)
    let delegation = try await records.seedDelegation(
        workspaceID: nil, goal: "report", input: "report", sourceDialog: nil, agent: "writer")
    let store = WriterHistoryStore(
        records: try WriterRecordStore(repository: records.writerMessages, logs: records.logs))
    let history = WriterHistory(store: store, delegateID: delegation.delegateID, goal: "report")
    let request = try ChatRequest(messages: [.init(role: .user, content: "generate")])
    for i in 1...25 {
        let id = try await history.begin(
            request, phase: "File content request", attempt: i == 25 ? 2 : 1, path: "index.html")
        try await history.dispatched(id)
        if i == 1 {
            let starting = try await store.requestPreviews(delegation.workspaceID, after: 0)
            #expect(starting.first?.state == "generating")
            #expect(starting.first?.metadata["path"] == "index.html")
            #expect(starting.first?.response.isEmpty == true)
        }
        try await history.event(.text(String(repeating: "source", count: 2000)), id: id)
        try await history.event(.finished(.stop), id: id)
        try await history.finish(id)
    }
    #expect(try await store.requestCount(delegation.workspaceID) == 25)
    let first = try await store.requestPreviews(delegation.workspaceID, after: 0)
    #expect(first.count == 20 && first.first?.ordinal == 1 && first.last?.ordinal == 20)
    let second = try await store.requestPreviews(delegation.workspaceID, after: #require(first.last?.position))
    #expect(second.count == 5 && second.last?.ordinal == 25)
    #expect(second.last?.metadata["path"] == "index.html")
    #expect(second.last?.metadata["attempt"] == "2")
    #expect(first.allSatisfy { $0.response.utf8.count < 12000 })
    try await records.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    let journal = try WriterRecordStore(repository: reopened.writerMessages, logs: reopened.logs)
    #expect(try await journal.requestCount(delegation.workspaceID) == 25)
    let other = try AssistantRecordStore(
        repository: reopened.assistantMessages, tasks: reopened.agentTasks,
        conversations: reopened.assistantConversations, logs: reopened.logs)
    await #expect(throws: (any Error).self) { try await other.requestPreviews(delegation.workspaceID, after: 0) }
    try await reopened.shutdown()
}

#if os(macOS)
    import AppKit
    import WebKit

    private actor WorkspaceRenderSources {
        private var values: [WorkspaceID: WorkspaceRenderSource] = [:]
        func set(_ id: WorkspaceID, _ value: WorkspaceRenderSource) { values[id] = value }
        func value(_ id: WorkspaceID) -> WorkspaceRenderSource? { values[id] }
    }

    /// Drives the Web workspace renderer with explicit sources: a first preview opens the window, later previews
    /// refresh it and a non-preview call runs a full render.
    @MainActor private final class WorkspaceRenderHarness {
        let renderer: WebWorkspaceRenderer
        private let sources = WorkspaceRenderSources()
        init(pages: WebPageContainer, windows: WindowState, disk: DiskFileStore) {
            let sources = sources
            renderer = WebWorkspaceRenderer(
                pages: pages, windows: windows, disk: disk, source: { id in await sources.value(id) })
        }
        func present(id: WorkspaceID, title: String, entry: String, files: [String: String], preview: Bool)
            async throws -> String
        {
            await sources.set(id, .init(title: title, entry: entry, files: files))
            if !preview { return try await renderer.render(id) }
            let open = renderer.workspaceFacts().contains { $0.workspaceID == id.rawValue }
            return open ? try await renderer.preview(id) : try await renderer.open(id)
        }
        func describe(id: WorkspaceID, title: String?, subtitle: String?) {
            renderer.describe(id: id, title: title, subtitle: subtitle)
        }
        func setSceneActive(_ active: Bool) async { await renderer.setSceneActive(active) }
        func waitForSceneRestoration() async { await renderer.waitForSceneRestoration() }
        func snapshot(id: WorkspaceID) async throws -> Data? { try await renderer.snapshot(id: id) }
        func prepare(id: WorkspaceID, deleting: Bool) async throws {
            if deleting { try await renderer.close(id) } else { _ = try await renderer.open(id) }
        }
    }

    extension LiveRuntimeTests {
        @Test @MainActor func artifactMarkdownWindowDisplaysOfflineDiagramsInPreviewAndSavedWork() async throws {
            _ = NSApplication.shared
            let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
            let pages = WebPageContainer()
            pages.setAvailable(true)
            let windows = WindowState()
            windows.layout(width: 390, height: 750)
            windows.setAvailable(true)
            let presentation = WorkspaceRenderHarness(
                pages: pages, windows: windows, disk: try DiskFileStore(root: root))
            defer {
                pages.closeSessions()
                try? FileManager.default.removeItem(at: root)
            }
            let project = try #require(WorkspaceID(rawValue: "workspace_1"))
            let source = """
                # 软件工程流程图

                ```mermaid
                flowchart TD
                  A[开始] --> B[完成]
                ```
                """
            let first = Task { @MainActor in
                try await presentation.present(
                    id: project, title: "Diagram", entry: "document.md", files: ["document.md": source], preview: true)
            }
            let deadline = ContinuousClock.now + .seconds(3)
            while windows.windows.isEmpty {
                guard ContinuousClock.now < deadline else { throw WebPageError.unavailable }
                await Task.yield()
            }
            let window = try #require(windows.windows.first)
            windows.complete(window.id, revision: window.revision, generation: windows.generation, success: true)
            #expect(try await first.value.contains(#""status":"preview""#))
            let page = try #require(pages.sessions[window.id])
            let image = """
                const image = document.querySelector('.mermaid-diagram img');
                await image.decode();
                return image.naturalWidth > 0 && image.src.startsWith('data:image/svg+xml;base64,');
                """
            #expect(
                try await page.webView.callAsyncJavaScript(image, in: nil, contentWorld: .defaultClient) as? Bool
                    == true)
            let saved = try await presentation.present(
                id: project, title: "Diagram", entry: "document.md", files: ["document.md": source], preview: false)
            #expect(saved.contains(#""status":"observed""#))
            #expect(
                try await page.webView.callAsyncJavaScript(image, in: nil, contentWorld: .defaultClient) as? Bool
                    == true)
        }

        @Test @MainActor func artifactPreviewRotatesFilesWithoutReplacingItsNativeSurface() async throws {
            _ = NSApplication.shared
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .resolvingSymlinksInPath()
            let pages = WebPageContainer()
            pages.setAvailable(true)
            let windows = WindowState()
            windows.layout(width: 390, height: 750)
            windows.setAvailable(true)
            let presentation = WorkspaceRenderHarness(
                pages: pages, windows: windows, disk: try DiskFileStore(root: root))
            defer {
                pages.closeSessions()
                try? FileManager.default.removeItem(at: root)
            }
            let project = try #require(WorkspaceID(rawValue: "workspace_1"))
            let first = Task { @MainActor in
                try await presentation.present(
                    id: project, title: "Preview", entry: "pages/index.html",
                    files: ["pages/index.html": "<title>Initial</title><h1 id=heading>Initial</h1>"], preview: true)
            }
            let deadline = ContinuousClock.now + .seconds(3)
            while windows.windows.isEmpty {
                guard ContinuousClock.now < deadline else { throw WebPageError.unavailable }
                await Task.yield()
            }
            let window = try #require(windows.windows.first)
            windows.complete(window.id, revision: window.revision, generation: windows.generation, success: true)
            _ = try await first.value
            let page = try #require(pages.sessions[window.id])
            let native = page.webView
            _ = try await native.evaluateJavaScript("window.initialDocument=document;'ready'")
            for revision in 2...5 {
                _ = try await presentation.present(
                    id: project, title: "Preview", entry: "pages/index.html",
                    files: [
                        "pages/index.html":
                            "<title>Version \(revision)</title><link rel=stylesheet href=../style.css><h1 id=heading>Version \(revision)</h1>",
                        "style.css": "body{color:rgb(20,30,40)}",
                    ], preview: true)
                #expect(page.webView === native)
                #expect(try await native.evaluateJavaScript("window.initialDocument===document") as? Bool == true)
                #expect(try await page.observe().title == "Version \(revision)")
            }
            // Reload resolves the latest entry, even after the first slot was recycled and deleted.
            _ = try await presentation.present(
                id: project, title: "Preview", entry: "pages/index.html",
                files: ["pages/index.html": "<title>Published</title><h1>Published</h1>"], preview: false)
            #expect(try await page.navigate("reload").title == "Published")
            #expect(page.webView === native)
            presentation.describe(id: project, title: "Diagram", subtitle: "Initial goal")
            windows.setAvailable(false)
            pages.setAvailable(false)
            await presentation.setSceneActive(false)
            let hidden = try await presentation.present(
                id: project, title: "Diagram", entry: "pages/index.html",
                files: ["pages/index.html": "<title>Background</title><h1>Latest background source</h1>"],
                preview: false)
            #expect(hidden.contains("deferred"))
            #expect(native.title == "Published")
            #expect(try await presentation.snapshot(id: project) == nil)
            let second = try #require(WorkspaceID(rawValue: "workspace_2"))
            _ = try await presentation.present(
                id: second, title: "Diagram", entry: "index.html",
                files: ["index.html": "<title>Second background project</title><h1>Second</h1>"], preview: true)
            #expect(windows.windows.count == 1)
            presentation.describe(id: project, title: nil, subtitle: "Saved in background")
            // Reject the next snapshot slot for one window, while allowing its peer to restore.
            let blockedSlot = root.appendingPathComponent("previews/" + project.storagePath + "/1")
            try FileManager.default.removeItem(at: blockedSlot)
            try FileManager.default.createSymbolicLink(at: blockedSlot, withDestinationURL: root)
            windows.setAvailable(true)
            pages.setAvailable(true)
            await presentation.setSceneActive(true)
            let restoreDeadline = ContinuousClock.now + .seconds(5)
            while windows.windows.count < 2 {
                guard ContinuousClock.now < restoreDeadline else { throw WebPageError.timedOut }
                await Task.yield()
            }
            for item in windows.windows where item.phase == .opening {
                windows.complete(item.id, revision: item.revision, generation: windows.generation, success: true)
            }
            await presentation.waitForSceneRestoration()
            #expect(try windows.find(window.id).failure?.contains("invalidPath") == true)
            #expect(native.title == "Published")
            let peer = try #require(windows.windows.first { $0.id != window.id })
            #expect(try await pages.sessions[peer.id]?.observe().title == "Second background project")
            try FileManager.default.removeItem(at: blockedSlot)
            await presentation.setSceneActive(false)
            await presentation.setSceneActive(true)
            await presentation.waitForSceneRestoration()
            #expect(try windows.find(window.id).failure == nil)
            #expect(try await page.observe().title == "Background")
            #expect(page.webView === native)
            #expect(Set(windows.windows.map(\.title)) == ["Diagram · 1", "Diagram · 2"])
            #expect(try windows.find(window.id).subtitle == "Saved in background")
            let minimizing = Task { @MainActor in try await windows.change(window.id, command: .minimize) }
            let minimizeDeadline = ContinuousClock.now + .seconds(5)
            while try windows.find(window.id).mode != .minimized {
                guard ContinuousClock.now < minimizeDeadline else { throw WebPageError.timedOut }
                await Task.yield()
            }
            let minimized = try windows.find(window.id)
            windows.complete(minimized.id, revision: minimized.revision, generation: windows.generation, success: true)
            try await minimizing.value
            await presentation.setSceneActive(false)
            _ = try await presentation.present(
                id: project, title: "Diagram", entry: "pages/index.html",
                files: ["pages/index.html": "<title>Hidden minimized update</title>"], preview: true)
            await presentation.setSceneActive(true)
            await presentation.waitForSceneRestoration()
            #expect(try windows.find(window.id).mode == .minimized)
            #expect(native.title == "Background")

            await presentation.setSceneActive(false)
            try await presentation.prepare(id: project, deleting: false)
            await presentation.setSceneActive(true)
            let reopenDeadline = ContinuousClock.now + .seconds(5)
            while try windows.find(window.id).phase != .changing {
                guard ContinuousClock.now < reopenDeadline else { throw WebPageError.timedOut }
                await Task.yield()
            }
            let reopeningWindow = try windows.find(window.id)
            windows.complete(
                window.id, revision: reopeningWindow.revision, generation: windows.generation, success: true)
            await presentation.waitForSceneRestoration()
            #expect(windows.focusedID == window.id)
            #expect(try await page.observe().title == "Hidden minimized update")

            let previewRoot = root.appendingPathComponent("previews/" + project.storagePath)
            let slots = try FileManager.default.contentsOfDirectory(at: previewRoot, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent != "preview.html" }
            #expect(slots.count == 2)
            for slot in slots {
                #expect(
                    try FileManager.default.contentsOfDirectory(at: slot, includingPropertiesForKeys: nil).count == 1)
            }
        }
    }
#endif

@Test func writerPreviewSuspendsOnlyRenderingAndResumesLatestIntent() async throws {
    let probe = WriterPreviewProbe()
    let preview = WriterPreview(present: { try await probe.slow() }, observed: { _ in })
    await preview.setSceneActive(false)
    for _ in 0..<100 { await preview.changed() }
    #expect(await probe.calls == 0)
    await preview.setSceneActive(true)
    var deadline = ContinuousClock.now + .seconds(20)
    while await probe.calls < 1 {
        guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
        try await Task.sleep(for: .milliseconds(10))
    }
    await preview.setSceneActive(false)
    #expect(await probe.cancelled)
    for _ in 0..<100 { await preview.changed() }
    #expect(await probe.calls == 1)
    await preview.setSceneActive(true)
    deadline = ContinuousClock.now + .seconds(20)
    while await probe.calls < 2 {
        guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
        try await Task.sleep(for: .milliseconds(10))
    }
    await preview.stop()
}
#if os(macOS)
    extension LiveRuntimeTests {
        @Test @MainActor func artifactSceneHideCancelsAndJoinsPendingWindowRestore() async throws {
            _ = NSApplication.shared
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .resolvingSymlinksInPath()
            let pages = WebPageContainer()
            let windows = WindowState()
            windows.layout(width: 390, height: 750)
            windows.setAvailable(true)
            pages.setAvailable(true)
            let presentation = WorkspaceRenderHarness(
                pages: pages, windows: windows, disk: try DiskFileStore(root: root))
            defer {
                pages.closeSessions()
                try? FileManager.default.removeItem(at: root)
            }
            let project = try #require(WorkspaceID(rawValue: "workspace_1"))
            await presentation.setSceneActive(false)
            _ = try await presentation.present(
                id: project, title: "Draft", entry: "index.html", files: ["index.html": "<title>Draft</title>"],
                preview: true)
            await presentation.setSceneActive(true)
            let deadline = ContinuousClock.now + .seconds(5)
            while windows.windows.isEmpty {
                guard ContinuousClock.now < deadline else { throw WebPageError.timedOut }
                await Task.yield()
            }
            let reserved = try #require(windows.windows.first?.id)
            // The window animation has not acknowledged presentation yet.
            await presentation.setSceneActive(false)
            #expect(pages.sessions[reserved] == nil)
            #expect(try windows.find(reserved).failure == nil)
            await presentation.setSceneActive(true)
            await presentation.waitForSceneRestoration()
            #expect(windows.windows.map(\.id) == [reserved])
            #expect(try await pages.sessions[reserved]?.observe().title == "Draft")
        }

        @Test(arguments: [true, false]) @MainActor
        func artifactWindowAwaitingFirstPresentationSurvivesInterruption(sceneLoss: Bool) async throws {
            _ = NSApplication.shared
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .resolvingSymlinksInPath()
            let pages = WebPageContainer()
            let windows = WindowState()
            windows.layout(width: 390, height: 750)
            windows.setAvailable(true)
            pages.setAvailable(true)
            let presentation = WorkspaceRenderHarness(
                pages: pages, windows: windows, disk: try DiskFileStore(root: root))
            defer {
                pages.closeSessions()
                try? FileManager.default.removeItem(at: root)
            }
            let project = try #require(WorkspaceID(rawValue: "workspace_1"))
            let opening = Task { @MainActor in
                try await presentation.present(
                    id: project, title: "Flowchart", entry: "index.html",
                    files: ["index.html": "<title>Retained after scene loss</title><h1>Draft</h1>"], preview: true)
            }
            let deadline = ContinuousClock.now + .seconds(5)
            while windows.windows.isEmpty {
                guard ContinuousClock.now < deadline else { throw WebPageError.timedOut }
                await Task.yield()
            }
            let reserved = try #require(windows.windows.first?.id)
            if sceneLoss {
                windows.setAvailable(false)
                pages.setAvailable(false)
                await presentation.setSceneActive(false)
                #expect(try await opening.value.contains("deferred"))
                windows.setAvailable(true)
                pages.setAvailable(true)
                await presentation.setSceneActive(true)
                await presentation.waitForSceneRestoration()
            } else {
                let item = try windows.find(reserved)
                windows.complete(item.id, revision: item.revision, generation: windows.generation, success: false)
                #expect(try await opening.value.contains("deferred"))
            }
            #expect(windows.windows.count == 1 && windows.windows.first?.id == reserved)
            #expect(try await pages.sessions[reserved]?.observe().title == "Retained after scene loss")
        }
    }
#endif

@Test func writerRequestNamesUseActualCallsAndKeepStatusSeparateFromModelCompletion() throws {
    func call(_ name: String, _ values: [String: String] = [:], state: String = "completed") throws -> WriterToolPreview
    {
        .init(
            name: name, argumentsJSON: String(decoding: try JSONEncoder().encode(values), as: UTF8.self),
            state: state)
    }
    let read = try call("read", ["path": "index.html"])
    let edit = try call("edit", ["path": "index.html", "instruction": "修改流程图布局"])
    let combined = WriterRequestNaming.summary(phase: "Control request", path: nil, calls: [read, read, edit])
    #expect(combined == "Read index.html, 修改流程图布局")
    #expect(
        WriterRequestNaming.summary(
            phase: "Control request", path: nil, calls: [read, edit], language: .simplifiedChinese)
            == "读取 index.html、修改流程图布局")
    let content = WriterRequestNaming.summary(phase: "File content request", path: "styles/main.css", calls: [])
    #expect(content == "Write styles/main.css")
    let source = try call("edit", ["path": "index.html", "instruction": "<html>code</html>"])
    #expect(WriterRequestNaming.summary(phase: "Control request", path: nil, calls: [source]) == "Write index.html")
    #expect(
        WriterRequestNaming.state(request: "completed", calls: [try call("read", state: "failed")])
            == "failed")
    #expect(
        WriterRequestNaming.state(request: "completed", calls: [try call("read", state: "received")])
            == "executing")
    #expect(WriterRequestNaming.state(request: "cancelled", calls: [read]) == "cancelled")
    #expect(WriterRequestNaming.state(request: "cancelled", calls: [], pending: true) == "cancelled")

}

@Test func writerLargeSourceAndToolResultPersistWithoutPerItemCeilings() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let database = try SQLiteRepositories(url: url)
    let store = WriterHistoryStore(
        records: try WriterRecordStore(repository: database.writerMessages, logs: database.logs))
    let task = try await database.seedDelegation(
        workspaceID: nil, goal: "Large", input: "Large", sourceDialog: nil, agent: "writer")
    let history = WriterHistory(store: store, delegateID: task.delegateID, goal: "Large")
    let request = try ChatRequest(messages: [.init(role: .user, content: "Create")])
    let input = try await history.begin(request, phase: "control")
    try await history.dispatched(input)
    let source = String(repeating: "<p>source</p>", count: 30000)
    let result = String(repeating: "file result ", count: 30000)
    try await history.event(
        .toolCall(.init(id: "read", name: "read", argumentsJSON: #"{"path":"index.html"}"#)), id: input)
    try await history.event(.text(source), id: input)
    try await history.finish(input)
    try await history.toolOutcome("read", output: result)
    try await store.recordHostFinalization(
        String(
            decoding: try JSONEncoder().encode([
                "origin": "writer.runtime", "operation": "finalize", "status": "completed", "result": result,
            ]), as: UTF8.self), for: input)
    try await store.checkpoint(inputID: input)
    try await database.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    let restored = WriterHistoryStore(
        records: try WriterRecordStore(repository: reopened.writerMessages, logs: reopened.logs))
    let record = try #require(try await restored.ownerHistory(task.workspaceID).turns.first)
    #expect(record.response == source)
    #expect(record.modelRequests?.first?.toolCalls.first?.output == result)
    let container = await WriterContainer()
    try await container.configureHistory(
        messages: reopened.writerMessages, executions: reopened.writerExecutions,
        communications: reopened.agentMessages,
        logs: reopened.logs)
    let controller = try #require(await container.records)
    let detail = try await controller.requestDetail(try #require(record.modelRequests?.first?.messageID))
    #expect(detail.finalization?.state == .completed && detail.finalization?.result == result)
    try await reopened.shutdown()
}

@Test func httpHistoryImagesSupportResponsesAndChatProtocolsWithoutFallback() throws {
    let bytes = Data([1, 2, 3])
    let url = "data:image/png;base64," + bytes.base64EncodedString()
    for (key, part) in [
        ("input", ["type": "input_image", "image_url": url] as [String: Any]),
        ("messages", ["type": "image_url", "image_url": ["url": url]] as [String: Any]),
    ] {
        let payload = String(
            decoding: try JSONSerialization.data(withJSONObject: [key: [["role": "user", "content": [part]]]]),
            as: UTF8.self)
        let reference = try #require(HistoryRecordedImages.references(payload).first)
        #expect(reference.mimeType == "image/png" && reference.byteCount == bytes.count)
        #expect(HistoryRecordedImages.data(reference.id, json: payload) == bytes)
    }
    #expect(HistoryRecordedImages.references(nil).isEmpty)
    #expect(HistoryRecordedImages.data("http_image_1", json: nil) == nil)
}

@Test(.actionCatalog) func editorCatalogKeepsEachCallersViewAndReflectsSelectionAndActivity() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories(count: 14)
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    for number in 1...14 {
        let id = try #require(WorkspaceID(rawValue: "workspace_\(number)"))
        _ = try await workspace.publish(
            id: id, expecting: nil, title: "Flow \(number)",
            draft: ArtifactDraft(files: ["index.html": "<p>\(number)</p>"]))
    }
    let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let service = ArtifactService(workspace: workspace, timeZone: { zone }, present: { _, _, _, _ in "{}" })
    func search(
        _ args: [String: String], editor: String = "writer-a", action: String = "searchWorkspaceCatalog"
    ) async throws -> [String: Any] {
        let reply = try await service.perform(
            invocation: FunctionInvocation(
                call: .init(
                    actionPath: .init(domain: "Editor", module: "", function: action),
                    parameters: args),
                context: .init(
                    source: "writer", sessionID: "s", inputID: UUID().uuidString, workspaceEditorID: editor,
                    workspaceAccess: .delegatedEdit),
                executionID: UUID().uuidString, results: ActionReportStore()))
        return try #require(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
    }
    // Every caller starts on the newest first page without searching.
    let initial = await service.catalogFacts(owner: "writer-a")
    #expect(initial.status == "ready" && initial.totalWorkspaces == 14)
    #expect(initial.page == .init(current: 1, size: 12, totalPages: 2, totalItems: 14))
    #expect(initial.filter == .init(query: nil, order: "createdAtDesc", type: nil, from: nil, to: nil))
    #expect(initial.items.count == 12 && initial.items.first?.workspaceID == "workspace_14")
    #expect(initial.items.first?.createdAt.hasSuffix("+08:00") == true && initial.items.first?.type == "html")
    #expect(initial.items.allSatisfy { $0.openedAt == nil && $0.availability == nil })
    let second = try await search(["page": "2"])
    #expect(second["status"] as? String == "ready" && second["resultCount"] as? Int == 2 && second["items"] == nil)
    #expect(second["totalPages"] as? Int == 2 && second["totalItems"] as? Int == 14)
    #expect(await service.catalogFacts(owner: "writer-a").items.map(\.workspaceID) == ["workspace_2", "workspace_1"])
    // Paging keeps the filter; a search then pages through its own results.
    let searched = try await search(["query": "Flow 1", "type": "html", "order": "createdAtAsc"])
    #expect(searched["totalItems"] as? Int == 6 && searched["totalPages"] as? Int == 1)
    #expect(try await search(["number": "1"], action: "pageWorkspaceCatalog")["totalItems"] as? Int == 6)
    #expect(try await search(["number": "2"], action: "pageWorkspaceCatalog")["status"] as? String == "pageOutOfRange")
    await #expect(throws: (any Error).self) { try await search(["number": "0"], action: "pageWorkspaceCatalog") }
    let kept = await service.catalogFacts(owner: "writer-a")
    #expect(kept.page?.current == 1 && kept.filter.query == "Flow 1" && kept.filter.type == "html")
    #expect(kept.filter.order == "createdAtAsc" && kept.totalWorkspaces == 14)
    #expect(try await search(["type": "markdown"])["status"] as? String == "noMatches")
    #expect(try await search(["page": "2"])["status"] as? String == "ready")
    // Invalid arguments and an empty later page leave the selected view in place.
    await #expect(throws: (any Error).self) { try await search(["order": "titleAsc"]) }
    #expect(try await search(["query": "Flow", "page": "9"])["status"] as? String == "pageOutOfRange")
    #expect(await service.catalogFacts(owner: "writer-a").page?.current == 2)
    #expect(try await search(["query": "missing"])["status"] as? String == "noMatches")
    #expect(await service.catalogFacts(owner: "writer-a").filter.query == "missing")
    let today = ISO8601DateFormatter.string(
        from: Date(), timeZone: zone, formatOptions: [.withFullDate, .withDashSeparatorInDate])
    let dated = try await search(["order": "createdAtAsc", "from": today])
    #expect(dated["resultCount"] as? Int == 12 && dated["totalItems"] as? Int == 14)
    // Another caller's view is independent.
    #expect(await service.catalogFacts(owner: "writer-b").filter.query == nil)
    // Selection and activity come from the editing session and persisted timestamps.
    #expect(await service.selectedFacts(editorID: "writer-a") == nil)
    let resumed = try await service.perform(
        invocation: FunctionInvocation(
            call: .init(
                actionPath: .init(domain: "Editor", module: "", function: "resumeWorkspace"),
                parameters: ["workspaceID": "workspace_3"]),
            context: .init(
                source: "writer", sessionID: "s", inputID: UUID().uuidString, workspaceEditorID: "writer-a",
                workspaceAccess: .delegatedEdit),
            executionID: UUID().uuidString, results: ActionReportStore()))
    #expect(resumed.contains("workspace_3"))
    let selected = try #require(await service.selectedFacts(editorID: "writer-a"))
    #expect(
        selected.workspaceID == "workspace_3"
            && selected.fingerprint == ContentFingerprint.workspace(["index.html": "<p>3</p>"]))
    // The opened workspace carries its open time; another caller sees it busy, its owner does not.
    let own = await service.catalogFacts(owner: "writer-a").items.first { $0.workspaceID == "workspace_3" }
    #expect(own?.openedAt?.hasSuffix("+08:00") == true && own?.availability == nil)
    let other = await service.catalogFacts(owner: "writer-b").items.first { $0.workspaceID == "workspace_3" }
    #expect(other?.availability == "busy")
    let context = await service.contextFacts()
    #expect(context.lastOpened?.workspaceID == "workspace_3" && context.lastEdited?.workspaceID == "workspace_14")
    #expect(context.timeZone == "Asia/Shanghai" && context.error == nil)
    try await service.release(editorID: "writer-a")
    try await records.shutdown()
}

@Test(.actionCatalog) func libraryOpensSavedWorksForWriterAndAssistant() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = ArtifactWorkspace(
        disk: try DiskFileStore(root: root), catalog: try await workspaceFixtureRepositories().workspaces)
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))
    let original = try await workspace.publish(
        id: id, expecting: nil, title: "流程图", draft: ArtifactDraft(files: ["index.html": "<p>original</p>"]))
    let service = ArtifactService(workspace: workspace) { target, title, _, files in
        #expect(target == id && title == "流程图" && files == original.files)
        return #"{"windowID":"window_1"}"#
    }
    func call(_ command: String, source: String = "writer", task: String = "workspace_1") -> FunctionInvocation {
        .init(
            call: .init(
                actionPath: artifactFixturePath(command),
                parameters: ["command": command, "workspaceID": task, "query": "流程"]),
            context: OutputEnvelope(
                source: AgentID(rawValue: source),
                context: AgentInput(id: "lookup", sessionID: "library", payload: .event("lookup")).context,
                output: .control("fixture"),
                taskScope: .init(id: "delegate", requester: .assistant, executor: .writer, sessionID: "library")
            ).executionContext,
            executionID: UUID().uuidString, results: ActionReportStore())
    }
    #expect(
        try await service.perform(invocation: call("searchWorkspaceCatalog", source: "assistant")).contains("ready"))
    #expect(try await service.perform(invocation: call("open", source: "assistant")).contains("window_1"))
    #expect(try await service.perform(invocation: call("searchWorkspaceCatalog")).contains("ready"))
    #expect(try await service.perform(invocation: call("open")).contains("window_1"))
    #expect(try await workspace.project(id) == original)
    #expect(try await workspace.checkpoint(for: id) == nil)
    await #expect(throws: ArtifactWorkspaceError.missingProject) {
        try await service.perform(invocation: call("open", task: "workspace_999"))
    }
    await #expect(throws: ArtifactWorkspaceError.invalidPath) {
        try await service.perform(invocation: call("open", task: "../workspace_1"))
    }
    #expect(try await workspace.inventory().count == 1)
    _ = try await service.perform(invocation: call("delete"))
    #expect(try await workspace.inventory().isEmpty)
    try await service.release(editorID: "delegate")
}

/// Workspace IDs on the catalog page of the request's State message.
private func catalogWorkspaceIDs(_ request: ChatRequest) throws -> [String] {
    let state = request.messages.last { $0.role == .system }?.content ?? ""
    let lines = state.components(separatedBy: "\n")
    guard let index = lines.firstIndex(of: "Editor.workspaceCatalog"), index + 1 < lines.count,
        let object = try JSONSerialization.jsonObject(with: Data(lines[index + 1].utf8)) as? [String: Any],
        let items = object["items"] as? [[String: Any]]
    else { return [] }
    return items.compactMap { $0["workspaceID"] as? String }
}

private actor WriterCohesionModel: ChatCapability {
    nonisolated let availability: CapabilityAvailability = .available
    nonisolated let supportsToolCalls = true
    let mode: String
    let target: String
    let verifyInvalidEntry: @Sendable () async throws -> Void
    var round = 0
    var commands: [String] = []
    var script = WriterTaskScript()
    init(mode: String, target: String, verifyInvalidEntry: @escaping @Sendable () async throws -> Void) {
        self.mode = mode
        self.target = target
        self.verifyInvalidEntry = verifyInvalidEntry
        script.managementOnly = ["open-only", "close"].contains(mode)
    }
    static let entryTools: Set<String> = [
        "workspace.search", "workspace.page", "workspace.open", "workspace.create", "workspace.close",
        "workspace.delete", "send",
    ]
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
        if request.messages.first?.content.contains("Classify an incoming user message") == true {
            try pair.emitter.yield(.text("followUp"))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
            return pair.session
        }
        if request.tools.isEmpty {
            try pair.emitter.yield(.text("# Draft\nKEEP"))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
            return pair.session
        }
        if mode == "premature-edit", request.tools.contains(where: { $0.name == "update" }),
            !request.tools.contains(where: { $0.name == "finish" })
        {
            let last = request.messages.last { $0.role == .tool }
            if last == nil {
                #expect(!request.tools.contains { $0.name == "edit" })
                try pair.emitter.yield(
                    .toolCall(
                        .init(
                            id: "premature", name: "edit",
                            argumentsJSON: #"{"path":"document.md","instruction":"Overwrite before registering"}"#)))
                try pair.emitter.yield(.finished(.toolCalls))
                pair.emitter.finish()
                return pair.session
            }
            #expect(last?.content.contains("taskRequired") == true)
        }
        if let step = script.next(request) {
            try await request.onDispatch?()
            request.timing?.start()
            return try script.respond(step, request)
        }
        round += 1
        guard round < 14 else { throw WriterFailure.incomplete }
        let policy = try #require(request.messages.first?.content)
        let state = try #require(request.messages.last)
        let prompt = state.content
        #expect(!policy.contains("Use update") && !policy.contains("Active workspace:"))
        #expect(prompt.contains("AgentTask.list") == request.tools.contains { $0.name == "finish" })
        let names = Set(request.tools.map(\.name))
        let lastTool = request.messages.last { $0.role == .tool }?.content ?? ""
        // Both layers end every request with one State message; the tool set follows the selected workspace.
        #expect(state.role == .system && state.content.contains("Editor.workspaceContext"))
        #expect(state.content.contains("Editor.workspaceCatalog") && state.content.contains("Editor.selectedWorkspace"))
        let editing = names.contains("edit")
        if editing {
            #expect(prompt.contains("Edit only this workspace"))
            // Role policy and shared scenarios use only the current layer’s native names.
            #expect(prompt.contains("Editor editing guide") && !prompt.contains("```xml"))
            #expect(prompt.contains("Locate code with search.") && !prompt.contains("[["))
            #expect(!prompt.contains("Editor.Files.viewLines") && !prompt.contains("web.browse"))
            #expect(names.contains("render") && names.isDisjoint(with: WriterToolGroup.transitions))
        } else if names.contains("update") {
            #expect(names == ["update", "send", "workspace.close"] && prompt.contains(target))
        } else {
            #expect(prompt.contains("Manage the workspace catalog") && names == Self.entryTools)
            #expect(prompt.contains("workspace.page(number=2)") && !prompt.contains("Locate code with search."))
        }
        let sequence: [String]
        switch mode {
        case "explanation": sequence = ["explanation"]
        case "declined": sequence = ["declined"]
        case "open-only": sequence = ["workspace.open", "finish"]
        case "cancel-open": sequence = ["workspace.open", "cancel"]
        case "close": sequence = ["workspace.open", "workspace.close", "finish"]
        case "direct-open", "premature-edit": sequence = ["workspace.open", "read", "replace", "render", "finish"]
        case "inherited-open": sequence = ["workspace.open", "read", "replace", "render", "finish"]
        case "clarify-open":
            sequence = ["workspace.search", "send", "workspace.open", "read", "replace", "render", "finish"]
        case "clarify-editing":
            sequence = ["workspace.search", "workspace.open", "send", "read", "replace", "render", "finish"]
        case "render-retry": sequence = ["workspace.create", "edit", "publishWorkspace", "render", "finish"]
        case "explanation-after-edit": sequence = ["workspace.create", "edit", "publishWorkspace", "render", "finish"]
        case "duplicate-create":
            sequence = ["workspace.create", "workspace.create", "edit", "render", "finish"]
        case "legacy-missing-entry":
            sequence = ["workspace.search", "workspace.open", "read", "edit", "render", "finish"]
        case "unavailable-workspace": sequence = ["workspace.open", "workspace.open", "explanation"]
        default:
            sequence = ["workspace.search", "workspace.page", "workspace.open", "read", "replace", "render", "finish"]
        }
        let command = sequence[min(round - 1, sequence.count - 1)]
        if mode == "inherited-open" {
            if round == 1 {
                #expect(!editing && state.content.contains(target))
            } else {
                #expect(editing)
            }
        }
        if ["workspace.open", "workspace.create"].contains(commands.last ?? ""), editing,
            mode != "inherited-open" || round == 2,
            mode != "duplicate-create" || round == 3
        {
            // Carry the original request and its separate revisions into the new workspace.
            #expect(
                request.messages.count >= 3 && request.messages.dropFirst().dropLast().allSatisfy { $0.role == .user })
        }
        if mode.hasPrefix("clarify-"), commands.last == "send" {
            let answer = try #require(
                request.messages.lastIndex {
                    $0.role == .user && $0.content.contains("Additional user input:\n选择 " + target)
                })
            // The answer follows the question it resolves.
            let receipt = try #require(request.messages[..<answer].lastIndex { $0.role == .tool })
            #expect(request.messages[receipt].toolCallID != nil)
            if mode == "clarify-editing" {
                #expect(prompt.contains("already recorded") && prompt.contains("选择 " + target))
                #expect(!request.messages.flatMap(\.toolCalls).contains { $0.name == "update" })
            }
            #expect(
                request.messages.filter { $0.role == .user && $0.content == request.messages[answer].content }.count
                    == 1)
        }
        if mode == "duplicate-create" {
            switch round {
            case 2:
                #expect(lastTool.contains("invalidEntry") && lastTool.contains("index.html"))
                try await verifyInvalidEntry()
            case 3:
                #expect(state.content.contains(#""entryExists":true"#) && state.content.contains(#""entryEmpty":true"#))
            default: break
            }
        }
        if mode == "legacy-missing-entry", round == 4 {
            #expect(state.content.contains(#""entryExists":false"#))
            #expect(lastTool.contains("workspaceEntryMissing") && lastTool.contains("edit(path: document.md"))
        }
        if mode == "unavailable-workspace", round > 1 { #expect(lastTool.contains("workspaceUnavailable")) }
        if mode == "close", commands.last == "workspace.close" {
            #expect(!editing)
            #expect(request.messages.contains { $0.role == .system && $0.content.contains(target + " closed") })
        }
        commands.append(command)
        var args = ["command": command]
        switch command {
        case "workspace.open":
            if mode == "unavailable-workspace" {
                args["workspaceID"] = round == 1 ? "workspace_2" : "workspace_999"
            } else if ["open-edit", "clarify-open", "clarify-editing", "legacy-missing-entry"].contains(mode) {
                args["workspaceID"] = try #require(catalogWorkspaceIDs(request).first { $0 == target })
            } else {
                args["workspaceID"] = target
            }
        case "workspace.close": args["workspaceID"] = target
        case "workspace.search": args["query"] = "Saved"
        case "workspace.page": args["number"] = "1"
        case "workspace.create":
            args["title"] = mode == "duplicate-create" && round == 3 ? "  New work  " : "New work"
            if mode == "duplicate-create" && round == 1 {
                args["entry"] = "<html>source</html>"
            } else if mode != "duplicate-create" {
                args["entry"] = "document.md"
            }
        case "publishWorkspace": args["summary"] = "Premature publication"
        case "read": args["path"] = mode == "duplicate-create" ? "index.html" : "document.md"
        case "edit":
            args.merge(
                [
                    "path": mode == "duplicate-create" ? "index.html" : "document.md",
                    "instruction": "Write exactly # Draft followed by KEEP",
                ],
                uniquingKeysWith: { _, b in b })
        case "replace":
            let object = try #require(JSONSerialization.jsonObject(with: Data(lastTool.utf8)) as? [String: Any])
            args.merge(
                [
                    "path": "document.md",
                    "reference": try #require(object["reference"] as? String, "read response: \(lastTool)"),
                    "oldText": "Draft", "newText": "Final",
                ], uniquingKeysWith: { _, b in b })
        case "finish":
            args["summary"] = "已完成"
            args["description"] = "Draft document with a final heading"
        case "cancel": args = ["command": "cancel", "reason": "Request withdrawn"]
        case "explanation": args = ["command": "finish", "summary": "当前不支持外部下载，未创建文件。"]
        case "declined": args = ["command": "finish", "summary": "我无法执行外部下载。"]
        default: break
        }
        if command == "send" { return try script.question("请选择要修改的作品。", request: request) }
        if args["command"] == "finish" {
            return try script.complete(
                try #require(args["summary"]), publish: commands.contains("render"), request: request)
        }
        return try script.respond(args, request)
    }
}

@Test(
    .actionCatalog, .timeLimit(.minutes(1)),
    arguments: [
        "open-edit", "clarify-open", "clarify-editing", "open-only", "close", "direct-open", "premature-edit",
        "unavailable-workspace",
        "explanation", "declined", "render-retry", "explanation-after-edit",
        "duplicate-create", "legacy-missing-entry", "inherited-open", "cancel-open",
    ])
func writerOwnsTargetSelectionAndCompletion(mode: String) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let databaseURL = root.appendingPathComponent("records.sqlite")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let records = try SQLiteRepositories(url: databaseURL)
    let workspace = ArtifactWorkspace(
        disk: try DiskFileStore(root: root.appendingPathComponent("files")), catalog: records.workspaces)
    let old = try await records.seedDelegation(
        workspaceID: nil, goal: "Saved work", input: "seed", sourceDialog: nil, agent: "writer")
    let workspaceID = try #require(WorkspaceID(rawValue: old.workspaceID))
    let original = try await workspace.publish(
        id: workspaceID, expecting: nil, title: "Saved work",
        draft: ArtifactDraft(files: ["document.md": "# Draft\nKEEP", "style.css": "KEEP_STYLE"]), entry: "document.md")
    if mode == "legacy-missing-entry" {
        try await workspace.checkpoint(
            .init(
                workspaceID: workspaceID, baseRevision: original.revision, title: original.title, entry: original.entry,
                draft: ArtifactDraft(files: ["style.css": "KEEP_STYLE"]), interrupted: true))
    }
    try await records.endSeedDelegation(old.delegateID, status: "completed")
    if mode == "unavailable-workspace" {
        let unavailable = try await records.seedDelegation(
            workspaceID: nil, goal: "Uninitialized work", input: "seed", sourceDialog: nil, agent: "writer")
        #expect(unavailable.id == "workspace_2")
        try await records.endSeedDelegation(unavailable.delegateID, status: "failed")
    }
    let journal = WriterHistoryStore(
        records: try WriterRecordStore(repository: records.writerMessages, logs: records.logs))
    let startup = WriterStartupProbe()
    let model = WriterCohesionModel(mode: mode, target: old.id) {
        await #expect(throws: RecordStorageError.missingRecord) {
            try await records.writerExecutions.workspace("workspace_2", agent: "writer")
        }
        #expect(await startup.shown == false)
    }
    let artifacts = ArtifactService(
        workspace: workspace,
        present: { id, _, _, _ in
            return #"{"status":"source"}"#
        })
    if mode == "inherited-open" {
        _ = try await artifacts.perform(
            invocation: FunctionInvocation(
                call: .init(
                    actionPath: .init(domain: "Editor", module: "", function: "resumeWorkspace"),
                    parameters: ["workspaceID": old.id]),
                context: .init(
                    source: "writer", sessionID: "previous", inputID: UUID().uuidString,
                    workspaceEditorID: AgentTaskScope.writerEditorID, workspaceAccess: .delegatedEdit),
                executionID: UUID().uuidString, results: ActionReportStore()))
    }
    let renderer = await WriterRenderFake(
        workspace: workspace,
        hook: { id, _, entry, files, preview in
            await startup.mark()
            if preview, files[entry]?.isEmpty == true { await startup.markEmptyDraft() }
            return
                #"{"status":"\#(preview ? "preview" : "observed")","windowID":"window_\#(id.rawValue.dropFirst("workspace_".count))"}"#
        })
    let island = await IslandState()
    await island.setAvailable(true)
    let assembly = try BehaviorAssembly(
        capabilityModules: [
            AgentTaskActionApp(), WorkspaceActionApp(editor: artifacts, vim: nil, renderer: renderer),
            EditorActionApp(workspace: artifacts), WebActionApp(workspaces: renderer),
            UIIsland(activities: IslandActivities(island: await IslandPresentationService(state: island))),
        ], rootFunctions: SystemActionApp.functions)
    let writer = try WriterAgent(
        capabilityTree: fixtureCapabilityTree(ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly))),
        model: { ChatModel(capability: model, modelName: "cohesion-fixture") },
        streaming: artifacts, history: journal,
        executions: records.writerExecutions, communications: records.agentMessages, tasks: records.agentTasks)
    let sink = WriterResultSink()
    let manager = AgentManager()
    let session = UUID().uuidString
    try await manager.register(sink, sessionID: session)
    try await manager.register(writer)
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let output = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager, policy: policy), tools: assembly.tools,
        policy: policy, sink: { _ in })
    try await output.bindCommunications(records.agentMessages)
    let writerOutput = try await output.bindOutput(for: writer)
    await writer.bind(
        execution: writerOutput.execution, peer: writerOutput.peer, messaging: try await output.messaging(for: .writer))
    try await manager.start(.writer)
    _ = try await output.bindOutput(for: sink)
    let messaging = WriterTestRequester(
        port: try await output.messaging(for: .assistant), receiver: sink, records: records)
    if mode == "open-edit" {
        for field in ["taskID", "workspaceID"] {
            let forbiddenScope = AgentTaskScope(
                id: UUID().uuidString, requester: .assistant, executor: .writer, sessionID: session,
                execution: .background)
            let forbidden = try AgentTaskSignal(
                kind: .request, scope: forbiddenScope,
                data: JSONEncoder().encode(["request": "Find Saved work", field: old.id]))
            await #expect(throws: CommunicationError.unsupportedContract) {
                try await messaging.send(
                    forbidden.message(),
                    parent: .init(id: UUID().uuidString, sessionID: session, payload: .text("invalid identity")),
                    to: .writer)
            }
            #expect(try await records.writerExecutions.workspaces(agent: "writer", before: nil, limit: 50).count == 1)
        }
    }
    let requestID = UUID().uuidString
    let scope = AgentTaskScope(
        id: requestID, requester: .assistant, executor: .writer, sessionID: session, execution: .background)
    if mode == "inherited-open" {
        let snapshot = try await writer.workspaceActivity()
        #expect(snapshot.phase == .idle && snapshot.current == nil && snapshot.open.map(\.id) == [old.id])
    }
    let userRequest: String
    switch mode {
    case "duplicate-create": userRequest = "重新创建一份新的软件工程流程图"
    case "declined": userRequest = "Download an external file"
    case "open-only": userRequest = "Open \(old.id)"
    case "close": userRequest = "Open \(old.id), then close it"
    case "direct-open": userRequest = "Update Draft to Final in \(old.id)"
    case "unavailable-workspace": userRequest = "Open workspace_2, then open workspace_999"
    default: userRequest = "Find Saved work and update Draft to Final"
    }
    let receipt = try await sendWriterMessage(
        AgentTaskRequest(id: requestID, text: userRequest), through: messaging, records: records, session: session)
    #expect(receipt.rejected.isEmpty)
    var answered = false
    let deadline = ContinuousClock.now + .seconds(15)
    while !(await sink.signals.contains { $0.kind == .result && $0.scope.id == requestID }) {
        guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
        if !answered, await writer.waiting[scope.id] != nil {
            let waiting = try await writer.workspaceActivity()
            #expect(waiting.phase == .waiting)
            #expect(waiting.current?.id == (mode == "clarify-editing" ? old.id : nil))
            let reply = AgentTaskRequest(text: "选择 " + old.id)
            let result = try await sendWriterMessage(reply, through: messaging, records: records, session: session)
            #expect(result.rejected.isEmpty)
            answered = true
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    let completion = try #require(await sink.signals.last { $0.kind == .result && $0.scope.id == requestID })
    let activity = try await writer.workspaceActivity()
    #expect(activity.phase == .idle && activity.current == nil)
    if mode == "cancel-open" {
        #expect(completion.status == .cancelled)
        let task = try #require(try records.agentTasks.history(agent: "writer", before: nil, limit: 1).first)
        #expect(task.status == .cancelled && task.reason == "Request withdrawn" && task.summary == nil)
        #expect(try records.agentTasks.active(session: session).isEmpty)
        #expect(
            try await records.writerExecutions.request(requestID, agent: "writer").cancellationReason
                == "Request withdrawn")
    } else {
        #expect(completion.status == .succeeded)
    }
    let content = try AgentTaskContent.decode(completion)
    let current = try await records.writerExecutions.request(requestID, agent: "writer")
    if mode == "open-only" { #expect(current.workspaceID == old.id) }
    let selected = ["open-edit", "direct-open", "premature-edit", "inherited-open", "clarify-open", "clarify-editing"]
        .contains(mode)
    if selected {
        #expect(content.artifactID == old.id)
        #expect(try await workspace.inventory().count == 1)
        #expect(
            try await workspace.project(workspaceID).files == [
                "document.md": "# Final\nKEEP", "style.css": "KEEP_STYLE",
            ])
        #expect(try await workspace.catalogEntry(workspaceID)?.description == "Draft document with a final heading")
        #expect(try await records.writerExecutions.workspaces(agent: "writer", before: nil, limit: 50).count == 1)
    } else if mode == "legacy-missing-entry" {
        #expect(content.artifactID == old.id)
        #expect(
            try await workspace.project(workspaceID).files == [
                "document.md": "# Draft\nKEEP", "style.css": "KEEP_STYLE",
            ])
    } else if ["open-only", "close", "cancel-open"].contains(mode) {
        #expect(content.artifactID == old.id)
        #expect(await startup.shown)
        #expect(try await workspace.project(workspaceID).files["document.md"] == "# Draft\nKEEP")
        #expect(try await workspace.checkpoint(for: workspaceID) == nil)
        #expect(!content.text.contains("作品已保存"))
        let windows = await renderer.workspaceFacts().map(\.workspaceID)
        #expect(windows == (mode == "close" ? [] : [old.id]))
    } else if ["explanation", "declined", "unavailable-workspace"].contains(mode) {
        if mode == "declined" {
            #expect(content.event?.kind == .completed)
            #expect(await sink.signals.contains { (try? AgentTaskContent.decode($0).text) == "我无法执行外部下载。" })
            #expect(try await workspace.project(workspaceID).files["document.md"] == "# Draft\nKEEP")
            let deadline = ContinuousClock.now + .seconds(5)
            while try await records.writerExecutions.request(requestID, agent: "writer").retirement == "pending" {
                guard ContinuousClock.now < deadline else { throw WriterFailure.incomplete }
                try await Task.sleep(for: .milliseconds(10))
            }
            await #expect(throws: CommunicationError.scopeClosed) { try await manager.taskExecutions(scope) }
            #expect(current.status == "completed")
        }
        #expect(try await workspace.inventory().count == 1)
        #expect(await startup.shown == false)
        #expect(content.artifactID == nil)
        #expect(!content.text.contains("作品已保存"))
    } else {
        let createdID = try #require(content.artifactID)
        let created = try #require(WorkspaceID(rawValue: createdID))
        #expect(created != workspaceID)
        #expect(try await workspace.project(workspaceID).files["document.md"] == "# Draft\nKEEP")
        let path = mode == "duplicate-create" ? "index.html" : "document.md"
        #expect(try await workspace.project(created).files[path] == "# Draft\nKEEP")
    }
    if mode == "duplicate-create" {
        #expect(await startup.emptyDraftPresentations == 1)
        #expect(try await records.writerExecutions.workspaces(agent: "writer", before: nil, limit: 50).count == 2)
        #expect(try await workspace.inventory().count == 2)
    }
    #expect(answered == mode.hasPrefix("clarify-"))
    let requestHistoryID = "writer/request_\(current.messageID)"
    let history = try await journal.ownerHistory(requestHistoryID)
    let requests = history.turns.flatMap { $0.modelRequests ?? [] }
    let calls = requests.flatMap(\.toolCalls)
    #expect(!calls.isEmpty && !calls.contains { $0.state == .received })
    if ["open-only", "direct-open", "premature-edit", "unavailable-workspace", "close"].contains(mode) {
        #expect(!calls.contains { $0.name == "workspace.search" })
    }
    if ["open-only", "close"].contains(mode) {
        #expect(try records.agentTasks.history(agent: "writer", before: nil, limit: 1).isEmpty)
        #expect(!calls.contains { ["update", "finish", "cancel"].contains($0.name) })
        #expect(
            try await journal.preflightPreviews(requestMessageID: current.messageID, after: 0, limit: 21).count
                == requests.count)
    }
    if mode == "clarify-editing" || mode == "clarify-open" || mode == "open-edit" {
        let registrations = requests.filter { $0.toolCalls.contains { $0.name == "update" } }
        #expect(registrations.count == (mode == "clarify-editing" ? 2 : 1))
        #expect(registrations.first?.producerMetadata?["controlDomain"] == "ready:" + old.id)
        if mode == "clarify-editing" {
            #expect(registrations.last?.producerMetadata?["controlDomain"] == "amendment:" + old.id + "#0")
        }
    }
    if mode == "premature-edit" {
        #expect(calls.prefix(3).map(\.name) == ["workspace.open", "edit", "update"])
        #expect(calls[1].state == .failed)
    }
    if mode == "unavailable-workspace" {
        #expect(calls.filter { $0.state == .failed }.count == 2)
        #expect(try await records.writerExecutions.workspace("workspace_2", agent: "writer").workspaceReady == false)
    }
    let entryRequests = requests.filter { $0.producerMetadata?["controlDomain"] == "workspaceEntry" }
    if mode == "inherited-open" {
        #expect(entryRequests.flatMap(\.toolCalls).map(\.name) == ["workspace.open"])
        let entry = try await journal.preflightPreviews(requestMessageID: current.messageID, after: 0, limit: 21)
        #expect(entry.count == 1)
        let call = try #require(entry.flatMap(\.toolCalls).first { $0.argumentsJSON.contains(old.id) })
        #expect(call.state == "completed" && call.argumentsJSON.contains(old.id))
        #expect(requests.dropFirst(2).allSatisfy { $0.decisionMetadata?.workspaceID == old.id })
    }
    #expect(entryRequests.allSatisfy { $0.decisionMetadata?.workspaceID == nil })
    if let edited = content.artifactID, !["open-only", "close", "cancel-open"].contains(mode) {
        let scoped = requests.filter { $0.producerMetadata?["controlDomain"] == "editing:" + edited }
        #expect(!scoped.isEmpty && scoped.allSatisfy { $0.decisionMetadata?.workspaceID == edited })
    }
    if ["render-retry", "explanation-after-edit", "premature-edit", "duplicate-create", "legacy-missing-entry"]
        .contains(mode)
    {
        #expect(calls.contains { $0.state == .failed })
    }
    let identities = Set(calls.map(\.providerID))
    await writer.stop()
    await messaging.close()
    await output.shutdown()
    await island.stop()
    try await records.shutdown()
    let reopened = try SQLiteRepositories(url: databaseURL)
    let restored = WriterHistoryStore(
        records: try WriterRecordStore(repository: reopened.writerMessages, logs: reopened.logs))
    let persisted = try await restored.ownerHistory(requestHistoryID)
    #expect(
        Set(persisted.turns.flatMap { $0.modelRequests ?? [] }.flatMap(\.toolCalls).map(\.providerID)) == identities)
    try await reopened.shutdown()
}

@Test @MainActor func writerRecordControllersOnlyAdvertiseActualFollowingPages() async throws {
    let records = try SQLiteRepositories.temporary()
    let container = WriterContainer()
    try container.configureHistory(
        messages: records.writerMessages, executions: records.writerExecutions, communications: records.agentMessages,
        logs: records.logs)
    let controller = try #require(container.records)
    let empty = try await controller.workspaces(before: nil)
    #expect(empty.items.isEmpty && empty.nextID == nil)
    let task = try await records.seedDelegation(
        workspaceID: nil, goal: "Paging", input: "Paging", sourceDialog: nil, agent: "writer")
    let store = WriterHistoryStore(
        records: try WriterRecordStore(repository: records.writerMessages, logs: records.logs))
    let history = WriterHistory(store: store, delegateID: task.delegateID, goal: "Paging")
    let request = try ChatRequest(messages: [.init(role: .user, content: "Page fixture")])
    var total = 0
    for count in [0, 19, 20, 21, 40] {
        while total < count {
            let id = try await history.begin(request, phase: "Control request")
            try await history.dispatched(id)
            try await history.event(.text("row"), id: id)
            try await history.event(.finished(.stop), id: id)
            try await history.finish(id)
            if total == 0 {
                let key = try #require(try await store.readCurrent().current.turns.last?.modelRequests?.last?.messageID)
                try records.agentTasks.update(session: "paging", agent: "writer", text: "Paging", requestID: key)
            }
            total += 1
        }
        let edits = try await controller.edits(workspaceID: task.id, query: "", before: nil)
        if count == 0 {
            #expect(edits.items.isEmpty)
            continue
        }
        let block = try #require(edits.items.first)
        let first = try await controller.editMessages(workspaceID: task.id, scope: block.id, after: 0)
        #expect(first.items.count == min(count, 20))
        #expect(first.items.map(\.number) == Array(1...min(count, 20)))
        #expect((first.nextPosition != nil) == (count > 20))
        if let next = first.nextPosition {
            #expect(next == first.items.last?.position)
            let second = try await controller.editMessages(workspaceID: task.id, scope: block.id, after: next)
            #expect(second.items.count == count - 20 && second.nextPosition == nil)
            #expect(Set((first.items + second.items).map(\.id)).count == count)
            #expect((first.items + second.items).map(\.number) == Array(1...count))
            let detail = try await controller.requestDetail(#require(second.items.first?.id))
            #expect(detail.summary.number == 21)
        }
    }
    try await records.writerExecutions.prepareWorkspace(
        workspaceID: task.id, delegateID: task.delegateID, agent: "writer")
    try await records.endSeedDelegation(task.delegateID, status: "completed")
    var taskCount = 1
    for count in [19, 20, 21, 40] {
        while taskCount < count {
            let added = try await records.seedDelegation(
                workspaceID: nil, goal: "Task", input: "Fixture", sourceDialog: nil, agent: "writer")
            try await records.writerExecutions.prepareWorkspace(
                workspaceID: added.id, delegateID: added.delegateID, agent: "writer")
            try await records.endSeedDelegation(added.delegateID, status: "completed")
            taskCount += 1
        }
        let first = try await controller.workspaces(before: nil)
        #expect(first.items.count == min(count, 20) && (first.nextID != nil) == (count > 20))
        if let next = first.nextID {
            let second = try await controller.workspaces(before: next)
            #expect(second.items.count == count - 20 && second.nextID == nil)
            #expect(Set((first.items + second.items).map(\.id)).count == count)
        }
    }
    try await records.shutdown()
}

@Test @MainActor func writerDelegationAndWorkspaceMessagesHaveImmutableScopes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try SQLiteRepositories(url: root.appendingPathComponent("records.sqlite"))
    let files = ArtifactWorkspace(
        disk: try DiskFileStore(root: root.appendingPathComponent("workspaces")), catalog: records.workspaces)
    let requestID = UUID().uuidString
    try await records.agentMessages.seedAgentRequest(
        id: requestID, requester: "assistant", executor: "writer", goal: "Create", input: "Original input",
        sourceDialog: "source")
    let admission = try await records.writerExecutions.beginRequest(
        delegateID: requestID, workspaceID: nil, input: "Original input", agent: "writer")
    #expect(admission.workspaceID.isEmpty)
    #expect(try await records.writerExecutions.delegationCount() == 1)
    #expect(try await records.writerExecutions.workspaces(agent: "writer", before: nil, limit: 20).isEmpty)
    let store = WriterHistoryStore(
        records: try WriterRecordStore(repository: records.writerMessages, logs: records.logs))
    let history = WriterHistory(store: store, delegateID: requestID, goal: "Create")
    let request = try ChatRequest(messages: [.init(role: .user, content: "original")])
    let first = try await history.begin(request, phase: "Control request")
    try await history.dispatched(first)
    try await history.event(.text("selecting"), id: first)
    try await history.event(.toolCall(.init(id: "start", name: "workspace.create", argumentsJSON: "{}")), id: first)
    try await history.event(.finished(.stop), id: first)
    try await history.finish(first)
    let workspace = try await records.writerExecutions.createWorkspace(requestID: requestID, title: "A workspace")
    try await records.writerExecutions.prepareWorkspace(
        workspaceID: workspace.id, delegateID: requestID, agent: "writer")
    _ = try await files.publish(
        id: #require(WorkspaceID(rawValue: workspace.workspaceID)), expecting: nil, title: "A workspace",
        draft: ArtifactDraft(files: ["index.html": "<h1>Created</h1>"]))
    let declare = try await history.begin(request, phase: "Control request", domain: "ready:" + workspace.id)
    try await history.dispatched(declare)
    try await history.event(.toolCall(.init(id: "declare", name: "update", argumentsJSON: "{}")), id: declare)
    try await history.event(.finished(.toolCalls), id: declare)
    try await history.finish(declare)
    let second = try await history.begin(request, phase: "File content request", path: "index.html")
    try await history.dispatched(second)
    try await history.event(.text("<h1>Created</h1>"), id: second)
    try await history.event(.finished(.stop), id: second)
    try await history.finish(second)
    let container = WriterContainer()
    try container.configureHistory(
        messages: records.writerMessages, executions: records.writerExecutions, communications: records.agentMessages,
        logs: records.logs)
    let controller = try #require(container.records)
    #expect(try await controller.edits(workspaceID: workspace.id, query: "", before: nil).items.isEmpty)
    #expect(try await controller.workspace(workspace.id).requestCount == 0)
    let beforeTask = try await controller.shareWorkspace(workspace.id)
    let emptyExport = try #require(JSONSerialization.jsonObject(with: Data(beforeTask.utf8)) as? [String: Any])
    #expect((emptyExport["messages"] as? [Any])?.isEmpty == true)
    #expect((emptyExport["delegations"] as? [Any])?.isEmpty == true)
    #expect(try await controller.workspaces(before: nil).items.first?.requestCount == 0)
    let incoming = try #require(try await controller.inbox(before: nil).items.first)
    #expect(incoming.sender == "assistant" && incoming.id == requestID)
    let outer = try await controller.managementMessages(execution: #require(incoming.execution), after: 0)
    #expect(outer.items.count == 1)
    let start = try await store.callingRequest(execution: requestID, callID: "declare")
    #expect(outer.items.first?.id != start)
    let taskID = try await records.agentTasks.update(
        session: "writer-fixture", agent: "writer", text: "Create", requestID: start)
    _ = try await records.agentTasks.update(
        session: "writer-fixture", agent: "writer", text: "Add header", requestID: nil)
    let active = try #require(
        try await controller.edits(workspaceID: workspace.id, query: "HEADER", before: nil).items.first)
    #expect(active.taskID == taskID && active.status == .running)
    #expect(active.requirements == ["Create", "Add header"])
    let messages = try await controller.editMessages(workspaceID: workspace.id, scope: active.id, after: 0)
    #expect(messages.items.count == 2 && messages.items.first?.id == start)
    #expect(messages.items.map(\.number) == [1, 2])
    let closing = try #require(messages.items.last?.id)
    try await records.agentTasks.end(
        session: "writer-fixture", agent: "writer", id: taskID, outcome: .completed("Published page"),
        requestID: closing)
    let completed = try #require(
        try await controller.edits(workspaceID: workspace.id, query: "published", before: nil).items.first)
    #expect(completed.preview == "Published page" && completed.status == .completed)
    #expect(try await controller.workspace(workspace.id).requestCount == 2)
    #expect(try await controller.workspaces(before: nil).items.first?.requestCount == 2)
    try await records.endSeedDelegation(requestID, status: "completed")
    let secondRequest = UUID().uuidString
    try await records.agentMessages.seedAgentRequest(
        id: secondRequest, requester: "assistant", executor: "writer", goal: "Edit", input: "Continue",
        sourceDialog: nil)
    _ = try await records.writerExecutions.beginRequest(
        delegateID: secondRequest, workspaceID: nil, input: "Continue", agent: "writer"
    )
    _ = try await records.writerExecutions.selectWorkspace(requestID: secondRequest, workspaceID: workspace.id)
    #expect(try await records.writerExecutions.delegationCount() == 2)
    #expect(try await controller.edits(workspaceID: workspace.id, query: "", before: nil).items.count == 1)
    let continued = WriterHistory(store: store, delegateID: secondRequest, goal: "Continue")
    var secondTask: String?
    for index in 1...39 {
        let input = try await continued.begin(request, phase: "Control request")
        try await continued.dispatched(input)
        try await continued.event(.text("Workspace message \(index)"), id: input)
        try await continued.finish(input)
        if index == 1 {
            let key = try #require(try await store.readCurrent().current.turns.last?.modelRequests?.last?.messageID)
            secondTask = try records.agentTasks.update(
                session: "writer-fixture", agent: "writer", text: "Continue", requestID: key)
        } else if index == 39 {
            let closing = try #require(try await store.readCurrent().current.turns.last?.modelRequests?.last?.messageID)
            try records.agentTasks.end(
                session: "writer-fixture", agent: "writer", id: #require(secondTask), outcome: .completed("Continued"),
                requestID: closing)
        }
    }
    let blocks = try await controller.edits(workspaceID: workspace.id, query: "", before: nil)
    #expect(blocks.items.map(\.count) == [39, 2])
    let recent = try #require(blocks.items.first)
    let early = try await controller.editMessages(workspaceID: workspace.id, scope: recent.id, after: 0)
    let late = try await controller.editMessages(
        workspaceID: workspace.id, scope: recent.id, after: #require(early.nextPosition))
    #expect((early.items + late.items).allSatisfy { $0.delegateID == secondRequest })
    #expect((early.items + late.items).map(\.number) == Array(1...39) && late.nextPosition == nil)
    #expect(
        try await controller.edits(workspaceID: workspace.id, query: "message 39", before: nil).items.map(\.id) == [
            recent.id
        ])
    let exported = try await controller.shareWorkspace(workspace.id)
    let export = try #require(JSONSerialization.jsonObject(with: Data(exported.utf8)) as? [String: Any])
    let exportedWorkspace = try #require(export["workspace"] as? [String: Any])
    #expect(exportedWorkspace["workspaceID"] as? String == workspace.id)
    #expect(export["task"] == nil && exportedWorkspace["taskID"] == nil)
    #expect((export["messages"] as? [Any])?.count == 41)
    #expect((export["delegations"] as? [Any])?.count == 2)
    try await records.endSeedDelegation(secondRequest, status: "completed")
    for number in 1...21 {
        let id = UUID().uuidString
        let goal = "Revision \(number)"
        try await records.agentMessages.seedAgentRequest(
            id: id, requester: "assistant", executor: "writer", goal: goal, input: goal, sourceDialog: nil)
        _ = try await records.writerExecutions.beginRequest(
            delegateID: id, workspaceID: workspace.id, input: goal, agent: "writer")
        let edit = WriterHistory(store: store, delegateID: id, goal: goal)
        let input = try await edit.begin(request, phase: "Control request")
        try await edit.dispatched(input)
        try await edit.event(.toolCall(.init(id: "update", name: "update", argumentsJSON: "{}")), id: input)
        try await edit.finish(input)
        let key = try await store.callingRequest(execution: id, callID: "update")
        let task = try await records.agentTasks.update(
            session: "writer-fixture", agent: "writer", text: goal, requestID: key)
        let outcome: AgentTaskOutcome =
            number == 21
            ? .failed("Retry limit reached")
            : number == 20 ? .cancelled("Stopped by user") : .completed("Saved revision \(number)")
        try await records.agentTasks.end(
            session: "writer-fixture", agent: "writer", id: task, outcome: outcome, requestID: nil)
        try await records.endSeedDelegation(id, status: "completed")
    }
    let newest = try await controller.edits(workspaceID: workspace.id, query: "", before: nil)
    #expect(newest.items.count == 20)
    #expect(newest.items.prefix(3).map(\.status) == [.failed, .cancelled, .completed])
    #expect(newest.items.prefix(2).map(\.preview) == ["Retry limit reached", "Stopped by user"])
    let oldest = try await controller.edits(workspaceID: workspace.id, query: "", before: #require(newest.next))
    #expect(oldest.items.count == 3 && oldest.next == nil && oldest.items.last?.taskID == taskID)
    #expect(Set((newest.items + oldest.items).map(\.id)).count == 23)
    #expect(
        try await controller.edits(workspaceID: workspace.id, query: taskID, before: nil).items.contains {
            $0.id == active.id
        })
    let lookupID = UUID().uuidString
    try await records.agentMessages.seedAgentRequest(
        id: lookupID, requester: "assistant", executor: "writer", goal: "Find", input: "Find a workspace",
        sourceDialog: nil)
    _ = try await records.writerExecutions.beginRequest(
        delegateID: lookupID, workspaceID: nil, input: "Find a workspace", agent: "writer")
    let lookup = WriterHistory(store: store, delegateID: lookupID, goal: "Find")
    let search = try await lookup.begin(request, phase: "Control request", domain: "workspaceEntry")
    try await lookup.dispatched(search)
    try await lookup.event(
        .toolCall(.init(id: "lookup", name: "workspace.search", argumentsJSON: #"{"query":"A workspace"}"#)), id: search
    )
    try await lookup.event(.finished(.toolCalls), id: search)
    try await lookup.finish(search)
    try await lookup.toolOutcome("lookup", output: "A workspace")
    try await records.endSeedDelegation(lookupID, status: "completed")
    let inbox = try await controller.inbox(before: nil)
    let more = try await controller.inbox(before: #require(inbox.next))
    #expect(inbox.items.first?.text == "Find a workspace")
    #expect(inbox.items.count == 20 && more.items.count == 4 && more.next == nil)
    #expect(Set((inbox.items + more.items).map(\.id)).count == 24)
    let management = try await controller.managementMessages(
        execution: #require(inbox.items.first?.execution), after: 0)
    #expect(management.items.count == 1)
    #expect(try await controller.edits(workspaceID: workspace.id, query: "Find a workspace", before: nil).items.isEmpty)
    if let destination = ProcessInfo.processInfo.environment["WRITER_SEPARATION_UI_SEED"] {
        let target = URL(fileURLWithPath: destination)
        let source = try DatabaseQueue(path: root.appendingPathComponent("records.sqlite").path)
        let snapshot = try DatabaseQueue(path: target.appendingPathComponent("records.sqlite").path)
        try source.backup(to: snapshot)
        let journalMode = try await snapshot.writeWithoutTransaction { db in
            try String.fetchOne(db, sql: "PRAGMA journal_mode=DELETE")
        }
        #expect(journalMode == "delete")
        try snapshot.close()
        try source.close()
        try FileManager.default.copyItem(
            at: root.appendingPathComponent("workspaces"), to: target.appendingPathComponent("workspaces"))
    }
    try await records.shutdown()
}

actor WriterTestRequester {
    let port: AgentMessaging
    let receiver: any Agent
    let records: SQLiteRepositories
    init(port: AgentMessaging, receiver: any Agent, records: SQLiteRepositories) {
        self.port = port
        self.receiver = receiver
        self.records = records
    }
    func send(_ message: AgentMessage, parent: AgentInput, to target: AgentID) async throws -> AgentRequestReply {
        try await port.send(message, parent: parent, to: target)
    }
    func sendResult(_ message: AgentMessage, parent: AgentInput, to target: AgentID) async throws -> DeliveryReport {
        try await port.sendResult(message, parent: parent, to: target)
    }
    func close() async {}
}

/// The requester only sends; Writer records the message it receives.
func sendWriterMessage(
    _ message: AgentTaskRequest, through port: WriterTestRequester, records: SQLiteRepositories, session: String
) async throws -> DeliveryReport {
    try await port.sendResult(
        message.message, parent: .init(id: UUID().uuidString, sessionID: session, payload: .text(message.text)),
        to: .writer)
}

@Test(.actionCatalog) func editorSourceWorkspaceCanBeSavedWithoutRenderingAndReadDuringWriterLease() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = try DiskFileStore(root: root)
    let workspace = ArtifactWorkspace(disk: cache, catalog: try await workspaceFixtureRepositories().workspaces)
    let service = ArtifactService(workspace: workspace, recoveryDisk: cache) { _, _, _, _ in "{}" }
    func call(
        _ path: String, _ args: [String: String] = [:], source: String = "assistant",
        attachment: EditorSaveRequest? = nil
    ) async throws -> String {
        let address = try #require(ActionIdentifier(path: path))
        return try await service.perform(
            invocation: FunctionInvocation(
                call: .init(actionPath: address, parameters: args),
                context: .init(
                    source: source, sessionID: "test", inputID: UUID().uuidString, workspaceEditorID: source,
                    workspaceAccess: source == "applicationControl" ? .nativeWindow : .browse),
                executionID: UUID().uuidString, results: ActionReportStore(), attachment: attachment))
    }
    let reply = try await call("Editor.createWorkspace", ["entry": "main.swift", "title": "Source"])
    let response = try JSONDecoder().decode([String: String].self, from: Data(reply.utf8))
    let rawID = try #require(response["workspaceID"])
    let id = try #require(WorkspaceID(rawValue: rawID))
    _ = try await call("Editor.Files.openFile", ["path": "main.swift"])
    _ = try await call("Editor.Files.createFile", ["path": "Sources/lib.swift", "content": "let value = 1"])
    _ = try await call("Editor.saveWorkspace")
    _ = try await call("Editor.closeWorkspace")
    #expect(try await workspace.project(id).files["Sources/lib.swift"] == "let value = 1")
    _ = try await call("Editor.resumeWorkspace", ["workspaceID": rawID], source: "writer")
    _ = try await call("Editor.openWorkspace", ["workspaceID": rawID])
    #expect(try await call("Editor.Files.viewLines", ["path": "Sources/lib.swift"]).contains("let value = 1"))
    await #expect(throws: ArtifactWorkspaceError.busy) {
        try await call("Editor.Files.createFile", ["path": "locked.swift"])
    }
    _ = try await call("Editor.closeWorkspace", source: "writer")
    _ = try await call("Editor.Files.createFile", ["path": "new.swift"])
    _ = try await call("Editor.saveWorkspace")
    #expect(try await workspace.project(id).files["new.swift"] == "")
    let binary = Data([0, 255, 3])
    try await cache.replace(binary, key: id.storagePath + "/asset.bin")
    _ = try await call("Editor.closeWorkspace")
    _ = try await call("Editor.openWorkspace", ["workspaceID": rawID])
    #expect(try await call("Editor.Files.listFiles").contains("binary"))
    let edit = EditorSaveRequest.Change(path: "new.swift", original: "", text: "let answer = 42")
    let stale = EditorSaveRequest.Change(path: "main.swift", original: "stale", text: "incorrect")
    func windowSave(_ changes: [EditorSaveRequest.Change], recovery: Bool = false) async throws {
        _ = try await call(
            "Editor.saveWorkspace", source: "applicationControl",
            attachment: .init(workspaceID: rawID, changes: changes, recoveryOnly: recovery))
    }
    try await windowSave([edit], recovery: true)
    #expect(try await EditorRecovery.load(id: id, disk: cache).first?.text == edit.text)
    await #expect(throws: ArtifactWorkspaceError.conflict) { try await windowSave([edit, stale]) }
    #expect(try await workspace.project(id).files["new.swift"] == "")
    try await windowSave([edit])
    #expect(try await workspace.project(id).files["new.swift"] == edit.text)
    #expect(try await EditorRecovery.load(id: id, disk: cache).isEmpty)
    #expect(try await cache.read(id.storagePath + "/asset.bin", maximumBytes: 16) == binary)
    try await service.shutdown()
}
