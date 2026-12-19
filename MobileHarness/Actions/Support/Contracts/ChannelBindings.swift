import Foundation
import Synchronization

/// A prompt handle can fence stale requests and reject candidate projections. It never owns or edits State.
package struct ChannelPrompt: Sendable {
    package let directory: ActionCapabilityDirectory
    package let handleID: UUID
    package let validate: @Sendable (OwnerCredential?) throws -> Void
    package let validateSelection: @Sendable (UUID, ActionCapabilityView) throws -> Void

    package init(
        directory: ActionCapabilityDirectory, handleID: UUID,
        validate: @escaping @Sendable (OwnerCredential?) throws -> Void,
        validateSelection: @escaping @Sendable (UUID, ActionCapabilityView) throws -> Void
    ) {
        self.directory = directory
        self.handleID = handleID
        self.validate = validate
        self.validateSelection = validateSelection
    }
}

package enum DependencySlot: String, Sendable {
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
    package let sender: (any PeerMessageSending & AnyObject)?

    package init(
        prompt: ChannelPrompt? = nil, workspace: (any WorkspaceControlling)? = nil,
        sender: (any PeerMessageSending & AnyObject)? = nil
    ) {
        self.prompt = prompt
        self.workspace = workspace
        self.sender = sender
    }

    func matches(_ other: Self) -> Bool {
        workspace === other.workspace && prompt?.handleID == other.prompt?.handleID
            && sender === other.sender
    }

    func contains(_ slot: DependencySlot) -> Bool {
        switch slot {
        case .workspace: workspace != nil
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
    let dispatchContext: @Sendable (FunctionInvocation) throws -> ActionCompletion
    init(
        _ bindings: ChannelBindings, directory: ActionCapabilityDirectory?, credential: OwnerCredential?,
        dispatchContext: @escaping @Sendable (FunctionInvocation) throws -> ActionCompletion
    ) {
        self.dispatchContext = dispatchContext
        self.credential = credential
        live = Mutex(Live(bindings: bindings, directory: directory ?? bindings.prompt?.directory))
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
