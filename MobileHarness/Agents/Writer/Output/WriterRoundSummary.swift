import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import UI

/// Localized progress text for settled control rounds.
enum WriterRoundSummary {
    static var copy: AppLanguage { AppLanguage(preferredLanguage: AgentPrompts.language) }

    static func step(_ call: ChatToolCall, observation: String) -> String {
        let args = (try? ToolCallParser.decodeArguments(Data(call.argumentsJSON.utf8)).mapValues(\.text)) ?? [:]
        let label: String
        switch call.name {
        case "replace":
            label = WriterToolGroup.changed(call.name, receipt: observation) ? "File updated" : "File unchanged"
        case "edit", "generateInsert", "keys", "ex", "insert": label = "File updated"
        case "read": label = "File read"
        case "list": label = "Directory listed"
        case "workspace.search": label = "Project library searched"
        case "workspace.page": label = "Project library page changed"
        case "workspace.create": label = "Workspace created and opened"
        case "workspace.open": label = "Existing workspace opened"
        case "workspace.close": label = "Workspace closed"
        case "workspace.delete": label = "Project deleted"
        case "search": label = "Files searched"
        case "render":
            if observation.contains("\"unavailable\"") || observation.contains("\"deferred\"") {
                label = "The page is hidden. The draft was kept."
            } else if observation.contains("\"errors\"") {
                label = "Render check found an issue. Preparing a fix."
            } else {
                label = "Page rendering checked"
            }
        case "rename": label = "Project renamed"
        case "move": label = "File moved"
        case "remove", "removeTree": label = "File deleted"
        case "restore": label = "Draft restored"
        case "savepoint": label = "Draft checkpoint saved"
        case "diff": label = "Draft changes checked"
        default: label = "Tool executed"
        }
        return copy.text(label) + (args["path"].map { " · " + $0 } ?? "")
    }
}
