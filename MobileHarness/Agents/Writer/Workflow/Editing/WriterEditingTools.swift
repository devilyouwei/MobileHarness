import AgentCore
import Foundation

/// The fixed System prompt of the editing layer. Backend Instructions and the selected workspace follow it.
enum WriterEditingPrompt {
    static func system(instructions: String, workspaceID: String?) throws -> String {
        let templates = try AgentPrompts.load(named: "Writer")
        let identity = try AgentConfigurations.identityInstructions(named: "Writer")
        let language = try templates.render(
            "outputLanguage", variables: ["default": AgentPrompts.defaultOutputLanguage])
        let layer = try templates.render("control.editing")
        let selected =
            try workspaceID.map { try AgentPrompts.text("Writer/Prompts", "activeWorkspace") + $0 } ?? ""
        return [identity, language, layer, instructions].filter { !$0.isEmpty }.joined(separator: "\n\n") + selected
    }
}
