import Actions
import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import StorageCore
import StorageFiles
import StorageSQLite
import Testing

@testable import Agents
@testable import Gateway

@Test func assistantEditorOutlivesTheInteractionAndKeepsWriterSeparate() async throws {
    func projection(_ session: String) -> ActionExecutionContext {
        let input = AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("fixture"))
        return OutputEnvelope(source: .assistant, context: input.context, output: .control("fixture")).executionContext
    }
    let first = projection("one")
    let second = projection("two")
    let id = try #require(first.workspaceEditorID)
    #expect(first.sessionID != second.sessionID)
    #expect(id == second.workspaceEditorID)
    #expect(id != AgentTaskScope.writerEditorID)
    #expect(second.workspaceAccess == .browse)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let records = try SQLiteRepositories(url: root.appendingPathComponent("store.sqlite"))
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let service = ArtifactService(workspace: workspace, present: { _, _, _, _ in "{}" })
    func invocation(_ context: ActionExecutionContext, _ name: String, _ args: [String: String] = [:]) throws
        -> FunctionInvocation
    {
        .init(
            call: .init(actionPath: try #require(ActionIdentifier(path: "Editor." + name)), parameters: args),
            context: context, executionID: UUID().uuidString, results: ActionReportStore())
    }
    _ = try await service.perform(invocation: invocation(first, "createWorkspace", ["title": "Browse"]))
    func files(_ context: ActionExecutionContext) async throws -> [[String: String]] {
        let response = try await service.perform(invocation: invocation(context, "listFiles"))
        return try JSONDecoder().decode([[String: String]].self, from: Data(response.utf8))
    }
    let opened = await service.openWorkspaceIDs(editorID: id)
    #expect(opened.count == 1)
    let original = try await files(first)
    #expect(original == [["path": "index.html", "bytes": "0"]])
    let resumed = try await files(second)
    #expect(resumed == original)
    #expect(await service.openWorkspaceIDs(editorID: id) == opened)
    #expect(await service.openWorkspaceIDs(editorID: AgentTaskScope.writerEditorID).isEmpty)
    try await service.shutdown()
    #expect(await service.openWorkspaceIDs(editorID: id).isEmpty)
    try await records.shutdown()
}

@Test func agentProjectsDistinctStableScopesWhenBusinessIDsMatch() throws {
    let id = "same-id"
    let input = AgentInput(id: id, sessionID: "session", payload: .event("fixture"))
    let task = AgentTaskScope(id: id, requester: .assistant, executor: .writer, sessionID: input.sessionID)
    func output(round: String? = nil, task: AgentTaskScope? = nil) -> OutputEnvelope {
        .init(source: .writer, context: input.context, output: .control("fixture"), roundID: round, taskScope: task)
    }
    guard case .group(let inputKey) = output().schedulingScope,
        case .group(let taskKey) = output(task: task).schedulingScope,
        case .batch(let batchKey) = output(round: id, task: task).schedulingScope
    else {
        Issue.record("Expected unbatched inputs and tasks, and an explicitly settled batch for the round")
        return
    }
    #expect(
        Set([inputKey, taskKey, batchKey, task.replyGroupID, AgentTaskScope.writerEditorID, id]).count == 6)
    #expect(output(task: task).schedulingScope == .group(taskKey))
    #expect(output(round: id).schedulingEnvelope.schedulingScope == .batch(batchKey))
}

@Test(.actionCatalog) func behaviorTranslationPreservesCorrelationWithoutAgentObjectsInExecution() throws {
    let turn = AgentTurn(id: UUID().uuidString, ordinal: 9)
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("boundary"),
        turn: turn)
    let owner = ExecutionOwner(agent: .assistant, incarnation: UUID().uuidString)
    let call = ActionCall(
        actionPath: .init(domain: "Fixture", module: "Control", function: "move"),
        parameters: ["target": "2048"])
    let envelope = OutputEnvelope(
        source: .assistant, context: input.context, output: .actionCall(call), sequence: 42, taskScope: input.taskScope)
    let scheduled = try ScheduledAction(envelope: envelope, owner: owner, feedback: .terminal)
    let execution = scheduled.execution
    #expect(execution.executionID == scheduled.executionID)
    #expect(execution.context.source == "assistant")
    #expect(execution.context.inputID == input.id)
    #expect(execution.context.sessionID == input.sessionID)
    #expect(execution.context.correlationID == turn.id)
    #expect(execution.context.ordinal == 9 && execution.context.sequence == 42)
    #expect(execution.call.parameters == call.parameters)
    #expect(envelope.executionContext.correlationID == turn.id)
    #expect(envelope.executionContext.inputID == input.id)
}

@Test(.actionCatalog) func behaviorResultTranslationPreservesChildDetailsAndExecutionFailure() throws {
    let report = try ActionReport(entries: [
        .init(path: "root.first", status: .succeeded, details: ["motor": "4", "target": "1238", "observed": "1240"]),
        .init(
            path: "root.second", status: .failed, code: .targetNotReached,
            details: ["motor": "3", "target": "2048", "observed": "1950"]),
        .init(path: "root.third", status: .notStarted, code: .cancelled, details: ["motor": "5"]),
    ]).withExecutionFailure(.timedOut)
    guard case .report(let delivered) = ActionCompletion.report(report).agentValue else {
        Issue.record("Translation lost report")
        return
    }
    #expect(delivered.executionFailure?.rawValue == "timedOut")
    #expect(delivered.status == .partialFailure)
    #expect(delivered.entries.count == report.entries.count)
    for (actual, expected) in zip(delivered.entries, report.entries) {
        #expect(actual.path == expected.path)
        #expect(actual.status.rawValue == expected.status.rawValue)
        #expect(actual.code?.rawValue == expected.code?.rawValue)
        #expect(actual.details == expected.details)
    }
}

@Test(.actionCatalog) func genericAgentReportRetainsOpaqueProviderDetailsAndCancellation() throws {
    let report = try AgentActionReport(entries: [
        .init(
            path: "Fixture.Control.fixture", status: .failed, code: .init(rawValue: "fixture.sensorUnavailable"),
            details: ["sensor": "depth", "expected": "ready", "actual": "offline"])
    ])
    #expect(report.entries[0].code?.rawValue == "fixture.sensorUnavailable")
    #expect(report.entries[0].details["sensor"] == "depth")
    #expect(report.status == .failed)
    let successful = try AgentActionReport(entries: [.init(path: "Fixture.Control.fixture", status: .succeeded)])
    #expect(successful.withExecutionFailure(.cancelled).status == .cancelled)
}

@Test(.actionCatalog) func runtimeTransportsProducerReportCodeWithoutInterpretingFailureIdentity() {
    struct FixtureError: ActionReportFailureProviding {
        let actionExecutionFailure = ActionFailure(rawValue: "feedbackTimeout")
        let actionReportCode = ActionReport.Entry.Code(rawValue: "fixture.customOutcome")
    }
    #expect(ActionReport.code(for: FixtureError()).rawValue == "fixture.customOutcome")
    #expect(ActionReport.code(for: CancellationError()) == .cancelled)
}
