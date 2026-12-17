import AgentCore
import Foundation
import FunctionContracts
import StorageChat
import StorageSQLite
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
    let stale = try context.tree(session: "one", role: "assistant", configuration: configuration).prepare()
    context.close(session: "one")
    await #expect(throws: PromptTree.SessionError.closed) {
        _ = try await context.existing("one", "assistant").snapshot()
    }
    try context.open(session: "one")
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
    let channel = try await actions.shell.register(credential: actions.owners.issue(for: owner))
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

@Test @MainActor func conversationActionsUpdateTheMountedStates() async throws {
    let database = try SQLiteRepositories.temporary()
    let history = AssistantHistoryStore(
        records: try AssistantRecordStore(
            repository: database.assistantMessages, tasks: database.agentTasks,
            conversations: database.assistantConversations, logs: database.logs))
    var displayed: [ActiveAgentTask] = []
    let publication = AgentTaskPublication { displayed = $0.tasks }
    let speech = SpeechActionApp()
    let task = AgentTaskActionApp()
    let actions = ActionsContainer()
    try actions.configure(BehaviorAssembly(capabilityModules: [speech, task]))

    let context = try AgentPromptRegistry(actions.installedTree())
    try context.open(session: "conversation")
    _ = try context.tree(
        session: "conversation", role: "assistant", configuration: .init(startup: ["Speech.speaking", "AgentTask"]))
    let assistant = try AssistantAgent(
        promptRegistry: context, chat: FixedTextChat(), conversations: history,
        context: try AgentContextRepository(
            agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()),
        taskPublication: publication)
    let speakingPath = try #require(ActionIdentifier(path: "Speech.speaking"))
    let taskPath = try #require(ActionIdentifier(path: "AgentTask.list"))
    try actions.configureExecution(resources: [])
    try actions.start()
    try await assistant.start()
    let provider = await AssistantDependencies(
        prompt: try context.existing("conversation", "assistant"), ports: assistant.ports(for: "conversation"))
    let credential = try actions.owners.issue(
        for: .init(endpoint: "assistant", incarnation: "fixture", sessionID: "conversation"),
        persistence: await assistant.persistence(session: "conversation"))
    await assistant.bindStateAccess(
        OwnerStateAccess(owners: try actions.owners, agent: .assistant, incarnation: "fixture") { _ in credential })
    let channel = try await actions.shell.register(credential: credential, dependencies: .init(agent: provider))
    let log = RuntimeLogState()
    let workflow = AgentRuntimeLogWorkflow(log: log)
    workflow.bindActionsStateLog(
        context: context, role: .assistant, credential: { _ in credential },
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
    let other = try actions.owners.issue(
        for: .init(endpoint: "assistant", incarnation: "fixture", sessionID: "other"),
        persistence: await assistant.persistence(session: "other"))
    let isolated = try await actions.shell.register(credential: other)
    let isolatedChanges = try isolated.observeState(paths: [speakingPath, taskPath])
    #expect(try await !isolated.read(Speech.States.speaking).enabled)
    #expect(try await !assistant.allowsChat())
    try await round.push(AgentTask.update(text: "Aborted work")).wait()
    let revision = observation.revision
    try await assistant.failTask(session: "conversation", reason: "Runtime ended")
    #expect(observation.revision == revision + 1)
    #expect(try await channel.read(AgentTask.States.list).isEmpty)
    try await assistant.updateSpeakingFromHost(true)
    #expect(observation.revision == revision + 2)
    #expect(isolatedChanges.revision == 1)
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
