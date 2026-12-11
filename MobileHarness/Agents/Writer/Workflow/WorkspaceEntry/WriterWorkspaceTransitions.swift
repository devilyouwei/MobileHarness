import AgentCore
import Foundation
import FunctionContracts
import StorageCore
import StorageTasks

/// Workspace transitions. Each calls the editing backend's lifecycle Action and the Web render window Action in turn;
/// the Apps keep their own state and Writer observes the result through the next State sample. Selecting a workspace
/// parks the previously selected session in the backend, so every open workspace keeps its editor state.
extension WriterAgent {
    func openWorkspace(
        _ raw: String?, sample: WriterWorkspaceSample, input: AgentInput, preview: WriterPreview
    ) async throws -> WriterToolOutcome {
        let workspaceID = try Self.validWorkspaceID(raw)
        let record = try await readyWorkspace(workspaceID, command: "open")
        return try await select(record, creating: false, sample: sample, input: input, preview: preview)
    }

    func createWorkspace(
        _ args: [String: String], sample: WriterWorkspaceSample, input: AgentInput, preview: WriterPreview
    ) async throws -> WriterToolOutcome {
        guard let id = input.taskScope?.id else { throw CommunicationError.unauthorized }
        guard let title = args["title"]?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "emptyTitle"))
        }
        let entry = args["entry"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "index.html"
        guard ArtifactFilePath.isFile(entry) else {
            throw WriterToolFailure(
                try AgentPrompts.text("Writer/WorkspaceFeedback", "invalidEntry"),
                context: ["condition": "invalidEntry"])
        }
        let key = WriterDelegationState.CreationKey(title: title, entry: entry)
        if let reserved = delegations[id]?.creations[key] {
            let allocation = try await executions.workspace(reserved, agent: "writer")
            if allocation.workspaceReady {
                let next =
                    sample.selected?.workspaceID == reserved
                    ? try AgentPrompts.text("Writer/WorkspaceFeedback", "editExisting")
                    : try AgentPrompts.text("Writer/WorkspaceFeedback", "openExisting")
                throw WriterToolFailure(
                    try AgentPrompts.text("Writer/WorkspaceFeedback", "alreadyCreated", ["workspaceID": reserved])
                        + next,
                    context: ["condition": "workspaceAlreadyCreated", "workspaceID": reserved, "entry": entry])
            }
            // A retried initialization reuses its reservation.
            return try await select(
                allocation, creating: true, title: title, entry: entry, sample: sample, input: input, preview: preview)
        }
        let allocation = try await executions.createWorkspace(requestID: id, title: title)
        delegations[id, default: .init()].creations[key] = allocation.workspaceID
        return try await select(
            allocation, creating: true, title: title, entry: entry, sample: sample, input: input, preview: preview)
    }

    func closeWorkspace(
        _ raw: String?, sample: WriterWorkspaceSample, input: AgentInput, preview: WriterPreview
    ) async throws -> WriterToolOutcome {
        let workspaceID = try Self.validWorkspaceID(raw)
        let selected = sample.selected?.workspaceID == workspaceID
        let open = selected || sample.openWorkspaceIDs.contains(workspaceID)
        guard open || sample.renders.contains(where: { $0.workspaceID == workspaceID }) else {
            throw WriterToolFailure(
                try AgentPrompts.text("Writer/WorkspaceFeedback", "notOpen", ["workspaceID": workspaceID]),
                context: ["command": "close", "workspaceID": workspaceID])
        }
        if selected { await preview.resetForWorkspace() }
        if open {
            _ = try await callAction(
                editingBackend.path("closeWorkspace"), args: ["workspaceID": workspaceID], command: "close",
                input: input)
        }
        if selected { try await releaseWorkspaceAttribution(input) }
        _ = try await callAction(
            WriterWorkspaceActions.closeRender, args: ["workspaceID": workspaceID], command: "close", input: input)
        return .transitioned(try Self.evidence(["workspaceID": workspaceID, "status": "closed"]))
    }

    /// Clears the selection. The session and its windows stay open for the user.
    func deselectWorkspace(input: AgentInput) async throws {
        _ = try await callAction(editingBackend.path("deselectWorkspace"), command: "deselect", input: input)
        try await releaseWorkspaceAttribution(input)
    }

    /// Selects a workspace and raises its window group: the backend restores the source window, then Web the render
    /// window, which ends in front. Selecting the selected workspace again only raises its windows.
    private func select(
        _ allocation: WriterWorkspaceRecord, creating: Bool, title: String? = nil, entry: String? = nil,
        sample: WriterWorkspaceSample, input: AgentInput, preview: WriterPreview
    ) async throws -> WriterToolOutcome {
        guard let scope = input.taskScope, let request = requests[scope.id] else {
            throw CommunicationError.unauthorized
        }
        let reselecting = sample.selected?.workspaceID == allocation.workspaceID
        if !reselecting { await preview.resetForWorkspace() }
        var start = [
            "workspaceID": allocation.workspaceID, "createWorkspace": String(creating && !allocation.workspaceReady),
            "subtitle": String(request.goal.prefix(160)),
        ]
        start["title"] = title
        start["entry"] = entry
        let evidence: String
        do {
            evidence = try await callAction(
                editingBackend.path(creating ? "createWorkspace" : "resumeWorkspace"), args: start,
                command: creating ? "create" : "open", input: input)
        } catch {
            // A failed open cannot grant entry to a selection left by another delegation.
            try await reconcileSelection(await sampleWorkspaces(), input: input)
            throw error
        }
        try await attributeMessages(to: allocation.workspaceID, delegateID: scope.id)
        delegations[scope.id, default: .init()].enteredWorkspaceID = allocation.workspaceID
        delegations[scope.id, default: .init()].lastWorkspaceID = allocation.workspaceID
        // The source window is the edit target; a render window failure is reported but does not undo the selection.
        let window: String
        do {
            window = try await callAction(
                WriterWorkspaceActions.openRender, args: ["workspaceID": allocation.workspaceID], command: "open",
                input: input)
        } catch {
            try Task.checkCancellation()
            window = String(
                decoding: try JSONEncoder().encode(["status": "unavailable", "detail": String(describing: error)]),
                as: UTF8.self)
        }
        await updateProgress(presentationCopy.text("Workspace opened."), input: input)
        var fields = (try? JSONDecoder().decode([String: String].self, from: Data(evidence.utf8))) ?? [:]
        fields.removeValue(forKey: "windowID")
        fields["status"] = creating ? "created" : reselecting ? "selected" : "opened"
        // The workspaces now open, so the receipt itself shows that earlier ones stay open.
        let open = sample.openWorkspaceIDs.union([allocation.workspaceID])
        fields["openWorkspaces"] = open.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
            .joined(separator: ",")
        let note: String?
        if reselecting {
            note = try AgentPrompts.text("Writer/WorkspaceFeedback", "alreadySelected")
        } else if !creating && sample.openWorkspaceIDs.contains(allocation.workspaceID) {
            note = try AgentPrompts.text("Writer/WorkspaceFeedback", "alreadyOpen")
        } else {
            note = nil
        }
        return .transitioned(try Self.evidence(fields, render: window, note: note))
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
                try AgentPrompts.text("Writer/WorkspaceFeedback", "unavailable", ["workspaceID": workspaceID]),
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

    static func evidence(_ fields: [String: String], render: String? = nil, note: String? = nil) throws -> String {
        var fields = fields
        if let render, let window = try? JSONDecoder().decode([String: String].self, from: Data(render.utf8)) {
            fields["renderWindowID"] = window["windowID"]
            fields["renderWindowStatus"] = window["status"]
        }
        fields["note"] = note
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(fields), as: UTF8.self)
    }
}
