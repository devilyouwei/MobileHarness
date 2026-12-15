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
}

/// A short-lived host port scoped to one admitted Tool call. No shared current task.
struct WriterInvocation: Sendable {
    let scope: AgentTaskScope
    let inputID: String
    let callID: String
}

final class WriterDependencies: AgentDependencies, DelegationControlling {
    let writer: WriterAgent
    let binding: WriterInvocation

    init(writer: WriterAgent, binding: WriterInvocation) {
        self.writer = writer
        self.binding = binding
    }

    var delegation: (any DelegationControlling)? { self }
    var workspace: (any WorkspaceControlling)? { self }

    func requestQuestion(_ question: String, input: any FunctionInput) async throws -> String {
        try await writer.validateInteraction(binding, input: input)
        return UUID().uuidString
    }

    func requestCompletion(_ completion: DelegationCompletion, input: any FunctionInput) async throws {
        try await writer.validateInteraction(binding, input: input)
    }
}

extension WriterAgent: DirectDependenciesProviding {
    nonisolated func directDependencies(for call: NodeInvocation, scope: AgentTaskScope, inputID: String)
        -> ActionShell.Dependencies?
    {
        guard scope.executor == .writer,
            [Nodes.Delegation.path, Nodes.Workspace.path].contains(call.functionRequest.actionPath.domain)
        else { return nil }
        return .init(
            agent: WriterDependencies(
                writer: self,
                binding: WriterInvocation(scope: scope, inputID: inputID, callID: call.id)))
    }

    func validateInteraction(_ binding: WriterInvocation, input: any FunctionInput, checkRevisions: Bool = true)
        async throws
    {
        let id = binding.scope.id
        if let admission = cancellationAdmissions[id] { _ = try? await admission.value }
        try Task.checkCancellation()
        guard lifecycle == .running, inputs[id]?.taskScope == binding.scope, inputs[id]?.id == binding.inputID,
            input.context.inputID == binding.inputID, input.executionID == binding.callID,
            input.context.sessionID == binding.scope.sessionID,
            requests[id] != nil, waiting[id] == nil, !finalizing.contains(id)
        else { throw CommunicationError.scopeClosed }
        guard !cancelling.contains(id) else { throw CancellationError() }
        guard !checkRevisions || (pendingRevisions[id] ?? []).isEmpty else {
            throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "pendingRequirements"))
        }
    }
}
