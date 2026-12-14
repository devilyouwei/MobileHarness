import AgentCore
import Foundation
import FunctionContracts
import StorageChat
import StorageSQLite
import Synchronization
import Testing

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

private final class ForegroundTaskFixture: ForegroundTaskAccess, AgentDependencies {
    var tasks: (any ForegroundTaskAccess & AnyObject)? { self }

    func currentTask() async throws -> ForegroundTaskSnapshot? {
        .init(id: "task_1", goal: "Review the notes", status: "running")
    }

    func beginTask(goal: String, previousSummary: String?, input: any FunctionInput) async throws {
        throw ActionExecutionError.invalidInvocation
    }

    func finishTask(summary: String, input: any FunctionInput) async throws {
        throw ActionExecutionError.invalidInvocation
    }
}

@Test @MainActor func installedStateReadsAreIndependentOfTheRoleMount() async throws {
    let actions = ActionsContainer()
    try actions.configure(BehaviorAssembly(capabilityModules: [TaskActionApp()]))
    let context = try AgentPromptRegistry(actions.installedTree())
    try context.open(session: "one")
    let startup = PromptTree.Configuration(startup: [])
    _ = try context.tree(session: "one", role: "assistant", configuration: startup)
    #expect(
        try ActionTreePrompt(view: context.existing("one", "assistant").node()).states.map {
            $0.declaration.path.description
        }.contains("Task.current") == false)
    try actions.configureExecution(resources: [])
    try actions.start()
    let channel = try await actions.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "fixture", sessionID: "one"),
        dependencies: .init(agent: ForegroundTaskFixture()))
    await #expect(throws: ActionExecutionFailure.self) {
        try await context.capabilities.directory.readState(path: "Task.current")
    }
    let initial = try await channel.read(TaskActionApp.Requests.States.current)
    #expect(try JSONDecoder().decode(ForegroundTaskSnapshot.self, from: initial.facts).id == "task_1")

    try context.tree(session: "one", role: "assistant", configuration: startup).load(path: "Task")
    #expect(
        try ActionTreePrompt(view: context.existing("one", "assistant").node()).states.map {
            $0.declaration.path.description
        }.contains("Task.current"))
    try context.tree(session: "one", role: "assistant", configuration: startup).unload(path: "Task")
    #expect(
        try ActionTreePrompt(view: context.existing("one", "assistant").node()).states.map {
            $0.declaration.path.description
        }.contains("Task.current") == false)
    let afterUnload = try await channel.read(TaskActionApp.Requests.States.current)
    try await actions.stop()
    #expect(try JSONDecoder().decode(ForegroundTaskSnapshot.self, from: afterUnload.facts).goal == "Review the notes")
}

@Test @MainActor func conversationActionsUpdateTheMountedStates() async throws {
    let database = try SQLiteRepositories.temporary()
    let history = AssistantHistoryStore(
        records: try AssistantRecordStore(
            repository: database.assistantMessages, tasks: database.assistantTasks,
            conversations: database.assistantConversations, logs: database.logs))
    let link = AssistantActionBindings()
    let speech = SpeechActionApp()
    let task = TaskActionApp()
    let actions = ActionsContainer()
    try actions.configure(BehaviorAssembly(capabilityModules: [speech, task]))

    let context = try AgentPromptRegistry(actions.installedTree())
    try context.open(session: "conversation")
    _ = try context.tree(
        session: "conversation", role: "assistant", configuration: .init(startup: ["Speech.speaking", "Task"]))
    let assistant = try AssistantAgent(
        promptRegistry: context, chat: FixedTextChat(), conversations: history,
        context: try AgentContextRepository(
            agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()),
        speakingPolicyChanges: link.speakingPolicyChanges, foregroundTaskChanges: link.foregroundTaskChanges)
    try await assistant.start()
    let speakingPath = try #require(ActionIdentifier(path: "Speech.speaking"))
    let taskPath = try #require(ActionIdentifier(path: "Task.current"))
    try actions.configureExecution(resources: [])
    try actions.start()
    let provider = await AssistantDependencies(
        prompt: try context.existing("conversation", "assistant"), ports: assistant.invocationPorts)
    let channel = try await actions.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "fixture", sessionID: "conversation"),
        dependencies: .init(agent: provider))
    let observation = try channel.observeState(paths: [speakingPath, taskPath])
    defer { observation.cancel() }
    let round = try await channel.start(roundID: "control")
    let invalid = try await round.push(Speech.setSpeaking(enabled: true, wakeCondition: "wake"))
    await #expect(throws: NodeError.self) { try await invalid.wait() }
    var events = try channel.listen(Speech.Events.speakingChanged).makeAsyncIterator()
    try await round.push(Speech.setSpeaking(enabled: false, wakeCondition: " literal:wake ")).wait()
    #expect(observation.revision == 1)
    let policy = try await channel.read(Speech.States.speaking)
    #expect(try await events.next()?.wakeCondition == policy.wakeCondition)
    #expect(!policy.enabled && policy.wakeCondition == "literal:wake")

    try await round.push(TaskActionApp.Requests.begin(goal: "Review the notes")).wait()
    #expect(observation.revision == 2)
    let trigger = AgentTriggerInvocation(
        ruleID: "fixture", occurrenceID: UUID(), sample: .init(time: .now, states: [:]), canStart: { true })
    #expect(try await assistant.admitTrigger(trigger) { _ in Issue.record("A user goal was still open") } == .busy)
    let rejected = try await round.push(TaskActionApp.Requests.begin(goal: "Write a summary"))
    await #expect(throws: NodeError.self) { try await rejected.wait() }
    let first = try await channel.read(TaskActionApp.Requests.States.current)
    #expect(try JSONDecoder().decode(ForegroundTaskSnapshot.self, from: first.facts).goal == "Review the notes")
    try await round.push(TaskActionApp.Requests.begin(goal: "Write a summary", previousSummary: "Notes reviewed"))
        .wait()

    let prompt = try await context.existing("conversation", "assistant").snapshot(agent: provider).markdown
    #expect(prompt.contains("literal:wake"))
    #expect(prompt.contains("Write a summary"))
    #expect(!prompt.contains("agents.assistant"))
    let archive = try await assistant.contextSnapshot().state.taskState
    #expect(archive?.tasks.first?.summary == "Notes reviewed")
    #expect(archive?.tasks.first?.status == "completed")

    try await round.push(TaskActionApp.Requests.finish(summary: "Summary written")).wait()
    let finished = try await channel.read(TaskActionApp.Requests.States.current)
    #expect(try JSONDecoder().decode(ForegroundTaskSnapshot?.self, from: finished.facts) == nil)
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
