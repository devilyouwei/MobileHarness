import Foundation
import Synchronization

/// Capability supplied by trusted composition. The Shell never looks up an Agent or mutates a Node.
package struct ChannelPrompt: Sendable {
    package let identity: ObjectIdentifier
    package let credential: OwnerCredential?
    package let directory: ActionCapabilityDirectory
    package let validate: @Sendable (ExecutionOwner) throws -> Void
    package let apply: @Sendable (FunctionRequest) throws -> ActionCompletion

    package init(
        identity: ObjectIdentifier, directory: ActionCapabilityDirectory, credential: OwnerCredential?,
        validate: @escaping @Sendable (ExecutionOwner) throws -> Void,
        apply: @escaping @Sendable (FunctionRequest) throws -> ActionCompletion
    ) {
        self.identity = identity
        self.credential = credential
        self.directory = directory
        self.validate = validate
        self.apply = apply
    }
}

package enum DependencySlot: String, Sendable {
    case prompt = "agent.prompt"
    case workspace = "agent.workspace"
    case sender = "gateway.sender"

    package var missing: ActionExecutionFailure {
        .init(code: .missingDependency, message: "Missing dependency: " + rawValue)
    }
}

/// A snapshot of one host's references. The Shell retains no producer or transport container.
package struct ChannelBindings: Sendable {
    package let prompt: ChannelPrompt?
    package let workspace: (any WorkspaceControlling)?
    package let taskWriter: (any AgentTaskWriting)?
    package let sender: (any PeerMessageSending & AnyObject)?

    package init(
        prompt: ChannelPrompt? = nil, workspace: (any WorkspaceControlling)? = nil,
        taskWriter: (any AgentTaskWriting)? = nil, sender: (any PeerMessageSending & AnyObject)? = nil
    ) {
        self.prompt = prompt
        self.workspace = workspace
        self.taskWriter = taskWriter
        self.sender = sender
    }

    func matches(_ other: Self) -> Bool {
        workspace === other.workspace && prompt?.identity == other.prompt?.identity
            && sender === other.sender && taskWriter === other.taskWriter
    }

    func contains(_ slot: DependencySlot) -> Bool {
        switch slot {
        case .workspace: workspace != nil
        case .prompt: prompt != nil
        case .sender: sender != nil
        }
    }
}

/// Completed rounds may retain this gate. Revocation drops the live references.
package final class ChannelLease: Sendable {
    private struct Live: Sendable {
        let bindings: ChannelBindings
        let directory: ActionCapabilityDirectory?
    }
    private let live: Mutex<Live?>
    package let credential: OwnerCredential?
    package let observations = ActionStateObservationRegistry()
    let promptID: ObjectIdentifier?
    init(_ bindings: ChannelBindings, directory: ActionCapabilityDirectory?, credential: OwnerCredential?) {
        self.credential = credential
        live = Mutex(Live(bindings: bindings, directory: directory ?? bindings.prompt?.directory))
        self.promptID = bindings.prompt?.identity
    }

    private func current() throws -> Live {
        try credential?.check()
        return try live.withLock {
            guard let current = $0 else { throw NodeError.staleReference }
            return current
        }
    }

    package func snapshot() throws -> ChannelBindings { try current().bindings }

    func invalidate() {
        let released = live.withLock { value in
            defer { value = nil }
            return value
        }
        withExtendedLifetime(released) {}
    }

    package func directory() throws -> ActionCapabilityDirectory {
        guard let directory = try current().directory else { throw NodeError.unavailable }
        try credential?.check(directory)
        return directory
    }

    func handles(_ request: FunctionRequest) throws -> Bool {
        guard let directory = try current().directory else { return false }
        if let member = request.member {
            let declaration = try directory.action(member)
            guard declaration.path == request.actionPath else { throw ActionExecutionError.invalidInvocation }
            return declaration.route == .context
        }
        guard request.actionPath.domain.isEmpty else { return false }
        return try directory.action(at: request.actionPath).route == .context
    }
}
