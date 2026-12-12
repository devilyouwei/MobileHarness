import AgentCore
import Foundation

/// The fixed System prompt of the workspace-entry layer and the State message shared by both layers.
enum WriterWorkspaceEntryPrompt {
    static func system(instructions: String = "") throws -> String {
        let entry = try AgentPrompts.load(named: "Writer").render("control.workspaceEntry")
        return [entry, instructions].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Renders sampled States as escaped JSON under their canonical paths. A failed read renders its error code.
    static func stateMessage(_ states: [(path: String, facts: Data?)]) throws -> String {
        let body = states.map { state in
            state.path + "\n"
                + (state.facts.map { String(decoding: $0, as: UTF8.self) } ?? #"{"status":"unavailable"}"#)
        }
        return ([try AgentPrompts.text("Writer/Prompts", "stateHeading")] + body).joined(separator: "\n")
    }
}
