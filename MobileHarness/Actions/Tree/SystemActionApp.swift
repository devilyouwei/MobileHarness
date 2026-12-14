import Foundation
import FunctionContracts

/// System binds scheduled functions separately from prompt mutations.
public enum SystemActionApp {
    static let id = SystemActions.nodeDefinition.path
    static let summary = SystemActions.nodeDefinition.summaries["en"] ?? id
    static let commands = SystemActions.nodeDefinition.declarations()

    public static var functions: [ActionFunction] {
        functions(messenger: nil)
    }

    public static func functions(messenger: (any PeerMessageSending)?) -> [ActionFunction] {
        SystemActions(messenger: messenger).nodeFunctions.filter {
            $0.path != SystemActions.sendDeclaration.path || messenger != nil
        }
    }

    /// Commands that require a PromptTree transaction.
    public static let contextCommands = commands.filter { $0.route == .context }

    /// Validate and apply one command to the staged prompt. The success receipt names the
    /// operation and its subject; unload completes without a value.
    static func apply(
        _ command: ActionIdentifier, arguments: [String: String], prompt: any PromptContext
    ) throws -> ActionCompletion {
        let node = SystemActions()
        let input = ActionArguments(arguments)
        let subject: String?
        switch command {
        case SystemActions.setDeclaration.path:
            try node.setFromArguments(input, prompt: prompt)
            subject = "key"
        case SystemActions.unsetDeclaration.path:
            try node.unsetFromArguments(input, prompt: prompt)
            subject = "key"
        case SystemActions.loadDeclaration.path:
            try node.loadFromArguments(input, prompt: prompt)
            subject = "path"
        case SystemActions.unloadDeclaration.path:
            try node.unloadFromArguments(input, prompt: prompt)
            subject = nil
        default:
            throw ActionExecutionError.invalidInvocation
        }
        guard let subject else { return .completed }
        let receipt = ["operation": command.description, subject: arguments[subject] ?? ""]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return .value(String(decoding: try encoder.encode(receipt), as: UTF8.self))
    }

    /// The prompt's GlobalState, rendered through the common State projection with caller-supplied values.
    static var globalStateProjection: ReadOnlyAppState<[String: String]> {
        SystemActions.globalStateState.projecting { SystemActions(globalValues: $0) }
    }
}
