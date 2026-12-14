import AgentCore
import Foundation
import FunctionContracts

/// Directory operations of the workspace-entry layer. Results land in the Actions catalog State.
extension WriterAgent {
    func searchCatalog(_ call: NodeInvocation, input: AgentInput) async throws -> WriterToolOutcome {
        .observation(
            try await runWorkspaceCommand(
                call, command: call.path == WriterWorkspaceActions.page ? "workspace.page" : "workspace.search",
                input: input))
    }

    /// Deletes a work shown on the current catalog page. An open workspace must be closed first.
    func deleteWorkspace(
        _ call: NodeInvocation, sample: WriterWorkspaceSample, input: AgentInput
    ) async throws -> WriterToolOutcome {
        let workspaceID = try Self.validWorkspaceID(call.arguments["workspaceID"])
        guard sample.catalogWorkspaceIDs.contains(workspaceID) else {
            throw WriterToolFailure(
                try AgentPrompts.text("Writer/WorkspaceFeedback", "catalogBeforeDelete"),
                context: ["condition": "workspaceSearchRequired"])
        }
        guard sample.selected?.workspaceID != workspaceID, !sample.openWorkspaceIDs.contains(workspaceID) else {
            throw WriterToolFailure(try AgentPrompts.text("Writer/WorkspaceFeedback", "activeDelete"))
        }
        return .observation(try await runWorkspaceCommand(call, command: "workspace.delete", input: input))
    }
}
