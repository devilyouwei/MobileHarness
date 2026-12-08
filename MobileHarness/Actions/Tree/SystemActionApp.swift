import Foundation
import FunctionContracts

/// Root composition. Scheduled root functions run through the Shell; session commands act on the caller's session.
public enum SystemActionApp {
    static let id = SystemActions.nodeDefinition.path
    static let summary = SystemActions.nodeDefinition.summaries["en"] ?? id
    static let commands = SystemActions.nodeDefinition.declarations()

    public static var functions: [ActionFunction] {
        functions(messenger: nil)
    }

    public static func functions(messenger: (any PeerMessageSending)?) -> [ActionFunction] {
        let session = Set(sessionCommandPaths)
        return SystemActions(messenger: messenger).nodeFunctions.filter { function in
            !session.contains(function.path)
                && (function.path != SystemActions.sendDeclaration.path || messenger != nil)
        }
    }

    /// Root commands whose effects belong to the caller's session rather than to a business service.
    public static let sessionCommands: [ActionDeclaration] = [
        SystemActions.setDeclaration, SystemActions.unsetDeclaration, SystemActions.loadDeclaration,
        SystemActions.unloadDeclaration,
    ].map { $0.routed(.session) }

    private static var sessionCommandPaths: [ActionIdentifier] { sessionCommands.map(\.path) }

    /// Validate a session command's arguments and apply it to the caller's session. The success receipt names the
    /// operation and its subject; unload completes without a value.
    public static func perform(
        _ command: ActionIdentifier, arguments: [String: String], session: any SystemSession
    ) throws -> ActionCompletion {
        let node = SystemActions(session: session)
        let input = ActionArguments(arguments)
        let subject: String?
        switch command {
        case SystemActions.setDeclaration.path:
            try node.setFromArguments(input)
            subject = "key"
        case SystemActions.unsetDeclaration.path:
            try node.unsetFromArguments(input)
            subject = "key"
        case SystemActions.loadDeclaration.path:
            try node.loadFromArguments(input)
            subject = "path"
        case SystemActions.unloadDeclaration.path:
            try node.unloadFromArguments(input)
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

    /// The session dictionary State, rendered through the common State projection with caller-supplied values.
    static var sessionState: ReadOnlyAppState<[String: String]> {
        SystemActions.globalStateState.projecting { SystemActions(session: GlobalStateValues(globalValues: $0)) }
    }

    private struct GlobalStateValues: SystemSession {
        let globalValues: [String: String]
        func load(_ path: String) throws { throw ActionExecutionError.invalidInvocation }
        func unload(_ path: String, recursive: Bool) throws { throw ActionExecutionError.invalidInvocation }
        func set(_ value: String, for key: String) throws { throw ActionExecutionError.invalidInvocation }
        func unset(_ key: String) throws { throw ActionExecutionError.invalidInvocation }
    }
}
