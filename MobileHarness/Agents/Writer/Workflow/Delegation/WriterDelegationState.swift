import Actions
import AgentCore
import Foundation
import FunctionContracts
import StorageTasks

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

    /// Reserve before crossing the repository await. A failed commit leaves the same inputs eligible.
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
    func bindStateAccess(_ access: OwnerStateAccess) { stateAccess = access }
    func persistence(session: String) -> OwnerPersistence {
        var backing = OwnerPersistence(projection: capabilityTree.directory)
        backing.persistTasks(AgentTask.States.list) { [tasks] session in
            try await tasks.list(session: session)
        }
        return backing
    }

    nonisolated func commitTask(_ change: TaskMutation, scope: AgentTaskScope, input: any FunctionInput) async throws {
        let binding = WriterInvocation(scope: scope, inputID: input.context.inputID, callID: input.executionID)
        try await changeTask(change, binding: binding, input: input)
    }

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

    func changeTask(_ change: TaskMutation, binding: WriterInvocation, input: any FunctionInput) async throws {
        let requestID = try await history?.callingRequest(execution: binding.scope.id, callID: binding.callID)
        try await validateInteraction(binding, input: input)
        let scope = binding.scope
        let sample = await sampleWorkspaces()
        try await validateInteraction(binding, input: input)
        guard let workspace = delegations[scope.id]?.enteredWorkspaceID,
            workspace == sample.selected?.workspaceID
        else { throw CommunicationError.scopeClosed }
        let revision = requests[scope.id]?.followUps.count ?? 0
        if let outcome = change.outcome {
            guard delegations[scope.id]?.taskWorkspaceID == workspace else { throw CommunicationError.scopeClosed }
            if case .completed = outcome, delegations[scope.id]?.recordedRevisionCount != revision {
                throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "revisionRequired"))
            }
            finalizing[scope.id] = outcome
        } else {
            try delegations[scope.id]?.beginRegistration(workspace: workspace, revision: revision)
        }
        do {
            try await tasks.apply(
                change, session: scope.sessionID, agent: scope.executor.rawValue, requestID: requestID)
        } catch {
            if case .update = change {
                delegations[scope.id]?.endRegistration(workspace: workspace, revision: revision, committed: false)
            } else {
                finalizing[scope.id] = nil
            }
            throw error
        }
        if case .update = change {
            delegations[scope.id]?.endRegistration(workspace: workspace, revision: revision, committed: true)
        }
        try await taskPublication?.publish(session: scope.sessionID, from: tasks)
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
        let id = binding.scope.id
        if let admission = cancellationAdmissions[id] { _ = try? await admission.value }
        try Task.checkCancellation()
        guard lifecycle == .running, inputs[id]?.taskScope == binding.scope, inputs[id]?.id == binding.inputID,
            input.context.inputID == binding.inputID, input.executionID == binding.callID,
            input.context.sessionID == binding.scope.sessionID,
            requests[id] != nil, waiting[id] == nil, finalizing[id] == nil
        else { throw CommunicationError.scopeClosed }
        guard cancellationReasons[id] == nil else { throw CancellationError() }
        guard !checkRevisions || (pendingRevisions[id] ?? []).isEmpty else {
            throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "pendingRequirements"))
        }
    }
}
