import AgentCore
import Foundation

/// Editing guidance and the live selection belong to the current request only.
enum WriterEditingPrompt {
    static func guidance(instructions: String, workspaceID: String?) throws -> String {
        let templates = try AgentPrompts.load(named: "Writer")
        let layer = try templates.render("control.editing")
        let selected =
            try workspaceID.map { try AgentPrompts.text("Writer/Prompts", "activeWorkspace") + $0 } ?? ""
        return [layer, instructions].filter { !$0.isEmpty }.joined(separator: "\n\n") + selected
    }
}
