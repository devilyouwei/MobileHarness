import AgentCore
import Foundation
import FunctionContracts
import StorageChat
import StorageSQLite
import StorageTasks
import Synchronization
import Testing
import UI

@testable import Actions
@testable import Agents

private final class MountedStateFixture: Sendable {
    let value = Mutex("first")
    let reads = Mutex(0)
    func tree() throws -> ActionCapabilityNode {
        let state = ReadOnlyAppState<Void>(
            path: .init(domain: "Example", module: "View", function: "current"),
            doc: "Current shared view.", schema: .string
        ) { [self] _ in
            reads.withLock { $0 += 1 }
            return .init(facts: try JSONEncoder().encode(value.withLock { $0 }))
        }.bound(to: ())
        let app = try ActionCapabilityNode(
            path: "Example", summary: "Example observations.",
            children: ActionCapabilityNode.modules(for: "Example", actions: [], states: [state]))
        return try ActionCapabilityNode(
            path: "", summary: "System", actions: SystemActionApp.contextCommands, children: [app])
    }
}

@Test @MainActor func mountedActionsSupplyFreshCompleteContextAndUnloadStopsReads() async throws {
    let fixture = MountedStateFixture()
    let context = try AgentPromptRegistry(fixtureCapabilityTree(ActionCapabilityDirectory(root: fixture.tree())))
    try context.open(session: "one")
    let configuration = PromptTree.Configuration(startup: [])
    _ = try context.tree(session: "one", role: "assistant", configuration: configuration)
    #expect(try await context.existing("one", "assistant").snapshot().markdown.contains("Unexpanded"))
    #expect(fixture.reads.withLock { $0 } == 0)
    try context.tree(session: "one", role: "assistant", configuration: configuration).load(path: "Example.View")
    #expect(try await context.existing("one", "assistant").snapshot().markdown.contains("first"))
    fixture.value.withLock { $0 = "second" }
    #expect(try await context.existing("one", "assistant").snapshot().markdown.contains("second"))
    let reads = fixture.reads.withLock { $0 }
    try context.tree(session: "one", role: "assistant", configuration: configuration).unload(path: "Example.View")
    _ = try await context.existing("one", "assistant").snapshot()
    #expect(fixture.reads.withLock { $0 } == reads)
    let direct = try await context.capabilities.directory.readState(path: "Example.View.current")
    #expect(try JSONDecoder().decode(String.self, from: direct.facts) == "second")
    await #expect(throws: PromptTree.SessionError.missing) {
        _ = try await context.existing("one", "missing").snapshot()
    }
    weak var issued = try context.existing("one", "assistant")
    let stale = try #require(issued).prepare()
    context.close(session: "one")
    #expect(issued == nil)
    await #expect(throws: PromptTree.SessionError.closed) {
        _ = try await context.existing("one", "assistant").snapshot()
    }
    try context.open(session: "one")
    _ = try context.tree(session: "one", role: "assistant", configuration: configuration)
    await #expect(throws: PromptTree.SessionError.closed) { _ = try await context.snapshot(of: stale) }
}

@Test func startupMountsAreResidentAndIndependentAcrossRoles() throws {
    let configuration = PromptTree.Configuration(startup: ["Example.View"])
    let context = try AgentPromptRegistry(
        fixtureCapabilityTree(ActionCapabilityDirectory(root: MountedStateFixture().tree())))
    try context.open(session: "one")
    _ = try context.tree(session: "one", role: "first", configuration: configuration)
    let loaded = try ActionTreePrompt(view: context.existing("one", "first").node()).states.map {
        $0.declaration.path.description
    }
    #expect(!loaded.isEmpty)
    for path in ["Example", "Example.View"] {
        #expect(throws: ActionCapabilityError.requiredNode(path)) {
            try context.tree(session: "one", role: "first", configuration: configuration).unload(path: path)
        }
    }
    _ = try context.tree(session: "one", role: "second", configuration: .init(startup: []))
    #expect(
        try ActionTreePrompt(view: context.existing("one", "second").node()).states.map {
            $0.declaration.path.description
        }.isEmpty)
    #expect(
        try ActionTreePrompt(view: context.existing("one", "first").node()).states.map {
            $0.declaration.path.description
        } == loaded)
}

@Test @MainActor func installedStateReadsAreIndependentOfTheRoleMount() async throws {
    let actions = ActionsContainer()
    try actions.configure(BehaviorAssembly(capabilityModules: [AgentTaskActionApp()]))
    let context = try AgentPromptRegistry(actions.installedTree())
    try context.open(session: "one")
    let startup = PromptTree.Configuration(startup: [])
    _ = try context.tree(session: "one", role: "assistant", configuration: startup)
    #expect(
        try ActionTreePrompt(view: context.existing("one", "assistant").node()).states.map {
            $0.declaration.path.description
        }.contains("AgentTask.list") == false)
    try actions.configureExecution(resources: [])
    try actions.start()
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "fixture", sessionID: "one")
    actor Client {}
    let client = Client()
    defer { _fixLifetime(client) }
    let channel = try await actions.shell.register(owner: owner, credential: actions.registerOwner(client))
    let round = try await channel.start(roundID: "register")
    try await round.push(AgentTask.update(text: "Review the notes")).wait()
    #expect(try await round.end().results().status == .succeeded)
    await #expect(throws: NodeError.self) {
        try await context.capabilities.directory.readState(path: "AgentTask.list")
    }
    let initial = try await channel.read(AgentTask.States.list)
    #expect(initial.first?.agent == "assistant")

    try context.tree(session: "one", role: "assistant", configuration: startup).load(path: "AgentTask")
    #expect(
        try ActionTreePrompt(view: context.existing("one", "assistant").node()).states.map {
            $0.declaration.path.description
        }.contains("AgentTask.list"))
    try context.tree(session: "one", role: "assistant", configuration: startup).unload(path: "AgentTask")
    #expect(
        try ActionTreePrompt(view: context.existing("one", "assistant").node()).states.map {
            $0.declaration.path.description
        }.contains("AgentTask.list") == false)
    let afterUnload = try await channel.read(AgentTask.States.list)
    try await actions.stop()
    #expect(
        afterUnload.first?.requirements.first
            == "Review the notes")
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func assistantChannelSurvivesInterleavedIslandToolsAndOtherConversations() async throws {
    let actions = ActionsContainer()
    let calls = Mutex<[String]>([])
    try actions.configure(
        fixtureActionAssembly { input in
            let invocation = try #require(input as? FunctionInvocation)
            #expect(invocation.directCredential == nil)
            #expect(invocation.channelLease == nil)
            calls.withLock { $0.append(input.context.sessionID) }
            return .value("ended")
        })
    try actions.configureExecution(resources: [])
    try actions.start()
    let registry = try AgentPromptRegistry(actions.installedTree())
    let assistant = try AssistantAgent(
        promptRegistry: registry, fullDuplex: true, chat: FixedTextChat(),
        context: try AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    )
    try await assistant.start()
    let manager = AgentManager()
    try await manager.register(assistant)
    let router = AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager),
        actions: try AgentActionPorts(actions, scheduling: true), sink: { _ in })
    let port = try await router.bindExecution(for: assistant)
    let credential = try actions.registerOwner(assistant)
    func open(_ session: String) async throws -> RootChannel {
        try registry.open(session: session)
        let bindings = try await assistant.channelBindings(session: session)
        let owner = ExecutionOwner(endpoint: "assistant", incarnation: "fixture", sessionID: session)
        let channel = try await actions.shell.install(owner: owner, credential: credential, bindings: bindings)
        let round = try await channel.start(roundID: UUID().uuidString)
        try await round.end().wait()
        return channel
    }
    let first = try await open("conversation")
    weak let sender = await assistant.ports(for: "conversation")
    // Waiting and speech indicators use direct Tools and never register a Channel.
    for session in ["inference-island", "speech-island"] {
        let result = try await port.call(
            .init(
                source: .assistant, context: .init(sessionID: session, source: "assistant"),
                output: .nodeRequest(System.UI.Island.end(activityID: session, revision: "1").identified())),
            delivery: .internalCompletion)
        #expect(!result.isError)
    }
    #expect(calls.withLock { $0 } == ["inference-island", "speech-island"])
    #expect(try actions.registerOwner(assistant) === credential)
    let second = try await open("conversation")
    #expect(first === second)
    let other = try await open("other")
    #expect(other !== first)
    #expect(await assistant.ports(for: "other") !== sender)
    let third = try await open("conversation")
    #expect(third === first)
    #expect(sender != nil)
    try await actions.unregisterOwner(credential)
    await #expect(throws: NodeError.self) { try await other.read(AgentTask.States.list) }
    #expect(sender == nil)
    await manager.stopAll()
    await router.shutdown()
    try await actions.stop()
}

@Test(.actionCatalog) @MainActor func ownerPromptFollowsAssistantAfterStopAndRecreation() async throws {
    let host = ActionsContainer()
    try host.configure(fixtureActionAssembly())
    try host.configureExecution(resources: [])
    try host.start()
    func open(_ session: String) async throws -> (AssistantAgent, OwnerCredential, PromptTree) {
        let registry = try AgentPromptRegistry(host.installedTree())
        let assistant = try AssistantAgent(
            promptRegistry: registry, fullDuplex: true, chat: FixedTextChat(),
            context: try AgentContextRepository(
                agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
        let grant = try host.registerOwner(assistant)
        await assistant.bindStateCredential(grant)
        try await assistant.start()
        try registry.open(session: session)
        _ = try await assistant.channelBindings(session: session)
        return (assistant, grant, try registry.existing(session, "assistant"))
    }
    let (first, grant, old) = try await open("before")
    try old.load(path: "Camera")
    await first.stop()
    #expect(throws: PromptTree.SessionError.closed) { try old.unload(path: "Camera") }
    try await host.unregisterOwner(grant)
    let (second, fresh, restored) = try await open("after")
    #expect(fresh !== grant)
    #expect(try restored.node(at: "Camera").expanded)
    await second.stop()
    try await host.unregisterOwner(fresh)
    try await host.stop()
}

@Test @MainActor func conversationActionsUpdateTheMountedStates() async throws {
    let database = try SQLiteRepositories.temporary()
    let history = AssistantHistoryStore(
        records: try AssistantRecordStore(
            repository: database.assistantMessages,
            conversations: database.assistantConversations, logs: database.logs))
    var displayed: [ActiveAgentTask] = []
    let speech = SpeechActionApp()
    let task = try AgentTaskActionApp(
        repository: database.agentTasks, assistant: AssistantAgent.self, writer: WriterAgent.self
    ) { displayed = $0.tasks }
    let actions = ActionsContainer()
    try actions.configure(BehaviorAssembly(capabilityModules: [speech, task]))

    let context = try AgentPromptRegistry(actions.installedTree())
    try context.open(session: "conversation")
    let assistant = try AssistantAgent(
        promptRegistry: context, chat: FixedTextChat(), conversations: history,
        context: try AgentContextRepository(
            agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
    let speakingPath = try #require(ActionIdentifier(path: "Speech.speaking"))
    let taskPath = try #require(ActionIdentifier(path: "AgentTask.list"))
    try actions.configureExecution(resources: [])
    try actions.start()
    try await assistant.start()
    let credential = try actions.registerOwner(assistant)
    await assistant.bindStateCredential(credential)
    _ = try context.tree(
        session: "conversation", role: "assistant", configuration: .init(startup: ["Speech.speaking", "AgentTask"]),
        credential: credential)
    let ports = await assistant.ports(for: "conversation")
    let channel = try await actions.shell.install(
        owner: .init(endpoint: "assistant", incarnation: "fixture", sessionID: "conversation"),
        credential: credential, bindings: .init(sender: ports))
    let log = RuntimeLogState()
    let workflow = AgentRuntimeLogWorkflow(log: log)
    workflow.bindActionsStateLog(
        context: context, role: .assistant,
        session: { "conversation" })
    let observation = try channel.observeState(paths: [speakingPath, taskPath])
    defer { observation.cancel() }
    let round = try await channel.start(roundID: "control")
    let invalid = try await round.push(Speech.setSpeaking(enabled: true, wakeCondition: "wake"))
    await #expect(throws: NodeError.self) { try await invalid.wait() }
    var events = try actions.root.node(Speech.self).listen(Speech.Events.speakingChanged).makeAsyncIterator()
    try await round.push(Speech.setSpeaking(enabled: false, wakeCondition: " literal:wake ")).wait()
    #expect(observation.revision == 1)
    let policy = try await channel.read(Speech.States.speaking)
    #expect(try await events.next()?.wakeCondition == policy.wakeCondition)
    #expect(!policy.enabled && policy.wakeCondition == "literal:wake")

    try await round.push(AgentTask.update(text: "Review the notes")).wait()
    #expect(observation.revision == 2)
    #expect(displayed.first?.requirements == ["Review the notes"])
    let trigger = AgentTriggerInvocation(
        ruleID: "fixture", occurrenceID: UUID(), sample: .init(time: .now, states: [:]), canStart: { true })
    #expect(try await assistant.admitTrigger(trigger) { _ in Issue.record("A user goal was still open") } == .busy)
    let rejected = try await round.push(AgentTask.update(text: ""))
    await #expect(throws: NodeError.self) { try await rejected.wait() }
    let first = try await channel.read(AgentTask.States.list)
    #expect(
        first.first?.requirements.first
            == "Review the notes")
    try await round.push(AgentTask.update(text: "Write a summary"))
        .wait()

    let prompt = try await channel.snapshot(context.existing("conversation", "assistant")).markdown
    #expect(prompt.contains("literal:wake"))
    #expect(prompt.contains("Write a summary"))
    #expect(!prompt.contains("agents.assistant"))
    await log.refreshStateVariables()
    let speaking = try #require(log.stateVariables.first { $0.path == "Speech.speaking" })
    let tasks = try #require(log.stateVariables.first { $0.path == "AgentTask.list" })
    #expect(!speaking.isFailure && speaking.value.contains("literal:wake"))
    #expect(!tasks.isFailure && tasks.value.contains("Write a summary"))

    try await round.push(AgentTask.finish(summary: "Summary written")).wait()
    let finished = try await channel.read(AgentTask.States.list)
    #expect(finished.isEmpty)
    await log.refreshStateVariables()
    #expect(log.stateVariables.first { $0.path == "AgentTask.list" }?.value == "[]")
    await workflow.shutdown()
    try await round.push(AgentTask.update(text: "Second task")).wait()
    try await round.push(AgentTask.cancel(reason: "User withdrew the request")).wait()
    #expect(displayed.isEmpty)
    let cancelled = try #require(try database.agentTasks.history(agent: "assistant", before: nil, limit: 1).first)
    #expect(cancelled.status == .cancelled && cancelled.reason == "User withdrew the request")
    #expect(cancelled.summary == nil)
    let isolated = try await actions.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "fixture", sessionID: "other"), credential: credential)
    let isolatedChanges = try isolated.observeState(paths: [speakingPath, taskPath])
    #expect(try await !isolated.read(Speech.States.speaking).enabled)
    #expect(try await !assistant.allowsChat())
    try await round.push(AgentTask.update(text: "Aborted work")).wait()
    let revision = observation.revision
    let payload = InputPayload.observation(NewConversationRequest().message())
    let input = AgentInput(
        id: "new", sessionID: "conversation", payload: payload,
        metadata: .init(
            payload: payload, source: AgentID.applicationControl.rawValue, incarnation: "control",
            origin: .agent, rootID: "new"))
    let request = try AgentProtocolRequest(input: input, operation: .submit)
    _ = try await assistant.receiveRequest(request)
    _ = try await assistant.receiveRequest(request)
    let replaced = try #require(try database.agentTasks.history(agent: "assistant", before: nil, limit: 1).first)
    #expect(replaced.status == .cancelled && replaced.reason == "Conversation replaced")
    let missing = try await round.push(AgentTask.cancel(reason: "No active task"))
    await #expect(throws: NodeError.self) { try await missing.wait() }
    #expect(observation.revision == revision + 1)
    #expect(try await channel.read(AgentTask.States.list).isEmpty)
    try await assistant.updateSpeakingFromHost(true)
    #expect(observation.revision == revision + 2)
    #expect(isolatedChanges.revision == 3)
    #expect(try await isolated.read(Speech.States.speaking).enabled)
    #expect(try await assistant.allowsChat())
    let ran = Mutex(false)
    #expect(try await assistant.admitTrigger(trigger) { _ in ran.withLock { $0 = true } } == .accepted)
    #expect(ran.withLock { $0 })
    try await round.push(Speech.setSpeaking(enabled: true)).wait()
    let restored = try await channel.read(Speech.States.speaking)
    #expect(try await round.end().results().status == .partialFailure)
    try await actions.setForeground(false)
    #expect(observation.isCancelled)
    await #expect(throws: NodeError.self) { try await channel.read(Speech.States.speaking) }
    try await actions.setForeground(true)
    let resumed = try channel.observeState(paths: [speakingPath])
    #expect(try await channel.read(Speech.States.speaking).enabled)
    try await channel.close()
    #expect(resumed.isCancelled)
    await #expect(throws: NodeError.self) { try await channel.read(Speech.States.speaking) }
    try await actions.stop()
    #expect(restored.enabled && restored.wakeCondition == nil)
    await assistant.stop()
    try await database.shutdown()
}

private final class AssistantTaskFixture: Sendable {
}

@Test @MainActor func taskInstallationRestoresTheOwnerAcrossRestartsAndSessions() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
    let seed = try SQLiteRepositories(url: url)
    let prior = try seed.agentTasks.update(agent: "assistant", text: "Interrupted", requestID: "opening")
    _ = try seed.agentTasks.update(agent: "writer", text: "Old delegation")
    try await seed.shutdown()
    let db = try SQLiteRepositories(url: url)
    let records = db.agentTasks
    var displayed: [ActiveAgentTask] = []
    func startHost() throws -> ActionsContainer {
        let node = try AgentTaskActionApp(
            repository: records, assistant: AssistantTaskFixture.self, writer: WriterAgent.self
        ) { displayed = $0.tasks }
        let host = ActionsContainer()
        try host.configure(BehaviorAssembly(capabilityModules: [node]))
        try host.configureExecution(resources: [])
        try host.start()
        return host
    }
    let host = try startHost()
    #expect(displayed.map(\.id) == [prior])
    #expect(try records.history(agent: "writer", before: nil, limit: 1).first?.status == .failed)
    let owner = AssistantTaskFixture()
    let replacement = AssistantTaskFixture()
    defer {
        _fixLifetime(owner)
        _fixLifetime(replacement)
    }
    let grant = try host.registerOwner(owner)
    let one = try await host.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "a", sessionID: "one"), credential: grant)
    let two = try await host.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "a", sessionID: "two"), credential: grant)
    #expect(try await one.read(AgentTask.States.list).map(\.id) == [prior])
    #expect(try AgentTaskActionApp.hasWork(grant))
    let registry = try AgentPromptRegistry(host.installedTree())
    try registry.open(session: "two")
    let tree = try registry.tree(
        session: "two", role: "assistant", configuration: .init(startup: ["AgentTask"]), credential: grant)
    #expect(try await two.snapshot(tree).markdown.contains("Interrupted"))
    let changes = try one.observeState(paths: [AgentTask.States.list.path])
    let revision = changes.revision
    let first = try await one.start(roundID: "r1")
    try await first.push(AgentTask.update(text: "One")).wait()
    try await first.push(AgentTask.update(text: "One")).wait()
    #expect(changes.revision == revision + 1)
    _ = try await first.end().results()
    try host.start()
    let second = try await two.start(roundID: "r2")
    try await second.push(AgentTask.update(text: "Two")).wait()
    let before = try await one.read(AgentTask.States.list)
    #expect(before.map(\.id) == [prior])
    #expect(before.first?.requirements == ["Interrupted", "One", "Two"])
    // The aggregate byte limit still applies after resuming the same owner.
    for digit in 1...3 {
        try await second.push(AgentTask.update(text: String(repeating: String(digit), count: 4096))).wait()
    }
    let saved = try await two.read(AgentTask.States.list)
    let committed = changes.revision
    let rejected = try await second.push(AgentTask.update(text: String(repeating: "4", count: 4096)))
    await #expect(throws: NodeError.self) { try await rejected.wait() }
    #expect(changes.revision == committed)
    #expect(try await one.read(AgentTask.States.list) == saved)
    #expect(try records.active(agent: "assistant")?.requirements == saved.first?.requirements)
    _ = try await second.end().results()
    try await host.unregisterOwner(grant)
    let fresh = try host.registerOwner(replacement)
    let next = try await host.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "b", sessionID: "three"), credential: fresh)
    #expect(try await next.read(AgentTask.States.list) == saved)
    await #expect(throws: (any Error).self) {
        try await host.installedTree().node(AgentTask.self).call(
            AgentTask.cancel(reason: "Late cancellation"), credential: grant)
    }
    try await host.stop()
    #expect(try records.active(agent: "assistant")?.id == prior)
    let reopened = try startHost()
    let again = try reopened.registerOwner(replacement)
    let channel = try await reopened.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "c", sessionID: "four"), credential: again)
    #expect(try await channel.read(AgentTask.States.list) == saved)
    let end = try await channel.start(roundID: "r3")
    try await end.push(AgentTask.finish(summary: "Done")).wait()
    _ = try await end.end().results()
    #expect(try await channel.read(AgentTask.States.list).isEmpty)
    try await reopened.stop()
    let ended = try records.history(agent: "assistant", before: nil, limit: 3)
    #expect(ended.map(\.status) == [.completed])
    #expect(ended.first?.startRequestID == "opening")
    try await db.shutdown()
}

private final class DelegatedTaskFixture: Sendable {
}

@Test @MainActor func taskStorageDeniesUnknownTypesAndIsolatesDelegations() async throws {
    let records = MemoryAgentTaskRepository()
    #expect(throws: ActionExecutionError.self) {
        try AgentTaskActionApp(
            repository: records, assistant: AssistantTaskFixture.self, writer: AssistantTaskFixture.self)
    }
    var projection: [ActiveAgentTask] = []
    let node = try AgentTaskActionApp(
        repository: records, assistant: AssistantTaskFixture.self, writer: DelegatedTaskFixture.self
    ) {
        projection = $0.tasks
    }
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [node]))
    try host.configureExecution(resources: [])
    try host.start()
    let assistant = AssistantTaskFixture()
    let writer = DelegatedTaskFixture()
    let unknown = NSObject()
    defer {
        _fixLifetime(assistant)
        _fixLifetime(writer)
        _fixLifetime(unknown)
    }
    let a = try host.registerOwner(assistant)
    let w = try host.registerOwner(writer)
    let other = try host.registerOwner(unknown)
    let directory = try host.installedTree().directory
    func update(_ grant: OwnerCredential, _ session: String, role: String = "assistant", delegation: String? = nil)
        async throws
    {
        var call = FunctionInvocation(
            call: .init(actionPath: try #require(ActionIdentifier(path: "AgentTask.update"))),
            context: .init(source: role, sessionID: session, inputID: "request", delegationID: delegation),
            executionID: UUID().uuidString,
            executionOwner: .init(endpoint: role, incarnation: "fixture", sessionID: session))
        call.stateDirectory = directory
        call.directCredential = grant
        let state = ActionStateContext(call)
        defer { state.close() }
        try await node.update(state, text: "Task " + session)
    }
    await #expect(throws: ActionExecutionError.self) { try await update(other, "spoof") }
    await #expect(throws: ActionExecutionError.self) { try await update(w, "spoof") }
    #expect(records.active(agent: "assistant") == nil)
    try await update(a, "1")
    try await update(a, "2", delegation: "peer-message")
    #expect(records.active(agent: "assistant")?.requirements == ["Task 1", "Task 2"])
    try await update(w, "3", role: "writer", delegation: "live")
    await #expect(throws: NodeError.self) { try await update(w, "4", role: "writer", delegation: "old") }
    #expect(projection.map(\.agent) == ["assistant", "writer"])
    try await AgentTaskActionApp.interrupt(w, delegation: "old", reason: "Stale")
    #expect(try await w.read(AgentTask.States.list, in: directory).map(\.agent) == ["writer"])
    let tasks = try host.installedTree().node(AgentTask.self)
    try await tasks.call(AgentTask.cancel(reason: "New conversation"), credential: a)
    #expect(projection.map(\.agent) == ["writer"])
    #expect(records.active(agent: "assistant") == nil)
    #expect(try await a.read(AgentTask.States.list, in: directory).isEmpty)
    #expect(try await w.read(AgentTask.States.list, in: directory).map(\.agent) == ["writer"])
    try await AgentTaskActionApp.interrupt(w, delegation: "live", reason: "Stopped", cancelled: true)
    #expect(projection.isEmpty)
    #expect(try records.history(agent: "writer", before: nil, limit: 1).first?.status == .cancelled)
    try await host.stop()
    #expect(projection.isEmpty)
}

/// Hold a committed receipt until the test has handed the domain to a new instance.
private final class SuspendedTaskReceipt: AgentTaskRepository {
    let records = MemoryAgentTaskRepository()
    let committed = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let resume = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    var storageScope: UUID { records.storageScope }

    func interruptActive(agent: String, reason: String) { records.interruptActive(agent: agent, reason: reason) }
    func updateRecord(agent: String, text: String, requestID: String?) async throws -> AgentTaskRecord {
        let row = try records.updateRecord(agent: agent, text: text, requestID: requestID)
        committed.continuation.finish()
        for await _ in resume.stream {}
        return row
    }
    func update(agent: String, text: String, requestID: String?) async throws -> String {
        try await updateRecord(agent: agent, text: text, requestID: requestID).id
    }
    func end(agent: String, id: String, outcome: AgentTaskOutcome, requestID: String?) throws {
        try records.end(agent: agent, id: id, outcome: outcome, requestID: requestID)
    }
    func active(agent: String) -> AgentTaskRecord? { records.active(agent: agent) }
    func history(agent: String?, before: String?, limit: Int) throws -> [AgentTaskRecord] {
        try records.history(agent: agent, before: before, limit: limit)
    }
    func boundaries(agent: String, requestIDs: Set<String>) throws -> [AgentTaskRecord] {
        try records.boundaries(agent: agent, requestIDs: requestIDs)
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func revokedTaskCallerCannotLoseOrDuplicateACommittedWrite() async throws {
    let records = SuspendedTaskReceipt()
    let node = try AgentTaskActionApp(
        repository: records, assistant: AssistantTaskFixture.self, writer: WriterAgent.self)
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [node]))
    try host.configureExecution(resources: [])
    try host.start()
    let directory = try host.installedTree().directory
    let owner = AssistantTaskFixture()
    let replacement = AssistantTaskFixture()
    defer {
        _fixLifetime(owner)
        _fixLifetime(replacement)
    }
    let original = try host.registerOwner(owner)
    func append(_ grant: OwnerCredential, text: String) async throws {
        var call = FunctionInvocation(
            call: .init(actionPath: try #require(ActionIdentifier(path: "AgentTask.update"))),
            context: .init(source: "assistant", sessionID: "s", inputID: text),
            executionID: UUID().uuidString,
            executionOwner: .init(endpoint: "assistant", incarnation: "fixture", sessionID: "s"))
        call.directCredential = grant
        call.stateDirectory = directory
        let state = ActionStateContext(call)
        defer { state.close() }
        try await node.update(state, text: text)
    }
    let pending = Task {
        defer { records.committed.continuation.finish() }
        try await append(original, text: "first")
    }
    defer { records.resume.continuation.finish() }
    for await _ in records.committed.stream {}
    try await host.unregisterOwner(original)
    let fresh = try host.registerOwner(replacement)
    await #expect(throws: ActionExecutionError.self) { try await append(fresh, text: "busy") }
    records.resume.continuation.finish()
    await #expect(throws: NodeError.self) { try await pending.value }
    #expect(try await fresh.read(AgentTask.States.list, in: directory).first?.requirements == ["first"])
    try await append(fresh, text: "second")
    #expect(records.active(agent: "assistant")?.requirements == ["first", "second"])
    try await host.stop()
}
