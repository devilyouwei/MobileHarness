import Foundation
import FunctionContracts

/// System commands share their generated argument validation across both call routes.
public enum SystemActionApp {
    static let id = SystemActions.nodeDefinition.path
    static let summary = SystemActions.nodeDefinition.summaries["en"] ?? id
    static let commands = SystemActions.nodeDefinition.declarations()

    public static var functions: [ActionFunction] { SystemActions().nodeFunctions }

    /// Commands admitted in XML emission order before the next model reference.
    public static let contextCommands = commands.filter { $0.route == .context }

    /// Round admission invokes the System handler synchronously, without entering a business queue.
    package static func apply(_ input: FunctionInvocation) throws -> ActionCompletion {
        let node = SystemActions()
        let context = ActionStateContext(input)
        defer { context.close() }
        var invocation = input
        invocation.stateContext = context
        let command = input.call.actionPath
        switch command {
        case SystemActions.loadDeclaration.path:
            try node.loadFromArguments(invocation)
        case SystemActions.unloadDeclaration.path:
            try node.unloadFromArguments(invocation)
            return .completed
        default:
            throw ActionExecutionError.invalidInvocation
        }
        let receipt = ["operation": command.description, "path": input.call.parameters["path"] ?? ""]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return .value(String(decoding: try encoder.encode(receipt), as: UTF8.self))
    }
}
