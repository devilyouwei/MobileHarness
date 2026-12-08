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
            path: "", summary: "System", actions: SystemActionApp.sessionCommands, children: [app])
    }
}

private let load = SystemActions.loadDeclaration.path
private let unload = SystemActions.unloadDeclaration.path

@Test @MainActor func mountedActionsSupplyFreshCompleteContextAndUnloadStopsReads() async throws {
    let fixture = MountedStateFixture()
    let context = AgentActionSessions()
    try context.bind(ActionCapabilityDirectory(root: fixture.tree()))
    try context.open(session: "one")
    let configuration = AgentConfigurations.ActionContext(startup: [])
    _ = try context.view(session: "one", role: "assistant", configuration: configuration)
    #expect(try await context.snapshot(session: "one", role: "assistant").markdown.contains("Unexpanded"))
    #expect(fixture.reads.withLock { $0 } == 0)
    _ = try context.perform(
        load, arguments: ["path": "Example.View"], session: "one", role: "assistant", configuration: configuration)
    #expect(try await context.snapshot(session: "one", role: "assistant").markdown.contains("first"))
    fixture.value.withLock { $0 = "second" }
    #expect(try await context.snapshot(session: "one", role: "assistant").markdown.contains("second"))
    let reads = fixture.reads.withLock { $0 }
    _ = try context.perform(
        unload, arguments: ["path": "Example.View"], session: "one", role: "assistant", configuration: configuration)
    _ = try await context.snapshot(session: "one", role: "assistant")
    #expect(fixture.reads.withLock { $0 } == reads)
    let direct = try await context.readState(path: "Example.View.current")
    #expect(try JSONDecoder().decode(String.self, from: direct.facts) == "second")
    await #expect(throws: AgentActionSessions.SessionError.missing) {
        _ = try await context.snapshot(session: "one", role: "missing")
    }
    let stale = try #require(
        try context.preparePublication(session: "one", role: "assistant", configuration: configuration))
    context.close(session: "one")
    await #expect(throws: AgentActionSessions.SessionError.closed) {
        _ = try await context.snapshot(session: "one", role: "assistant")
    }
    try context.open(session: "one")
    await #expect(throws: AgentActionSessions.SessionError.closed) { _ = try await context.snapshot(of: stale) }
}

@Test func startupMountsAreResidentAndIndependentAcrossRoles() throws {
    let configuration = AgentConfigurations.ActionContext(startup: ["Example.View"])
    let context = AgentActionSessions()
    try context.bind(ActionCapabilityDirectory(root: MountedStateFixture().tree()))
    try context.open(session: "one")
    _ = try context.view(session: "one", role: "first", configuration: configuration)
    let loaded = try context.visibleStatePaths(session: "one", role: "first")
    #expect(!loaded.isEmpty)
    for path in ["Example", "Example.View"] {
        #expect(throws: ActionCapabilityError.requiredNode(path)) {
            try context.perform(
                unload, arguments: ["path": path], session: "one", role: "first", configuration: configuration)
        }
    }
    _ = try context.view(session: "one", role: "second", configuration: .init(startup: []))
    #expect(try context.visibleStatePaths(session: "one", role: "second").isEmpty)
    #expect(try context.visibleStatePaths(session: "one", role: "first") == loaded)
}

private struct ForegroundTaskFixture: ForegroundTaskAccess {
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
    try actions.configure(BehaviorAssembly(capabilityModules: [TaskActionApp(tasks: ForegroundTaskFixture())]))
    let context = AgentActionSessions()
    try context.bind(actions)
    try context.open(session: "one")
    let startup = AgentConfigurations.ActionContext(startup: [])
    _ = try context.view(session: "one", role: "assistant", configuration: startup)
    #expect(try context.visibleStatePaths(session: "one", role: "assistant").contains("Task.current") == false)
    let initial = try await context.readState(path: "Task.current")
    #expect(try JSONDecoder().decode(ForegroundTaskSnapshot.self, from: initial.facts).id == "task_1")

    _ = try context.perform(
        load, arguments: ["path": "Task"], session: "one", role: "assistant", configuration: startup)
    #expect(try context.visibleStatePaths(session: "one", role: "assistant").contains("Task.current"))
    _ = try context.perform(
        unload, arguments: ["path": "Task"], session: "one", role: "assistant", configuration: startup)
    #expect(try context.visibleStatePaths(session: "one", role: "assistant").contains("Task.current") == false)
    let afterUnload = try await context.readState(path: "Task.current")
    #expect(try JSONDecoder().decode(ForegroundTaskSnapshot.self, from: afterUnload.facts).goal == "Review the notes")
}

@Test @MainActor func conversationActionsUpdateTheMountedStates() async throws {
    let database = try SQLiteRepositories.temporary()
    let history = AssistantHistoryStore(
        records: try AssistantRecordStore(
            repository: database.assistantMessages, tasks: database.assistantTasks,
            conversations: database.assistantConversations, logs: database.logs))
    let link = AssistantActionBindings()
    let speech = SpeechActionApp(speaking: link)
    let task = TaskActionApp(tasks: link)
    let actions = ActionsContainer()
    try actions.configure(BehaviorAssembly(capabilityModules: [speech, task]))

    let context = AgentActionSessions()
    try context.bind(actions)
    try context.open(session: "conversation")
    _ = try context.view(
        session: "conversation", role: "assistant", configuration: .init(startup: ["Speech.speaking", "Task"]))
    let assistant = try AssistantAgent(
        actionSessions: context, chat: FixedTextChat(), conversations: history,
        context: try AgentContextRepository(
            agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()),
        speakingPolicyChanges: link.speakingPolicyChanges, foregroundTaskChanges: link.foregroundTaskChanges)
    link.bind(assistant)
    try await assistant.start()
    let speakingPath = try #require(ActionIdentifier(path: "Speech.speaking"))
    let taskPath = try #require(ActionIdentifier(path: "Task.current"))
    let observation = try actions.observeState(paths: [speakingPath, taskPath])
    defer { observation.cancel() }

    func invocation(_ path: String, _ parameters: [String: String]) throws -> FunctionInvocation {
        let identifier = try #require(ActionIdentifier(path: path))
        let id = UUID().uuidString
        return FunctionInvocation(
            call: .init(actionPath: identifier, parameters: parameters),
            context: .init(source: "assistant", sessionID: "conversation", inputID: id),
            executionID: id, results: ActionReportStore(),
            executionOwner: .init(endpoint: "assistant", incarnation: "fixture", sessionID: "conversation"))
    }

    await #expect(throws: ActionArguments.ValidationError.invalidValue("wakeCondition")) {
        try await speech.setSpeaking(invocation("Speech.setSpeaking", ["enabled": "true", "wakeCondition": "wake"]))
    }
    try await speech.setSpeaking(
        invocation("Speech.setSpeaking", ["enabled": "false", "wakeCondition": " literal:wake "]))
    #expect(observation.revision == 1)
    let observedSpeech = try await context.readState(path: "Speech.speaking")
    let policy = try JSONDecoder().decode(SpeakingPolicySnapshot.self, from: observedSpeech.facts)
    #expect(!policy.enabled && policy.wakeCondition == "literal:wake")

    try await task.begin(invocation("Task.begin", ["goal": "Review the notes"]))
    #expect(observation.revision == 2)
    let trigger = AgentTriggerInvocation(
        ruleID: "fixture", occurrenceID: UUID(), sample: .init(time: .now, states: [:]), canStart: { true })
    #expect(try await assistant.admitTrigger(trigger) { _ in Issue.record("A user goal was still open") } == .busy)
    await #expect(throws: ActionArguments.ValidationError.missing("previousSummary")) {
        try await task.begin(invocation("Task.begin", ["goal": "Write a summary"]))
    }
    let first = try await context.readState(path: "Task.current")
    #expect(try JSONDecoder().decode(ForegroundTaskSnapshot.self, from: first.facts).goal == "Review the notes")
    try await task.begin(
        invocation(
            "Task.begin",
            [
                "goal": "Write a summary", "previousSummary": "Notes reviewed",
            ]))

    let prompt = try await context.snapshot(session: "conversation", role: "assistant").markdown
    #expect(prompt.contains("literal:wake"))
    #expect(prompt.contains("Write a summary"))
    #expect(!prompt.contains("agents.assistant"))
    let archive = try await assistant.contextSnapshot().state.taskState
    #expect(archive?.tasks.first?.summary == "Notes reviewed")
    #expect(archive?.tasks.first?.status == "completed")

    try await task.finish(invocation("Task.finish", ["summary": "Summary written"]))
    let finished = try await context.readState(path: "Task.current")
    #expect(try JSONDecoder().decode(ForegroundTaskSnapshot?.self, from: finished.facts) == nil)
    let ran = Mutex(false)
    #expect(try await assistant.admitTrigger(trigger) { _ in ran.withLock { $0 = true } } == .accepted)
    #expect(ran.withLock { $0 })
    try await speech.setSpeaking(invocation("Speech.setSpeaking", ["enabled": "true"]))
    let restoredSpeech = try await context.readState(path: "Speech.speaking")
    let restored = try JSONDecoder().decode(SpeakingPolicySnapshot.self, from: restoredSpeech.facts)
    #expect(restored.enabled && restored.wakeCondition == nil)
    await assistant.stop()
    try await database.shutdown()
}
