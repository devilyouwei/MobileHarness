import FunctionContracts
import Synchronization

/// Root composition keeps caller-local controls separate from scheduled functions.
public enum SystemActionApp {
    static let id = SystemActions.nodeDefinition.path
    static let summary = SystemActions.nodeDefinition.summaries["en"] ?? id
    public static var functions: [ActionFunction] {
        functions(messenger: nil)
    }

    public static func functions(messenger: (any PeerMessageSending)?) -> [ActionFunction] {
        let local = Set(mountControls.map(\.declaration.path))
        return SystemActions(messenger: messenger).nodeFunctions.filter { function in
            !local.contains(function.path) && (function.path != SystemActions.sendDeclaration.path || messenger != nil)
        }
    }
    static let mountControls = [
        control(SystemActions.setDeclaration, receiptArgument: "key") { try $0.setFromArguments(ActionArguments($1)) },
        control(SystemActions.unsetDeclaration, receiptArgument: "key") {
            try $0.unsetFromArguments(ActionArguments($1))
        },
        control(SystemActions.loadDeclaration, receiptArgument: "path") {
            try $0.loadFromArguments(ActionArguments($1))
        },
        control(SystemActions.unloadDeclaration) { try $0.unloadFromArguments(ActionArguments($1)) },
    ]
    static let commands = SystemActions.nodeDefinition.declarations()

    static var sessionState: ReadOnlyAppState<[String: String]> {
        SystemActions.globalStateState.projecting { SystemActions(session: CacheSnapshot(globalValues: $0)) }
    }

    private static func control(
        _ declaration: ActionDeclaration, receiptArgument: String? = nil,
        run: @escaping @Sendable (SystemActions, [String: String]) throws -> Void
    ) -> ActionMountControl {
        .init(declaration: declaration, receiptArgument: receiptArgument) { mount, arguments in
            let session = MountedSession(mount)
            let node = SystemActions(session: session)
            try run(node, arguments)
            mount = session.snapshot
        }
    }

    private struct CacheSnapshot: SystemSession {
        let globalValues: [String: String]
        func load(_ path: String) throws { throw ActionExecutionError.invalidInvocation }
        func unload(_ path: String, recursive: Bool) throws { throw ActionExecutionError.invalidInvocation }
        func set(_ value: String, for key: String) throws { throw ActionExecutionError.invalidInvocation }
        func unset(_ key: String) throws { throw ActionExecutionError.invalidInvocation }
    }

    private final class MountedSession: SystemSession, Sendable {
        private let mount: Mutex<ActionCapabilityMount>
        init(_ mount: ActionCapabilityMount) { self.mount = Mutex(mount) }
        var snapshot: ActionCapabilityMount { mount.withLock { $0 } }
        var globalValues: [String: String] { mount.withLock { $0.globalValues } }
        func load(_ path: String) throws { try mount.withLock { try $0.load(path) } }
        func unload(_ path: String, recursive: Bool) throws {
            try mount.withLock { try $0.unload(path, recursive: recursive) }
        }
        func set(_ value: String, for key: String) throws {
            try mount.withLock { try $0.setGlobalValue(value, for: key) }
        }
        func unset(_ key: String) throws { try mount.withLock { try $0.setGlobalValue(nil, for: key) } }
    }

}
