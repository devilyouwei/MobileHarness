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
        _ call: ToolCall, alias: String, sample: WriterWorkspaceSample, input: AgentInput, preview: WriterPreview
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
        do { response = try await callAction(call, command: alias, input: input) } catch let failure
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
        if changed || alias == "edit" {
            if let workspaceID = sample.selected?.workspaceID {
                delegations[id, default: .init()].edited.insert(workspaceID)
            }
        }
        if changed { await preview.changed() }
        if alias == "edit" {
            return .write(try JSONDecoder().decode(ArtifactEditPreparation.self, from: Data(response.utf8)))
        }
        return .observation(response)
    }

    /// Open a Vim insertion and describe it as a source-generation target.
    func prepareInsert(_ args: [String: String], sample: WriterWorkspaceSample, input: AgentInput) async throws
        -> ArtifactEditPreparation
    {
        guard editingBackend == .vim, let instruction = args["instruction"], !instruction.isEmpty,
            let reference = args["reference"], let entry = args["entry"], !entry.isEmpty
        else {
            throw WriterToolFailure(
                try AgentPrompts.text("Writer/WorkspaceFeedback", "invalidParameters"),
                context: ["command": "generateInsert", "validationCode": "invalidParameters", "executed": "false"])
        }
        let response = try await callAction(
            editingBackend.path("beginInsert"), args: ["reference": reference, "entry": entry],
            command: "generateInsert", input: input)
        let fields = try JSONDecoder().decode([String: String].self, from: Data(response.utf8))
        guard let streamID = fields["editingID"], let path = fields["path"],
            let line = fields["line"].flatMap(Int.init)
        else { throw WriterFailure.invalidOutput }
        if let id = input.taskScope?.id, let workspaceID = sample.selected?.workspaceID {
            delegations[id, default: .init()].edited.insert(workspaceID)
        }
        return ArtifactEditPreparation(
            streamID: streamID, path: path, instruction: instruction,
            selection: .init(
                start: line, end: line, before: fields["before"] ?? "", selected: fields["selected"] ?? "",
                after: fields["after"] ?? ""))
    }

    /// Renders the selected workspace in its Web window and attaches the window's screenshot when the model sees
    /// images. Web records the render evidence that `finish` checks.
    func renderSelected(
        _ sample: WriterWorkspaceSample, callID: String, input: AgentInput, preview: WriterPreview,
        supportsImages: Bool
    ) async throws -> WriterToolOutcome {
        guard let selected = sample.selected else {
            throw WriterToolFailure(
                try AgentPrompts.text("Writer/WorkspaceFeedback", "noSelection"), context: ["command": "render"])
        }
        await preview.settle()
        await updateSubtitle("Rendering and checking page", input: input)
        let response = try await callAction(
            WriterWorkspaceActions.render, args: ["workspaceID": selected.workspaceID], command: "render",
            input: input)
        let fields = (try? JSONDecoder().decode([String: String].self, from: Data(response.utf8))) ?? [:]
        if fields["errorType"] == "SyntaxError" { return .observation(response) }
        let noScreenshot = try AgentPrompts.text("Writer/WorkspaceFeedback", "noScreenshot")
        guard supportsImages, ["observed", "errors"].contains(fields["status"]), let window = fields["windowID"],
            !window.isEmpty
        else { return .observation(response + noScreenshot) }
        do {
            _ = try await callAction(
                WriterWorkspaceActions.snapshot, args: ["windowID": window], command: "render", input: input)
            let directory = actionDirectory
            let screenshot = try await directory.readState(path: WriterWorkspaceActions.screenshot)
            guard let bytes = screenshot.images.first?.data else { return .observation(response + noScreenshot) }
            let image = try await AgentModelImage.prepare(id: callID, data: bytes)
            return .visual(response, image.attachment)
        } catch {
            try Task.checkCancellation()
            return .observation(response + noScreenshot)
        }
    }

    /// Ends the delegation. A selected workspace with changes is published, or saved when its entry cannot render,
    /// after Web reports render evidence for its current content; the selection is then cleared.
    func finalize(
        _ args: [String: String], sample: WriterWorkspaceSample, input: AgentInput, preview: WriterPreview
    ) async throws -> String {
        guard let id = input.taskScope?.id else { throw CommunicationError.unauthorized }
        if let admission = cancellationAdmissions[id] { _ = try? await admission.value }
        try Task.checkCancellation()
        guard !cancelling.contains(id) else { throw CancellationError() }
        guard (pendingRevisions[id] ?? []).isEmpty else {
            throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "pendingRequirements"))
        }
        let summary = args["summary"] ?? ""
        let outcome = args["outcome"] ?? "artifact"
        guard ["artifact", "explanation", "declined", "cancelled"].contains(outcome),
            !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw WriterFailure.invalidOutput }
        func encode(_ fields: [String: String]) throws -> String {
            String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
        }
        guard let selected = sample.selected, delegations[id]?.enteredWorkspaceID == selected.workspaceID else {
            if ["declined", "cancelled"].contains(outcome), summary.utf8.count > 2048 {
                throw WriterFailure.invalidOutput
            }
            return try encode(["summary": summary, "completionKind": outcome, "status": "completed"])
        }
        let edited = delegations[id]?.edited.contains(selected.workspaceID) == true
        await preview.settle()
        switch outcome {
        case "cancelled":
            guard summary.utf8.count <= 2048 else { throw WriterFailure.invalidOutput }
            return try encode(
                ["summary": summary, "completionKind": outcome].merging(await clearingSelection(input: input)) { a, _ in
                    a
                }
            )
        case "declined", "explanation":
            guard !edited else {
                throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "editedExplanation"))
            }
            guard outcome == "explanation" || summary.utf8.count <= 2048 else { throw WriterFailure.invalidOutput }
            return try encode(
                ["summary": summary, "completionKind": outcome, "status": "completed"]
                    .merging(await clearingSelection(input: input)) { a, _ in a })
        default: break
        }
        guard edited || selected.hasDraft else {
            // Opening without changes needs no publication.
            return try encode(
                ["summary": summary, "status": "completed", "workspaceID": selected.workspaceID]
                    .merging(await clearingSelection(input: input)) { a, _ in a })
        }
        finalizing.insert(id)
        defer { finalizing.remove(id) }
        var publication = ["summary": summary]
        publication["description"] = args["description"]
        var result: [String: String]
        if ArtifactFilePath.isEntry(selected.entry) {
            guard sample.selectedRenderIsCurrent else {
                throw WriterToolFailure(
                    try AgentPrompts.text("Writer/WorkspaceFeedback", "renderRequired"), context: ["command": "finish"])
            }
            do {
                let response = try await callAction(
                    editingBackend.path("publishWorkspace"), args: publication, command: "finish", input: input)
                result = (try? JSONDecoder().decode([String: String].self, from: Data(response.utf8))) ?? [:]
            } catch let error as WriterToolFailure {
                throw WriterCleanupFailure(
                    primary: error,
                    cleanup: WriterToolFailure(
                        try AgentPrompts.text("Writer/WorkspaceFeedback", "uncertainPublication")))
            }
            result["verification"] =
                sample.renders.first { $0.workspaceID == selected.workspaceID }?.renderStatus ?? "unverified"
        } else {
            _ = try await callAction(
                editingBackend.path("saveWorkspace"), args: args["description"].map { ["description": $0] } ?? [:],
                command: "finish", input: input)
            result = ["summary": summary, "status": "saved", "workspaceID": selected.workspaceID]
        }
        return try encode(result.merging(await clearingSelection(input: input)) { a, _ in a })
    }

    /// Clears the selection after the delegation's result is final. A failure stays visible in the receipt; the
    /// State then still reports the workspace as selected.
    private func clearingSelection(input: AgentInput) async -> [String: String] {
        do {
            try await deselectWorkspace(input: input)
            return [:]
        } catch {
            return ["selectionRelease": "failed: " + String(String(describing: error).prefix(256))]
        }
    }
}
