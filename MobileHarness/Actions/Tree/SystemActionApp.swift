import Foundation
import FunctionContracts

/// System binds scheduled functions separately from prompt mutations.
public enum SystemActionApp {
    static let id = SystemActions.nodeDefinition.path
    static let summary = SystemActions.nodeDefinition.summaries["en"] ?? id
    static let commands = SystemActions.nodeDefinition.declarations()

    public static var functions: [ActionFunction] { SystemActions().nodeFunctions }

    /// Commands that require a PromptTree transaction.
    public static let contextCommands = commands.filter { $0.route == .context }

    /// Validate and apply one command to the staged prompt. The success receipt names the
    /// operation and its subject; unload completes without a value.
    static func apply(
        _ command: ActionIdentifier, arguments: [String: String], prompt: any PromptContext
    ) throws -> ActionCompletion {
        let node = SystemActions()
        let input = ActionArguments(arguments)
        switch command {
        case SystemActions.loadDeclaration.path:
            try node.loadFromArguments(input, prompt: prompt)
        case SystemActions.unloadDeclaration.path:
            try node.unloadFromArguments(input, prompt: prompt)
            return .completed
        default:
            throw ActionExecutionError.invalidInvocation
        }
        let receipt = ["operation": command.description, "path": arguments["path"] ?? ""]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return .value(String(decoding: try encoder.encode(receipt), as: UTF8.self))
    }
}
