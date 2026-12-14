import Foundation

/// Capability supplied by trusted composition. The Shell never looks up an Agent or mutates a Node.
package struct ChannelPrompt: Sendable {
    package let identity: ObjectIdentifier
    package let directory: ActionCapabilityDirectory
    package let validate: @Sendable (ExecutionOwner) throws -> Void
    package let apply: @Sendable (FunctionRequest) throws -> ActionCompletion

    package init(
        identity: ObjectIdentifier, directory: ActionCapabilityDirectory,
        validate: @escaping @Sendable (ExecutionOwner) throws -> Void,
        apply: @escaping @Sendable (FunctionRequest) throws -> ActionCompletion
    ) {
        self.identity = identity
        self.directory = directory
        self.validate = validate
        self.apply = apply
    }

    func handles(_ request: FunctionRequest) throws -> Bool {
        if let member = request.member {
            let declaration = try directory.action(member)
            guard declaration.path == request.actionPath else { throw ActionExecutionError.invalidInvocation }
            return declaration.route == .context
        }
        guard request.actionPath.domain.isEmpty else { return false }
        return try directory.action(at: request.actionPath).route == .context
    }
}
