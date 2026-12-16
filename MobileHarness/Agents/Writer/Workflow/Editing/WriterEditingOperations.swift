import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageCore

/// Editing-layer operations on the selected workspace.
extension WriterAgent {
    /// Runs a backend editing Action or a render-window page Action and projects its receipt.
    func editWorkspace(
        _ call: NodeInvocation, alias: String, sample: WriterWorkspaceSample, input: AgentInput, preview: WriterPreview
    ) async throws -> WriterToolOutcome {
        guard let id = input.taskScope?.id else { throw CommunicationError.unauthorized }
        if alias == "restore" { await preview.settle() }
        let captions = [
            "list": "Viewing workspace", "read": "Reading files", "search": "Searching file contents",
            "edit": "Writing file", "replace": "Editing selection", "rename": "Renaming project",
            "move": "Organizing files", "remove": "Deleting file", "restore": "Restoring draft",
            "keys": "Editing selection", "ex": "Editing selection", "insert": "Writing file",
            "openBuffer": "Reading files",
        ]
        if let caption = captions[alias] {
            await updateSubtitle(caption + (call.arguments["path"].map { " · " + $0 } ?? ""), input: input)
        }
        let response: String
        do { response = try await invokeTool(call, command: alias, input: input) } catch let failure
            as WriterToolFailure
        {
            if alias == "read", failure.description.hasPrefix("missingFile"), let entry = sample.selected?.entry,
                call.arguments["path"] == entry
            {
                var details = failure.context
                details["condition"] = "workspaceEntryMissing"
                throw WriterToolFailure(
                    try AgentPrompts.text("Writer/WorkspaceFeedback", "missingEntry", ["entry": entry]),
                    context: details)
            }
            throw failure
        }
        let changed = WriterToolGroup.changed(alias, receipt: response)
        let preparesContent = alias == "edit" || alias == "generateInsert"
        if preparesContent,
            let rejection = try? JSONDecoder().decode(WriterVimRejection.self, from: Data(response.utf8)),
            rejection.outcome == "error"
        {
            return .observation(response)
        }
        if changed || preparesContent {
            if let workspaceID = sample.selected?.workspaceID {
                delegations[id, default: .init()].edited.insert(workspaceID)
            }
        }
        if changed { await preview.changed() }
        if preparesContent {
            return .write(try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(response.utf8)))
        }
        return .observation(response)
    }

    /// The Workspace Action performs the render. Image selection and adaptation belong to the model request.
    func renderSelected(
        _ call: NodeInvocation, input: AgentInput, preview: WriterPreview, supportsImages: Bool
    ) async throws -> WriterToolOutcome {
        await preview.settle()
        await updateSubtitle("Rendering and checking page", input: input)
        let response = try await invokeTool(call, command: "render", input: input)
        let fields = (try? JSONDecoder().decode([String: String].self, from: Data(response.utf8))) ?? [:]
        if fields["errorType"] == "SyntaxError" { return .observation(response) }
        let noScreenshot = try AgentPrompts.text("Writer/WorkspaceFeedback", "noScreenshot")
        guard supportsImages, ["observed", "errors"].contains(fields["status"]), let window = fields["windowID"],
            !window.isEmpty
        else { return .observation(response + noScreenshot) }
        do {
            _ = try await invokeTool(
                Nodes.Web.snapshot(windowID: window).identified(), command: "render", input: input)
            let tree = capabilityTree
            let screenshot = try await tree.node(Nodes.Web.self).read(Nodes.Web.States.screenshot)
            guard let bytes = screenshot.images.first?.data else { return .observation(response + noScreenshot) }
            let image = try await AgentModelImage.prepare(id: call.id, data: bytes)
            return .visual(response, image.attachment)
        } catch {
            try Task.checkCancellation()
            return .observation(response + noScreenshot)
        }
    }

}
