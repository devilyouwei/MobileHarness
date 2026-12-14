import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit

/// Builds both layers' tools for one delegation and routes each call by its canonical path.
extension WriterAgent {
    func makeLayerTools(input: AgentInput, preview: WriterPreview, supportsImages: Bool) throws -> WriterTools {
        guard input.taskScope != nil else { throw CommunicationError.unauthorized }
        let entry = try WriterToolProjection.workspaceEntry(capabilityTree.directory)
        let editing = try WriterToolProjection.editing(capabilityTree.directory, backend: editingBackend)
        let editorID = AgentTaskScope.writerEditorID
        let backend = editingBackend
        let inspect: (@Sendable () async throws -> String)? =
            backend == .vim
            ? { @Sendable in
                try await self.runWorkspaceCommand(Nodes.Vim.inspect().identified(), command: "inspect", input: input)
            }
            : nil
        var tools = WriterTools(
            definitions: try editing.definitions(), entryDefinitions: try entry.definitions(),
            entryInstructions: entry.instructions, editingInstructions: editing.instructions,
            execute: { call in
                try await self.route(
                    call, entry: entry.registry, editing: editing.registry, input: input, preview: preview,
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
        if let delegateID = input.taskScope?.id {
            tools.workspaceHistory = { workspaceID in
                try await self.workspaceHistory(workspaceID, current: delegateID)
            }
        }
        return tools
    }

    private func route(
        _ call: ChatToolCall, entry: CapabilityRegistry, editing: CapabilityRegistry, input: AgentInput,
        preview: WriterPreview, supportsImages: Bool
    ) async throws -> WriterToolOutcome {
        let sample = await sampleWorkspaces()
        guard let id = input.taskScope?.id else { throw CommunicationError.unauthorized }
        let layer = sample.layer(enteredWorkspaceID: delegations[id]?.enteredWorkspaceID)
        let resolved: NodeInvocation
        do {
            resolved = try ToolCallParser.parse(
                id: call.id, alias: call.name, argumentsJSON: Data(call.argumentsJSON.utf8),
                capabilities: layer == .workspaceEntry ? entry : editing)
        } catch {
            throw WriterToolFailure(
                try AgentPrompts.text("Writer/WorkspaceFeedback", "invalidParameters"),
                context: ["command": call.name, "validationCode": "invalidParameters", "executed": "false"])
        }
        let args = resolved.arguments
        switch resolved.path {
        case WriterLocalTools.ask.path.description:
            guard let question = args["question"], !question.isEmpty, question.utf8.count <= 2048 else {
                throw WriterFailure.invalidOutput
            }
            // The question ID is also the identity of the persisted question message.
            return .waiting(question: question, questionID: UUID().uuidString)
        case WriterLocalTools.open.path.description:
            return try await openWorkspace(args["workspaceID"], sample: sample, input: input, preview: preview)
        case WriterLocalTools.create.path.description:
            return try await createWorkspace(args, sample: sample, input: input, preview: preview)
        case WriterLocalTools.close.path.description:
            return try await closeWorkspace(args["workspaceID"], sample: sample, input: input, preview: preview)
        case WriterLocalTools.render.path.description:
            return try await renderSelected(
                sample, callID: call.id, input: input, preview: preview, supportsImages: supportsImages)
        case WriterLocalTools.finish.path.description:
            await updateSubtitle("Saving project", input: input)
            return .finished(try await finalize(args, sample: sample, input: input, preview: preview))
        case WriterLocalTools.generateInsert.path.description:
            return .write(try await prepareInsert(args, sample: sample, input: input))
        case WriterWorkspaceActions.search, WriterWorkspaceActions.page:
            return try await searchCatalog(resolved, input: input)
        case WriterWorkspaceActions.delete:
            return try await deleteWorkspace(resolved, sample: sample, input: input)
        default:
            return try await editWorkspace(resolved, alias: call.name, sample: sample, input: input, preview: preview)
        }
    }
}
