import Actions
import AgentCore
import Foundation
import FunctionContracts
import StorageCore
import StorageTasks

/// The authenticated assignment grants selection authority and records history attribution.
/// Editing sessions and window effects belong to the Workspace Node.
extension WriterDependencies: WorkspaceControlling {
    func authorize(_ intent: WorkspaceIntent, input: any FunctionInput) async throws -> WorkspaceGrant {
        try await writer.authorizeWorkspace(intent, binding: binding, invocation: input)
    }

    func attribute(_ workspaceID: String?, input: any FunctionInput) async throws {
        try await writer.attributeWorkspace(workspaceID, binding: binding, invocation: input)
    }
}

extension WriterAgent {
    func authorizeWorkspace(_ intent: WorkspaceIntent, binding: WriterInvocation, invocation: any FunctionInput)
        async throws -> WorkspaceGrant
    {
        try await validateInteraction(binding, input: invocation)
        let id = binding.scope.id
        guard let request = requests[id] else { throw CommunicationError.scopeClosed }
        let workspaceID: String
        switch intent {
        case .open(let target):
            workspaceID = try await readyWorkspace(target, command: "open").workspaceID
        case .create(let title, let entry):
            let key = WriterDelegationState.CreationKey(title: title, entry: entry)
            if let reserved = delegations[id]?.creations[key] {
                let allocation = try await executions.workspace(reserved, agent: "writer")
                guard !allocation.workspaceReady else {
                    let next = delegations[id]?.enteredWorkspaceID == reserved ? "editExisting" : "openExisting"
                    throw WriterToolFailure(
                        "workspaceAlreadyCreated: "
                            + (try AgentPrompts.text(
                                "Writer/WorkspaceFeedback", "alreadyCreated",
                                ["workspaceID": reserved])) + (try AgentPrompts.text("Writer/WorkspaceFeedback", next)))
                }
                workspaceID = reserved
            } else {
                workspaceID = try await executions.createWorkspace(requestID: id, title: title).workspaceID
                delegations[id, default: .init()].creations[key] = workspaceID
            }
        case .close(let target):
            workspaceID = target
        case .render:
            guard let entered = delegations[id]?.enteredWorkspaceID else {
                throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "noSelection"))
            }
            workspaceID = entered
        }
        try await validateInteraction(binding, input: invocation)
        return WorkspaceGrant(
            backend: editingBackend == .vim ? .vim : .editor,
            workspaceID: workspaceID, subtitle: String(request.goal.prefix(160)))
    }

    func attributeWorkspace(_ workspaceID: String?, binding: WriterInvocation, invocation: any FunctionInput)
        async throws
    {
        try await validateInteraction(binding, input: invocation, checkRevisions: false)
        let id = binding.scope.id
        guard let input = inputs[id] else { throw CommunicationError.scopeClosed }
        if let workspaceID {
            try await attributeMessages(to: workspaceID, delegateID: id)
            delegations[id, default: .init()].enteredWorkspaceID = workspaceID
            delegations[id, default: .init()].lastWorkspaceID = workspaceID
        } else {
            try await releaseWorkspaceAttribution(input)
        }
    }

    func transition(
        _ call: NodeInvocation, alias: String, sample: WriterWorkspaceSample,
        input: AgentInput, preview: WriterPreview
    ) async throws -> WriterToolOutcome {
        let selected = sample.selected?.workspaceID
        let target = call.arguments["workspaceID"]
        let closing = call.path == WriterWorkspaceActions.close
        if closing ? selected == target : target == nil || selected != target {
            await preview.resetForWorkspace()
        }
        let response: String
        do {
            response = try await invokeTool(call, command: alias, input: input)
        } catch {
            try await reconcileSelection(await sampleWorkspaces(), input: input)
            throw error
        }
        guard !closing else { return .transitioned(response) }
        await updateProgress(presentationCopy.text("Workspace opened."), input: input)
        guard var fields = try? JSONDecoder().decode([String: String].self, from: Data(response.utf8)),
            fields["alreadyOpen"] == "true"
        else { return .transitioned(response) }
        fields["note"] = try AgentPrompts.text(
            "Writer/WorkspaceFeedback",
            fields["status"] == "selected" ? "alreadySelected" : "alreadyOpen")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return .transitioned(String(decoding: try encoder.encode(fields), as: UTF8.self))
    }

    /// Clears the selection. The session and its windows stay open for the user.
    func deselectWorkspace(input: AgentInput) async throws {
        _ = try await invokeTool(editingBackend.deselect(), command: "deselect", input: input)
        try await releaseWorkspaceAttribution(input)
    }

    private func attributeMessages(to workspaceID: String, delegateID: String) async throws {
        let bind: @Sendable () async throws -> Void = { [executions] in
            try await executions.prepareWorkspace(workspaceID: workspaceID, delegateID: delegateID, agent: "writer")
        }
        if let history { try await history.bindingWorkspace(bind) } else { try await bind() }
    }

    func reconcileSelection(_ sample: WriterWorkspaceSample, input: AgentInput) async throws {
        guard let id = input.taskScope?.id, let entered = delegations[id]?.enteredWorkspaceID,
            entered != sample.selected?.workspaceID
        else { return }
        try await releaseWorkspaceAttribution(input)
    }

    private func releaseWorkspaceAttribution(_ input: AgentInput) async throws {
        guard let id = input.taskScope?.id else { return }
        let release: @Sendable () async throws -> Void = { [executions] in
            try await executions.releaseWorkspace(requestID: id)
        }
        if let history { try await history.bindingWorkspace(release) } else { try await release() }
        delegations[id]?.enteredWorkspaceID = nil
    }

    private func readyWorkspace(_ workspaceID: String, command: String) async throws -> WriterWorkspaceRecord {
        let allocation: WriterWorkspaceRecord?
        do { allocation = try await executions.workspace(workspaceID, agent: "writer") } catch RecordStorageError
            .missingRecord
        { allocation = nil }
        guard let allocation, allocation.workspaceReady else {
            throw WriterToolFailure(
                "workspaceUnavailable: "
                    + (try AgentPrompts.text("Writer/WorkspaceFeedback", "unavailable", ["workspaceID": workspaceID])),
                context: ["command": command, "condition": "workspaceUnavailable", "workspaceID": workspaceID])
        }
        return allocation
    }

    static func validWorkspaceID(_ raw: String?) throws -> String {
        guard let raw, WorkspaceID(rawValue: raw) != nil else {
            throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "workspaceID"))
        }
        return raw
    }
}
