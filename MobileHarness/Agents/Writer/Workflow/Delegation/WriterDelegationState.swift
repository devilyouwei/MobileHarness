import Actions
import AgentCore
import Foundation
import FunctionContracts

/// Writer-owned facts of one delegation: creation reservations and the workspaces it opened or edited. Which
/// workspaces are open or selected is never stored here; Writer samples that from Actions for every request.
struct WriterDelegationState: Sendable {
    let parkedContexts = WriterParkedContexts()

    struct CreationKey: Hashable, Sendable {
        let title: String
        let entry: String
    }
    /// A workspace allocated by `workspace.create`, reused if its initialization is retried.
    var creations: [CreationKey: String] = [:]
    /// Workspaces whose files this delegation changed.
    var edited: Set<String> = []
    /// Successful entry for this delegation. Valid only while Actions selects the same workspace.
    var enteredWorkspaceID: String?
    /// The workspace this delegation most recently opened or created, reported with its events.
    var lastWorkspaceID: String?
    /// Set only after AgentTask.update commits for this execution.
    private(set) var taskWorkspaceID: String?
    private(set) var recordedRevisionCount = 0
    private var registering = false

    /// Reserve until AgentTask acknowledges the change. A failed commit leaves the same inputs eligible.
    mutating func beginRegistration(workspace: String, revision: Int) throws {
        guard enteredWorkspaceID == workspace, taskWorkspaceID == nil || taskWorkspaceID == workspace else {
            throw CommunicationError.scopeClosed
        }
        guard !registering, taskWorkspaceID == nil || revision > recordedRevisionCount else {
            throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "alreadyRegistered"))
        }
        registering = true
    }

    mutating func endRegistration(workspace: String, revision: Int, committed: Bool) {
        registering = false
        guard committed else { return }
        taskWorkspaceID = workspace
        recordedRevisionCount = revision
    }
}

/// A short-lived host port scoped to one admitted Tool call. No shared current task.
struct WriterInvocation: Sendable {
    let scope: AgentTaskScope
    let inputID: String
    let callID: String
}

final class WriterDependencies: AgentDependencies, GatewayDependencies, PeerMessageSending {
    let writer: WriterAgent
    let binding: WriterInvocation

    init(writer: WriterAgent, binding: WriterInvocation) {
        self.writer = writer
        self.binding = binding
    }

    var workspace: (any WorkspaceControlling)? { self }
    var sender: (any PeerMessageSending & AnyObject)? { self }

    func send(to target: String, text: String, input: any FunctionInput) async throws {
        try await writer.validateInteraction(binding, input: input)
        try await writer.send(text, to: target, scope: binding.scope)
    }

}

extension WriterAgent: DirectDependenciesProviding, OwnerStateConsumer {
    func bindStateCredential(_ credential: OwnerCredential) { stateCredential = credential }

    nonisolated func directDependencies(for call: NodeInvocation, scope: AgentTaskScope, inputID: String)
        -> ActionShell.Dependencies?
    {
        guard scope.executor == .writer,
            call.path == "send" || call.functionRequest.actionPath.domain == Workspace.path
        else { return nil }
        let dependencies = WriterDependencies(
            writer: self, binding: WriterInvocation(scope: scope, inputID: inputID, callID: call.id))
        return .init(agent: dependencies, gateway: dependencies)
    }

    func invokeTask(_ call: NodeInvocation, command: String, input: AgentInput) async throws -> String {
        guard let scope = input.taskScope, scope.executor == .writer, scope.sessionID == input.sessionID
        else { throw CommunicationError.scopeClosed }
        let id = scope.id
        let binding = WriterInvocation(scope: scope, inputID: input.id, callID: call.id)
        let requestID = try await history?.callingRequest(execution: id, callID: call.id)
        try await validateInteraction(binding)
        let sample = await sampleWorkspaces()
        try await validateInteraction(binding)
        guard let workspace = delegations[id]?.enteredWorkspaceID, workspace == sample.selected?.workspaceID
        else { throw CommunicationError.scopeClosed }
        let revision = requests[id]?.followUps.count ?? 0
        switch call.path {
        case "AgentTask.update":
            try delegations[id]?.beginRegistration(workspace: workspace, revision: revision)
        case "AgentTask.finish", "AgentTask.cancel":
            guard delegations[id]?.taskWorkspaceID == workspace else { throw CommunicationError.scopeClosed }
            if call.path == "AgentTask.finish" {
                guard delegations[id]?.recordedRevisionCount == revision else {
                    throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "revisionRequired"))
                }
                finalizing[id] = .completed
            } else {
                guard let reason = call.arguments["reason"] else { throw WriterFailure.invalidOutput }
                finalizing[id] = .cancelled(reason.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        default: throw WriterFailure.invalidOutput
        }
        var committed = false
        defer {
            if inputs[id]?.taskScope == scope, inputs[id]?.id == input.id {
                if call.path == "AgentTask.update" {
                    delegations[id]?.endRegistration(workspace: workspace, revision: revision, committed: committed)
                } else if !committed {
                    finalizing[id] = nil
                }
            }
        }
        let result = try await dispatchTool(call, command: command, input: input, requestID: requestID)
        committed = true
        return result
    }

    func send(_ text: String, to target: String, scope: AgentTaskScope) async throws {
        guard target == scope.requester.rawValue, let input = inputs[scope.id], let messaging else {
            throw CommunicationError.unauthorized
        }
        let sequence = (eventSequences[scope.id] ?? 0) + 1
        eventSequences[scope.id] = sequence
        let content = try AgentTaskContent(text: text, event: .init(sequence: sequence, kind: .message))
        let message = try AgentTaskResponse(content.signal(.progress, scope: scope))
        try await messaging.publish(message.message, parent: input)
    }

    func validateInteraction(_ binding: WriterInvocation, input: any FunctionInput, checkRevisions: Bool = true)
        async throws
    {
        guard input.context.inputID == binding.inputID, input.executionID == binding.callID,
            input.context.sessionID == binding.scope.sessionID
        else { throw CommunicationError.scopeClosed }
        try await validateInteraction(binding, checkRevisions: checkRevisions)
    }

    private func validateInteraction(_ binding: WriterInvocation, checkRevisions: Bool = true) async throws {
        let id = binding.scope.id
        if let admission = cancellationAdmissions[id] { _ = try? await admission.value }
        try Task.checkCancellation()
        guard lifecycle == .running, inputs[id]?.taskScope == binding.scope, inputs[id]?.id == binding.inputID,
            requests[id] != nil, waiting[id] == nil, finalizing[id] == nil
        else { throw CommunicationError.scopeClosed }
        guard cancellationReasons[id] == nil else { throw CancellationError() }
        guard !checkRevisions || (pendingRevisions[id] ?? []).isEmpty else {
            throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "pendingRequirements"))
        }
    }
}
