import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit

/// Builds each layer's tools for one delegation and routes each call by its canonical path.
extension WriterAgent {
    func makeLayerTools(input: AgentInput, preview: WriterPreview, supportsImages: Bool) throws -> WriterTools {
        guard input.taskScope != nil else { throw CommunicationError.unauthorized }
        let entry = try WriterToolProjection.workspaceEntry(capabilityTree.directory)
        let ready = try WriterToolProjection.ready(capabilityTree.directory)
        let editing = try WriterToolProjection.editing(capabilityTree.directory, backend: editingBackend)
        let editorID = AgentTaskScope.writerEditorID
        let backend = editingBackend
        let inspect: (@Sendable () async throws -> String)? =
            backend == .vim
            ? { @Sendable in
                let data = try await VimStatePublication.reading(editorID: editorID) {
                    try await self.capabilityTree.node(Vim.self).read(Vim.States.context).facts
                }
                return String(decoding: data, as: UTF8.self)
            }
            : nil
        var tools = WriterTools(
            definitions: try editing.definitions(), entryDefinitions: try entry.definitions(),
            entryInstructions: entry.instructions, editingInstructions: editing.instructions,
            execute: { call in
                try await self.route(
                    call, entry: entry.registry, ready: ready.registry, editing: editing.registry, input: input,
                    preview: preview,
                    supportsImages: supportsImages)
            },
            append: { [streaming] id, text in
                try await streaming.append(streamID: id, editorID: editorID, text: text)
                await preview.changed()
            },
            complete: { [streaming] id in
                let result = try await streaming.complete(streamID: id, editorID: editorID)
                await preview.changed()
                return result
            },
            abort: { [streaming] id in
                await preview.settle()
                try await streaming.abort(streamID: id, editorID: editorID)
            },
            refresh: { await preview.flush() },
            editingObservation: inspect,
            observe: { try await self.observeLayer(input: input) })
        tools.readyDefinitions = try ready.definitions()
        if let delegateID = input.taskScope?.id {
            tools.workspaceHistory = { workspaceID in
                try await self.workspaceHistory(workspaceID, current: delegateID)
            }
        }
        return tools
    }

    private func route(
        _ call: ChatToolCall, entry: CapabilityRegistry, ready: CapabilityRegistry, editing: CapabilityRegistry,
        input: AgentInput,
        preview: WriterPreview, supportsImages: Bool
    ) async throws -> WriterToolOutcome {
        let sample = await sampleWorkspaces()
        guard let id = input.taskScope?.id else { throw CommunicationError.unauthorized }
        guard let request = requests[id] else { throw CommunicationError.scopeClosed }
        let layer = try sample.layer(for: delegations[id], revisionCount: request.followUps.count)
        let registry: CapabilityRegistry
        switch layer {
        case .workspaceEntry: registry = entry
        case .ready:
            guard ready.tools.contains(where: { $0.alias == call.name }) else {
                throw try WriterToolFailure.taskRequired(command: call.name)
            }
            registry = ready
        case .amendment:
            guard call.name == "update" else {
                throw WriterToolFailure(
                    try AgentPrompts.text("Writer/WorkspaceFeedback", "revisionRequired"),
                    context: ["command": call.name, "condition": "revisionRequired", "executed": "false"])
            }
            registry = ready
        case .editing:
            guard call.name != "update" else {
                throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "alreadyRegistered"))
            }
            if !["cancel", "send"].contains(call.name), !(pendingRevisions[id] ?? []).isEmpty {
                throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "pendingRequirements"))
            }
            registry = editing
        }
        let resolved: NodeInvocation
        do {
            resolved = try ToolCallParser.parse(
                id: call.id, alias: call.name, argumentsJSON: Data(call.argumentsJSON.utf8),
                capabilities: registry)
        } catch {
            throw WriterToolFailure(
                try AgentPrompts.text("Writer/WorkspaceFeedback", "invalidParameters"),
                context: ["command": call.name, "validationCode": "invalidParameters", "executed": "false"])
        }
        switch resolved.path {
        case "AgentTask.update", "send":
            let receipt = try await invokeTool(resolved, command: call.name, input: input)
            return .observation(receipt)
        case "AgentTask.finish", "AgentTask.cancel":
            _ = try await invokeTool(resolved, command: call.name, input: input)
            return .finished(resolved.arguments[resolved.path == "AgentTask.cancel" ? "reason" : "summary"] ?? "")
        case editingBackend.path("publishWorkspace"), editingBackend.path("saveWorkspace"):
            await preview.settle()
            let latest = await sampleWorkspaces()
            guard let selected = latest.selected, delegations[id]?.enteredWorkspaceID == selected.workspaceID,
                selected.workspaceID == sample.selected?.workspaceID, (pendingRevisions[id] ?? []).isEmpty
            else {
                throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "pendingRequirements"))
            }
            if resolved.path == editingBackend.path("publishWorkspace"), !latest.selectedRenderIsCurrent {
                throw WriterToolFailure(
                    try AgentPrompts.text("Writer/WorkspaceFeedback", "renderRequired"), context: ["command": call.name]
                )
            }
            return .observation(try await invokeTool(resolved, command: call.name, input: input))
        case WriterWorkspaceActions.open, WriterWorkspaceActions.create, WriterWorkspaceActions.close:
            return try await transition(resolved, alias: call.name, sample: sample, input: input, preview: preview)
        case WriterWorkspaceActions.render:
            return try await renderSelected(resolved, input: input, preview: preview, supportsImages: supportsImages)
        case WriterWorkspaceActions.search, WriterWorkspaceActions.page:
            return try await searchCatalog(resolved, input: input)
        case WriterWorkspaceActions.delete:
            return try await deleteWorkspace(resolved, sample: sample, input: input)
        default:
            return try await editWorkspace(resolved, alias: call.name, sample: sample, input: input, preview: preview)
        }
    }
}
